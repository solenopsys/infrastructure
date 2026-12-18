/-Formal model of the Revolution multi-core reactor, command rings,
   hierarchical timer wheel and credit flow control (backpressure).
   Used for mathematical verification of algorithms before their implementation in Zig. -/

namespace Revolution.ReactorModel

/-- State of one processor core (Thread-per-Core). -/
inductive CoreState where
  | running
  | spinning (rem : Nat)
  | parked (deadline : Option Nat)
  deriving Repr, BEq, DecidableEq

/-- Limited FIFO command ring (SPSC / VirtIO / IPC mailbox). -/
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

/-- Batch fetching up to `budget` commands in one pass of the reactor (like NAPI / io_uring). -/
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

/-- Timer recording (QUIC PTO/ACK, VSR heartbeat, Mosaic timeout). -/
structure TimerEntry where
  id : Nat
  deadline : Nat
  deriving Repr, BEq, DecidableEq

/-- Abstract model of a hierarchical timer wheel (Hashed Timing Wheel). -/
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

/-- Exact nearest deadline for tickless WFI (without periodic 10ms polling). -/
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

/-- Credit flow control channel (Credit-Based Backpressure, 0 ms pauses). -/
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

/-- The sender sends 1 fragment if there is credit (without sleep/pacing). -/
def send (ch : CreditChannel) : CreditChannel :=
  if ch.senderCredits > 0 then
    { ch with senderCredits := ch.senderCredits - 1, inFlight := ch.inFlight + 1 }
  else ch

/-- The recipient processes 1 fragment and prepares a credit return. -/
def consume (ch : CreditChannel) : CreditChannel :=
  if ch.inFlight > 0 then
    { ch with inFlight := ch.inFlight - 1, returningCredits := ch.returningCredits + 1 }
  else ch

/-- Batch return of accumulated credits to the sender. -/
def returnCredits (ch : CreditChannel) : CreditChannel :=
  { ch with senderCredits := ch.senderCredits + ch.returningCredits, returningCredits := 0 }

end CreditChannel

/-- Reactor of one CPU core (Shared-Nothing). -/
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

/-- True if the core has at least one task ready (IPC, network/disk, timer, or IRQ). -/
def hasWork (c : CoreReactor) (now : Nat) : Bool :=
  (c.ipcInbox.len > 0) || (c.rxReady > 0) || (c.txReady > 0) ||
  c.timers.hasExpired now || c.pendingIrq

/-- One step of a verified reactor:
    1) If there is work -> batch drainage and the core remains `running`.
    2) If there is no work, but there is a spinning window -> spin decrement.
    3) Otherwise, protocol `maskIRQ -> recheck -> park(nextDeadline)` (protection against lost wakeup). -/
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
      -- The maskIRQ -> recheck protocol is already taken into account by the `if c.hasWork now` branch:
      -- We get here only if `pendingIrq = false` and all rings are empty.
      { c with state := .parked c.timers.nextDeadline, irqMasked := false }
    | .parked _ =>
      { c with state := .parked c.timers.nextDeadline, irqMasked := false }

/-- External hardware interrupt (VirtIO-Net / VirtIO-Blk / IPI). -/
def raiseIrq (c : CoreReactor) : CoreReactor :=
  { c with pendingIrq := true }

end CoreReactor

/-- Multi-core system of `n` independent reactors with inter-core SPSC rings
    and Coalesced IPI (IPI is sent only if the target kernel is in `parked`). -/
structure MultiCoreSystem (n : Nat) where
  cores : Fin n → CoreReactor

namespace MultiCoreSystem

/-- Sending a command from the `src` core to the `dst` core via an SPSC ring with Coalesced IPI. -/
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
