import Lake
open Lake DSL

package verification where
  srcDir := "src"

lean_lib hardware
lean_lib software
@[default_target]
lean_lib proofs

@[default_target]
lean_exe revolution where
  root := `Main
