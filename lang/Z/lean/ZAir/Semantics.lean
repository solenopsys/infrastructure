/-!
  Formal operational semantics of `lang/Z` AIR (Analyzed Intermediate Representation).
  This library belongs strictly to the compiler layer (`lang/Z/lean/`) and contains
  no domain-specific definitions from Revolution, Detonation, Buddy, or Evolution.

  Every AIR instruction evaluates in `ZAir.Result α`:
    - `.ok v`    : defined execution producing value `v`
    - `.fault f` : undefined behavior / safety panic (overflow, divByZero, unreachable, ...)
-/
namespace ZAir

inductive Fault where
  | overflow
  | divByZero
  | unreachable
  | outOfBounds
  | outOfFuel
  | unsupported (tag : String)
  deriving Repr, BEq, DecidableEq

inductive Result (α : Type) where
  | ok (val : α)
  | fault (f : Fault)
  deriving Repr, BEq, DecidableEq

instance : Monad Result where
  pure := Result.ok
  bind r k :=
    match r with
    | .ok v => k v
    | .fault f => .fault f

@[simp] theorem Result.bind_ok {α β : Type} (v : α) (k : α → Result β) :
    (Result.ok v >>= k) = k v := rfl

@[simp] theorem Result.bind_fault {α β : Type} (f : Fault) (k : α → Result β) :
    (Result.fault f >>= k) = Result.fault f := rfl

@[simp] theorem Result.pure_eq {α : Type} (v : α) :
    (pure v : Result α) = Result.ok v := rfl

/-- Predicate stating that an AIR computation produces no undefined behavior / fault. -/
def noFault {α : Type} : Result α → Prop
  | .ok _ => True
  | .fault _ => False

@[simp] theorem noFault_ok {α : Type} (v : α) : noFault (.ok v) := trivial
@[simp] theorem noFault_fault {α : Type} (f : Fault) : ¬ noFault (.fault f : Result α) := by
  simp [noFault]

/-! ## Checked and Wrapping Integer Operations -/

/-- Checked unsigned addition (`add`, `add_safe`): faults on overflow `a + b ≥ 2^w`. -/
def uadd {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  if a.toNat + b.toNat < 2 ^ w then .ok (a + b) else .fault .overflow

/-- Wrapping addition (`add_wrap`, `+%`). Never faults. -/
@[simp] def uaddWrap {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  .ok (a + b)

/-- Checked unsigned subtraction (`sub`, `sub_safe`): faults on underflow `a < b`. -/
def usub {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  if b.toNat ≤ a.toNat then .ok (a - b) else .fault .overflow

/-- Wrapping subtraction (`sub_wrap`, `-%`). Never faults. -/
@[simp] def usubWrap {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  .ok (a - b)

/-- Checked unsigned multiplication (`mul`, `mul_safe`): faults on overflow `a * b ≥ 2^w`. -/
def umul {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  if a.toNat * b.toNat < 2 ^ w then .ok (a * b) else .fault .overflow

/-- Wrapping multiplication (`mul_wrap`, `*%`). Never faults. -/
@[simp] def umulWrap {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  .ok (a * b)

/-- Overflow-reporting unsigned addition (`add_with_overflow`), returning `(result, overflow_bit)`. -/
@[simp] def uaddOverflow {w : Nat} (a b : BitVec w) : Result (BitVec w × BitVec 1) :=
  .ok (a + b, if a.toNat + b.toNat < 2 ^ w then 0#1 else 1#1)

/-- Overflow-reporting unsigned subtraction (`sub_with_overflow`), returning `(result, overflow_bit)`. -/
@[simp] def usubOverflow {w : Nat} (a b : BitVec w) : Result (BitVec w × BitVec 1) :=
  .ok (a - b, if b.toNat ≤ a.toNat then 0#1 else 1#1)

/-- Overflow-reporting unsigned multiplication (`mul_with_overflow`), returning `(result, overflow_bit)`. -/
@[simp] def umulOverflow {w : Nat} (a b : BitVec w) : Result (BitVec w × BitVec 1) :=
  .ok (a * b, if a.toNat * b.toNat < 2 ^ w then 0#1 else 1#1)

/-- Checked signed addition (`add`, `add_safe` on signed integers). -/
def sadd {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  let sum := a.toInt + b.toInt
  if -(2 ^ (w - 1) : Int) ≤ sum ∧ sum < (2 ^ (w - 1) : Int) then
    .ok (a + b)
  else
    .fault .overflow

/-- Checked signed subtraction (`sub`, `sub_safe` on signed integers). -/
def ssub {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  let diff := a.toInt - b.toInt
  if -(2 ^ (w - 1) : Int) ≤ diff ∧ diff < (2 ^ (w - 1) : Int) then
    .ok (a - b)
  else
    .fault .overflow

/-- Checked signed multiplication (`mul`, `mul_safe` on signed integers). -/
def smul {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  let prod := a.toInt * b.toInt
  if -(2 ^ (w - 1) : Int) ≤ prod ∧ prod < (2 ^ (w - 1) : Int) then
    .ok (a * b)
  else
    .fault .overflow

/-- Unsigned division (`div_trunc`, `div_floor`, `div_exact`): faults on division by zero. -/
def udiv {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  if b.toNat == 0 then .fault .divByZero else .ok (a / b)

/-- Unsigned remainder (`rem`, `mod`): faults on division by zero. -/
def urem {w : Nat} (a b : BitVec w) : Result (BitVec w) :=
  if b.toNat == 0 then .fault .divByZero else .ok (a % b)

/-! ## Bitwise Operations and Shifts -/

@[simp] def bitAnd {w : Nat} (a b : BitVec w) : Result (BitVec w) := .ok (a &&& b)
@[simp] def bitOr {w : Nat} (a b : BitVec w) : Result (BitVec w) := .ok (a ||| b)
@[simp] def bitXor {w : Nat} (a b : BitVec w) : Result (BitVec w) := .ok (a ^^^ b)
@[simp] def bitNot {w : Nat} (a : BitVec w) : Result (BitVec w) := .ok (~~~a)

/-- Logical shift left (`shl`, `shl_exact`): faults if shift amount `≥ w`. -/
def shl {w k : Nat} (a : BitVec w) (s : BitVec k) : Result (BitVec w) :=
  if s.toNat < w then .ok (a <<< s.toNat) else .fault .overflow

/-- Logical shift right (`shr`, `shr_exact` on unsigned): faults if shift amount `≥ w`. -/
def ushr {w k : Nat} (a : BitVec w) (s : BitVec k) : Result (BitVec w) :=
  if s.toNat < w then .ok (a >>> s.toNat) else .fault .overflow

/-- Arithmetic shift right (`shr`, `shr_exact` on signed): faults if shift amount `≥ w`. -/
def sshr {w k : Nat} (a : BitVec w) (s : BitVec k) : Result (BitVec w) :=
  if s.toNat < w then .ok (BitVec.sshiftRight a s.toNat) else .fault .overflow

/-! ## Boolean & Comparison Operations -/

@[simp] def boolNot (a : Bool) : Result Bool := .ok (!a)
@[simp] def boolAnd (a b : Bool) : Result Bool := .ok (a && b)
@[simp] def boolOr (a b : Bool) : Result Bool := .ok (a || b)

@[simp] def cmpEq {α : Type} [BEq α] (a b : α) : Result Bool := .ok (a == b)
@[simp] def cmpNeq {α : Type} [BEq α] (a b : α) : Result Bool := .ok (a != b)

@[simp] def ucmpLt {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (a.toNat < b.toNat))
@[simp] def ucmpLte {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (a.toNat ≤ b.toNat))
@[simp] def ucmpGt {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (b.toNat < a.toNat))
@[simp] def ucmpGte {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (b.toNat ≤ a.toNat))

@[simp] def scmpLt {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (a.toInt < b.toInt))
@[simp] def scmpLte {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (a.toInt ≤ b.toInt))
@[simp] def scmpGt {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (b.toInt < a.toInt))
@[simp] def scmpGte {w : Nat} (a b : BitVec w) : Result Bool := .ok (decide (b.toInt ≤ a.toInt))

/-! ## Integer Casts and Width Conversions -/

/-- Checked unsigned integer cast (`intcast`, `intcast_safe`): faults if `a.toNat ≥ 2^dst`. -/
def uIntCast (dst : Nat) {src : Nat} (a : BitVec src) : Result (BitVec dst) :=
  if a.toNat < 2 ^ dst then .ok (BitVec.setWidth dst a) else .fault .overflow

/-- Unchecked truncating cast (`trunc`). Never faults. -/
@[simp] def trunc (dst : Nat) {src : Nat} (a : BitVec src) : Result (BitVec dst) :=
  .ok (BitVec.setWidth dst a)

/-- Convert boolean to 1-bit or N-bit integer (`bool_to_int`). -/
@[simp] def boolToInt (dst : Nat) (b : Bool) : Result (BitVec dst) :=
  .ok (BitVec.ofNat dst (if b then 1 else 0))

/-! ## Convenience Lemmas for Refinement Proofs -/

@[simp] theorem uadd_ok {w : Nat} {a b : BitVec w} (h : a.toNat + b.toNat < 2 ^ w) :
    uadd a b = .ok (a + b) := by
  simp [uadd, h]

@[simp] theorem usub_ok {w : Nat} {a b : BitVec w} (h : b.toNat ≤ a.toNat) :
    usub a b = .ok (a - b) := by
  simp [usub, h]

@[simp] theorem shl_ok {w k : Nat} {a : BitVec w} {s : BitVec k} (h : s.toNat < w) :
    shl a s = .ok (a <<< s.toNat) := by
  simp [shl, h]

@[simp] theorem ushr_ok {w k : Nat} {a : BitVec w} {s : BitVec k} (h : s.toNat < w) :
    ushr a s = .ok (a >>> s.toNat) := by
  simp [ushr, h]

@[simp] theorem uIntCast_widen {src dst : Nat} (a : BitVec src) (h : src ≤ dst) :
    uIntCast dst a = .ok (BitVec.setWidth dst a) := by
  have hlt : a.toNat < 2 ^ dst := by
    have ha := a.isLt
    have hpow : 2 ^ src ≤ 2 ^ dst := Nat.pow_le_pow_right (by omega) h
    omega
  simp [uIntCast, hlt]

/-! ## Stateful Byte-Addressed Memory & Bounded Loops (`MemM`) -/

/-- Byte-addressed flat memory with validity predicate and stack bump allocator. -/
structure Mem where
  bytes : BitVec 64 → BitVec 8
  valid : BitVec 64 → Bool
  nextAlloc : BitVec 64

/-- Stateful `ZAir` evaluation monad for functions using memory, pointers, or loops. -/
abbrev MemM (α : Type) := StateT Mem Result α

/-- Slice fat pointer `(ptr, len)`. -/
abbrev Slice := BitVec 64 × BitVec 64

/-- Lift a pure `ZAir.Result` operation into `ZAir.MemM` without modifying memory. -/
@[simp] def lift {α : Type} (r : Result α) : MemM α :=
  fun m =>
    match r with
    | .ok v => .ok (v, m)
    | .fault f => .fault f

/-- Raise a fault in `ZAir.MemM`. -/
@[simp] def memFault {α : Type} (f : Fault) : MemM α :=
  fun _ => .fault f

/-- Predicate stating that a `MemM` computation terminates without UB/fault. -/
def memNoFault {α : Type} (m : Mem) (comp : MemM α) : Prop :=
  noFault (comp m)

/-- Allocate `size` stack bytes at `m.nextAlloc` (8-byte aligned stride) and mark them valid. -/
def memAlloc (size : Nat) : MemM (BitVec 64) := fun m =>
  let base := m.nextAlloc
  let stride := BitVec.ofNat 64 (((size + 7) / 8) * 8)
  let valid' : BitVec 64 → Bool := fun a =>
    if (a - base).toNat < size then true else m.valid a
  .ok (base, { m with valid := valid', nextAlloc := base + stride })

/-- Pointer arithmetic `ptr + idx * elemSize` (wrapping modulo 2^64). -/
@[simp] def memPtrAdd {w : Nat} (ptr : BitVec 64) (idx : BitVec w) (elemSize : Nat) : MemM (BitVec 64) :=
  fun m => .ok (ptr + BitVec.setWidth 64 idx * BitVec.ofNat 64 elemSize, m)

/-- Pointer arithmetic `ptr - idx * elemSize` (wrapping modulo 2^64). -/
@[simp] def memPtrSub {w : Nat} (ptr : BitVec 64) (idx : BitVec w) (elemSize : Nat) : MemM (BitVec 64) :=
  fun m => .ok (ptr - BitVec.setWidth 64 idx * BitVec.ofNat 64 elemSize, m)

/-- Load 1 byte (`u8`) with validity check. -/
def memLoadU8 (addr : BitVec 64) : MemM (BitVec 8) := fun m =>
  if m.valid addr then .ok (m.bytes addr, m) else .fault .outOfBounds

/-- Store 1 byte (`u8`) with validity check. -/
def memStoreU8 (addr : BitVec 64) (v : BitVec 8) : MemM Unit := fun m =>
  if m.valid addr then
    .ok ((), { m with bytes := fun a => if a == addr then v else m.bytes a })
  else
    .fault .outOfBounds

/-- Load `Bool` (1 byte, `≠ 0`). -/
def memLoadBool (addr : BitVec 64) : MemM Bool := fun m =>
  if m.valid addr then .ok (m.bytes addr != 0#8, m) else .fault .outOfBounds

/-- Store `Bool` (1 byte, `1` or `0`). -/
def memStoreBool (addr : BitVec 64) (v : Bool) : MemM Unit :=
  memStoreU8 addr (if v then 1#8 else 0#8)

/-- Load 2 bytes (`u16`, little-endian) with validity check on all bytes. -/
def memLoadU16 (addr : BitVec 64) : MemM (BitVec 16) := fun m =>
  if m.valid addr && m.valid (addr + 1#64) then
    .ok (m.bytes (addr + 1#64) ++ m.bytes addr, m)
  else
    .fault .outOfBounds

/-- Store 2 bytes (`u16`, little-endian) with validity check on all bytes. -/
def memStoreU16 (addr : BitVec 64) (v : BitVec 16) : MemM Unit := fun m =>
  if m.valid addr && m.valid (addr + 1#64) then
    let b0 := v.extractLsb' 0 8
    let b1 := v.extractLsb' 8 8
    let bytes' := fun a =>
      if a == addr then b0
      else if a == addr + 1#64 then b1
      else m.bytes a
    .ok ((), { m with bytes := bytes' })
  else
    .fault .outOfBounds

/-- Load 4 bytes (`u32`, little-endian) with validity check on all bytes. -/
def memLoadU32 (addr : BitVec 64) : MemM (BitVec 32) := fun m =>
  if m.valid addr && m.valid (addr + 1#64) &&
     m.valid (addr + 2#64) && m.valid (addr + 3#64) then
    let lo := m.bytes (addr + 1#64) ++ m.bytes addr
    let hi := m.bytes (addr + 3#64) ++ m.bytes (addr + 2#64)
    .ok (hi ++ lo, m)
  else
    .fault .outOfBounds

/-- Store 4 bytes (`u32`, little-endian) with validity check on all bytes. -/
def memStoreU32 (addr : BitVec 64) (v : BitVec 32) : MemM Unit := fun m =>
  if m.valid addr && m.valid (addr + 1#64) &&
     m.valid (addr + 2#64) && m.valid (addr + 3#64) then
    let bytes' := fun a =>
      if a == addr then v.extractLsb' 0 8
      else if a == addr + 1#64 then v.extractLsb' 8 8
      else if a == addr + 2#64 then v.extractLsb' 16 8
      else if a == addr + 3#64 then v.extractLsb' 24 8
      else m.bytes a
    .ok ((), { m with bytes := bytes' })
  else
    .fault .outOfBounds

/-- Load 8 bytes (`u64` / pointer, little-endian) with validity check on all 8 bytes. -/
def memLoadU64 (addr : BitVec 64) : MemM (BitVec 64) := fun m =>
  if m.valid addr && m.valid (addr + 1#64) &&
     m.valid (addr + 2#64) && m.valid (addr + 3#64) &&
     m.valid (addr + 4#64) && m.valid (addr + 5#64) &&
     m.valid (addr + 6#64) && m.valid (addr + 7#64) then
    let w0 := m.bytes (addr + 1#64) ++ m.bytes addr
    let w1 := m.bytes (addr + 3#64) ++ m.bytes (addr + 2#64)
    let w2 := m.bytes (addr + 5#64) ++ m.bytes (addr + 4#64)
    let w3 := m.bytes (addr + 7#64) ++ m.bytes (addr + 6#64)
    .ok ((w3 ++ w2) ++ (w1 ++ w0), m)
  else
    .fault .outOfBounds

/-- Store 8 bytes (`u64` / pointer, little-endian) with validity check on all 8 bytes. -/
def memStoreU64 (addr : BitVec 64) (v : BitVec 64) : MemM Unit := fun m =>
  if m.valid addr && m.valid (addr + 1#64) &&
     m.valid (addr + 2#64) && m.valid (addr + 3#64) &&
     m.valid (addr + 4#64) && m.valid (addr + 5#64) &&
     m.valid (addr + 6#64) && m.valid (addr + 7#64) then
    let bytes' := fun a =>
      if a == addr then v.extractLsb' 0 8
      else if a == addr + 1#64 then v.extractLsb' 8 8
      else if a == addr + 2#64 then v.extractLsb' 16 8
      else if a == addr + 3#64 then v.extractLsb' 24 8
      else if a == addr + 4#64 then v.extractLsb' 32 8
      else if a == addr + 5#64 then v.extractLsb' 40 8
      else if a == addr + 6#64 then v.extractLsb' 48 8
      else if a == addr + 7#64 then v.extractLsb' 56 8
      else m.bytes a
    .ok ((), { m with bytes := bytes' })
  else
    .fault .outOfBounds

/-- Load a fat slice `(ptr, len)` (16 bytes). -/
def memLoadSlice (addr : BitVec 64) : MemM Slice := do
  let p ← memLoadU64 addr
  let l ← memLoadU64 (addr + 8#64)
  pure (p, l)

/-- Store a fat slice `(ptr, len)` (16 bytes). -/
def memStoreSlice (addr : BitVec 64) (s : Slice) : MemM Unit := do
  memStoreU64 addr s.1
  memStoreU64 (addr + 8#64) s.2

/-- Control-flow outcome of one iteration of a `ZAir` `loop` body. -/
inductive LoopStep (β ρ : Type) where
  | repeat
  | break (val : β)
  | ret (val : ρ)
  deriving Repr, BEq, DecidableEq

/-- Total fuel-bounded execution of a `ZAir` `loop` (`loop` / `repeat`).
    Structurally recursive on `fuel : Nat` (no `partial`, zero extra axioms). -/
def loopFuel {β ρ : Type} (fuel : Nat) (body : MemM (LoopStep β ρ)) : MemM (LoopStep β ρ) :=
  match fuel with
  | 0 => fun _ => .fault .outOfFuel
  | n + 1 => do
    match (← body) with
    | .repeat => loopFuel n body
    | .break v => pure (.break v)
    | .ret r => pure (.ret r)

/-- Reassembling the 8 little-endian bytes of any `BitVec 64` yields the exact same `BitVec 64`. -/
theorem reassemble_u64 (v : BitVec 64) :
    ((v.extractLsb' 56 8 ++ v.extractLsb' 48 8) ++ (v.extractLsb' 40 8 ++ v.extractLsb' 32 8)) ++
    ((v.extractLsb' 24 8 ++ v.extractLsb' 16 8) ++ (v.extractLsb' 8 8 ++ v.extractLsb' 0 8)) = v := by
  ext i hi
  simp only [BitVec.getElem_append, BitVec.getElem_extractLsb']
  rw [← BitVec.getLsbD_eq_getElem]
  repeat' split
  all_goals congr 1; omega

end ZAir
