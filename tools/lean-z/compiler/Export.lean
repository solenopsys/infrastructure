import Lean
open Lean Lean.IR

def row3 [ToJson α] [ToJson β] [ToJson γ] (a : α) (b : β) (c : γ) :=
  Json.arr #[toJson a, toJson b, toJson c]

def signature (ps : Array Param) : Json := toJson <| ps.map fun p =>
  row3 (toString p.x) (toString p.ty) p.borrow

def args (xs : Array Arg) := xs.map fun
  | .var x => toString x
  | .erased => "_"

abbrev Emit := StateT (Array Name) IO

partial def encodeBody (b : FnBody) : Emit Json := do
  match b with
  | .vdecl x t e next =>
    let rhs ← match e with
      | .fap f xs => do
        modify (·.push f)
        pure (row3 "call" f.toString (args xs))
      | .pap f xs => do
        modify (·.push f)
        pure (row3 "pap" f.toString (args xs))
      | .ap x xs => pure (row3 "apply" (toString x) (args xs))
      | .ctor c xs => pure (Json.arr #[toJson "ctor", toJson c.cidx, toJson (args xs),
          toJson (c.usize + (c.ssize + 7) / 8)])
      | .proj i x | .uproj i x => pure (row3 "field" (toString x) i)
      | .sproj i off x => pure (row3 "scalar" (toString x) (i*8+off))
      | .lit (.num n) => pure (toJson ("lit", toString n))
      | .unbox y => pure (toJson ("unbox", toString y))
      | .box _ y => pure (toJson ("box", toString y))
      | _ => throw (IO.userError s!"unsupported expression {e}")
    return Json.arr #[toJson "let", toJson (toString x), toJson (toString t), rhs, ← encodeBody next]
  | .ret (.var x) => return toJson ("return", toString x)
  | .case _ x t alts =>
    let cases ← alts.mapM fun
      | .ctor c k => do pure (toJson (toString c.cidx, ← encodeBody k))
      | .default k => do pure (toJson ("else", ← encodeBody k))
    return Json.arr #[toJson "case", toJson (toString x), toJson cases, toJson (toString t)]
  | .sset x i off y t k =>
    return Json.arr #[toJson "store", toJson (toString x), toJson (i*8+off),
      toJson (toString y), toJson (toString t), ← encodeBody k]
  | .inc _ _ _ _ k | .dec _ _ _ _ k => encodeBody k
  | .jdecl j xs v k =>
    return Json.arr #[toJson "join", toJson (toString j), signature xs, ← encodeBody v, ← encodeBody k]
  | .jmp j xs => return row3 "jump" (toString j) (args xs)
  | .unreachable => return toJson #["unreachable"]
  | _ => throw (IO.userError s!"unsupported IR {b}")

partial def visit (env : Environment) (path : List Name) (n : Name) :
    StateT (NameSet × Array Json) IO Unit := do
  if (← get).1.contains n then return
  let trace := String.intercalate " → " ((path ++ [n]).map toString)
  let some d := findEnvDecl env n | throw (IO.userError s!"{trace}: missing IR")
  let (body, calls) ← match d with
    | .extern .. => pure (Json.null, #[])
    | .fdecl _ _ _ k _ => do
      try (encodeBody k).run #[]
      catch e => throw (IO.userError s!"{trace}: {e}")
  let row := Json.mkObj [("name", toJson n.toString), ("params", signature d.params),
    ("result", toJson (toString d.resultType)), ("body", body),
    ("symbol", toJson (getExternNameFor env `c n)), ("path", toJson trace)]
  modify fun (seen, rows) => (seen.insert n, rows.push row)
  for f in calls do visit env (path ++ [n]) f

def main (argv : List String) : IO Unit := do
  let [mod, entry, out] := argv | throw (IO.userError "expected module entry output")
  initSearchPath (← findSysroot)
  let env ← importModules #[{module := mod.toName}] {}
  let some info := env.find? entry.toName | throw (IO.userError "unknown entry")
  let .forallE _ dom res _ := info.type | throw (IO.userError "expected unary entry")
  let input := dom.consumeMData
  unless res.isConstOf ``UInt64 && (input.isConstOf ``UInt64 ||
      input == mkApp (mkConst ``Array [Level.zero]) (mkConst ``UInt64)) do
    throw (IO.userError s!"expected UInt64 or Array UInt64 → UInt64, got {info.type}")
  let (_, _, rows) ← (visit env [] entry.toName).run (∅, #[])
  IO.FS.writeFile out (toJson rows).pretty
