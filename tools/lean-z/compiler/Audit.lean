import Lean
open Lean Lean.IR

def graph (dir : System.FilePath) (out : String) : IO Unit := do
  let mut rows := #[]
  for path in (← dir.walkDir).qsort (·.toString < ·.toString) do
    unless path.extension == some "lean" do continue
    let rel := (path.toString.drop (dir.toString.length + 1)).toString
    let mod := ((rel.dropPrefix "lake/").dropEnd 5).toString.replace "/" "."
    let header ← parseImports' (← IO.FS.readFile path) rel
    rows := rows.push <| Json.mkObj [("path", toJson rel), ("name", toJson mod),
      ("imports", toJson header.imports)]
  IO.FS.writeFile out (toJson rows).compress

structure Scan where
  pending : Array Name := #[]
  seen : NameSet := ∅
  ops : Std.HashMap String Nat := {}
  externs : Array Json := #[]
  missing : Array String := #[]

abbrev AuditM := StateM Scan

def hit (key : String) : AuditM Unit :=
  modify fun s => { s with ops := s.ops.insert key (s.ops.getD key 0 + 1) }

def enqueue (n : Name) : AuditM Unit :=
  modify fun s => if s.seen.contains n then s else
    { s with seen := s.seen.insert n, pending := s.pending.push n }

partial def scan (b : FnBody) : AuditM Unit := do
  match b with
  | .vdecl _ ty e k =>
    hit s!"type:{ty}"
    match e with
    | .fap f .. => enqueue f
    | .pap f .. => enqueue f
    | .ap _ xs => hit s!"apply:{xs.size}"
    | .lit (.str _) => hit "string"
    | .isShared .. => hit "isShared"
    | .reset .. => hit "reset"
    | .reuse .. => hit "reuse"
    | .ctor .. | .proj .. | .uproj .. | .sproj .. | .box .. | .unbox .. | .lit (.num _) => pure ()
    scan k
  | .jdecl _ _ v k => scan v; scan k
  | .case _ _ _ alts => for a in alts do scan a.body
  | .set _ _ _ k => hit "set"; scan k
  | .uset _ _ _ k => hit "uset"; scan k
  | .setTag _ _ k => hit "setTag"; scan k
  | .del _ k => hit "del"; scan k
  | .inc _ _ _ _ k => hit "inc"; scan k
  | .dec _ _ _ _ k => hit "dec"; scan k
  | .sset _ _ _ _ _ k => scan k
  | .ret .erased => hit "returnErased"
  | .jmp .. | .ret (.var _) | .unreachable => pure ()

def audit (env : Environment) (roots : Array Name) : AuditM Unit := do
  for n in roots do enqueue n
  let mut i := 0
  while i < (← get).pending.size do
    let n := (← get).pending[i]!
    i := i + 1
    match findEnvDecl env n with
    | none => modify fun s => { s with missing := s.missing.push n.toString }
    | some (.extern ..) =>
      let row := Json.mkObj [("name", toJson n.toString), ("symbol", toJson (getExternNameFor env `c n))]
      modify fun s => { s with externs := s.externs.push row }
    | some (.fdecl _ _ _ b _) => scan b

def main (argv : List String) : IO Unit := do
  let [dir, out] := argv | throw (IO.userError "expected source directory and output directory")
  graph dir (out ++ "/modules.json")
  initSearchPath (← findSysroot)
  let env ← importModules #[{module := `Lean, isMeta := true, importAll := true}] {}
  let roots := #[`Lean.Parser.parseHeader, `Lean.Elab.process, `Lean.Compiler.compile]
  for n in roots do
    unless (findEnvDecl env n).isSome do throw (IO.userError s!"missing root {n}")
  let (_, s) := (audit env roots).run {}
  let report := Json.mkObj [("installedLean", toJson Lean.versionString),
    ("roots", toJson (roots.map toString)), ("visited", toJson s.pending.size),
    ("missing", toJson s.missing), ("externs", toJson s.externs),
    ("operations", Json.mkObj (s.ops.toList.map fun (k,v) => (k,toJson v)))]
  IO.FS.writeFile (out ++ "/ir.json") report.compress
