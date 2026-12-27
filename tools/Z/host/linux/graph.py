"""Expose Script Z packages to the donor's build graph inside the Z cache."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap


def main(compiler, runtime, directory, *args):
    host = Path(compiler).parent
    tools = Path(__file__).resolve().parent
    root = tools.parents[3]
    project = Path(directory).resolve()
    relative = project.relative_to(root)
    packages = {}
    directories = set()

    def collect(src):
        if src in packages:
            return
        description = subprocess.check_output([
            host / "driver", compiler, runtime, tools, "describe", src,
        ])
        data = packages[src] = json.loads(description)
        directories.add(src)
        directories.update(src.parents)
        for dep in data["package"].get("dependencies", {}).values():
            if "path" in dep:
                path = (src / dep["path"]).resolve()
                if path.is_relative_to(root / "platform") and (path / "build.sz").is_file():
                    collect(path)

    collect(project)
    # Keep relative package paths valid, including nested Converged projects.
    with tempfile.TemporaryDirectory(dir=host, prefix="graph-") as tmp:
        workspace = Path(tmp)

        def mirror(src):
            dest = workspace / src.relative_to(root)
            dest.mkdir(exist_ok=True)
            data = packages.get(src)
            if data:
                (dest / "build.zig.zon").write_text(data["manifest"] + "\n")
                if data["native"]:
                    (dest / "build.zig").write_text(textwrap.dedent(data["native"]))
            for child in src.iterdir():
                if child.name in {".git", ".zig-cache", "zig-out", "zig-pkg"}:
                    continue
                if data and child.name in {"build.zig", "build.zig.zon", "build.nz"}:
                    continue
                if child in directories:
                    mirror(child)
                else:
                    (dest / child.name).symlink_to(child)

        mirror(root)
        result = subprocess.run([
            compiler, "build", "--prefix", project / "zig-out",
            "--cache-dir", project / ".zig-cache" / "z", *args,
        ], cwd=workspace / relative)
        return result.returncode


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
