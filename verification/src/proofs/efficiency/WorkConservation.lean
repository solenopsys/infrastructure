import software.ReactorModel

/- Математические доказательства свойств реактора, колеса таймеров и
   многоядерных колец команд:
   1. Work Conservation (ядро никогда не спит при наличии работы).
   2. Отсутствие потерянных пробуждений (Lost Wakeups) и Coalesced IPI.
   3. Точность tickless-таймеров (ни один дедлайн не пропускается).
   4. Устранение Head-of-Line (HoL) блокировки в кольцах команд. -/

namespace EfficiencyProofs.WorkConservation

open Revolution.ReactorModel

/-- Теорема 1 (Work Conservation):
    Если на ядре есть любая готовая работа (IPC, RX/TX устройства, истёкший таймер
    или прерывание), шаг реактора ОБЯЗАН оставить ядро в состоянии `running`
    и не может перевести его в `parked` (сон). -/
theorem no_park_when_work_exists (c : CoreReactor) (now spinBudget batchBudget : Nat)
    (hwork : c.hasWork now = true) :
    (c.step now spinBudget batchBudget).state = .running := by
  simp [CoreReactor.step, hwork]

/-- Следствие: при наличии работы ядро никогда не попадает в `parked`. -/
theorem never_parked_with_work (c : CoreReactor) (now spinBudget batchBudget : Nat)
    (d : Option Nat) (hwork : c.hasWork now = true) :
    (c.step now spinBudget batchBudget).state ≠ .parked d := by
  rw [no_park_when_work_exists c now spinBudget batchBudget hwork]
  intro h
  cases h

/-- Теорема 2 (Absence of Lost Wakeups):
    Если пришло аппаратное прерывание (VirtIO IRQ / IPI), реактор гарантированно
    переходит в состояние `running` на следующем шаге (даже если был в `parked`). -/
theorem irq_wakes_core (c : CoreReactor) (now spinBudget batchBudget : Nat) :
    ((c.raiseIrq).step now spinBudget batchBudget).state = .running := by
  have hw : (c.raiseIrq).hasWork now = true := by
    simp [CoreReactor.raiseIrq, CoreReactor.hasWork]
  exact no_park_when_work_exists c.raiseIrq now spinBudget batchBudget hw

/-- Теорема 3 (Multi-Core Coalesced IPI Wakeup):
    Когда ядро `src` кладёт команду в SPSC-кольцо спящего (`parked`) ядра `dst`,
    целевое ядро получает `pendingIrq = true` и на ближайшем шаге гарантированно
    просыпается в `running` (ноль 10-мс задержек). -/
theorem cross_core_send_wakes_parked_target {n : Nat} (sys : MultiCoreSystem n)
    (dst : Fin n) (d : Option Nat) (now spinBudget batchBudget : Nat)
    (hparked : (sys.cores dst).state = .parked d) :
    (((sys.sendCommand dst).cores dst).step now spinBudget batchBudget).state = .running := by
  have hirq : ((sys.sendCommand dst).cores dst).pendingIrq = true := by
    simp [MultiCoreSystem.sendCommand, hparked, CoreReactor.raiseIrq]
  have hw : ((sys.sendCommand dst).cores dst).hasWork now = true := by
    simp [CoreReactor.hasWork, hirq]
  exact no_park_when_work_exists _ now spinBudget batchBudget hw

/-- Теорема 4 (Zero IPI Overhead When Target Is Running):
    Если целевое ядро `dst` уже активно (`running`), Coalesced IPI НЕ шлёт
    лишнее аппаратное прерывание (`pendingIrq` не меняется) — обмен идёт
    чисто через lock-free SPSC-кольцо в памяти без IRQ-шторма. -/
theorem no_ipi_when_target_running {n : Nat} (sys : MultiCoreSystem n) (dst : Fin n)
    (hrun : (sys.cores dst).state = .running)
    (hnoirq : (sys.cores dst).pendingIrq = false) :
    ((sys.sendCommand dst).cores dst).pendingIrq = false := by
  simp [MultiCoreSystem.sendCommand, hrun, hnoirq]

/-- Вспомогательная лемма для точного минимума колеса таймеров. -/
private theorem nextDeadlineAux_le_all (ts : List TimerEntry) :
    ∀ t ∈ ts, ∃ d, TimerWheel.nextDeadlineAux ts = some d ∧ d ≤ t.deadline := by
  induction ts with
  | nil =>
    intro t ht
    cases ht
  | cons x xs ih =>
    intro t ht
    cases hxs : TimerWheel.nextDeadlineAux xs with
    | none =>
      have hxs_empty : xs = [] := by
        cases xs with
        | nil => rfl
        | cons y ys =>
          unfold TimerWheel.nextDeadlineAux at hxs
          cases hys : TimerWheel.nextDeadlineAux ys with
          | none => rw [hys] at hxs; cases hxs
          | some _ => rw [hys] at hxs; cases hxs
      subst hxs_empty
      rcases List.mem_cons.mp ht with rfl | hnil
      · exact ⟨t.deadline, by simp [TimerWheel.nextDeadlineAux], Nat.le_refl _⟩
      · cases hnil
    | some d =>
      simp [TimerWheel.nextDeadlineAux, hxs]
      rcases List.mem_cons.mp ht with rfl | hmem
      · exact Nat.min_le_left _ _
      · rcases ih t hmem with ⟨d', hd', hle⟩
        rw [hxs] at hd'
        injection hd' with hdd
        subst hdd
        exact Nat.le_trans (Nat.min_le_right _ _) hle

/-- Теорема 5 (Tickless Timer Wheel — No Missed Deadlines):
    Ближайший дедлайн `nextDeadline` для `WFI` всегда меньше либо равен дедлайну
    ЛЮБОГО активного таймера в колесе (QUIC PTO, VSR heartbeat, Mosaic).
    Реактор математически не может «проспать» ни один таймер. -/
theorem timer_wheel_no_missed_deadline (w : TimerWheel) (t : TimerEntry)
    (ht : t ∈ w.timers) :
    ∃ d, w.nextDeadline = some d ∧ d ≤ t.deadline :=
  nextDeadlineAux_le_all w.timers t ht

/-- Теорема 6 (Tickless Timer Wheel — Exact Wakeup, No Spurious Early Wakes):
    Если `nextDeadline = some d`, то в колесе существует реальный активный таймер
    с дедлайном ровно `d` — никаких ложных ранних пробуждений. -/
theorem timer_wheel_exact_wakeup (ts : List TimerEntry) (d : Nat)
    (h : TimerWheel.nextDeadlineAux ts = some d) :
    ∃ t ∈ ts, t.deadline = d := by
  induction ts generalizing d with
  | nil =>
    simp [TimerWheel.nextDeadlineAux] at h
  | cons x xs ih =>
    simp [TimerWheel.nextDeadlineAux] at h
    cases hxs : TimerWheel.nextDeadlineAux xs with
    | none =>
      rw [hxs] at h
      injection h with hxd
      exact ⟨x, List.mem_cons_self, hxd⟩
    | some d' =>
      rw [hxs] at h
      injection h with hmin
      by_cases hle : x.deadline ≤ d'
      · have : min x.deadline d' = x.deadline := Nat.min_eq_left hle
        rw [this] at hmin
        exact ⟨x, List.mem_cons_self, hmin⟩
      · have : min x.deadline d' = d' := Nat.min_eq_right (Nat.le_of_not_le hle)
        rw [this] at hmin
        rcases ih d' hxs with ⟨t, ht, htd⟩
        exact ⟨t, List.mem_cons_of_mem x ht, by omega⟩

/-- Теорема 7 (Batch Drain Speedup):
    За один шаг реактора батч-выборка с бюджетом `B ≥ 2` сокращает очередь длины `k ≥ 2`
    строго сильнее, чем выборка по 1 сообщению (как было в старых `rutineset.zig` и `virtio_net.zig`). -/
theorem batch_drain_strictly_better_than_single (r : CommandRing) (B : Nat)
    (hv : r.valid) (hB : B ≥ 2) (hlen : r.len ≥ 2) :
    (r.popBatch B).len < r.pop.len := by
  rcases hv with ⟨h1, h2⟩
  unfold CommandRing.popBatch CommandRing.pop CommandRing.len at *
  split <;> (dsimp only; omega)

/-- Модель Head-of-Line (HoL) блокировки в общем кольце vs раздельных колец по получателям:
    - В общем кольце `sharedRingLatency` команда для свободного получателя B ждёт,
      пока освободится заблокированный получатель A (`waitA`).
    - В раздельных SPSC-кольцах `perDestRingLatency` получатель B обслуживается
      независимо от A (`0` шагов ожидания A). -/
def sharedRingLatency (waitA serviceB : Nat) : Nat := waitA + serviceB
def perDestRingLatency (serviceB : Nat) : Nat := serviceB

/-- Теорема 8 (Устранение Head-of-Line блокировки):
    При любой задержке перегруженного получателя A (`waitA > 0`) раздельные
    кольца команд обеспечивают строго меньшую латентность для получателя B. -/
theorem per_dest_rings_eliminate_hol_blocking (waitA serviceB : Nat) (hwait : waitA > 0) :
    perDestRingLatency serviceB < sharedRingLatency waitA serviceB := by
  unfold perDestRingLatency sharedRingLatency
  omega

end EfficiencyProofs.WorkConservation
