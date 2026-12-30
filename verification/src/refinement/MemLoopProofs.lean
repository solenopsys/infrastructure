import generated.RevolutionCore

/-!
  Machine-checked formal proofs over `lang/Z`-generated stateful memory (`MemM`)
  and fuel-bounded loop (`loopFuel`) AIR definitions in `Generated.RevolutionCore`:
    1. `rvs1HeaderMagicValid` (`alloc`/`store`/`load`/`ptr_elem_ptr`):
       - Short-frame bounds-check safety: when `len < 80`, NEVER reads `buf`
         (zero validity preconditions on `buf` required!).
       - Exact functional equivalence: returns `true` iff `len ≥ 80` and
         `buf[0..4] = "RVS1"` (`82, 86, 83, 49`), with zero memory faults.
    2. `localVarMax` (`alloc`/`store`/`load` mutable stack variable):
       - Never faults on ANY initial `Mem`, returns exact `max(a, b)`.
    3. `boundedEpochAdvance` (`alloc`/`store`/`load`/`loop`/`repeat` + overflow guard):
       - Terminates cleanly for any `fuel > steps.toNat` with ZERO `u64` overflow faults.
       - Preserves monotonicity `start ≤ res` and computes exact saturating sum
         `min(start + steps, 2^64 - 1)`.
-/
namespace Refinement.MemLoop

open ZAir

/-! ## 1. Reusable `ZAir.Mem` & Stack-Slot Lemmas -/

/-- All 8 bytes `[addr .. addr + 8)` are marked valid in `m`. -/
def validU64 (m : Mem) (addr : BitVec 64) : Prop :=
  m.valid addr = true ∧ m.valid (addr + 1#64) = true ∧
  m.valid (addr + 2#64) = true ∧ m.valid (addr + 3#64) = true ∧
  m.valid (addr + 4#64) = true ∧ m.valid (addr + 5#64) = true ∧
  m.valid (addr + 6#64) = true ∧ m.valid (addr + 7#64) = true

private theorem add_sub_self_toNat (base : BitVec 64) (k : Nat) (hk : k < 2 ^ 64) :
    ((base + BitVec.ofNat 64 k) - base).toNat = k := by
  have h : (base + BitVec.ofNat 64 k) - base = BitVec.ofNat 64 k := by
    rw [BitVec.add_comm, BitVec.add_sub_cancel]
  rw [h, BitVec.toNat_ofNat, Nat.mod_eq_of_lt hk]

private theorem add_ne_add_of_lt8 (base : BitVec 64) (i j : Nat)
    (hi : i < 8) (hj : j < 8) (hne : i ≠ j) :
    (base + BitVec.ofNat 64 i == base + BitVec.ofNat 64 j) = false := by
  simp only [beq_eq_false_iff_ne]
  intro heq
  have h1 := congrArg (fun x => (x - base).toNat) heq
  rw [add_sub_self_toNat base i (by omega), add_sub_self_toNat base j (by omega)] at h1
  exact hne h1

private theorem add_ne_self_of_pos_lt8 (base : BitVec 64) (j : Nat)
    (hj0 : 0 < j) (hj : j < 8) :
    (base == base + BitVec.ofNat 64 j) = false := by
  have := add_ne_add_of_lt8 base 0 j (by omega) hj (by omega)
  simpa using this

private theorem add_ne_self_symm_of_pos_lt8 (base : BitVec 64) (i : Nat)
    (hi0 : 0 < i) (hi : i < 8) :
    (base + BitVec.ofNat 64 i == base) = false := by
  have := add_ne_add_of_lt8 base i 0 hi (by omega) (by omega)
  simpa using this

/-- `memAlloc 8` yields a fresh 8-byte valid slot `[base .. base + 8)` and preserves all
    previously valid addresses. -/
theorem memAlloc8_valid (m : Mem) :
    let base := m.nextAlloc
    let m1 : Mem := { m with
      valid := fun a => if (a - base).toNat < 8 then true else m.valid a,
      nextAlloc := base + 8#64 }
    memAlloc 8 m = .ok (base, m1) ∧ validU64 m1 base ∧
    (∀ a, m.valid a = true → m1.valid a = true) := by
  refine ⟨rfl, ?_, ?_⟩
  · refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
    · simp
    · simp [add_sub_self_toNat m.nextAlloc 1 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 2 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 3 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 4 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 5 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 6 (by omega)]
    · simp [add_sub_self_toNat m.nextAlloc 7 (by omega)]
  · intro a ha
    dsimp only
    split
    · rfl
    · exact ha

private theorem bind_ok_state {α β : Type} (x : MemM α) (f : α → MemM β)
    (m m1 : Mem) (v : α) (h : x m = .ok (v, m1)) :
    (x >>= f) m = f v m1 := by
  simp [Bind.bind, StateT.bind, h]

/-- Storing a `u64` into a valid 8-byte slot succeeds and preserves validity everywhere. -/
theorem memStoreU64_ok (m : Mem) (addr v : BitVec 64) (hv : validU64 m addr) :
    ∃ m1, memStoreU64 addr v m = .ok ((), m1) ∧
          m1.valid = m.valid ∧
          m1.nextAlloc = m.nextAlloc ∧
          (∀ a, (∀ k < 8, a ≠ addr + BitVec.ofNat 64 k) → m1.bytes a = m.bytes a) ∧
          memLoadU64 addr m1 = .ok (v, m1) := by
  rcases hv with ⟨v0, v1, v2, v3, v4, v5, v6, v7⟩
  let bytes' : BitVec 64 → BitVec 8 := fun a =>
    if a == addr then v.extractLsb' 0 8
    else if a == addr + 1#64 then v.extractLsb' 8 8
    else if a == addr + 2#64 then v.extractLsb' 16 8
    else if a == addr + 3#64 then v.extractLsb' 24 8
    else if a == addr + 4#64 then v.extractLsb' 32 8
    else if a == addr + 5#64 then v.extractLsb' 40 8
    else if a == addr + 6#64 then v.extractLsb' 48 8
    else if a == addr + 7#64 then v.extractLsb' 56 8
    else m.bytes a
  let m1 : Mem := { m with bytes := bytes' }
  refine ⟨m1, ?_, rfl, rfl, ?_, ?_⟩
  · simp [m1, bytes', memStoreU64, v0, v1, v2, v3, v4, v5, v6, v7]
  · intro a hdisj
    have h0 : a ≠ addr := by simpa using hdisj 0 (by omega)
    have h1 : a ≠ addr + 1#64 := hdisj 1 (by omega)
    have h2 : a ≠ addr + 2#64 := hdisj 2 (by omega)
    have h3 : a ≠ addr + 3#64 := hdisj 3 (by omega)
    have h4 : a ≠ addr + 4#64 := hdisj 4 (by omega)
    have h5 : a ≠ addr + 5#64 := hdisj 5 (by omega)
    have h6 : a ≠ addr + 6#64 := hdisj 6 (by omega)
    have h7 : a ≠ addr + 7#64 := hdisj 7 (by omega)
    simp [m1, bytes', h0, h1, h2, h3, h4, h5, h6, h7]
  · simp only [m1, bytes', memLoadU64, v0, v1, v2, v3, v4, v5, v6, v7, Bool.and_self, ↓reduceIte]
    have b0 : (addr == addr) = true := beq_self_eq_true addr
    have e10 := add_ne_self_symm_of_pos_lt8 addr 1 (by omega) (by omega)
    have e20 := add_ne_self_symm_of_pos_lt8 addr 2 (by omega) (by omega)
    have e30 := add_ne_self_symm_of_pos_lt8 addr 3 (by omega) (by omega)
    have e40 := add_ne_self_symm_of_pos_lt8 addr 4 (by omega) (by omega)
    have e50 := add_ne_self_symm_of_pos_lt8 addr 5 (by omega) (by omega)
    have e60 := add_ne_self_symm_of_pos_lt8 addr 6 (by omega) (by omega)
    have e70 := add_ne_self_symm_of_pos_lt8 addr 7 (by omega) (by omega)
    have e21 := add_ne_add_of_lt8 addr 2 1 (by omega) (by omega) (by omega)
    have e31 := add_ne_add_of_lt8 addr 3 1 (by omega) (by omega) (by omega)
    have e32 := add_ne_add_of_lt8 addr 3 2 (by omega) (by omega) (by omega)
    have e41 := add_ne_add_of_lt8 addr 4 1 (by omega) (by omega) (by omega)
    have e42 := add_ne_add_of_lt8 addr 4 2 (by omega) (by omega) (by omega)
    have e43 := add_ne_add_of_lt8 addr 4 3 (by omega) (by omega) (by omega)
    have e51 := add_ne_add_of_lt8 addr 5 1 (by omega) (by omega) (by omega)
    have e52 := add_ne_add_of_lt8 addr 5 2 (by omega) (by omega) (by omega)
    have e53 := add_ne_add_of_lt8 addr 5 3 (by omega) (by omega) (by omega)
    have e54 := add_ne_add_of_lt8 addr 5 4 (by omega) (by omega) (by omega)
    have e61 := add_ne_add_of_lt8 addr 6 1 (by omega) (by omega) (by omega)
    have e62 := add_ne_add_of_lt8 addr 6 2 (by omega) (by omega) (by omega)
    have e63 := add_ne_add_of_lt8 addr 6 3 (by omega) (by omega) (by omega)
    have e64 := add_ne_add_of_lt8 addr 6 4 (by omega) (by omega) (by omega)
    have e65 := add_ne_add_of_lt8 addr 6 5 (by omega) (by omega) (by omega)
    have e71 := add_ne_add_of_lt8 addr 7 1 (by omega) (by omega) (by omega)
    have e72 := add_ne_add_of_lt8 addr 7 2 (by omega) (by omega) (by omega)
    have e73 := add_ne_add_of_lt8 addr 7 3 (by omega) (by omega) (by omega)
    have e74 := add_ne_add_of_lt8 addr 7 4 (by omega) (by omega) (by omega)
    have e75 := add_ne_add_of_lt8 addr 7 5 (by omega) (by omega) (by omega)
    have e76 := add_ne_add_of_lt8 addr 7 6 (by omega) (by omega) (by omega)
    simp only [b0, beq_self_eq_true, ↓reduceIte,
               e10, e20, e30, e40, e50, e60, e70,
               e21, e31, e32, e41, e42, e43, e51, e52, e53, e54,
               e61, e62, e63, e64, e65, e71, e72, e73, e74, e75, e76,
               Bool.false_eq_true]
    rw [ZAir.reassemble_u64 v]

/-- Storing at `addr2` preserves `memLoadU64 addr1` whenever the 8-byte slots are disjoint. -/
theorem memLoadU64_eq_of_bytes_agree (m1 m2 : Mem) (addr : BitVec 64)
    (hv : m2.valid = m1.valid)
    (hb : ∀ k < 8, m2.bytes (addr + BitVec.ofNat 64 k) = m1.bytes (addr + BitVec.ofNat 64 k)) :
    memLoadU64 addr m2 = match memLoadU64 addr m1 with
                         | .ok (v, _) => .ok (v, m2)
                         | .fault f => .fault f := by
  have b0 : m2.bytes addr = m1.bytes addr := by simpa using hb 0 (by omega)
  have b1 := hb 1 (by omega)
  have b2 := hb 2 (by omega)
  have b3 := hb 3 (by omega)
  have b4 := hb 4 (by omega)
  have b5 := hb 5 (by omega)
  have b6 := hb 6 (by omega)
  have b7 := hb 7 (by omega)
  unfold memLoadU64
  rw [hv]
  split <;> simp [b0, b1, b2, b3, b4, b5, b6, b7]

private theorem adjacent_slots_disjoint (base : BitVec 64) (i j : Nat) (hi : i < 8) (hj : j < 8) :
    base + BitVec.ofNat 64 i ≠ (base + 8#64) + BitVec.ofNat 64 j := by
  intro heq
  have hr : (base + 8#64) + BitVec.ofNat 64 j = base + BitVec.ofNat 64 (8 + j) := by
    rw [BitVec.add_assoc]; congr 1
    apply BitVec.eq_of_toNat_eq
    simp only [BitVec.toNat_add, BitVec.toNat_ofNat]
    omega
  rw [hr] at heq
  have h1 := congrArg (fun x => (x - base).toNat) heq
  rw [add_sub_self_toNat base i (by omega), add_sub_self_toNat base (8 + j) (by omega)] at h1
  omega

/-! ## 2. Proof of `verified_core.localVarMax` (`alloc`/`store`/`load`) -/

/-- **Stack-Local Mutable State Refinement (`verified_core.localVarMax`)**:
    For ANY initial memory `m` and ANY `a b : BitVec 64`, `localVarMax` never faults
    and returns the exact unsigned maximum `if a < b then b else a`. -/
theorem localVarMax_exact (m : Mem) (a b : BitVec 64) :
    ∃ m', Generated.RevolutionCore.localVarMax a b m =
      .ok (if a.toNat < b.toNat then b else a, m') := by
  unfold Generated.RevolutionCore.localVarMax
  rcases memAlloc8_valid m with ⟨halloc, hv1, _⟩
  rcases memStoreU64_ok _ m.nextAlloc a hv1 with ⟨m2, hst1, hv2_eq, _, _, hld1⟩
  have hv2 : validU64 m2 m.nextAlloc := by simpa [validU64, hv2_eq] using hv1
  by_cases hlt : a.toNat < b.toNat
  · rcases memStoreU64_ok m2 m.nextAlloc b hv2 with ⟨m3, hst2, _, _, _, hld2⟩
    refine ⟨m3, ?_⟩
    rw [bind_ok_state _ _ m _ m.nextAlloc halloc]
    rw [bind_ok_state _ _ _ m2 () hst1]
    rw [bind_ok_state _ _ m2 m2 a hld1]
    rw [bind_ok_state _ _ m2 m2 (decide (a.toNat < b.toNat)) (by simp [ZAir.lift, ZAir.ucmpGt])]
    simp only [hlt, decide_true, ↓reduceIte]
    rw [bind_ok_state _ _ m2 m3 () hst2]
    exact hld2
  · refine ⟨m2, ?_⟩
    rw [bind_ok_state _ _ m _ m.nextAlloc halloc]
    rw [bind_ok_state _ _ _ m2 () hst1]
    rw [bind_ok_state _ _ m2 m2 a hld1]
    rw [bind_ok_state _ _ m2 m2 (decide (a.toNat < b.toNat)) (by simp [ZAir.lift, ZAir.ucmpGt])]
    simp only [hlt, decide_false, Bool.false_eq_true, ↓reduceIte]
    exact hld1

/-! ## 3. Proof of `verified_core.rvs1HeaderMagicValid` (Memory Bounds + `"RVS1"` Check) -/

/-- **Bounds-Check Guard Safety (`verified_core.rvs1HeaderMagicValid`)**:
    If `len < 80`, `rvs1HeaderMagicValid` returns `false` WITHOUT reading any byte of `buf`
    (holds for arbitrary unmapped/invalid `buf` pointers!). -/
theorem rvs1HeaderMagicValid_short_no_deref (m : Mem) (buf len : BitVec 64)
    (hshort : len.toNat < 80) :
    ∃ m', Generated.RevolutionCore.rvs1HeaderMagicValid buf len m = .ok (false, m') := by
  unfold Generated.RevolutionCore.rvs1HeaderMagicValid
  rcases memAlloc8_valid m with ⟨halloc, hv1, _⟩
  rcases memStoreU64_ok _ m.nextAlloc buf hv1 with ⟨m2, hst, _, _, _, _⟩
  refine ⟨m2, ?_⟩
  rw [bind_ok_state _ _ m _ m.nextAlloc halloc]
  rw [bind_ok_state _ _ _ m2 () hst]
  rw [bind_ok_state _ _ m2 m2 true (by simp [ZAir.lift, ZAir.ucmpLt, hshort])]
  rfl

/-- **Full Memory-Safety & Functional Exactness (`verified_core.rvs1HeaderMagicValid`)**:
    Whenever the 4 header magic bytes `[buf .. buf + 4)` are valid in `m` and disjoint
    from the stack frame slot `[m.nextAlloc .. m.nextAlloc + 8)`, `rvs1HeaderMagicValid`
    NEVER faults and returns `true` iff `len ≥ 80` and `buf[0..4] = "RVS1"`. -/
theorem rvs1HeaderMagicValid_exact (m : Mem) (buf len : BitVec 64)
    (hvalid : m.valid buf = true ∧ m.valid (buf + 1#64) = true ∧
              m.valid (buf + 2#64) = true ∧ m.valid (buf + 3#64) = true)
    (hdisj : ∀ j < 4, ∀ k < 8, buf + BitVec.ofNat 64 j ≠ m.nextAlloc + BitVec.ofNat 64 k) :
    ∃ m', Generated.RevolutionCore.rvs1HeaderMagicValid buf len m =
      .ok (decide (80 ≤ len.toNat) &&
           (m.bytes buf == 82#8) &&
           (m.bytes (buf + 1#64) == 86#8) &&
           (m.bytes (buf + 2#64) == 83#8) &&
           (m.bytes (buf + 3#64) == 49#8), m') := by
  unfold Generated.RevolutionCore.rvs1HeaderMagicValid
  rcases memAlloc8_valid m with ⟨halloc, hv1, hpres⟩
  rcases memStoreU64_ok _ m.nextAlloc buf hv1 with ⟨m2, hst, hv2_eq, _, hbytes, hld_ptr⟩
  refine ⟨m2, ?_⟩
  have hval0 : m2.valid buf = true := by rw [hv2_eq]; exact hpres _ hvalid.1
  have hval1 : m2.valid (buf + 1#64) = true := by rw [hv2_eq]; exact hpres _ hvalid.2.1
  have hval2 : m2.valid (buf + 2#64) = true := by rw [hv2_eq]; exact hpres _ hvalid.2.2.1
  have hval3 : m2.valid (buf + 3#64) = true := by rw [hv2_eq]; exact hpres _ hvalid.2.2.2
  have hb0 : m2.bytes buf = m.bytes buf := hbytes buf (by simpa using hdisj 0 (by omega))
  have hb1 : m2.bytes (buf + 1#64) = m.bytes (buf + 1#64) := hbytes _ (hdisj 1 (by omega))
  have hb2 : m2.bytes (buf + 2#64) = m.bytes (buf + 2#64) := hbytes _ (hdisj 2 (by omega))
  have hb3 : m2.bytes (buf + 3#64) = m.bytes (buf + 3#64) := hbytes _ (hdisj 3 (by omega))
  rw [bind_ok_state _ _ m _ m.nextAlloc halloc]
  rw [bind_ok_state _ _ _ m2 () hst]
  rw [bind_ok_state _ _ m2 m2 (decide (len.toNat < 80)) (by simp [ZAir.lift, ZAir.ucmpLt])]
  by_cases hlen : len.toNat < 80
  · have hge : ¬ (80 ≤ len.toNat) := by omega
    simp [hlen, hge, Pure.pure, StateT.pure]
  · have hge : 80 ≤ len.toNat := by omega
    simp only [hlen, hge, decide_false, decide_true, Bool.false_eq_true, ↓reduceIte, Bool.true_and]
    rw [bind_ok_state _ _ m2 m2 buf hld_ptr]
    rw [bind_ok_state _ _ m2 m2 buf (by simp [ZAir.memPtrAdd])]
    rw [bind_ok_state _ _ m2 m2 (m.bytes buf) (by simp [ZAir.memLoadU8, hval0, hb0])]
    rw [bind_ok_state _ _ m2 m2 (m.bytes buf != 82#8) (by simp [ZAir.lift, ZAir.cmpNeq])]
    cases hb_0 : (m.bytes buf == 82#8)
    · simp [bne, hb_0, Pure.pure, StateT.pure]
    · simp only [bne, hb_0, Bool.not_true, Bool.false_eq_true, ↓reduceIte, Bool.true_and]
      rw [bind_ok_state _ _ m2 m2 buf hld_ptr]
      rw [bind_ok_state _ _ m2 m2 (buf + 1#64) (by simp [ZAir.memPtrAdd])]
      rw [bind_ok_state _ _ m2 m2 (m.bytes (buf + 1#64)) (by simp [ZAir.memLoadU8, hval1, hb1])]
      rw [bind_ok_state _ _ m2 m2 (m.bytes (buf + 1#64) != 86#8) (by simp [ZAir.lift, ZAir.cmpNeq])]
      cases hb_1 : (m.bytes (buf + 1#64) == 86#8)
      · simp [bne, hb_1, Pure.pure, StateT.pure]
      · simp only [bne, hb_1, Bool.not_true, Bool.false_eq_true, ↓reduceIte, Bool.true_and]
        rw [bind_ok_state _ _ m2 m2 buf hld_ptr]
        rw [bind_ok_state _ _ m2 m2 (buf + 2#64) (by simp [ZAir.memPtrAdd])]
        rw [bind_ok_state _ _ m2 m2 (m.bytes (buf + 2#64)) (by simp [ZAir.memLoadU8, hval2, hb2])]
        rw [bind_ok_state _ _ m2 m2 (m.bytes (buf + 2#64) != 83#8) (by simp [ZAir.lift, ZAir.cmpNeq])]
        cases hb_2 : (m.bytes (buf + 2#64) == 83#8)
        · simp [bne, hb_2, Pure.pure, StateT.pure]
        · simp only [bne, hb_2, Bool.not_true, Bool.false_eq_true, ↓reduceIte, Bool.true_and]
          rw [bind_ok_state _ _ m2 m2 buf hld_ptr]
          rw [bind_ok_state _ _ m2 m2 (buf + 3#64) (by simp [ZAir.memPtrAdd])]
          rw [bind_ok_state _ _ m2 m2 (m.bytes (buf + 3#64)) (by simp [ZAir.memLoadU8, hval3, hb3])]
          rfl

/-! ## 4. Proof of `verified_core.boundedEpochAdvance` (`loop`/`repeat` + Overflow Safety) -/

/-- Exact loop invariant for the `while (rem > 0)` loop inside `boundedEpochAdvance`. -/
private theorem boundedEpochAdvance_loop_inv
    (base : BitVec 64) :
    ∀ (n fuel : Nat) (m : Mem) (cur rem : BitVec 64),
      rem.toNat = n →
      n < fuel →
      validU64 m base →
      validU64 m (base + 8#64) →
      memLoadU64 base m = .ok (cur, m) →
      memLoadU64 (base + 8#64) m = .ok (rem, m) →
      ∃ m' res,
        ZAir.loopFuel (β := Unit) (ρ := BitVec 64) fuel (do
          let v14 ← ZAir.memLoadU64 (base + 8#64)
          let v15 ← ZAir.lift (ZAir.ucmpGt v14 (0#64))
          if v15 then do
            let v19 ← ZAir.memLoadU64 base
            let v20 ← ZAir.lift (ZAir.cmpEq v19 (18446744073709551615#64))
            if v20 then do
              pure (ZAir.LoopStep.break ())
            else do
              let v25 ← ZAir.memLoadU64 base
              let v27 ← ZAir.lift (ZAir.uadd v25 (1#64))
              let _ ← ZAir.memStoreU64 base v27
              let v30 ← ZAir.memLoadU64 (base + 8#64)
              let v32 ← ZAir.lift (ZAir.usub v30 (1#64))
              let _ ← ZAir.memStoreU64 (base + 8#64) v32
              pure ZAir.LoopStep.repeat
          else do
            pure (ZAir.LoopStep.break ())
        ) m = .ok (.break (), m') ∧
        memLoadU64 base m' = .ok (res, m') ∧
        cur.toNat ≤ res.toNat ∧
        res.toNat = min (cur.toNat + n) (2 ^ 64 - 1) := by
  intro n
  induction n with
  | zero =>
    intro fuel m cur rem hrem hfuel _ _ hcur hrem_ld
    cases fuel with
    | zero => omega
    | succ f =>
      refine ⟨m, cur, ?_, hcur, Nat.le_refl _, ?_⟩
      · simp [ZAir.loopFuel, Bind.bind, StateT.bind, Pure.pure, StateT.pure,
              hrem_ld, ZAir.lift, ZAir.ucmpGt, hrem]
      · have := cur.isLt; omega
  | succ k ih =>
    intro fuel m cur rem hrem hfuel hv_cur hv_rem hcur hrem_ld
    cases fuel with
    | zero => omega
    | succ f =>
      have hpos : 0 < rem.toNat := by omega
      by_cases hmax : cur == 18446744073709551615#64
      · have hcur_max : cur.toNat = 2 ^ 64 - 1 := by
          have := eq_of_beq hmax; subst this; decide
        refine ⟨m, cur, ?_, hcur, Nat.le_refl _, ?_⟩
        · simp [ZAir.loopFuel, Bind.bind, StateT.bind, Pure.pure, StateT.pure,
                hrem_ld, hcur, ZAir.lift, ZAir.ucmpGt, ZAir.cmpEq, hpos, hmax]
        · omega
      · have hcur_lt : cur.toNat < 2 ^ 64 - 1 := by
          have hne : cur ≠ 18446744073709551615#64 := fun h => hmax (by simp [h])
          have hlt := cur.isLt
          have h1 : (18446744073709551615#64 : BitVec 64).toNat = 2 ^ 64 - 1 := by decide
          have hnat_ne : cur.toNat ≠ 2 ^ 64 - 1 := fun heq =>
            hne (BitVec.eq_of_toNat_eq (by omega))
          omega
        have hadd_ok : cur.toNat + (1#64 : BitVec 64).toNat < 2 ^ 64 := by simp; omega
        have hsub_ok : (1#64 : BitVec 64).toNat ≤ rem.toNat := by simp; omega
        -- Step 1: store `cur + 1` into `base`
        rcases memStoreU64_ok m base (cur + 1#64) hv_cur with ⟨m1, hst1, hv1_eq, _, hb1, hld_cur1⟩
        have hv1_cur : validU64 m1 base := by simpa [validU64, hv1_eq] using hv_cur
        have hv1_rem : validU64 m1 (base + 8#64) := by simpa [validU64, hv1_eq] using hv_rem
        have hld_rem1 : memLoadU64 (base + 8#64) m1 = .ok (rem, m1) := by
          have hagree := memLoadU64_eq_of_bytes_agree m m1 (base + 8#64) hv1_eq (fun j hj =>
            hb1 _ (fun i hi => (adjacent_slots_disjoint base i j hi hj).symm))
          rw [hrem_ld] at hagree
          exact hagree
        -- Step 2: store `rem - 1` into `base + 8`
        rcases memStoreU64_ok m1 (base + 8#64) (rem - 1#64) hv1_rem with ⟨m2, hst2, hv2_eq, _, hb2, hld_rem2⟩
        have hv2_cur : validU64 m2 base := by simpa [validU64, hv2_eq] using hv1_cur
        have hv2_rem : validU64 m2 (base + 8#64) := by simpa [validU64, hv2_eq] using hv1_rem
        have hld_cur2 : memLoadU64 base m2 = .ok (cur + 1#64, m2) := by
          have hagree := memLoadU64_eq_of_bytes_agree m1 m2 base hv2_eq (fun i hi =>
            hb2 _ (fun j hj => adjacent_slots_disjoint base i j hi hj))
          rw [hld_cur1] at hagree
          exact hagree
        have hrem2 : (rem - 1#64).toNat = k := by
          rw [BitVec.toNat_sub_of_le hsub_ok]; simp; omega
        have hcur1_nat : (cur + 1#64).toNat = cur.toNat + 1 := by
          simp only [BitVec.toNat_add, BitVec.toNat_ofNat]
          omega
        -- Inductive hypothesis for remaining `k` iterations
        rcases ih f m2 (cur + 1#64) (rem - 1#64) hrem2 (by omega) hv2_cur hv2_rem hld_cur2 hld_rem2
          with ⟨m', res, hloop_rest, hres_ld, hmono, hres_eq⟩
        refine ⟨m', res, ?_, hres_ld, ?_, ?_⟩
        · have hbody : (do
              let v14 ← ZAir.memLoadU64 (base + 8#64)
              let v15 ← ZAir.lift (ZAir.ucmpGt v14 (0#64))
              if v15 then do
                let v19 ← ZAir.memLoadU64 base
                let v20 ← ZAir.lift (ZAir.cmpEq v19 (18446744073709551615#64))
                if v20 then do
                  pure (ZAir.LoopStep.break ())
                else do
                  let v25 ← ZAir.memLoadU64 base
                  let v27 ← ZAir.lift (ZAir.uadd v25 (1#64))
                  let _ ← ZAir.memStoreU64 base v27
                  let v30 ← ZAir.memLoadU64 (base + 8#64)
                  let v32 ← ZAir.lift (ZAir.usub v30 (1#64))
                  let _ ← ZAir.memStoreU64 (base + 8#64) v32
                  pure ZAir.LoopStep.repeat
              else do
                pure (ZAir.LoopStep.break ())) m =
              .ok ((ZAir.LoopStep.repeat : ZAir.LoopStep Unit (BitVec 64)), m2) := by
            rw [bind_ok_state _ _ m m rem hrem_ld]
            rw [bind_ok_state _ _ m m true (by simp [ZAir.lift, ZAir.ucmpGt, hpos])]
            simp only [↓reduceIte]
            rw [bind_ok_state _ _ m m cur hcur]
            rw [bind_ok_state _ _ m m false (by simp [ZAir.lift, ZAir.cmpEq, hmax])]
            simp only [Bool.false_eq_true, ↓reduceIte]
            rw [bind_ok_state _ _ m m cur hcur]
            rw [bind_ok_state _ _ m m (cur + 1#64) (by simp [ZAir.lift, ZAir.uadd_ok hadd_ok])]
            rw [bind_ok_state _ _ m m1 () hst1]
            rw [bind_ok_state _ _ m1 m1 rem hld_rem1]
            rw [bind_ok_state _ _ m1 m1 (rem - 1#64) (by simp [ZAir.lift, ZAir.usub_ok hsub_ok])]
            rw [bind_ok_state _ _ m1 m2 () hst2]
            rfl
          unfold ZAir.loopFuel
          rw [bind_ok_state _ _ m m2 .repeat hbody]
          exact hloop_rest
        · omega
        · omega

/-- **End-to-End Bounded Loop Refinement (`verified_core.boundedEpochAdvance`)**:
    For ANY initial memory `m`, ANY `start`, `steps : BitVec 64`, and ANY `fuel > steps.toNat`:
    1. `boundedEpochAdvance` executes with ZERO memory faults, ZERO `u64` overflows,
       and ZERO `outOfFuel` faults.
    2. Result `res` satisfies `start.toNat ≤ res.toNat` (monotonicity) and
       `res.toNat = min (start.toNat + steps.toNat) (2^64 - 1)` (exact saturating sum). -/
theorem boundedEpochAdvance_exact (m : Mem) (start steps : BitVec 64) (fuel : Nat)
    (hfuel : steps.toNat < fuel) :
    ∃ m' res,
      Generated.RevolutionCore.boundedEpochAdvance fuel start steps m = .ok (res, m') ∧
      start.toNat ≤ res.toNat ∧
      res.toNat = min (start.toNat + steps.toNat) (2 ^ 64 - 1) := by
  unfold Generated.RevolutionCore.boundedEpochAdvance
  -- Slot 1: `cur` at `base = m.nextAlloc`
  rcases memAlloc8_valid m with ⟨halloc1, hv1_cur, _⟩
  rcases memStoreU64_ok _ m.nextAlloc start hv1_cur with ⟨m2, hst1, hv2_eq, hnext2, _, hld_cur2⟩
  have hv2_cur : validU64 m2 m.nextAlloc := by simpa [validU64, hv2_eq] using hv1_cur
  -- Slot 2: `rem` at `m.nextAlloc + 8`
  rcases memAlloc8_valid m2 with ⟨halloc2, hv3_rem_raw, hpres2⟩
  let m3 : Mem := { m2 with
    valid := fun a => if (a - m2.nextAlloc).toNat < 8 then true else m2.valid a,
    nextAlloc := m2.nextAlloc + 8#64 }
  have hbase2 : m2.nextAlloc = m.nextAlloc + 8#64 := hnext2
  have hv3_rem : validU64 m3 (m.nextAlloc + 8#64) := by simpa [m3, hbase2] using hv3_rem_raw
  have hv3_cur : validU64 m3 m.nextAlloc := by
    rcases hv2_cur with ⟨c0, c1, c2, c3, c4, c5, c6, c7⟩
    exact ⟨hpres2 _ c0, hpres2 _ c1, hpres2 _ c2, hpres2 _ c3,
           hpres2 _ c4, hpres2 _ c5, hpres2 _ c6, hpres2 _ c7⟩
  rcases memStoreU64_ok m3 (m.nextAlloc + 8#64) steps hv3_rem with ⟨m4, hst2, hv4_eq, _, hb4, hld_rem4⟩
  have hv4_cur : validU64 m4 m.nextAlloc := by simpa [validU64, hv4_eq] using hv3_cur
  have hv4_rem : validU64 m4 (m.nextAlloc + 8#64) := by simpa [validU64, hv4_eq] using hv3_rem
  have hld_cur4 : memLoadU64 m.nextAlloc m4 = .ok (start, m4) := by
    have hld_cur3 : memLoadU64 m.nextAlloc m3 = .ok (start, m3) := by
      rcases hv2_cur with ⟨c0, c1, c2, c3, c4, c5, c6, c7⟩
      rcases hv3_cur with ⟨d0, d1, d2, d3, d4, d5, d6, d7⟩
      simp only [memLoadU64, c0, c1, c2, c3, c4, c5, c6, c7, Bool.and_self, ↓reduceIte] at hld_cur2
      have hval := (Prod.mk.inj (Result.ok.inj hld_cur2)).1
      unfold memLoadU64
      rw [d0, d1, d2, d3, d4, d5, d6, d7]
      simp only [Bool.and_self, ↓reduceIte]
      change Result.ok (_, m3) = Result.ok (start, m3)
      exact congrArg (fun v => Result.ok (v, m3)) hval
    have hagree := memLoadU64_eq_of_bytes_agree m3 m4 m.nextAlloc hv4_eq (fun i hi =>
      hb4 _ (fun j hj => adjacent_slots_disjoint m.nextAlloc i j hi hj))
    rw [hld_cur3] at hagree
    exact hagree
  -- Apply loop invariant!
  rcases boundedEpochAdvance_loop_inv m.nextAlloc steps.toNat fuel m4 start steps
      rfl hfuel hv4_cur hv4_rem hld_cur4 hld_rem4
    with ⟨m', res, hloop, hres_ld, hmono, hres_eq⟩
  refine ⟨m', res, ?_, hmono, hres_eq⟩
  rw [bind_ok_state _ _ m _ m.nextAlloc halloc1]
  rw [bind_ok_state _ _ _ m2 () hst1]
  rw [bind_ok_state _ _ m2 m3 m2.nextAlloc halloc2]
  rw [hbase2]
  rw [bind_ok_state _ _ m3 m4 () hst2]
  rw [bind_ok_state _ _ m4 m' (.break ()) hloop]
  simpa [Bind.bind, StateT.bind, Pure.pure, StateT.pure] using hres_ld

end Refinement.MemLoop
