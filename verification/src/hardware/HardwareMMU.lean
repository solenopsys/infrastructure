import hardware.Hardware

/-! Architecture-independent hardware MMU contract for Revolution OS.
    Every supported 64-bit ISA (`x86_64` datacenter servers, `arm64` Orange Pi /
    Graviton / Ampere, `riscv64` Orange Pi RV / RV2 / SG2042) instantiates this
    contract and proves identical W^X and user/supervisor isolation invariants
    directly over its real 64-bit hardware page-table descriptor bits. -/
namespace Revolution.HardwareMMU

/-- Revolution's W^X memory protection policy for a single 4 KiB page. -/
inductive WxPolicy where
  | readOnly
  | readWrite
  | readExecute
  deriving Repr, BEq, DecidableEq

/-- Unified hardware page-table descriptor interface parameterized by an ISA's
    concrete 64-bit page entry type. A 36-bit physical frame index covers up to
    256 TiB of 4 KiB pages, fitting inside x86-64 (40-bit), ARM64 (36-bit),
    and RISC-V Sv39/Sv48 (44-bit) hardware descriptors. -/
structure MmuContract (Entry : Type) where
  arch : Revolution.Architecture
  encodePage : BitVec 36 → Bool → WxPolicy → Entry
  unmapped : Entry
  isPresent : Entry → Bool
  isWritable : Entry → Bool
  isExecutable : Entry → Bool
  isUserAccessible : Entry → Bool

/-- Hardware W^X invariant: a page entry is never simultaneously writable and executable. -/
def MmuContract.wxSafe {Entry : Type} (c : MmuContract Entry) (e : Entry) : Bool :=
  !(c.isWritable e && c.isExecutable e)

/-- A verified hardware MMU backend carries machine-checked proofs of Revolution's
    five mandatory hardware isolation properties over its real ISA descriptor bits. -/
structure VerifiedMmu (Entry : Type) where
  contract : MmuContract Entry
  encoded_present :
    ∀ frame isUser policy,
      contract.isPresent (contract.encodePage frame isUser policy) = true
  encoded_wx_safe :
    ∀ frame isUser policy,
      contract.wxSafe (contract.encodePage frame isUser policy) = true
  supervisor_blocks_user :
    ∀ frame policy,
      contract.isUserAccessible (contract.encodePage frame false policy) = false
  user_accessible :
    ∀ frame policy,
      contract.isUserAccessible (contract.encodePage frame true policy) = true
  unmapped_not_present :
    contract.isPresent contract.unmapped = false

end Revolution.HardwareMMU
