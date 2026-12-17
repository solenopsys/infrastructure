import software.ReactorModel

/- Математические доказательства для Credit-Based Flow Control (управление потоком
   на кредитах вместо искусственных задержек `fragment_pace_ns = 20 ms`):
   1. Закон сохранения кредитов при любых операциях send / consume / returnCredits.
   2. Ноль переполнений и потерь в кольцах команд без единого sleep.
   3. Отсутствие дедлоков (Liveness).
   4. Строгое превосходство по скорости над sleep-пейсингом. -/

namespace EfficiencyProofs.CreditFlowControl

open Revolution.ReactorModel

/-- Теорема 1: Начальное состояние канала удовлетворяет инварианту сохранения кредитов. -/
theorem credit_invariant_init (cap : Nat) :
    (CreditChannel.init cap).invariant := by
  simp [CreditChannel.init, CreditChannel.invariant]

/-- Теорема 2: Операция `send` сохраняет инвариант кредитов. -/
theorem credit_invariant_send (ch : CreditChannel) (hinv : ch.invariant) :
    ch.send.invariant := by
  unfold CreditChannel.send CreditChannel.invariant at *
  split
  · dsimp only; omega
  · omega

/-- Теорема 3: Операция `consume` (потребитель обработал фрагмент) сохраняет инвариант. -/
theorem credit_invariant_consume (ch : CreditChannel) (hinv : ch.invariant) :
    ch.consume.invariant := by
  unfold CreditChannel.consume CreditChannel.invariant at *
  split
  · dsimp only; omega
  · omega

/-- Теорема 4: Операция `returnCredits` (батч-возврат кредитов) сохраняет инвариант. -/
theorem credit_invariant_return (ch : CreditChannel) (hinv : ch.invariant) :
    ch.returnCredits.invariant := by
  unfold CreditChannel.returnCredits CreditChannel.invariant at *
  dsimp only
  omega

/-- Теорема 5 (Zero Ring Overflow — ноль потерь без искусственных задержек):
    При соблюдении инварианта кредитов число фрагментов в полёте НИКОГДА не превышает
    ёмкость кольца получателя (`inFlight ≤ capacity`). Переполнение невозможно! -/
theorem zero_overflow_under_credits (ch : CreditChannel) (hinv : ch.invariant) :
    ch.inFlight ≤ ch.capacity := by
  unfold CreditChannel.invariant at hinv
  omega

/-- Теорема 6 (Deadlock Freedom / Liveness):
    Если ёмкость канала `capacity ≥ 1` и у отправителя кончились кредиты
    (`senderCredits = 0`), то либо у получателя есть работа (`inFlight > 0`),
    либо кредиты уже в пути обратно (`returningCredits > 0`). Канал не может зависнуть. -/
theorem no_deadlock_with_credits (ch : CreditChannel)
    (hinv : ch.invariant) (hcap : ch.capacity ≥ 1) (hzero : ch.senderCredits = 0) :
    ch.inFlight > 0 ∨ ch.returningCredits > 0 := by
  unfold CreditChannel.invariant at hinv
  omega

/-- Сравнение времени передачи блока из `fragments` фрагментов:
    - Кредитный канал (0 пауз): `fragments * wireTime`
    - Фиксированный sleep-пейсинг (как было 20 мс/фрагмент): `fragments * (wireTime + paceSleep)` -/
def creditTransferTime (fragments wireTime : Nat) : Nat :=
  fragments * wireTime

def sleepPacedTransferTime (fragments wireTime paceSleep : Nat) : Nat :=
  fragments * (wireTime + paceSleep)

/-- Теорема 7: Для любого непустого блока (`fragments ≥ 1`) и любой искусственной
    паузы (`paceSleep > 0`) кредитное управление потоком строго быстрее sleep-пейсинга. -/
theorem credit_strictly_faster_than_sleep_pacing (fragments wireTime paceSleep : Nat)
    (hfrag : fragments ≥ 1) (hpace : paceSleep > 0) :
    creditTransferTime fragments wireTime < sleepPacedTransferTime fragments wireTime paceSleep := by
  unfold creditTransferTime sleepPacedTransferTime
  rw [Nat.mul_add]
  have hpos : fragments * paceSleep > 0 := Nat.mul_pos (by omega) hpace
  omega

end EfficiencyProofs.CreditFlowControl
