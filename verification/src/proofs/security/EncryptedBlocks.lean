/-An idealized symbolic model, not an implementation of encryption.
   The contents of the ciphertext are intentionally hidden from the observer in this abstraction. -/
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

-- The presence of a key is an external assumption; security and key acquisition are not modeled.
def observe (hasKey : Bool) (block : Block) : Observation :=
  if hasKey then .opened block.publicLabel block.publicSize block.plaintext
  else .sealed block.publicLabel block.publicSize

-- Without a key, the observation does not change when the secret changes,
-- if the public metadata is the same and the ciphertext is idealized as opaque.
theorem no_key_same_public_observation
    (first second : Block)
    (sameLabel : first.publicLabel = second.publicLabel)
    (sameSize : first.publicSize = second.publicSize) :
    observe false first = observe false second := by
  simp [observe, sameLabel, sameSize]

-- In an ideal model, the owner of the key sees the contents.
theorem key_holder_observes_plaintext (block : Block) :
    observe true block = .opened block.publicLabel block.publicSize block.plaintext := by
  rfl

end SecurityProofs.EncryptedBlocks
