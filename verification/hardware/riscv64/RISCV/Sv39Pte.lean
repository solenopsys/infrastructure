/-!
  RISC-V Privileged Architecture (Sv39 / Sv48) 64-bit Page Table Entry (PTE)
  and permission checker, faithfully matching `LeanRV64D/VmemPte.lean`
  from the official RISC-V Sail specification (`riscv/sail-riscv`,
  targets Orange Pi RV / JH7110, Orange Pi RV2 / Ky X1, Sophgo SG2042).

  Sv39 / Sv48 64-bit PTE bit layout:
    bit  0     : V (Valid)
    bit  1     : R (Readable)
    bit  2     : W (Writable)
    bit  3     : X (Executable)
    bit  4     : U (User-mode accessible)
    bit  5     : G (Global mapping)
    bit  6     : A (Accessed)
    bit  7     : D (Dirty)
    bits 8..9  : RSW (Reserved for supervisor software)
    bits 10..53: PPN (44-bit Physical Page Number)
    bits 54..63: Ext (N, PBMT, Reserved — must be zero when unused)
-/
namespace RV64.Sv39

abbrev Pte := BitVec 64
abbrev PteFlags := BitVec 8
abbrev PteExt := BitVec 10
abbrev Ppn := BitVec 44

inductive Privilege where
  | user
  | supervisor
  | machine
  deriving Repr, BEq, DecidableEq

inductive AccessKind where
  | load
  | store
  | atomic
  | instructionFetch
  deriving Repr, BEq, DecidableEq

/-- Extract the 8 low flag bits (`V, R, W, X, U, G, A, D`). -/
abbrev flags (pte : Pte) : PteFlags := BitVec.extractLsb 7 0 pte

/-- Extract the 44-bit Physical Page Number (`bits 10..53`). -/
abbrev ppn (pte : Pte) : Ppn := BitVec.extractLsb 53 10 pte

/-- Extract the 10 extension/reserved bits (`bits 54..63`). -/
abbrev ext (pte : Pte) : PteExt := BitVec.extractLsb 63 54 pte

abbrev valid (pte : Pte) : Bool := pte.getLsbD 0
abbrev readable (pte : Pte) : Bool := pte.getLsbD 1
abbrev writable (pte : Pte) : Bool := pte.getLsbD 2
abbrev executable (pte : Pte) : Bool := pte.getLsbD 3
abbrev user (pte : Pte) : Bool := pte.getLsbD 4
abbrev global (pte : Pte) : Bool := pte.getLsbD 5
abbrev accessed (pte : Pte) : Bool := pte.getLsbD 6
abbrev dirty (pte : Pte) : Bool := pte.getLsbD 7

/-- Non-leaf PTE pointer (`R = 0 ∧ W = 0 ∧ X = 0`), matches `pte_is_non_leaf` in `VmemPte.lean`. -/
def isNonLeaf (pte : Pte) : Bool :=
  !readable pte && !writable pte && !executable pte

/-- Invalid PTE check per RISC-V Privileged Spec §4.3.1 & `pte_is_invalid` in `VmemPte.lean`:
    `V = 0`, or reserved encoding `R = 0 ∧ W = 1` (without shadow-stack extension), or non-zero reserved ext bits. -/
def isInvalid (pte : Pte) : Bool :=
  !valid pte || (!readable pte && writable pte) || (ext pte != 0#10)

/-- Leaf permission check matching `check_PTE_permission` in `LeanRV64D/VmemPte.lean`
    for `user` and `supervisor` modes (with `mxr` and `sum` status flags). -/
def checkPermission (access : AccessKind) (priv : Privilege) (mxr sum : Bool) (pte : Pte) : Bool :=
  if isInvalid pte || isNonLeaf pte then
    false
  else
    let privOk :=
      match priv with
      | .user => user pte
      | .supervisor =>
          !user pte || (sum && (access == .load || access == .store || access == .atomic))
      | .machine => false
    if !privOk then
      false
    else
      let effR := readable pte || (executable pte && mxr)
      match access with
      | .load => effR
      | .store => writable pte
      | .atomic => writable pte && effR
      | .instructionFetch => executable pte

end RV64.Sv39
