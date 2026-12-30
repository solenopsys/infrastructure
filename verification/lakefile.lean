import Lake
open Lake DSL

package verification where
  srcDir := "src"

require x86 from "hardware/x86"
require arm64 from "hardware/arm64"
require riscv64 from "hardware/riscv64"

lean_lib hardware
lean_lib software
@[default_target]
lean_lib proofs

@[default_target]
lean_exe revolution where
  root := `Main
