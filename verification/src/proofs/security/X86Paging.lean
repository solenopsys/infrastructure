import hardware.X86Adapter

/-! Hardware-level paging & isolation proofs grounded in the formal x86-64 model (`X86`).
    Unlike abstract `List Nat` checks, these theorems reason directly over the real
    64-bit `X86.PageEntry` bit layout (`present`, `writable`, `user`, `noExecute`)
    and `X86.Mmu` state. -/
namespace SecurityProofs.X86Paging

open Revolution.HardwareMMU
open Revolution.X86Hardware

/-- Any page encoded by Revolution's Owner has the x86-64 hardware `present` bit set. -/
theorem encoded_page_present (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    (encodePageEntry frame isUser policy).present = true := by
  cases isUser <;> cases policy <;>
    simp [encodePageEntry, X86.PageEntry.present, X86.Bits.bit,
          presentBit, writableBit, userBit, nxBit]

/-- Hardware W^X invariant on `X86.PageEntry`: no page produced by `encodePageEntry`
    is ever simultaneously writable (`bit 1`) and executable (`¬ bit 63`). -/
theorem encoded_page_wx_safe (frame : BitVec 36) (isUser : Bool) (policy : WxPolicy) :
    wxSafe (encodePageEntry frame isUser policy) = true := by
  cases isUser <;> cases policy <;>
    simp [wxSafe, encodePageEntry, X86.PageEntry.writable, X86.PageEntry.noExecute,
          X86.Bits.bit, presentBit, writableBit, userBit, nxBit]

/-- Supervisor/Owner pages (`isUser = false`) always clear the x86-64 `U/S` (`bit 2`) flag,
    so Ring 3 (CPL = 3) rutines cannot access them under hardware paging. -/
theorem supervisor_page_blocks_user (frame : BitVec 36) (policy : WxPolicy) :
    (encodePageEntry frame false policy).user = false := by
  cases policy <;>
    simp [encodePageEntry, X86.PageEntry.user, X86.Bits.bit,
          presentBit, writableBit, nxBit]

/-- User-mode rutine pages (`isUser = true`) set the x86-64 `U/S` (`bit 2`) flag. -/
theorem user_page_marked_user (frame : BitVec 36) (policy : WxPolicy) :
    (encodePageEntry frame true policy).user = true := by
  cases policy <;>
    simp [encodePageEntry, X86.PageEntry.user, X86.Bits.bit,
          presentBit, writableBit, userBit, nxBit]

/-- Unmapped entries (`0#64`) are never present in x86-64 hardware page tables. -/
theorem unmapped_page_not_present :
    unmappedEntry.present = false := by
  decide

/-- Bundled `VerifiedMmu` proof witness for x86-64 datacenter servers. -/
def verifiedX86 : VerifiedMmu X86.PageEntry where
  contract := x86Contract
  encoded_present := encoded_page_present
  encoded_wx_safe := encoded_page_wx_safe
  supervisor_blocks_user := supervisor_page_blocks_user
  user_accessible := user_page_marked_user
  unmapped_not_present := unmapped_page_not_present

/-- When hardware paging is enabled (`CR0.PG = true`) on the host (`r.inGuest = false`),
    an empty `X86.Mmu` (fresh or after a full TLB flush) marks no physical page executable. -/
theorem empty_mmu_not_executable
    (isRam : X86.PAddr → Bool) (r : X86.Paging) (a : X86.PAddr)
    (hhost : r.inGuest = false) (hpg : r.cr0.pg = true) :
    X86.Mmu.empty.executable isRam r a = false := by
  simp [X86.Mmu.executable, X86.Mmu.empty, X86.Tlb.executable, hhost, hpg]

end SecurityProofs.X86Paging
