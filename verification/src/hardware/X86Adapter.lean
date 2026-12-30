import hardware.HardwareMMU
import X86.Machine.PageEntry
import X86.Machine.Mmu

/-! Hardware adapter linking Revolution's unified `HardwareMMU` contract
    to the formal bare-metal x86-64 processor model (`verification/hardware/x86`,
    targeting datacenter Intel Xeon / AMD EPYC servers). -/
namespace Revolution.X86Hardware

open Revolution.HardwareMMU

/-- Standard x86-64 4-level paging hardware capabilities modeled in `X86`. -/
def x86Capabilities : Platform.Capabilities :=
  ⟨Platform.requirements true false⟩

/-- Unmapped x86-64 page table entry (present bit = 0). -/
def unmappedEntry : X86.PageEntry := 0#64

def presentBit : X86.PageEntry := 1#64
def writableBit : X86.PageEntry := 2#64
def userBit : X86.PageEntry := 4#64
def nxBit : X86.PageEntry := (1#64) <<< 63

/-- Encode a 4 KiB physical page frame (`bits 12..47`) with Revolution W^X and Ring 0/3 policy
    into a real 64-bit `X86.PageEntry`. -/
def encodePageEntry (physFrame : BitVec 36) (isUser : Bool) (policy : WxPolicy) : X86.PageEntry :=
  let addr : X86.PageEntry := (BitVec.setWidth 64 physFrame) <<< 12
  let priv : X86.PageEntry := if isUser then userBit else 0#64
  let perm : X86.PageEntry :=
    match policy with
    | .readOnly    => presentBit ||| nxBit
    | .readWrite   => presentBit ||| writableBit ||| nxBit
    | .readExecute => presentBit
  addr ||| priv ||| perm

/-- Hardware W^X predicate directly over `X86.PageEntry`:
    a page is never simultaneously writable (`bit 1`) and executable (`¬ bit 63`). -/
def wxSafe (e : X86.PageEntry) : Bool :=
  !(e.writable && !e.noExecute)

/-- Unified `MmuContract` instance for x86-64. -/
def x86Contract : MmuContract X86.PageEntry where
  arch := .x86_64
  encodePage := encodePageEntry
  unmapped := unmappedEntry
  isPresent := X86.PageEntry.present
  isWritable := X86.PageEntry.writable
  isExecutable := fun e => !e.noExecute
  isUserAccessible := X86.PageEntry.user

/-- Construct a Revolution `Hardware` description backed by x86-64 architecture. -/
def mkX86Hardware (cores : List Core) (segments : List Nat) (devices : List Device) : Hardware :=
  ⟨⟨.x86_64, cores⟩, segments, devices, x86Capabilities⟩

end Revolution.X86Hardware
