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
# the AST and ZIR types are identical across the frontend and donor Sema.
frontend = ("tokenizer", "Parse", "Ast", "AstGen", "AstRlAnnotate", "BuiltinFn", "Zir")
local = {f"lib/std/zig/{name}.zig": root / f"{name}.zig" for name in frontend}
changes = {
    "src/Compilation.zig": [
        ('mem.endsWith(u8, filename, ".zig")', 'mem.endsWith(u8, filename, ".nz") or mem.endsWith(u8, filename, ".zig")'),
    ],
    "src/Zcu.zig": [
        ('std.mem.endsWith(u8, path, ".zig")', 'std.mem.endsWith(u8, path, ".nz") or std.mem.endsWith(u8, path, ".zig")'),
    ],
    "src/Zcu/PerThread.zig": [
        ('!mem.endsWith(u8, import_string, ".zig")', '!mem.endsWith(u8, import_string, ".nz") and !mem.endsWith(u8, import_string, ".zig")'),
        ('!std.mem.endsWith(u8, import_string, ".zig")', '!std.mem.endsWith(u8, import_string, ".nz") and !std.mem.endsWith(u8, import_string, ".zig")'),
    ],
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
    directory.mkdir(exist_ok=True)
    for original in (donor / directory).iterdir():
        rel = original.relative_to(donor)
        key = str(rel)
        if key in changes:
            rel.write_text(adapt(rel, changes[key]))
        elif any(rel in Path(p).parents for p in (*changes, *local)):
            overlay(rel)
        elif not rel.is_symlink():
            rel.symlink_to(local.get(key, original))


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
