# Tree-sitter for Z

The grammars cover Native Z (`.nz`), Assembly Z (`.az`), Script Z (`.sz`),
UI Script Z (`.xz`) and Contract Z (`.cz`). Run `npm ci` and `npm test` here
to test all five dialects.

[Assembly Z](az/grammar.js) inherits function signatures, types and operand
constraints from Native Z. Run `npm run generate:az` to generate its local
parser with Tree-sitter ABI 14. The generated files under `az/src/` are
ignored. See the [Zed installer](../zed-z/README.md) for editor integration.

## Upstream Zig grammar

[![CI][ci]](https://github.com/tree-sitter-grammars/tree-sitter-zig/actions/workflows/ci.yml)
[![discord][discord]](https://discord.gg/w7nTvsVJhm)
[![matrix][matrix]](https://matrix.to/#/#tree-sitter-chat:matrix.org)
[![crates][crates]](https://crates.io/crates/tree-sitter-zig)
[![npm][npm]](https://www.npmjs.com/package/@tree-sitter-grammars/tree-sitter-zig)
[![pypi][pypi]](https://pypi.org/project/tree-sitter-zig)

Zig grammar for [tree-sitter](https://github.com/tree-sitter/tree-sitter).

## References

- [Zig Grammar](https://github.com/ziglang/zig-spec/blob/master/grammar/grammar.y)

[ci]: https://img.shields.io/github/actions/workflow/status/tree-sitter-grammars/tree-sitter-zig/ci.yml?logo=github&label=CI
[discord]: https://img.shields.io/discord/1063097320771698699?logo=discord&label=discord
[matrix]: https://img.shields.io/matrix/tree-sitter-chat%3Amatrix.org?logo=matrix&label=matrix
[npm]: https://img.shields.io/npm/v/@tree-sitter-grammars/tree-sitter-zig?logo=npm
[crates]: https://img.shields.io/crates/v/tree-sitter-zig?logo=rust
[pypi]: https://img.shields.io/pypi/v/tree-sitter-zig?logo=pypi&logoColor=ffd242
