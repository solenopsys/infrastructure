import hardware.Arm64Adapter
import hardware.Riscv64Adapter
import proofs.security.X86Paging

/-! Unified multi-architecture hardware paging & isolation proofs covering all 3
    Revolution target ISAs:
      1. `x86_64`  — datacenter Intel Xeon / AMD EPYC (`verification/hardware/x86`)
      2. `arm64`   — Orange Pi 3/4/5 (RK3588) & Graviton/Ampere (`verification/hardware/arm64`)
      3. `riscv64` — Orange Pi RV (JH7110), RV2 (Ky X1), SG2042 (`verification/hardware/riscv64`)
-/
namespace SecurityProofs.MultiArchPaging

open Revolution.HardwareMMU

/-! ## ARM64 (AArch64 Stage-1 4 KiB Descriptors) -/

section Arm64

open Revolution.Arm64Hardware

theorem arm64_encoded_present (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    arm64Contract.isPresent (encodePageDescriptor frame isUser policy) = true := by
  cases isUser <;> cases policy <;>
    simp [arm64Contract, encodePageDescriptor, isValidPage,
          validPageBits, apUserBit, apReadOnlyBit, accessFlagBit, pxnBit, uxnBit]

theorem arm64_encoded_wx_safe (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    arm64Contract.wxSafe (encodePageDescriptor frame isUser policy) = true := by
  cases isUser <;> cases policy <;>
    simp [MmuContract.wxSafe, arm64Contract, encodePageDescriptor,
          isValidPage, isWritable, isReadOnly, isExecutable,
          Revolution.Arm64Hardware.isUser, pxn, uxn,
          validPageBits, apUserBit, apReadOnlyBit, accessFlagBit, pxnBit, uxnBit]

theorem arm64_supervisor_blocks_user (frame : BitVec 36) (policy : WxPolicy) :
    arm64Contract.isUserAccessible (encodePageDescriptor frame false policy) = false := by
  cases policy <;>
    simp [arm64Contract, encodePageDescriptor, Revolution.Arm64Hardware.isUser,
          validPageBits, apReadOnlyBit, accessFlagBit, pxnBit, uxnBit]

theorem arm64_user_accessible (frame : BitVec 36) (policy : WxPolicy) :
    arm64Contract.isUserAccessible (encodePageDescriptor frame true policy) = true := by
  cases policy <;>
    simp [arm64Contract, encodePageDescriptor, Revolution.Arm64Hardware.isUser,
          validPageBits, apUserBit, apReadOnlyBit, accessFlagBit, pxnBit, uxnBit]

theorem arm64_unmapped_not_present :
    arm64Contract.isPresent arm64Contract.unmapped = false := by
  decide

/-- Hardware PXN hardening on ARM64: every EL0 user-mode page sets `PXN = 1`,
    so the EL1 kernel can never accidentally execute user memory. -/
theorem arm64_user_page_never_kernel_executable (frame : BitVec 36) (policy : WxPolicy) :
    pxn (encodePageDescriptor frame true policy) = true := by
  cases policy <;>
    simp [encodePageDescriptor, pxn,
          validPageBits, apUserBit, apReadOnlyBit, accessFlagBit, pxnBit, uxnBit]

/-- Bundled `VerifiedMmu` proof witness for ARM64 (Orange Pi 5 / Graviton / Ampere). -/
def verifiedArm64 : VerifiedMmu PageDescriptor where
  contract := arm64Contract
  encoded_present := arm64_encoded_present
  encoded_wx_safe := arm64_encoded_wx_safe
  supervisor_blocks_user := arm64_supervisor_blocks_user
  user_accessible := arm64_user_accessible
  unmapped_not_present := arm64_unmapped_not_present

end Arm64

/-! ## RISC-V 64 (Sv39 / Sv48 PTE & Official Sail Permission Rules) -/

section Riscv64

open Revolution.Riscv64Hardware

theorem riscv64_encoded_present (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    riscv64Contract.isPresent (encodePte frame isUser policy) = true := by
  cases isUser <;> cases policy <;>
    simp [riscv64Contract, encodePte, RV64.Sv39.valid,
          validBit, readBit, writeBit, execBit, userBit, accessedBit, dirtyBit]

theorem riscv64_encoded_wx_safe (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    riscv64Contract.wxSafe (encodePte frame isUser policy) = true := by
  cases isUser <;> cases policy <;>
    simp [MmuContract.wxSafe, riscv64Contract, encodePte,
          RV64.Sv39.writable, RV64.Sv39.executable,
          validBit, readBit, writeBit, execBit, userBit, accessedBit, dirtyBit]

theorem riscv64_supervisor_blocks_user (frame : BitVec 36) (policy : WxPolicy) :
    riscv64Contract.isUserAccessible (encodePte frame false policy) = false := by
  cases policy <;>
    simp [riscv64Contract, encodePte, RV64.Sv39.user,
          validBit, readBit, writeBit, execBit, accessedBit, dirtyBit]

theorem riscv64_user_accessible (frame : BitVec 36) (policy : WxPolicy) :
    riscv64Contract.isUserAccessible (encodePte frame true policy) = true := by
  cases policy <;>
    simp [riscv64Contract, encodePte, RV64.Sv39.user,
          validBit, readBit, writeBit, execBit, userBit, accessedBit, dirtyBit]

theorem riscv64_unmapped_not_present :
    riscv64Contract.isPresent riscv64Contract.unmapped = false := by
  decide

private theorem lowByte_high_bit (c : Nat) (hc : c < 256) (k : Nat) (hk : 54 ≤ k) :
    (BitVec.ofNat 64 c).getLsbD k = false := by
  simp only [BitVec.getLsbD_ofNat]
  by_cases hlt : k < 64
  · simp only [hlt, decide_true, Bool.true_and]
    apply Nat.testBit_lt_two_pow
    have hpow : 256 ≤ 2 ^ k := by
      calc 256 = 2 ^ 8 := by decide
        _ ≤ 2 ^ k := Nat.pow_le_pow_right (by omega) (by omega)
    omega
  · simp [hlt]

private theorem riscv64_ext_zero (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    RV64.Sv39.ext (encodePte frame isUser policy) = 0#10 := by
  apply BitVec.eq_of_getLsbD_eq
  intro i hi
  have hframe : frame.getLsbD (54 + i - 10) = false := by
    rw [BitVec.getLsbD]
    apply Nat.testBit_lt_two_pow
    have hlt := frame.isLt
    have hpow : 2 ^ 36 ≤ 2 ^ (54 + i - 10) := Nat.pow_le_pow_right (by omega) (by omega)
    omega
  cases isUser <;> cases policy <;>
    simp [RV64.Sv39.ext, encodePte, validBit, readBit, writeBit, execBit,
          userBit, accessedBit, dirtyBit, hi, hframe,
          lowByte_high_bit 16 (by omega) (54 + i) (by omega),
          lowByte_high_bit 67 (by omega) (54 + i) (by omega),
          lowByte_high_bit 75 (by omega) (54 + i) (by omega),
          lowByte_high_bit 199 (by omega) (54 + i) (by omega)]

/-- Every page encoded by Revolution is a valid Sv39/Sv48 leaf PTE (never invalid, never non-leaf). -/
theorem riscv64_encoded_page_valid_leaf (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    RV64.Sv39.isInvalid (encodePte frame isUser policy) = false ∧
    RV64.Sv39.isNonLeaf (encodePte frame isUser policy) = false := by
  have hext := riscv64_ext_zero frame isUser policy
  have hv : (encodePte frame isUser policy)[0] = true := by
    simpa [riscv64Contract, RV64.Sv39.valid] using riscv64_encoded_present frame isUser policy
  have hr : (encodePte frame isUser policy)[1] = true := by
    cases isUser <;> cases policy <;>
      simp [encodePte, validBit, readBit, writeBit, execBit,
            userBit, accessedBit, dirtyBit]
  simp [RV64.Sv39.isInvalid, RV64.Sv39.isNonLeaf, hext, hv, hr]

/-- On RISC-V Sv39/Sv48 hardware, U-mode (`Privilege.user`) is denied EVERY access
    (`load`, `store`, `atomic`, `instructionFetch`) to any Supervisor/Owner page. -/
theorem riscv64_supervisor_page_denies_user_access
    (frame : BitVec 36) (policy : WxPolicy)
    (access : RV64.Sv39.AccessKind) (mxr sum : Bool) :
    RV64.Sv39.checkPermission access .user mxr sum (encodePte frame false policy) = false := by
  have hu : (encodePte frame false policy)[4] = false := by
    simpa [riscv64Contract, RV64.Sv39.user] using riscv64_supervisor_blocks_user frame policy
  simp [RV64.Sv39.checkPermission, hu]

/-- On RISC-V Sv39/Sv48 hardware, `InstructionFetch` is ALWAYS denied on any `.readWrite` page
    (W^X enforced end-to-end through `checkPermission`). -/
theorem riscv64_writable_page_denies_fetch
    (frame : BitVec 36) (isUser : Bool) (priv : RV64.Sv39.Privilege) (mxr sum : Bool) :
    RV64.Sv39.checkPermission .instructionFetch priv mxr sum (encodePte frame isUser .readWrite) = false := by
  have hnx : (encodePte frame isUser .readWrite)[3] = false := by
    cases isUser <;>
      simp [encodePte, validBit, readBit, writeBit, userBit, accessedBit, dirtyBit]
  simp [RV64.Sv39.checkPermission, hnx]

/-- On RISC-V Sv39/Sv48 hardware, `Store` is ALWAYS denied on any `.readOnly` page. -/
theorem riscv64_readonly_page_denies_store
    (frame : BitVec 36) (isUser : Bool) (priv : RV64.Sv39.Privilege) (mxr sum : Bool) :
    RV64.Sv39.checkPermission .store priv mxr sum (encodePte frame isUser .readOnly) = false := by
  have hnw : (encodePte frame isUser .readOnly)[2] = false := by
    cases isUser <;>
      simp [encodePte, validBit, readBit, userBit, accessedBit]
  simp [RV64.Sv39.checkPermission, hnw]

/-- Bundled `VerifiedMmu` proof witness for RISC-V 64 (Orange Pi RV / RV2 / SG2042). -/
def verifiedRiscv64 : VerifiedMmu RV64.Sv39.Pte where
  contract := riscv64Contract
  encoded_present := riscv64_encoded_present
  encoded_wx_safe := riscv64_encoded_wx_safe
  supervisor_blocks_user := riscv64_supervisor_blocks_user
  user_accessible := riscv64_user_accessible
  unmapped_not_present := riscv64_unmapped_not_present

end Riscv64

/-! ## Cross-Architecture Theorem: Every Revolution Architecture Has a Verified Hardware MMU -/

/-- Generic W^X theorem parameterized over ANY verified hardware MMU backend. -/
theorem any_verified_mmu_enforces_wx {Entry : Type} (m : VerifiedMmu Entry)
    (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    m.contract.wxSafe (m.contract.encodePage frame isUser policy) = true :=
  m.encoded_wx_safe frame isUser policy

/-- Witness confirming all 3 target Revolution ISAs carry a verified hardware MMU proof. -/
theorem all_three_architectures_verified :
    X86Paging.verifiedX86.contract.arch = .x86_64 ∧
    verifiedArm64.contract.arch = .arm64 ∧
    verifiedRiscv64.contract.arch = .riscv64 :=
  ⟨rfl, rfl, rfl⟩

end SecurityProofs.MultiArchPaging
