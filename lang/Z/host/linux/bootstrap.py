"""Bootstrap Z on Linux x86-64 using the bundled Z library tree."""
from pathlib import Path
import os
import shutil
import subprocess

root = Path(__file__).resolve().parents[2]
cache = root / ".zig-cache/host"
library = Path(os.environ.get("Z_LIB_DIR", root / "lib")).resolve()
if library == cache / "lib":
    raise SystemExit("Z_LIB_DIR must point outside the Z cache.")
for required in ("std/std.nz", "compiler_rt.nz"):
    if not (library / required).is_file():
        raise SystemExit(f"Missing {library / required}. Bundle the Z runtime under lib/.")
cache.mkdir(parents=True, exist_ok=True)
if (cache / "lib").exists():
    shutil.rmtree(cache / "lib")

# Keep the Z frontend even when Z_LIB_DIR selects an external library.
frontend = ("tokenizer", "Parse", "Ast", "AstGen", "AstRlAnnotate", "BuiltinFn", "Zir")
local = {Path(f"std/zig/{name}.nz"): root / "lib" / "std" / "zig" / f"{name}.nz" for name in frontend}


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
Path("library-path").write_text(str(library))
