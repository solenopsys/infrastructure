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

end ZAir
