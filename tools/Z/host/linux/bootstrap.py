"""Build the Linux x86-64 project compiler from the local Zig 0.17.1 donor."""
from pathlib import Path
import os
import subprocess

root = Path(__file__).resolve().parents[2]
donor = root.parents[1] / "rd/zig"
cache = root / ".zig-cache/host"
cache.mkdir(parents=True, exist_ok=True)
os.chdir(cache)

# Use the project's frontend in the compiler's standard library module so that
# the AST and ZIR types are identical across the frontend and Sema.
frontend = ("tokenizer", "Parse", "Ast", "AstGen", "AstRlAnnotate", "BuiltinFn", "Zir")
local = {f"lib/std/zig/{name}.zig": root / f"{name}.zig" for name in frontend}
core = (
    "Air", "Air.zig", "Builtin.zig", "Compilation", "Compilation.zig",
    "InternPool.zig", "Module.zig", "RangeSet.zig", "Sema", "Sema.zig",
    "Type.zig", "Value.zig", "Zcu.zig", "Zcu/PerThread.zig", "codegen.zig",
    "link.zig", "mutable_value.zig", "print_value.zig", "register_manager.zig", "target.zig",
)
local.update({f"src/{path}": root / path for path in core})
for directory in ("codegen", "link"):
    for path in (root / directory).iterdir():
        if path.is_dir() or path.suffix == ".zig":
            local[f"src/{directory}/{path.name}"] = path
changes = {
    "src/dev.zig": [
        ('.@"x86_64-linux" => switch (feature) {', '.@"x86_64-linux" => switch (feature) {\n                .version_command, .ar_command, .jit_command, .wasm_backend, .wasm_linker, .aarch64_backend, .riscv64_backend,'),
    ],
}


def adapt(path, edits):
    text = (donor / path).read_text()
    for old, new in edits:
        if text.count(old) != 1:
            raise ValueError(f"Unexpected donor revision in {path}: {old}")
        text = text.replace(old, new)
    return text


def overlay(directory):
    # Older caches linked the entire codegen directory to the donor.
    if directory.is_symlink():
        directory.unlink()
    directory.mkdir(exist_ok=True)
    entries = {p.relative_to(donor): p for p in (donor / directory).iterdir()}
    entries.update((Path(k), v) for k, v in local.items() if Path(k).parent == directory)
    for rel, source in entries.items():
        key = str(rel)
        if key in changes:
            rel.write_text(adapt(rel, changes[key]))
        elif any(rel in Path(p).parents for p in (*changes, *local)):
            overlay(rel)
        else:
            if rel.is_symlink():
                if rel.readlink() == source:
                    continue
                rel.unlink()
            elif key in ("src/Compilation.zig", "src/Zcu.zig", "src/Zcu/PerThread.zig") and rel.is_file():
                # Older bootstraps generated the .nz import edits in the cache.
                rel.unlink()
            rel.symlink_to(source)


overlay(Path("src"))
overlay(Path("lib"))
if not Path("stage1").is_symlink():
    Path("stage1").symlink_to(donor / "stage1")

# Keep the donor's stage1 configuration, host detection and GCC workarounds.
edits = [
    ("pub const dev = .core;", r'pub const dev = .@\"x86_64-linux\";'),
    ('"-ofmt=c", "-lc", "-OReleaseSmall",\n            "--name", "zig2"',
     '"-ofmt=c", "-lc", "-OReleaseSmall", "-fsingle-threaded",\n            "--name", "zig2"'),
    ('"-std=c99", "-O2", "-fno-stack-protector"', '"-std=c99", "-O0", "-fno-stack-protector"'),
]
stage1 = Path("zig1")
if stage1.exists() and all(stage1.stat().st_mtime >= p.stat().st_mtime for p in Path("stage1").iterdir()):
    edits.append(('    {\n        const char *child_argv[] = {\n            cc, "-o", "zig-wasm2c"',
                  '    goto configure;\n    {\n        const char *child_argv[] = {\n            cc, "-o", "zig-wasm2c"'))
    edits.append(('        FILE *f = fopen("config.zig"', '        configure: ;\n        FILE *f = fopen("config.zig"'))
Path("bootstrap.c").write_text(adapt("bootstrap.c", edits))
subprocess.run([os.environ.get("CC", "cc"), "bootstrap.c", "-o", "bootstrap"], check=True)
subprocess.run(["./bootstrap"], check=True)
Path("zig2").replace("zc")
