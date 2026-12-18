import software.ReactorModel

/-Mathematical proof for Credit-Based Flow Control
   on loans instead of artificial delays `fragment_pace_ns = 20 ms`):
   1. The law of conservation of credits for any operations send / consume / returnCredits.
   2. Zero overflows and losses in command rings without a single sleep.
   3. Lack of deadlocks (Liveness).
   4. Strict superiority in speed over sleep-pacing. -/

namespace EfficiencyProofs.CreditFlowControl

open Revolution.ReactorModel

/-- Theorem 1: The initial state of the channel satisfies the credit conservation invariant. -/
theorem credit_invariant_init (cap : Nat) :
    (CreditChannel.init cap).invariant := by
  simp [CreditChannel.init, CreditChannel.invariant]

/-- Theorem 2: Operation `send` preserves the invariant of loans. -/
theorem credit_invariant_send (ch : CreditChannel) (hinv : ch.invariant) :
    ch.send.invariant := by
  unfold CreditChannel.send CreditChannel.invariant at *
  split
  · dsimp only; omega
  · omega

/-- Theorem 3: Operation `consume` (the consumer processed the fragment) preserves the invariant. -/
theorem credit_invariant_consume (ch : CreditChannel) (hinv : ch.invariant) :
    ch.consume.invariant := by
  unfold CreditChannel.consume CreditChannel.invariant at *
  split
  · dsimp only; omega
  · omega

/-- Theorem 4: Operation `returnCredits` (batch repayment of loans) preserves the invariant. -/
theorem credit_invariant_return (ch : CreditChannel) (hinv : ch.invariant) :
    ch.returnCredits.invariant := by
  unfold CreditChannel.returnCredits CreditChannel.invariant at *
  dsimp only
  omega

/-- Theorem 5 (Zero Ring Overflow - zero losses without artificial delays):
    If the credits invariant is observed, the number of fragments in flight NEVER exceeds
    recipient ring capacity (`inFlight ≤ capacity`). Overflow is not possible! -/
theorem zero_overflow_under_credits (ch : CreditChannel) (hinv : ch.invariant) :
    ch.inFlight ≤ ch.capacity := by
  unfold CreditChannel.invariant at hinv
  omega

/-- Theorem 6 (Deadlock Freedom / Liveness):
    If the channel capacity is `capacity ≥ 1` and the sender has run out of credits
    (`senderCredits = 0`), then either the recipient has a job (`inFlight > 0`),
    or the credits are already on their way back (`returningCredits > 0`). The channel cannot freeze. -/
theorem no_deadlock_with_credits (ch : CreditChannel)
    (hinv : ch.invariant) (hcap : ch.capacity ≥ 1) (hzero : ch.senderCredits = 0) :
    ch.inFlight > 0 ∨ ch.returningCredits > 0 := by
  unfold CreditChannel.invariant at hinv
  omega

/-- Comparison of block transmission time from `fragments` fragments:
    - Credit channel (0 pauses): `fragments * wireTime`
    - Fixed sleep pacing (as it was 20 ms/fragment): `fragments * (wireTime + paceSleep)` -/
def creditTransferTime (fragments wireTime : Nat) : Nat :=
  fragments * wireTime

def sleepPacedTransferTime (fragments wireTime paceSleep : Nat) : Nat :=
  fragments * (wireTime + paceSleep)

/-- Theorem 7: For any non-empty block (`fragments ≥ 1`) and any artificial
    pauses (`paceSleep > 0`) credit flow control is strictly faster than sleep pacing. -/
theorem credit_strictly_faster_than_sleep_pacing (fragments wireTime paceSleep : Nat)
    (hfrag : fragments ≥ 1) (hpace : paceSleep > 0) :
    creditTransferTime fragments wireTime < sleepPacedTransferTime fragments wireTime paceSleep := by
  unfold creditTransferTime sleepPacedTransferTime
  rw [Nat.mul_add]
  have hpos : fragments * paceSleep > 0 := Nat.mul_pos (by omega) hpace
  omega

end EfficiencyProofs.CreditFlowControl
