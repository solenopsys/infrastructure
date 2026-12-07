import Std

/- Идеальная каскадная репликация одного блока.
   Каждый раунд каждая имеющаяся копия создаёт одну новую копию;
   источник тоже сохраняет свою копию. Реальные ограничения не моделируются. -/
namespace EfficiencyProofs.BlockReplication

-- Статистика ведётся по идентификатору блока и региону запроса.
-- Содержимое и принадлежность блока приложению здесь не присутствуют.
abbrev Hits := String → String → Nat

def recordHit (hits : Hits) (block region : String) : Hits :=
  fun b r => if b = block ∧ r = region then hits b r + 1 else hits b r

theorem hit_does_not_change_other_block (hits : Hits) (block other region queryRegion : String)
    (different : other ≠ block) :
    recordHit hits block region other queryRegion = hits other queryRegion := by
  simp [recordHit, different]

theorem hit_increments_block_region (hits : Hits) (block region : String) :
    recordHit hits block region block region = hits block region + 1 := by
  simp [recordHit]

def cascade : Nat → Nat
  | 0 => 1
  | round + 1 => cascade round + cascade round

-- Для сравнения: только первоначальный источник создаёт одну копию за раунд.
def singleDonor (round : Nat) : Nat := 1 + round

theorem cascade_doubles (round : Nat) :
    cascade (round + 1) = 2 * cascade round := by
  simp [cascade, Nat.two_mul]

theorem cascade_power (round : Nat) : cascade round = 2 ^ round := by
  induction round with
  | zero => rfl
  | succ n ih => simp [cascade, ih, Nat.pow_succ, Nat.two_mul, Nat.mul_comm]

-- При одинаковой длительности раунда и неограниченных ресурсах каскад
-- создаёт не меньше копий, чем один источник, создающий по копии за раунд.
theorem cascade_at_least_single (round : Nat) :
    singleDonor round ≤ cascade round := by
  induction round with
  | zero => decide
  | succ n ih =>
      simp only [singleDonor] at ih ⊢
      simp only [cascade]
      omega

example : cascade 0 = 1 ∧ cascade 1 = 2 ∧ cascade 2 = 4 ∧ cascade 3 = 8 := by decide

end EfficiencyProofs.BlockReplication
