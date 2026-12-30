import generated.RevolutionCore
import refinement.MemLoopProofs

/-!
  Machine-checked formal proofs for the three `Z_RUST_MINIMUM.md` scenarios compiled
  through `lang/Z` (`platform/revolution/src/verified_core.nz` → `Generated.RevolutionCore`):

    1. **Exclusive capability transfer (`ownerNextHolder`)**:
       Proves unique-holder conservation across all three closed `TransferStatus` outcomes
       (`transferred = 0`, `rejected = 1`, `pending_ack = 2`) with zero UB (`noFault`).
    2. **Scoped temporary ring-buffer read (`ringSlotReadByte`)**:
       Proves that a stale ring-slot generation (`slotGen ≠ activeGen`) or out-of-bounds
       offset (`slotLen ≤ offset`) NEVER dereferences `buf`, while a live in-bounds read
       returns the exact byte `m.bytes (buf + offset)` with zero memory faults.
    3. **Strict exhaustive command dispatch (`detonationCmdMutates`)**:
       Proves total, fault-free classification over every closed Detonation `Command`
       variant (`.get` read-only vs all 8 mutating commands).
-/
namespace Refinement.RustMinimum

open ZAir
open Refinement.MemLoop

private theorem bind_ok_state {α β : Type} (x : MemM α) (f : α → MemM β)
    (m m1 : Mem) (v : α) (h : x m = .ok (v, m1)) :
    (x >>= f) m = f v m1 := by
  simp [Bind.bind, StateT.bind, h]

private theorem lift_ok_state {α : Type} (r : Result α) (v : α) (m : Mem) (h : r = .ok v) :
    ZAir.lift r m = .ok (v, m) := by
  simp [ZAir.lift, h]

/-! ## 1. Exclusive Owner Capability Transfer Conservation (`ownerNextHolder`) -/

theorem ownerNextHolder_transferred (sender recipient : BitVec 64) :
    Generated.RevolutionCore.ownerNextHolder sender recipient (0#8) = .ok recipient := by
  rfl

theorem ownerNextHolder_rejected (sender recipient : BitVec 64) :
    Generated.RevolutionCore.ownerNextHolder sender recipient (1#8) = .ok sender := by
  rfl

theorem ownerNextHolder_pending_ack (sender recipient : BitVec 64) :
    Generated.RevolutionCore.ownerNextHolder sender recipient (2#8) = .ok (0#64) := by
  rfl

theorem ownerNextHolder_exclusive_conservation (sender recipient : BitVec 64) (outcome : BitVec 8)
    (hvalid : outcome = 0#8 ∨ outcome = 1#8 ∨ outcome = 2#8) :
    ∃ next, Generated.RevolutionCore.ownerNextHolder sender recipient outcome = .ok next ∧
      ((outcome = 0#8 ∧ next = recipient) ∨
       (outcome = 1#8 ∧ next = sender) ∨
       (outcome = 2#8 ∧ next = 0#64)) := by
  rcases hvalid with rfl | rfl | rfl
  · exact ⟨recipient, rfl, Or.inl ⟨rfl, rfl⟩⟩
  · exact ⟨sender, rfl, Or.inr (Or.inl ⟨rfl, rfl⟩)⟩
  · exact ⟨0#64, rfl, Or.inr (Or.inr ⟨rfl, rfl⟩)⟩

/-! ## 2. Temporary Ring-Buffer Slot Access (`ringSlotReadByte`) -/

/-- Stale/recycled ring cell (`slotGen ≠ activeGen`): NEVER dereferences `buf`,
    returns `0#8` without memory fault even when `buf` is unmapped. -/
theorem ringSlotReadByte_stale_gen_no_deref
    (m : Mem) (buf slotLen offset slotGen activeGen : BitVec 64)
    (hstale : slotGen ≠ activeGen) :
    ∃ m1, Generated.RevolutionCore.ringSlotReadByte buf slotLen offset slotGen activeGen m =
      .ok (0#8, m1) := by
  unfold Generated.RevolutionCore.ringSlotReadByte
  let base := m.nextAlloc
  let m_alloc : Mem := { m with
    valid := fun a => if (a - base).toNat < 8 then true else m.valid a,
    nextAlloc := base + 8#64 }
  rcases memAlloc8_valid m with ⟨h_alloc, h_val, _⟩
  rcases memStoreU64_ok m_alloc base buf h_val with ⟨m1, h_store, _, _, _, _⟩
  refine ⟨m1, ?_⟩
  rw [bind_ok_state _ _ m m_alloc base h_alloc]
  rw [bind_ok_state _ _ m_alloc m1 () h_store]
  have hneq : ZAir.cmpNeq slotGen activeGen = .ok true := by
    simp [ZAir.cmpNeq, hstale]
  rw [bind_ok_state _ _ m1 m1 true (lift_ok_state _ _ m1 hneq)]
  rfl

/-- Out-of-bounds ring offset (`slotLen ≤ offset`): NEVER dereferences `buf`. -/
theorem ringSlotReadByte_oob_no_deref
    (m : Mem) (buf slotLen offset slotGen activeGen : BitVec 64)
    (hgen : slotGen = activeGen) (hoob : slotLen.toNat ≤ offset.toNat) :
    ∃ m1, Generated.RevolutionCore.ringSlotReadByte buf slotLen offset slotGen activeGen m =
      .ok (0#8, m1) := by
  subst hgen
  unfold Generated.RevolutionCore.ringSlotReadByte
  let base := m.nextAlloc
  let m_alloc : Mem := { m with
    valid := fun a => if (a - base).toNat < 8 then true else m.valid a,
    nextAlloc := base + 8#64 }
  rcases memAlloc8_valid m with ⟨h_alloc, h_val, _⟩
  rcases memStoreU64_ok m_alloc base buf h_val with ⟨m1, h_store, _, _, _, _⟩
  refine ⟨m1, ?_⟩
  rw [bind_ok_state _ _ m m_alloc base h_alloc]
  rw [bind_ok_state _ _ m_alloc m1 () h_store]
  have heq : ZAir.cmpNeq slotGen slotGen = .ok false := by
    simp [ZAir.cmpNeq]
  rw [bind_ok_state _ _ m1 m1 false (lift_ok_state _ _ m1 heq)]
  simp only [Bool.false_eq_true, ↓reduceIte]
  have hge : ZAir.ucmpGte offset slotLen = .ok true := by
    simp [ZAir.ucmpGte, hoob]
  rw [bind_ok_state _ _ m1 m1 true (lift_ok_state _ _ m1 hge)]
  rfl

/-- Live, in-bounds ring-slot read returns the exact byte `m.bytes (buf + offset)` with zero fault. -/
theorem ringSlotReadByte_live_exact
    (m : Mem) (buf slotLen offset gen : BitVec 64)
    (hbounds : offset.toNat < slotLen.toNat)
    (hvalid : m.valid (buf + offset) = true)
    (hdisj : ∀ k < 8, buf + offset ≠ m.nextAlloc + BitVec.ofNat 64 k) :
    ∃ m1, Generated.RevolutionCore.ringSlotReadByte buf slotLen offset gen gen m =
      .ok (m.bytes (buf + offset), m1) := by
  unfold Generated.RevolutionCore.ringSlotReadByte
  let base := m.nextAlloc
  let m_alloc : Mem := { m with
    valid := fun a => if (a - base).toNat < 8 then true else m.valid a,
    nextAlloc := base + 8#64 }
  rcases memAlloc8_valid m with ⟨h_alloc, h_val, h_pres⟩
  rcases memStoreU64_ok m_alloc base buf h_val with ⟨m1, h_store, h_m1v, _, h_m1b, h_load_buf⟩
  refine ⟨m1, ?_⟩
  rw [bind_ok_state _ _ m m_alloc base h_alloc]
  rw [bind_ok_state _ _ m_alloc m1 () h_store]
  have heq : ZAir.cmpNeq gen gen = .ok false := by simp [ZAir.cmpNeq]
  rw [bind_ok_state _ _ m1 m1 false (lift_ok_state _ _ m1 heq)]
  simp only [Bool.false_eq_true, ↓reduceIte]
  have hlt : ZAir.ucmpGte offset slotLen = .ok false := by
    simp [ZAir.ucmpGte, Nat.not_le.mpr hbounds]
  rw [bind_ok_state _ _ m1 m1 false (lift_ok_state _ _ m1 hlt)]
  simp only [Bool.false_eq_true, ↓reduceIte]
  rw [bind_ok_state _ _ m1 m1 offset rfl]
  rw [bind_ok_state _ _ m1 m1 buf h_load_buf]
  have hptr : ZAir.memPtrAdd buf offset 1 m1 = .ok (buf + offset, m1) := by
    simp [ZAir.memPtrAdd]
  rw [bind_ok_state _ _ m1 m1 (buf + offset) hptr]
  have hv1 : m1.valid (buf + offset) = true := by
    rw [h_m1v]
    exact h_pres _ hvalid
  have hb1 : m1.bytes (buf + offset) = m.bytes (buf + offset) := by
    exact h_m1b (buf + offset) hdisj
  have hld : ZAir.memLoadU8 (buf + offset) m1 = .ok (m.bytes (buf + offset), m1) := by
    simp [ZAir.memLoadU8, hv1, hb1]
  exact hld

/-! ## 3. Strict Exhaustive Detonation Command Classification (`detonationCmdMutates`) -/

def isValidDetonationCmd (c : BitVec 8) : Prop :=
  c = 1#8 ∨ c = 2#8 ∨ c = 3#8 ∨ c = 4#8 ∨ c = 5#8 ∨
  c = 7#8 ∨ c = 8#8 ∨ c = 9#8 ∨ c = 10#8

theorem detonationCmdMutates_exhaustive (cmd : BitVec 8) (hv : isValidDetonationCmd cmd) :
    Generated.RevolutionCore.detonationCmdMutates cmd = .ok (decide (cmd ≠ 2#8)) := by
  rcases hv with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> rfl

end Refinement.RustMinimum
