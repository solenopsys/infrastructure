-- Independent reference test. Rebuild a closed Expr and submit it to the
-- standard Lean kernel with the original declaration's type.
import Lean
open Lean

def words (file : String) : IO (Array Nat) := do
  let bytes ← IO.FS.readBinFile file
  unless bytes.size % 8 == 0 do throw (IO.userError "partial word")
  let mut result := #[]
  for i in [:bytes.size / 8] do
    let mut w := 0
    for j in [:8] do w := w + (bytes[8*i+j]!.toNat <<< (j*8))
    result := result.push w
  return result

def lookup (a : Array Nat) (i : Nat) : IO Nat := do
  let some x := a[i]? | throw (IO.userError "invalid index")
  return x

partial def prop (ts : Array Nat) (depth t : Nat) : IO Expr := do
  if t == 1 then return mkConst ``False
  let pair ← lookup ts (1+t)
  if pair == 0 && 2 <= t && t <= depth+1 then return mkBVar (depth+1-t)
  let a := pair / 65536
  let b := pair % 65536
  unless a != 0 && a < t && b != 0 && b < t do throw (IO.userError "bad formula")
  return mkForall `x .default (← prop ts depth a) (← prop ts (depth+1) b)

partial def decode (ts ns : Array Nat) (vars pos : Nat) (scope : List Nat := []) : IO Expr := do
  let node ← lookup ns pos
  let t := (node >>> 4) % 65536
  let depth := vars + scope.length
  let child := pos+1
  match node % 16 with
  | 1 =>
    let some index := scope.idxOf? (node >>> 42) | throw (IO.userError "unbound variable")
    return mkBVar index
  | 2 =>
    let dom := (← lookup ts (1+t)) / 65536
    return mkLambda `h .default (← prop ts depth dom) (← decode ts ns vars child (pos::scope))
  | 3 | 5 =>
    let left ← lookup ns child
    let right := (left >>> 20) % 4194304
    unless right > child do throw (IO.userError "backwards edge")
    let v ← decode ts ns vars child scope
    if node % 16 == 5 then return mkApp v (← decode ts ns vars right scope)
    let type ← prop ts depth ((left >>> 4) % 65536)
    return mkLet `h type v (← decode ts ns vars right (pos::scope))
  | 4 =>
    let target := (← lookup ts (1+t)) % 65536
    return mkApp (mkConst ``Classical.byContradiction) (← prop ts depth target)
  | _ => throw (IO.userError "unknown node")

def main (args : List String) : IO Unit := do
  let [mod, name, goal, proof] := args | throw (IO.userError "module declaration statement proof")
  initSearchPath (← findSysroot)
  let env ← importModules #[{module := mod.toName}] {}
  let some info := env.find? name.toName | throw (IO.userError "unknown declaration")
  let ts ← words goal
  let data ← words proof
  let nodes := data.extract 1 data.size
  let mut vars := 0
  let mut type := info.type
  while type.isForall && type.bindingDomain!.isProp do
    vars := vars + 1
    type := type.bindingBody!
  let mut value ← decode ts nodes vars 0
  for _ in [:vars] do value := mkLambda `p .default (mkSort .zero) value
  let decl := Declaration.thmDecl { name := `GuestProof, levelParams := [], type := info.type, value }
  match env.addDeclCore 0 10000 decl none true with
  | .ok _ => IO.println "ACCEPT"
  | .error _ => IO.println "REJECT"
