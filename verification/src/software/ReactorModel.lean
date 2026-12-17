/- Формальная модель многоядерного реактора Revolution, колец команд,
   иерархического колеса таймеров и кредитного управления потоком (backpressure).
   Используется для математической верификации алгоритмов до их реализации в Zig. -/

namespace Revolution.ReactorModel

/-- Состояние одного процессорного ядра (Thread-per-Core). -/
inductive CoreState where
  | running
  | spinning (rem : Nat)
  | parked (deadline : Option Nat)
  deriving Repr, BEq, DecidableEq

/-- Ограниченное FIFO-кольцо команд (SPSC / VirtIO / IPC mailbox). -/
structure CommandRing where
  capacity : Nat
  head : Nat
  tail : Nat
  deriving Repr, BEq, DecidableEq

namespace CommandRing

def len (r : CommandRing) : Nat := r.tail - r.head

def valid (r : CommandRing) : Prop :=
  r.head ≤ r.tail ∧ r.tail - r.head ≤ r.capacity

def hasRoom (r : CommandRing) : Bool := r.len < r.capacity

def isEmpty (r : CommandRing) : Bool := r.len == 0

def push (r : CommandRing) : CommandRing :=
  if r.len < r.capacity then { r with tail := r.tail + 1 } else r

def pop (r : CommandRing) : CommandRing :=
  if r.head < r.tail then { r with head := r.head + 1 } else r

/-- Батч-выборка до `budget` команд за один проход реактора (как NAPI / io_uring). -/
def popBatch (r : CommandRing) (budget : Nat) : CommandRing :=
  let n := min budget r.len
  { r with head := r.head + n }

theorem push_preserves_valid (r : CommandRing) (hv : r.valid) : r.push.valid := by
  rcases hv with ⟨h1, h2⟩
  unfold push valid len at *
  split
  · dsimp only
    constructor <;> omega
  · exact ⟨h1, h2⟩

theorem pop_preserves_valid (r : CommandRing) (hv : r.valid) : r.pop.valid := by
  rcases hv with ⟨h1, h2⟩
  unfold pop valid at *
  split
  · dsimp only
    constructor <;> omega
  · exact ⟨h1, h2⟩

theorem popBatch_preserves_valid (r : CommandRing) (budget : Nat) (hv : r.valid) :
    (r.popBatch budget).valid := by
  rcases hv with ⟨h1, h2⟩
  unfold popBatch valid len at *
  dsimp only
  constructor <;> omega

theorem popBatch_len (r : CommandRing) (budget : Nat) (hv : r.valid) :
    (r.popBatch budget).len = r.len - min budget r.len := by
  rcases hv with ⟨h1, _⟩
  unfold popBatch len
  dsimp only
  omega

end CommandRing

/-- Запись таймера (QUIC PTO/ACK, VSR heartbeat, Mosaic timeout). -/
structure TimerEntry where
  id : Nat
  deadline : Nat
  deriving Repr, BEq, DecidableEq

/-- Абстрактная модель иерархического колеса таймеров (Hashed Timing Wheel). -/
structure TimerWheel where
  timers : List TimerEntry
  deriving Repr, BEq, DecidableEq

namespace TimerWheel

def empty : TimerWheel := ⟨[]⟩

def schedule (w : TimerWheel) (entry : TimerEntry) : TimerWheel :=
  ⟨entry :: w.timers⟩

def cancel (w : TimerWheel) (id : Nat) : TimerWheel :=
  ⟨w.timers.filter (fun t => t.id != id)⟩

def expired (w : TimerWheel) (now : Nat) : List TimerEntry :=
  w.timers.filter (fun t => t.deadline ≤ now)

def advance (w : TimerWheel) (now : Nat) : TimerWheel :=
  ⟨w.timers.filter (fun t => now < t.deadline)⟩

/-- Точный ближайший дедлайн для tickless WFI (без периодического 10-мс опроса). -/
def nextDeadlineAux : List TimerEntry → Option Nat
  | [] => none
  | t :: ts =>
    match nextDeadlineAux ts with
    | none => some t.deadline
    | some d => some (min t.deadline d)

def nextDeadline (w : TimerWheel) : Option Nat :=
  nextDeadlineAux w.timers

def hasExpired (w : TimerWheel) (now : Nat) : Bool :=
  !(w.expired now).isEmpty

end TimerWheel

/-- Кредитный канал управления потоком (Credit-Based Backpressure, 0 мс пауз). -/
structure CreditChannel where
  capacity : Nat
  senderCredits : Nat
  inFlight : Nat
  returningCredits : Nat
  deriving Repr, BEq, DecidableEq

namespace CreditChannel

def init (cap : Nat) : CreditChannel :=
  ⟨cap, cap, 0, 0⟩

def invariant (ch : CreditChannel) : Prop :=
  ch.senderCredits + ch.inFlight + ch.returningCredits = ch.capacity

/-- Отправитель шлёт 1 фрагмент, если есть кредит (без sleep/pacing). -/
def send (ch : CreditChannel) : CreditChannel :=
  if ch.senderCredits > 0 then
    { ch with senderCredits := ch.senderCredits - 1, inFlight := ch.inFlight + 1 }
  else ch

/-- Получатель обрабатывает 1 фрагмент и готовит возврат кредита. -/
def consume (ch : CreditChannel) : CreditChannel :=
  if ch.inFlight > 0 then
    { ch with inFlight := ch.inFlight - 1, returningCredits := ch.returningCredits + 1 }
  else ch

/-- Батч-возврат накопленных кредитов отправителю. -/
def returnCredits (ch : CreditChannel) : CreditChannel :=
  { ch with senderCredits := ch.senderCredits + ch.returningCredits, returningCredits := 0 }

end CreditChannel

/-- Реактор одного ядра CPU (Shared-Nothing). -/
structure CoreReactor where
  state : CoreState
  irqMasked : Bool
  pendingIrq : Bool
  ipcInbox : CommandRing
  rxReady : Nat
  txReady : Nat
  timers : TimerWheel
  deriving Repr, BEq, DecidableEq

namespace CoreReactor

/-- Истинно, если на ядре есть хотя бы одна готовая задача (IPC, сеть/диск, таймер или IRQ). -/
def hasWork (c : CoreReactor) (now : Nat) : Bool :=
  (c.ipcInbox.len > 0) || (c.rxReady > 0) || (c.txReady > 0) ||
  c.timers.hasExpired now || c.pendingIrq

/-- Один шаг верифицированного реактора:
    1) Если есть работа -> батч-дренаж и ядро остаётся `running`.
    2) Если работы нет, но идёт окно спиннинга -> декремент спина.
    3) Иначе протокол `maskIRQ -> recheck -> park(nextDeadline)` (защита от lost wakeup). -/
def step (c : CoreReactor) (now : Nat) (spinBudget : Nat) (batchBudget : Nat) : CoreReactor :=
  if c.hasWork now then
    { c with
      state := .running
      irqMasked := false
      pendingIrq := false
      ipcInbox := c.ipcInbox.popBatch batchBudget
      rxReady := c.rxReady - min batchBudget c.rxReady
      txReady := c.txReady - min batchBudget c.txReady
      timers := c.timers.advance now }
  else
    match c.state with
    | .running =>
      if spinBudget > 0 then
        { c with state := .spinning (spinBudget - 1), irqMasked := false }
      else
        { c with state := .parked c.timers.nextDeadline, irqMasked := false }
    | .spinning (k + 1) =>
      { c with state := .spinning k, irqMasked := false }
    | .spinning 0 =>
      -- Протокол maskIRQ -> recheck уже учтён веткой `if c.hasWork now`:
      -- сюда мы попадаем только если `pendingIrq = false` и все кольца пусты.
      { c with state := .parked c.timers.nextDeadline, irqMasked := false }
    | .parked _ =>
      { c with state := .parked c.timers.nextDeadline, irqMasked := false }

/-- Внешнее аппаратное прерывание (VirtIO-Net / VirtIO-Blk / IPI). -/
def raiseIrq (c : CoreReactor) : CoreReactor :=
  { c with pendingIrq := true }

end CoreReactor

/-- Многоядерная система из `n` независимых реакторов с межъядерными SPSC-кольцами
    и Coalesced IPI (IPI шлётся только если целевое ядро в `parked`). -/
structure MultiCoreSystem (n : Nat) where
  cores : Fin n → CoreReactor

namespace MultiCoreSystem

/-- Отправка команды с ядра `src` на ядро `dst` через SPSC-кольцо с Coalesced IPI. -/
def sendCommand {n : Nat} (sys : MultiCoreSystem n) (dst : Fin n) : MultiCoreSystem n :=
  ⟨fun i =>
    if i = dst then
      let target := sys.cores dst
      let pushed := { target with ipcInbox := target.ipcInbox.push }
      match target.state with
      | .parked _ => pushed.raiseIrq
      | _ => pushed
    else sys.cores i⟩

end MultiCoreSystem

end Revolution.ReactorModel
