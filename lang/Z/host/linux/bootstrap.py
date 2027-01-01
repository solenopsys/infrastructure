"""Build Z from a compatible Z compiler, without a system C toolchain."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
cache = root / ".zig-cache/host"
library = Path(os.environ.get("Z_LIB_DIR", root / "lib")).resolve()
compiler = cache / "zc"
local_seed = root / "zig-out/seed/zc"
seed = os.environ.get("Z_BOOTSTRAP") or next(
    (str(path) for path in (compiler, local_seed) if os.access(path, os.X_OK)), "zc"
)
seed = shutil.which(seed)
if not seed:
    raise SystemExit("Set Z_BOOTSTRAP to a compatible x86-64 Linux zc executable.")
if cache in library.parents or library == cache:
    raise SystemExit("Z_LIB_DIR must point outside .zig-cache/host.")
for required in ("std/std.nz", "compiler_rt.nz"):
    if not (library / required).is_file():
        raise SystemExit(f"Missing {library / required}. Set Z_LIB_DIR to a Z library tree.")

cache.mkdir(parents=True, exist_ok=True)
# Preserve the previous compiler and library until the replacement passes a smoke test.
with tempfile.TemporaryDirectory(dir=cache) as work:
    stage = Path(work)
    lib = stage / "lib"
    # Keep the bundled Z frontend for external library overrides.
    if library == root / "lib":
        lib.symlink_to(library)
    else:
        def overlay(directory):
            dest = lib / directory
            dest.mkdir()
            for source in (library / directory).iterdir():
                rel = directory / source.name
                if rel in (Path("std"), Path("std/zig")):
                    overlay(rel)
                elif directory == Path("std/zig") and source.name in (
                    "Ast.nz", "AstGen.nz", "AstRlAnnotate.nz", "BuiltinFn.nz",
                    "Parse.nz", "Zir.nz", "tokenizer.nz", "Ast",
                ):
                    (lib / rel).symlink_to(root / "lib" / rel)
                else:
                    (lib / rel).symlink_to(source)
        overlay(Path())

    env = dict(os.environ, ZIG_LIB_DIR=str(lib), ZIG_GLOBAL_CACHE_DIR=str(cache / "global"))
    candidate = stage / "zc"
    flags = ["-OReleaseSmall", "-fno-llvm", "-fno-lld"]
    subprocess.run([seed, "build-exe", *flags, "--name", "zc", f"-femit-bin={candidate}",
                    "--dep", "build_options", "-Mroot=main.nz",
                    "-Mbuild_options=host/linux/config.nz"], cwd=root, env=env, check=True)
    subprocess.run([candidate, "build-obj", "examples/asm/main.nz", *flags,
                    "-target", "x86_64-freestanding", f"-femit-bin={stage / 'probe.o'}"],
                   cwd=root, env=env, check=True)
    subprocess.run([candidate, "test", "root.nz", *flags, "-j1"],
                   cwd=root, env=env, check=True)
    old_lib = cache / "lib"
    if old_lib.is_symlink() or old_lib.exists():
        old_lib.rename(stage / "old-lib")
    lib.rename(old_lib)
    candidate.replace(compiler)
    (cache / "library-path").write_text(str(library))
