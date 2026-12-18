import software.ReactorModel

/-Mathematical proofs of the properties of the reactor, timer wheel and
   multi-core instruction rings:
   1. Work Conservation (the core never sleeps when there is work).
   2. No Lost Wakeups and Coalesced IPI.
   3. Accuracy of tickless timers (not a single deadline is missed).
   4. Elimination of Head-of-Line (HoL) blocking in team rings. -/

namespace EfficiencyProofs.WorkConservation

open Revolution.ReactorModel

/-- Theorem 1 (Work Conservation):
    If there is any ready work on the core (IPC, RX/TX devices, expired timer
    or interrupt), the reactor step MUST leave the core in state `running`
    and cannot translate it into `parked` (sleep). -/
theorem no_park_when_work_exists (c : CoreReactor) (now spinBudget batchBudget : Nat)
    (hwork : c.hasWork now = true) :
    (c.step now spinBudget batchBudget).state = .running := by
  simp [CoreReactor.step, hwork]

/-- Consequence: if there is work, the kernel never gets to `parked`. -/
theorem never_parked_with_work (c : CoreReactor) (now spinBudget batchBudget : Nat)
    (d : Option Nat) (hwork : c.hasWork now = true) :
    (c.step now spinBudget batchBudget).state ≠ .parked d := by
  rw [no_park_when_work_exists c now spinBudget batchBudget hwork]
  intro h
  cases h

/-- Theorem 2 (Absence of Lost Wakeups):
    If a hardware interrupt (VirtIO IRQ / IPI) arrives, the reactor is guaranteed
    goes to state `running` at the next step (even if it was in `parked`). -/
theorem irq_wakes_core (c : CoreReactor) (now spinBudget batchBudget : Nat) :
    ((c.raiseIrq).step now spinBudget batchBudget).state = .running := by
  have hw : (c.raiseIrq).hasWork now = true := by
    simp [CoreReactor.raiseIrq, CoreReactor.hasWork]
  exact no_park_when_work_exists c.raiseIrq now spinBudget batchBudget hw

/-- Theorem 3 (Multi-Coalesced IPI Wakeup):
    When the `src` core issues a command to the SPSC ring of the sleeping (`parked`) core `dst`,
    the target kernel receives `pendingIrq = true` and is guaranteed to
    wakes up in `running` (zero 10ms latency). -/
theorem cross_core_send_wakes_parked_target {n : Nat} (sys : MultiCoreSystem n)
    (dst : Fin n) (d : Option Nat) (now spinBudget batchBudget : Nat)
    (hparked : (sys.cores dst).state = .parked d) :
    (((sys.sendCommand dst).cores dst).step now spinBudget batchBudget).state = .running := by
  have hirq : ((sys.sendCommand dst).cores dst).pendingIrq = true := by
    simp [MultiCoreSystem.sendCommand, hparked, CoreReactor.raiseIrq]
  have hw : ((sys.sendCommand dst).cores dst).hasWork now = true := by
    simp [CoreReactor.hasWork, hirq]
  exact no_park_when_work_exists _ now spinBudget batchBudget hw

/-- Theorem 4 (Zero IPI Overhead When Target Is Running):
    If the target core `dst` is already active (`running`), Coalesced IPI does NOT send
    unnecessary hardware interrupt (`pendingIrq` does not change) - exchange is in progress
    purely through a lock-free SPSC ring in memory without IRQ storm. -/
theorem no_ipi_when_target_running {n : Nat} (sys : MultiCoreSystem n) (dst : Fin n)
    (hrun : (sys.cores dst).state = .running)
    (hnoirq : (sys.cores dst).pendingIrq = false) :
    ((sys.sendCommand dst).cores dst).pendingIrq = false := by
  simp [MultiCoreSystem.sendCommand, hrun, hnoirq]

/-- An auxiliary lemma for the exact minimum of the timer wheel. -/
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

/-- Theorem 5 (Tickless Timer Wheel - No Missed Deadlines):
    The nearest deadline `nextDeadline` for `WFI` is always less than or equal to the deadline
    ANY active timer in the wheel (QUIC PTO, VSR heartbeat, Mosaic).
    The reactor cannot mathematically “oversleep” any timer. -/
theorem timer_wheel_no_missed_deadline (w : TimerWheel) (t : TimerEntry)
    (ht : t ∈ w.timers) :
    ∃ d, w.nextDeadline = some d ∧ d ≤ t.deadline :=
  nextDeadlineAux_le_all w.timers t ht

/-- Theorem 6 (Tickless Timer Wheel - Exact Wakeup, No Spurious Early Wakes):
    If `nextDeadline = some d`, then there is a real active timer in the wheel
    with a deadline of exactly `d` - no false early awakenings. -/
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

/-- Theorem 7 (Batch Drain Speedup):
    In one reactor step, batch sampling with budget `B ≥ 2` reduces the queue length `k ≥ 2`
    strictly stronger than sampling by 1 message (as was the case in the old `rutineset.zig` and `virtio_net.zig`). -/
theorem batch_drain_strictly_better_than_single (r : CommandRing) (B : Nat)
    (hv : r.valid) (hB : B ≥ 2) (hlen : r.len ≥ 2) :
    (r.popBatch B).len < r.pop.len := by
  rcases hv with ⟨h1, h2⟩
  unfold CommandRing.popBatch CommandRing.pop CommandRing.len at *
  split <;> (dsimp only; omega)

/-- Head-of-Line (HoL) model of blocking in a common ring vs separate rings for recipients:
    - In the general ring `sharedRingLatency` the command for the free recipient B is waiting,
      until blocked recipient A (`waitA`) is released.
    - In separate SPSC rings `perDestRingLatency`, recipient B is served
      regardless of A (`0` waiting steps for A). -/
def sharedRingLatency (waitA serviceB : Nat) : Nat := waitA + serviceB
def perDestRingLatency (serviceB : Nat) : Nat := serviceB

/-- Theorem 8 (Elimination of Head-of-Line blocking):
    For any delay of the overloaded receiver A (`waitA > 0`), separate
    command rings provide strictly lower latency for receiver B. -/
theorem per_dest_rings_eliminate_hol_blocking (waitA serviceB : Nat) (hwait : waitA > 0) :
    perDestRingLatency serviceB < sharedRingLatency waitA serviceB := by
  unfold perDestRingLatency sharedRingLatency
  omega

end EfficiencyProofs.WorkConservation
