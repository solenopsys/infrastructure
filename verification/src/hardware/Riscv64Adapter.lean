import hardware.HardwareMMU
import RISCV

/-! Hardware adapter linking Revolution's unified `HardwareMMU` contract
    to the RISC-V 64 ISA & Sv39/Sv48 virtual memory model (`verification/hardware/riscv64`,
    targeting Orange Pi RV / JH7110, Orange Pi RV2 / Ky X1, and Sophgo SG2042). -/
namespace Revolution.Riscv64Hardware

open Revolution.HardwareMMU

def riscv64Capabilities : Platform.Capabilities :=
  ⟨Platform.requirements true false⟩

def unmappedPte : RV64.Sv39.Pte := 0#64

def validBit : RV64.Sv39.Pte := 1#64            -- bit 0: V
def readBit : RV64.Sv39.Pte := 2#64             -- bit 1: R
def writeBit : RV64.Sv39.Pte := 4#64            -- bit 2: W
def execBit : RV64.Sv39.Pte := 8#64             -- bit 3: X
def userBit : RV64.Sv39.Pte := 16#64            -- bit 4: U
def accessedBit : RV64.Sv39.Pte := 64#64        -- bit 6: A
def dirtyBit : RV64.Sv39.Pte := 128#64          -- bit 7: D

/-- Encode a 4 KiB physical page frame (`bits 10..45`, fitting inside 44-bit PPN `bits 10..53`
    with `ext bits 54..63 = 0`) into a real 64-bit RISC-V Sv39/Sv48 leaf PTE. -/
def encodePte (physFrame : BitVec 36) (isUser : Bool) (policy : WxPolicy) : RV64.Sv39.Pte :=
  let ppnField : RV64.Sv39.Pte := (BitVec.setWidth 64 physFrame) <<< 10
  let priv : RV64.Sv39.Pte := if isUser then userBit else 0#64
  let perm : RV64.Sv39.Pte :=
    match policy with
    | .readOnly    => validBit ||| readBit ||| accessedBit
    | .readWrite   => validBit ||| readBit ||| writeBit ||| accessedBit ||| dirtyBit
    | .readExecute => validBit ||| readBit ||| execBit ||| accessedBit
  ppnField ||| priv ||| perm

/-- Unified `MmuContract` instance for RISC-V 64 (Sv39 / Sv48). -/
def riscv64Contract : MmuContract RV64.Sv39.Pte where
  arch := .riscv64
  encodePage := encodePte
  unmapped := unmappedPte
  isPresent := RV64.Sv39.valid
  isWritable := RV64.Sv39.writable
  isExecutable := RV64.Sv39.executable
  isUserAccessible := RV64.Sv39.user

/-- Construct a Revolution `Hardware` description backed by RISC-V 64 (e.g. Orange Pi RV / RV2). -/
def mkRiscv64Hardware (cores : List Core) (segments : List Nat) (devices : List Device) : Hardware :=
  ⟨⟨.riscv64, cores⟩, segments, devices, riscv64Capabilities⟩

end Revolution.Riscv64Hardware
