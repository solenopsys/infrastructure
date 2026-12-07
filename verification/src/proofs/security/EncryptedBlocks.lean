/- Идеализированная символическая модель, не реализация шифрования.
   Содержимое шифротекста намеренно скрыто от наблюдателя в этой абстракции. -/
namespace SecurityProofs.EncryptedBlocks

structure Block where
  publicLabel : String
  publicSize : Nat
  plaintext : String
  deriving Repr

inductive Observation where
  | sealed (label : String) (size : Nat)
  | opened (label : String) (size : Nat) (plaintext : String)
  deriving Repr, BEq

-- Наличие ключа — внешнее допущение; защита и получение ключей не моделируются.
def observe (hasKey : Bool) (block : Block) : Observation :=
  if hasKey then .opened block.publicLabel block.publicSize block.plaintext
  else .sealed block.publicLabel block.publicSize

-- Без ключа наблюдение не меняется при изменении секрета,
-- если открытые метаданные одинаковы и шифротекст идеализирован как непрозрачный.
theorem no_key_same_public_observation
    (first second : Block)
    (sameLabel : first.publicLabel = second.publicLabel)
    (sameSize : first.publicSize = second.publicSize) :
    observe false first = observe false second := by
  simp [observe, sameLabel, sameSize]

-- В идеальной модели обладатель ключа видит содержимое.
theorem key_holder_observes_plaintext (block : Block) :
    observe true block = .opened block.publicLabel block.publicSize block.plaintext := by
  rfl

end SecurityProofs.EncryptedBlocks
