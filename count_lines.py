#!/usr/bin/env python3
"""Print source line counts for a directory as a compact tree."""

from __future__ import annotations

import argparse
from pathlib import Path


SOURCE_SUFFIXES = {
    ".c", ".cc", ".cpp", ".cs", ".css", ".go", ".h", ".hpp", ".html",
    ".java", ".js", ".json", ".jsx", ".lean", ".lua", ".php",
    ".py", ".rb", ".rs", ".sh", ".sql", ".swift", ".toml", ".ts",
    ".tsx", ".xml", ".yaml", ".yml", ".zig",
}
IGNORED_DIRS = {
    ".git", ".hg", ".svn", ".zig-cache", "zig-cache", "zig-out",
    "node_modules", "__pycache__", "target", "build", "dist",
}


def format_count(value: int) -> str:
    """Format counts with k/M suffixes (for example, 10k)."""
    if value < 1_000:
        return str(value)
    if value < 1_000_000:
        return f"{value / 1_000:.0f}k"
    return f"{value / 1_000_000:.1f}M"


def count_file(path: Path) -> int:
    try:
        with path.open("r", encoding="utf-8", errors="ignore") as source:
            return sum(1 for _ in source)
    except OSError:
        return 0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", type=Path, default=Path.cwd(), help="directory to scan (default: current directory)")
    args = parser.parse_args()
    root = args.path.resolve()
    if not root.is_dir():
        parser.error(f"not a directory: {root}")

    directories = [root]
    for directory in sorted((p for p in root.rglob("*") if p.is_dir()), key=lambda p: len(p.parts)):
        if any(part in IGNORED_DIRS for part in directory.relative_to(root).parts):
            continue
        directories.append(directory)

    totals = {directory: 0 for directory in directories}
    for path in root.rglob("*"):
        relative = path.relative_to(root)
        if any(part in IGNORED_DIRS for part in relative.parts[:-1]):
            continue
        if path.is_file() and path.suffix.lower() in SOURCE_SUFFIXES:
            totals[path.parent] = totals.get(path.parent, 0) + count_file(path)

    for directory in sorted(totals, key=lambda p: len(p.parts), reverse=True):
        if directory != root:
            totals[directory.parent] = totals.get(directory.parent, 0) + totals[directory]

    print(f"{root.name or root}: {format_count(totals[root])}")
    children: dict[Path, list[Path]] = {}
    for directory in directories:
        if directory != root:
            children.setdefault(directory.parent, []).append(directory)

    def print_tree(parent: Path, prefix: str = "") -> None:
        siblings = sorted(children.get(parent, []), key=lambda p: p.name.lower())
        for index, directory in enumerate(siblings):
            last = index == len(siblings) - 1
            print(f"{prefix}{'└── ' if last else '├── '}{directory.name}: {format_count(totals[directory])}")
            print_tree(directory, prefix + ("    " if last else "│   "))

    print_tree(root)


if __name__ == "__main__":
    main()
