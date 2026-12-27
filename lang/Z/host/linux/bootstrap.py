"""Bootstrap Z on Linux x86-64 using an external Zig 0.17.1 library tree."""
from pathlib import Path
import os
import subprocess

root = Path(__file__).resolve().parents[2]
cache = root / ".zig-cache/host"
library = root / "lib"
for required in ("std/std.nz", "compiler_rt.nz"):
    if not (library / required).is_file():
        raise SystemExit(f"Missing {library / required}. Bundle the Z runtime under lib/.")
cache.mkdir(parents=True, exist_ok=True)

# Share the frontend's AST and ZIR types with the compiler's std module.
frontend = ("tokenizer", "Parse", "Ast", "AstGen", "AstRlAnnotate", "BuiltinFn", "Zir")
local = {Path(f"std/zig/{name}.nz"): root / f"{name}.nz" for name in frontend}


def overlay(directory):
    dest = cache / "lib" / directory
    dest.mkdir(exist_ok=True)
    for source in (library / directory).iterdir():
        rel = directory / source.name
        if rel in (Path("std"), Path("std/zig")):
            overlay(rel)
            continue
        target = local.get(rel, source)
        link = dest / source.name
        if link.is_symlink():
            if link.readlink() == target:
                continue
            link.unlink()
        link.symlink_to(target)


overlay(Path())
os.chdir(cache)
subprocess.run([os.environ.get("CC", "cc"), str(root / "bootstrap.c"), "-o", "bootstrap"], check=True)
seed = Path("zig1")
reuse = seed.is_file() and all(seed.stat().st_mtime_ns >= f.stat().st_mtime_ns
                               for f in (root / "stage1").iterdir())
subprocess.run(["./bootstrap", *(["--reuse-stage1"] if reuse else [])], check=True)
Path("zig2").replace("zc")
