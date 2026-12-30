import generated.RevolutionCore
import proofs.security.MultiArchPaging

/-!
  End-to-end refinement proofs bridging REAL `.nz` source code
  (`platform/revolution/src/verified_core.nz`) compiled through `lang/Z` (`z emit-lean`
  → `AIR` → `verification/src/generated/RevolutionCore.lean`) to:
    1. Absence of UB (`ZAir.noFault`) for all inputs;
    2. Protocol invariants (`RVS1` monotonic epoch fencing, `Reactor` credit flow control);
    3. Real hardware page-table models (`x86_64`, `arm64`, `riscv64`) in `verification/hardware/`.
-/
namespace Refinement.RevolutionCore

open Revolution.HardwareMMU
open SecurityProofs.X86Paging
open SecurityProofs.MultiArchPaging

/-- Map raw ABI `policy : BitVec 8` to Revolution's `WxPolicy` (matches `verified_core.nz`). -/
def decodePolicy (p : BitVec 8) : WxPolicy :=
  match p with
  | 0#8 => .readOnly
  | 1#8 => .readWrite
  | 2#8 => .readExecute
  | _   => .readOnly

private theorem mask36_eq_setWidth (x : BitVec 64) :
    x &&& 68719476735#64 = BitVec.setWidth 64 (BitVec.setWidth 36 x) := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  by_cases h36 : i < 36
  · have hmask : (68719476735#64).getLsbD i = true := by
      simp only [BitVec.getLsbD_ofNat, hi, decide_true, Bool.true_and]
      have hpow : 68719476735 = 2 ^ 36 - 1 := by decide
      rw [hpow, Nat.testBit_two_pow_sub_one]
      exact decide_eq_true h36
    simp only [BitVec.getLsbD_and, BitVec.getLsbD_setWidth, hi, h36, hmask,
               decide_true, Bool.true_and, Bool.and_true]
  · have hmask : (68719476735#64).getLsbD i = false := by
      simp only [BitVec.getLsbD_ofNat, hi, decide_true, Bool.true_and]
      apply Nat.testBit_lt_two_pow
      have hpow : 2 ^ 36 ≤ 2 ^ i := Nat.pow_le_pow_right (by omega) (by omega)
      omega
    simp only [BitVec.getLsbD_and, BitVec.getLsbD_setWidth, hi, h36, hmask,
               decide_false, Bool.false_and, Bool.and_false]

/-! ## 1. Credit Flow Control (`verified_core.creditConsume`) -/

theorem creditConsume_exact (c : BitVec 64) :
    Generated.RevolutionCore.creditConsume c =
      .ok (if 0 < c.toNat then c - 1#64 else 0#64) := by
  unfold Generated.RevolutionCore.creditConsume
  by_cases h : 0 < c.toNat
  · have hge : (1#64 : BitVec 64).toNat ≤ c.toNat := by simp; omega
    simp [h, ZAir.usub_ok hge]
  · simp [h]

theorem creditConsume_no_ub (c : BitVec 64) :
    ZAir.noFault (Generated.RevolutionCore.creditConsume c) := by
  rw [creditConsume_exact]
  trivial

/-! ## 2. RVS1 Monotonic Epoch Fencing (`verified_core.rvs1EpochAccept` & `rvs1NextEpoch`) -/

theorem rvs1EpochAccept_exact (cur inc : BitVec 64) :
    Generated.RevolutionCore.rvs1EpochAccept cur inc =
      .ok (decide (cur.toNat < inc.toNat)) := by
  simp [Generated.RevolutionCore.rvs1EpochAccept]

theorem rvs1EpochAllowed_exact (cur inc : BitVec 64) :
    Generated.RevolutionCore.rvs1EpochAllowed cur inc =
      .ok (decide (cur.toNat ≤ inc.toNat)) := by
  simp [Generated.RevolutionCore.rvs1EpochAllowed]

theorem rvs1NextEpoch_exact (cur inc : BitVec 64) :
    Generated.RevolutionCore.rvs1NextEpoch cur inc =
      .ok (if cur.toNat < inc.toNat then inc else cur) := by
  unfold Generated.RevolutionCore.rvs1NextEpoch
  by_cases h : cur.toNat < inc.toNat <;> simp [h]

theorem rvs1NextEpoch_monotonic (cur inc : BitVec 64) :
    ∃ next, Generated.RevolutionCore.rvs1NextEpoch cur inc = .ok next ∧ cur.toNat ≤ next.toNat := by
  rw [rvs1NextEpoch_exact]
  refine ⟨if cur.toNat < inc.toNat then inc else cur, rfl, ?_⟩
  split <;> omega

/-! ## 3. x86-64 PageEntry Refinement (`.nz → AIR → X86.PageEntry`) -/

theorem x86EncodePageEntry_refines (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8) :
    Generated.RevolutionCore.x86EncodePageEntry frame isUser policy =
      .ok (Revolution.X86Hardware.encodePageEntry (BitVec.setWidth 36 frame) isUser (decodePolicy policy)) := by
  unfold Generated.RevolutionCore.x86EncodePageEntry
  have hsh : (12#6 : BitVec 6).toNat < 64 := by decide
  simp only [ZAir.bitAnd, ZAir.shl_ok hsh, ZAir.bitOr, ZAir.Result.bind_ok, ZAir.Result.pure_eq]
  rw [mask36_eq_setWidth]
  cases isUser <;>
    (simp [decodePolicy, Revolution.X86Hardware.encodePageEntry,
           Revolution.X86Hardware.presentBit, Revolution.X86Hardware.writableBit,
           Revolution.X86Hardware.userBit, Revolution.X86Hardware.nxBit];
     split <;> simp_all)

theorem x86EncodePageEntry_hw_wx_and_isolation (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8) :
    ∃ e : X86.PageEntry,
      Generated.RevolutionCore.x86EncodePageEntry frame isUser policy = .ok e ∧
      e.present = true ∧
      Revolution.X86Hardware.wxSafe e = true ∧
      (isUser = false → e.user = false) := by
  refine ⟨Revolution.X86Hardware.encodePageEntry (BitVec.setWidth 36 frame) isUser (decodePolicy policy),
          x86EncodePageEntry_refines frame isUser policy,
          encoded_page_present _ _ _,
          encoded_page_wx_safe _ _ _,
          fun h => by subst h; exact supervisor_page_blocks_user _ _⟩

/-! ## 4. ARM64 Stage-1 PageDescriptor Refinement (`.nz → AIR → Arm64Hardware.PageDescriptor`) -/

theorem arm64EncodePageDesc_refines (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8) :
    Generated.RevolutionCore.arm64EncodePageDesc frame isUser policy =
      .ok (Revolution.Arm64Hardware.encodePageDescriptor (BitVec.setWidth 36 frame) isUser (decodePolicy policy)) := by
  unfold Generated.RevolutionCore.arm64EncodePageDesc
  have hsh : (12#6 : BitVec 6).toNat < 64 := by decide
  simp only [ZAir.bitAnd, ZAir.shl_ok hsh, ZAir.bitOr, ZAir.Result.bind_ok, ZAir.Result.pure_eq]
  rw [mask36_eq_setWidth]
  cases isUser <;>
    (simp [decodePolicy, Revolution.Arm64Hardware.encodePageDescriptor,
           Revolution.Arm64Hardware.validPageBits, Revolution.Arm64Hardware.accessFlagBit,
           Revolution.Arm64Hardware.apUserBit, Revolution.Arm64Hardware.apReadOnlyBit,
           Revolution.Arm64Hardware.pxnBit, Revolution.Arm64Hardware.uxnBit];
     split <;> simp_all)

theorem arm64EncodePageDesc_hw_wx_and_pxn (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8) :
    ∃ d : Revolution.Arm64Hardware.PageDescriptor,
      Generated.RevolutionCore.arm64EncodePageDesc frame isUser policy = .ok d ∧
      Revolution.Arm64Hardware.arm64Contract.wxSafe d = true ∧
      (isUser = true → Revolution.Arm64Hardware.pxn d = true) := by
  refine ⟨Revolution.Arm64Hardware.encodePageDescriptor (BitVec.setWidth 36 frame) isUser (decodePolicy policy),
          arm64EncodePageDesc_refines frame isUser policy,
          arm64_encoded_wx_safe _ _ _,
          fun h => by subst h; exact arm64_user_page_never_kernel_executable _ _⟩

/-! ## 5. RISC-V 64 Sv39/Sv48 PTE Refinement (`.nz → AIR → RV64.Sv39.Pte`) -/

theorem riscv64EncodePte_refines (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8) :
    Generated.RevolutionCore.riscv64EncodePte frame isUser policy =
      .ok (Revolution.Riscv64Hardware.encodePte (BitVec.setWidth 36 frame) isUser (decodePolicy policy)) := by
  unfold Generated.RevolutionCore.riscv64EncodePte
  have hsh : (10#6 : BitVec 6).toNat < 64 := by decide
  simp only [ZAir.bitAnd, ZAir.shl_ok hsh, ZAir.bitOr, ZAir.Result.bind_ok, ZAir.Result.pure_eq]
  rw [mask36_eq_setWidth]
  cases isUser <;>
    (simp [decodePolicy, Revolution.Riscv64Hardware.encodePte,
           Revolution.Riscv64Hardware.validBit, Revolution.Riscv64Hardware.readBit,
           Revolution.Riscv64Hardware.writeBit, Revolution.Riscv64Hardware.execBit,
           Revolution.Riscv64Hardware.userBit, Revolution.Riscv64Hardware.accessedBit,
           Revolution.Riscv64Hardware.dirtyBit];
     split <;> simp_all)

theorem riscv64EncodePte_hw_security
    (frame : BitVec 64) (isUser : Bool) (policy : BitVec 8)
    (access : RV64.Sv39.AccessKind) (mxr sum : Bool) :
    ∃ pte : RV64.Sv39.Pte,
      Generated.RevolutionCore.riscv64EncodePte frame isUser policy = .ok pte ∧
      Revolution.Riscv64Hardware.riscv64Contract.wxSafe pte = true ∧
      (isUser = false → RV64.Sv39.checkPermission access .user mxr sum pte = false) := by
  refine ⟨Revolution.Riscv64Hardware.encodePte (BitVec.setWidth 36 frame) isUser (decodePolicy policy),
          riscv64EncodePte_refines frame isUser policy,
          riscv64_encoded_wx_safe _ _ _,
          fun h => by subst h; exact riscv64_supervisor_page_denies_user_access _ _ access mxr sum⟩

end Refinement.RevolutionCore
