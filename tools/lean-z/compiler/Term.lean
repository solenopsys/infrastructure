import Lean
open Lean

-- Encode propositional Expr trees without trusting the inferred annotations.
-- IDs 1..atoms+1 are False and the outer universally quantified propositions.
structure Tables where
  types : Array Nat := #[0]
  nodes : Array Nat := #[]

abbrev Encoder := StateT Tables IO
abbrev Scope := List (Nat × Nat)

def arrow (a b : Nat) : Encoder Nat := do
  let key := a * 65536 + b
  let ts := (← get).types
  if let some i := ts.idxOf? key then return i + 1
  if ts.size >= 65535 then throw (IO.userError "too many types")
  modify fun s => {s with types := s.types.push key}
  return ts.size + 1

partial def formula (ctx : Scope) (e : Expr) : Encoder Nat := do
  match e.consumeMData with
  | .const ``False _ => return 1
  | .bvar i =>
    let some (0, t) := ctx[i]? | throw (IO.userError "not a proposition variable")
    if t < 2 then throw (IO.userError "dependent arrow")
    return t
  | .app (.const ``Not _) x => arrow (← formula ctx x) 1
  | .forallE _ a b _ => arrow (← formula ctx a) (← formula ((0,0)::ctx) b)
  | _ => throw (IO.userError s!"unsupported proposition {e}")

partial def term (ctx : Scope) (e : Expr) : Encoder Nat := do
  let pos := (← get).nodes.size
  modify fun s => {s with nodes := s.nodes.push 0}
  let finish := fun (kind ty ref : Nat) => do
    let stop := (← get).nodes.size
    let word := kind + ty * 16 + stop * 1048576 + ref * 4398046511104
    modify fun s => {s with nodes := s.nodes.set! pos word}
    pure ty
  match e.consumeMData with
  | .bvar i =>
    let some (binder, ty) := ctx[i]? | throw (IO.userError "loose variable")
    if binder == 0 then throw (IO.userError "expected a proof")
    finish 1 ty (binder - 1)
  | .lam _ a b _ =>
    let t ← formula ctx a
    let r ← term ((pos+1,t)::ctx) b
    finish 2 (← arrow t r) 0
  | .letE _ a v b _ =>
    let t ← formula ctx a
    let _ ← term ctx v
    let r ← term ((pos+1,t)::ctx) b
    finish 3 r 0
  | .app (.const ``Classical.byContradiction _) p =>
    let t ← formula ctx p
    finish 4 (← arrow (← arrow (← arrow t 1) 1) t) 0
  | .app f a =>
    let ft ← term ctx f
    let _ ← term ctx a
    finish 5 ((← get).types[ft-1]! % 65536) 0
  | _ => throw (IO.userError s!"unsupported proof expression {e}")

partial def encode (ty : Expr) (val : Option Expr) (ctx : Scope := []) : Encoder Nat := do
  if let .forallE _ (.sort .zero) body _ := ty then
    let proof ← val.mapM fun e => do
      let .lam _ (.sort .zero) b _ := e.consumeMData | throw (IO.userError "expected Prop binder")
      pure b
    let id := (← get).types.size + 1
    modify fun s => {s with types := s.types.push 0}
    return ← encode body proof ((0,id)::ctx)
  let goal ← formula ctx ty
  if let some e := val then discard (term ctx e)
  return goal

def saveWords (path : String) (words : Array Nat) : IO Unit := do
  let mut bytes := ByteArray.empty
  for w in words do
    if w >= 2^64 then throw (IO.userError "word overflow")
    for i in [:8] do bytes := bytes.push (w >>> (8*i)).toUInt8
  IO.FS.writeBinFile path bytes

def main (args : List String) : IO Unit := do
  let [mod, name, dir, mode] := args | throw (IO.userError "module declaration directory mode")
  initSearchPath (← findSysroot)
  let env ← importModules #[{module := mod.toName}] {}
  let some info := env.find? name.toName | throw (IO.userError "unknown declaration")
  let proof ← if mode == "goal" then pure none else do
    let .thmInfo thm := info | throw (IO.userError "expected theorem")
    pure (some thm.value)
  let (goal, s) ← (encode info.type proof).run {}
  IO.println s!"{s.types.size} types, {s.nodes.size} proof nodes"
  saveWords (dir ++ "/statement.bin") (#[s.types.size+2, goal] ++ s.types)
  if proof.isSome then saveWords (dir ++ "/proof.bin") (#[s.nodes.size] ++ s.nodes)
