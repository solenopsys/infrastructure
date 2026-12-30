partial def euclid (x y : UInt64) : UInt64 :=
  if y == 0 then x else euclid y (x % y)
def gcd (x : UInt64) := euclid x 1234567890
@[extern "missing"] opaque absent (x : UInt64) : UInt64
def unsupported (x : UInt64) := absent (x+1)

@[noinline] def twice (f : UInt64 → UInt64) (x : UInt64) := f (f x)
def capture (x : UInt64) := twice (fun y => x+y) x

inductive Tree where
  | leaf : UInt64 → Tree
  | fork : Tree → Tree → Tree

@[noinline] def size : Tree → UInt64
  | .leaf n => n
  | .fork l r => size l + size r

def treeTest (x : UInt64) := size (.fork (.leaf x) (.leaf (x+1)))
def large (x : UInt64) := (x.toNat * x.toNat * x.toNat % 123456789).toUInt64
def arithmetic (x : UInt64) : UInt64 :=
  let n := x.toNat
  (((n*n + n + 123) - 456) / n).toUInt64
