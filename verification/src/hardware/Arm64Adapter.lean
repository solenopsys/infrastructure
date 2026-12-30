import hardware.HardwareMMU
import Arm.State

/-! Hardware adapter linking Revolution's unified `HardwareMMU` contract
    to the ARMv8 AArch64 ISA model (`verification/hardware/arm64`, AWS LNSym)
    and ARMv8.2-A Stage-1 4 KiB page descriptors (targeting Orange Pi 3/4/5
    RK3588, AWS Graviton, and Ampere Altra/AmpereOne servers). -/
namespace Revolution.Arm64Hardware

open Revolution.HardwareMMU

/-- ARMv8-A Stage-1 4 KiB Level-3 page descriptor (64-bit).
    Bit layout per ARM Architecture Reference Manual (DDI 0487, D8.3):
      bits 0..1  : descriptor type (`0b11` = valid 4 KiB page)
      bit  6     : AP[1] (`1` = EL0 user accessible, `0` = EL1 privileged only)
      bit  7     : AP[2] (`1` = read-only, `0` = read-write)
      bit  10    : AF (Access Flag = 1)
      bits 12..47: 36-bit physical output address (`4 KiB` aligned)
      bit  53    : PXN (Privileged Execute-Never)
      bit  54    : UXN (Unprivileged Execute-Never) -/
abbrev PageDescriptor := BitVec 64

def arm64Capabilities : Platform.Capabilities :=
  ⟨Platform.requirements true false⟩

def unmappedDescriptor : PageDescriptor := 0#64

def validPageBits : PageDescriptor := 3#64          -- bits 0..1 = 0b11
def apUserBit : PageDescriptor := (1#64) <<< 6      -- AP[1]
def apReadOnlyBit : PageDescriptor := (1#64) <<< 7  -- AP[2]
def accessFlagBit : PageDescriptor := (1#64) <<< 10 -- AF
def pxnBit : PageDescriptor := (1#64) <<< 53        -- Privileged Execute-Never
def uxnBit : PageDescriptor := (1#64) <<< 54        -- Unprivileged Execute-Never

abbrev isValidPage (d : PageDescriptor) : Bool :=
  d.getLsbD 0 && d.getLsbD 1

abbrev isUser (d : PageDescriptor) : Bool :=
  d.getLsbD 6

abbrev isReadOnly (d : PageDescriptor) : Bool :=
  d.getLsbD 7

abbrev isWritable (d : PageDescriptor) : Bool :=
  isValidPage d && !isReadOnly d

abbrev pxn (d : PageDescriptor) : Bool :=
  d.getLsbD 53

abbrev uxn (d : PageDescriptor) : Bool :=
  d.getLsbD 54

/-- Effective executability for the page's privilege level:
    user pages execute at EL0 (`¬UXN`), kernel pages execute at EL1 (`¬PXN`). -/
abbrev isExecutable (d : PageDescriptor) : Bool :=
  isValidPage d && (if isUser d then !uxn d else !pxn d)

/-- Encode a 4 KiB physical frame into an ARMv8 Stage-1 page descriptor.
    User pages ALWAYS set `PXN = 1` so EL1 kernel code can never execute user memory. -/
def encodePageDescriptor (physFrame : BitVec 36) (user : Bool) (policy : WxPolicy) : PageDescriptor :=
  let addr : PageDescriptor := (BitVec.setWidth 64 physFrame) <<< 12
  let base : PageDescriptor := validPageBits ||| accessFlagBit
  let priv : PageDescriptor :=
    if user then apUserBit ||| pxnBit else uxnBit
  let perm : PageDescriptor :=
    match policy with
    | .readOnly    => apReadOnlyBit ||| uxnBit ||| pxnBit
    | .readWrite   => uxnBit ||| pxnBit
    | .readExecute => apReadOnlyBit
  addr ||| base ||| priv ||| perm

/-- Unified `MmuContract` instance for ARM64 (AArch64). -/
def arm64Contract : MmuContract PageDescriptor where
  arch := .arm64
  encodePage := encodePageDescriptor
  unmapped := unmappedDescriptor
  isPresent := isValidPage
  isWritable := isWritable
  isExecutable := isExecutable
  isUserAccessible := isUser

/-- Check that an LNSym `ArmState` has no architectural fault or illegal state. -/
def stateHealthy (s : ArmState) : Bool :=
  read_err s == StateError.None

/-- Construct a Revolution `Hardware` description backed by ARM64 (e.g. Orange Pi 5 / Graviton). -/
def mkArm64Hardware (cores : List Core) (segments : List Nat) (devices : List Device) : Hardware :=
  ⟨⟨.arm64, cores⟩, segments, devices, arm64Capabilities⟩

end Revolution.Arm64Hardware
