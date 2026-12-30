-- Type checker for the propositional fragment emitted by Term.lean.
-- The statement contains the goal and an acyclic table of implication types.
-- Every proof node is one word in preorder: tag:4, type:16, end:22, binder:22.
namespace Proof

def read (a : @& Array UInt64) (i : UInt64) : UInt64 := a[i.toNat]?.getD 0
def tag (n : UInt64) := n &&& 15
def ty (n : UInt64) := (n >>> 4) &&& 65535
def stop (n : UInt64) := (n >>> 20) &&& 4194303
def dom (t : UInt64) := t >>> 16
def cod (t : UInt64) := t &&& 65535
def shape (a : @& Array UInt64) (t : UInt64) := read a (1+t)

-- Binders enclose contiguous intervals. A let cannot refer to its own value.
def variableOk (a : @& Array UInt64) (base i node : UInt64) : Bool :=
  let b := node >>> 42
  let binder := read a (base+b)
  if b >= i || i >= stop binder then false
  else if tag binder == 2 then dom (shape a (ty binder)) == ty node
  else if tag binder == 3 then
    let value := read a (base+b+1)
    stop value <= i && ty value == ty node
  else false

-- Classical.byContradiction has type ((P → False) → False) → P.
def classicalOk (a : @& Array UInt64) (t : UInt64) : Bool :=
  let nn := shape a (dom t)
  let neg := shape a (dom nn)
  t != 0 && cod nn == 1 && cod neg == 1 && dom neg == cod t

def nodeOk (a : @& Array UInt64) (base i node : UInt64) : Bool :=
  let k := tag node
  let t := shape a (ty node)
  let endPos := stop node
  if ty node == 0 || ty node + 1 >= base || endPos <= i then false
  else if k == 1 then endPos == i+1 && variableOk a base i node
  else if node >>> 42 != 0 then false
  else if k == 4 then endPos == i+1 && classicalOk a t
  else
    let left := read a (base+i+1)
    if i+1 >= endPos then false
    else if k == 2 then stop left == endPos && cod t == ty left
    else
      let right := read a (base + stop left)
      if stop left >= endPos || stop right != endPos then false
      else if k == 3 then ty right == ty node
      else if k == 5 then shape a (ty left) == (ty right <<< 16) + ty node
      else false

partial def nodes (a : @& Array UInt64) (base i count : UInt64) : UInt64 :=
  if i == count then 1
  else if nodeOk a base i (read a (base+i)) then nodes a base (i+1) count
  else 0

partial def table (a : @& Array UInt64) (i base : UInt64) : Bool :=
  if i+1 == base then true
  else
    let t := shape a i
    if t != 0 && (dom t == 0 || cod t == 0 || dom t >= i || cod t >= i) then false
    else table a (i+1) base

def verify (a : @& Array UInt64) : UInt64 :=
  let base := read a 0
  let root := read a base
  if base < 3 || base > 65537 || shape a 1 != 0 then 0
  else if (base + stop root).toNat != a.size || stop root == 0 then 0
  else if ty root != read a 1 || !table a 1 base then 0
  else nodes a base 0 (stop root)
end Proof
