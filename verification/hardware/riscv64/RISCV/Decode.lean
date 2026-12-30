import RISCV.Instructions

/-!
  RV64I 32-bit instruction decoder & register-state semantics over the vendored
  `RISCV.Instructions` (`RV64.*`) ISA definitions.

  Used by `verification/src/refinement/Riscv64TranslationValidation.lean` to decode
  actual `riscv64` machine-code bytes emitted by `lang/Z` (targeting Orange Pi RV /
  RV2 / SG2042) and execute them against `RV64.addi`, `RV64.sub`, `RV64.sltu`, etc.
-/
namespace RV64

/-- Decoded RV64I instruction subset (32-bit fixed-width base ISA). -/
inductive Instr where
  | addi (rd rs1 : BitVec 5) (imm : BitVec 12)
  | xori (rd rs1 : BitVec 5) (imm : BitVec 12)
  | ori  (rd rs1 : BitVec 5) (imm : BitVec 12)
  | andi (rd rs1 : BitVec 5) (imm : BitVec 12)
  | add  (rd rs1 rs2 : BitVec 5)
  | sub  (rd rs1 rs2 : BitVec 5)
  | sltu (rd rs1 rs2 : BitVec 5)
  | xor  (rd rs1 rs2 : BitVec 5)
  | or   (rd rs1 rs2 : BitVec 5)
  | and  (rd rs1 rs2 : BitVec 5)
  | lui  (rd : BitVec 5) (imm : BitVec 20)
  | ld   (rd rs1 : BitVec 5) (imm : BitVec 12)
  | sd   (rs1 rs2 : BitVec 5) (imm : BitVec 12)
  | beq  (rs1 rs2 : BitVec 5) (imm : BitVec 13)
  | bne  (rs1 rs2 : BitVec 5) (imm : BitVec 13)
  | bltu (rs1 rs2 : BitVec 5) (imm : BitVec 13)
  | bgeu (rs1 rs2 : BitVec 5) (imm : BitVec 13)
  | jal  (rd : BitVec 5) (imm : BitVec 21)
  | jalr (rd rs1 : BitVec 5) (imm : BitVec 12)
  deriving Repr, BEq, DecidableEq

/-- Decode a 32-bit little-endian RV64I instruction word. -/
def decodeWord (w : BitVec 32) : Option Instr :=
  let opcode := w.extractLsb' 0 7
  let rd     := w.extractLsb' 7 5
  let funct3 := w.extractLsb' 12 3
  let rs1    := w.extractLsb' 15 5
  let rs2    := w.extractLsb' 20 5
  let funct7 := w.extractLsb' 25 7
  let immI   := w.extractLsb' 20 12
  let immS   := w.extractLsb' 25 7 ++ w.extractLsb' 7 5
  let immB : BitVec 13 :=
    (((w.extractLsb' 31 1 ++ w.extractLsb' 7 1) ++ w.extractLsb' 25 6) ++ w.extractLsb' 8 4) ++ 0#1
  let immJ : BitVec 21 :=
    (((w.extractLsb' 31 1 ++ w.extractLsb' 12 8) ++ w.extractLsb' 20 1) ++ w.extractLsb' 21 10) ++ 0#1
  let immU   := w.extractLsb' 12 20
  match opcode with
  | 0x13#7 => -- OP-IMM
    match funct3 with
    | 0#3 => some (.addi rd rs1 immI)
    | 4#3 => some (.xori rd rs1 immI)
    | 6#3 => some (.ori  rd rs1 immI)
    | 7#3 => some (.andi rd rs1 immI)
    | _   => none
  | 0x33#7 => -- OP
    match funct3, funct7 with
    | 0#3, 0x00#7 => some (.add  rd rs1 rs2)
    | 0#3, 0x20#7 => some (.sub  rd rs1 rs2)
    | 3#3, 0x00#7 => some (.sltu rd rs1 rs2)
    | 4#3, 0x00#7 => some (.xor  rd rs1 rs2)
    | 6#3, 0x00#7 => some (.or   rd rs1 rs2)
    | 7#3, 0x00#7 => some (.and  rd rs1 rs2)
    | _, _        => none
  | 0x37#7 => some (.lui rd immU)
  | 0x03#7 => -- LOAD
    match funct3 with
    | 3#3 => some (.ld rd rs1 immI)
    | _   => none
  | 0x23#7 => -- STORE
    match funct3 with
    | 3#3 => some (.sd rs1 rs2 immS)
    | _   => none
  | 0x63#7 => -- BRANCH
    match funct3 with
    | 0#3 => some (.beq  rs1 rs2 immB)
    | 1#3 => some (.bne  rs1 rs2 immB)
    | 6#3 => some (.bltu rs1 rs2 immB)
    | 7#3 => some (.bgeu rs1 rs2 immB)
    | _   => none
  | 0x6F#7 => some (.jal rd immJ)
  | 0x67#7 =>
    match funct3 with
    | 0#3 => some (.jalr rd rs1 immI)
    | _   => none
  | _ => none

/-- Read 4 little-endian bytes starting at byte offset `off` into a 32-bit RV64I word. -/
def readWordLE (bs : List (BitVec 8)) (off : Nat) : Option (BitVec 32) :=
  match bs.drop off with
  | b0 :: b1 :: b2 :: b3 :: _ => some ((b3 ++ b2) ++ (b1 ++ b0))
  | _ => none

/-- Decode an entire stream of 32-bit little-endian RV64I instructions (total byte coverage). -/
def decodeBytesAll : List (BitVec 8) → Option (List Instr)
  | [] => some []
  | b0 :: b1 :: b2 :: b3 :: rest =>
    match decodeWord ((b3 ++ b2) ++ (b1 ++ b0)), decodeBytesAll rest with
    | some insn, some tail => some (insn :: tail)
    | _, _ => none
  | _ => none

/-- RV64I register file + program counter (hardwiring `x0 = 0`). -/
structure RegState where
  regs : BitVec 5 → BitVec 64
  pc   : BitVec 64

@[simp] def RegState.get (s : RegState) (r : BitVec 5) : BitVec 64 :=
  if r == 0#5 then 0#64 else s.regs r

@[simp] def RegState.set (s : RegState) (r : BitVec 5) (v : BitVec 64) : RegState :=
  if r == 0#5 then s
  else { s with regs := fun x => if x == r then v else s.regs x }

/-- Execute one pure register/branch RV64I instruction using `RISCV.Instructions` (`RV64.*`). -/
def execReg (i : Instr) (s : RegState) : RegState :=
  match i with
  | .addi rd rs1 imm => { s.set rd (RV64.addi imm (s.get rs1)) with pc := s.pc + 4#64 }
  | .xori rd rs1 imm => { s.set rd (RV64.xori imm (s.get rs1)) with pc := s.pc + 4#64 }
  | .ori  rd rs1 imm => { s.set rd (RV64.ori  imm (s.get rs1)) with pc := s.pc + 4#64 }
  | .andi rd rs1 imm => { s.set rd (RV64.andi imm (s.get rs1)) with pc := s.pc + 4#64 }
  | .add  rd rs1 rs2 => { s.set rd (RV64.add  (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .sub  rd rs1 rs2 => { s.set rd (RV64.sub  (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .sltu rd rs1 rs2 => { s.set rd (RV64.sltu (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .xor  rd rs1 rs2 => { s.set rd (RV64.xor  (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .or   rd rs1 rs2 => { s.set rd (RV64.or   (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .and  rd rs1 rs2 => { s.set rd (RV64.and  (s.get rs2) (s.get rs1)) with pc := s.pc + 4#64 }
  | .lui  rd imm     => { s.set rd (RV64.lui imm) with pc := s.pc + 4#64 }
  | .beq  rs1 rs2 imm =>
      if s.get rs1 == s.get rs2 then { s with pc := s.pc + BitVec.signExtend 64 imm }
      else { s with pc := s.pc + 4#64 }
  | .bne  rs1 rs2 imm =>
      if s.get rs1 != s.get rs2 then { s with pc := s.pc + BitVec.signExtend 64 imm }
      else { s with pc := s.pc + 4#64 }
  | .bltu rs1 rs2 imm =>
      if BitVec.ult (s.get rs1) (s.get rs2) then { s with pc := s.pc + BitVec.signExtend 64 imm }
      else { s with pc := s.pc + 4#64 }
  | .bgeu rs1 rs2 imm =>
      if !BitVec.ult (s.get rs1) (s.get rs2) then { s with pc := s.pc + BitVec.signExtend 64 imm }
      else { s with pc := s.pc + 4#64 }
  | .jal  rd imm     => { s.set rd (s.pc + 4#64) with pc := s.pc + BitVec.signExtend 64 imm }
  | .jalr rd rs1 imm => { s.set rd (s.pc + 4#64) with pc := (s.get rs1 + BitVec.signExtend 64 imm) &&& (~~~1#64) }
  | .ld _ _ _ | .sd _ _ _ => { s with pc := s.pc + 4#64 }

end RV64
