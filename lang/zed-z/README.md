# Z for Zed

On Linux with Zig installed, run `tools/zed-z/install.sh` from the repository
root. It builds the [local grammar](../tree-sitter-z) as WebAssembly and
links this directory into Zed's installed extensions. Run it again after
regenerating the parser.

Open a Native Z (`.nz`), Script Z (`.sz`) or Contract Z (`.cz`) file. The
language selector should show **Z**. The extension provides highlighting,
brackets, indentation, outlines and text objects.

The language configuration and queries are adapted from
[zed-extensions/zig](https://github.com/zed-extensions/zig/tree/996432e66cb5bb2eed5a30ad2afaaa90349a3817)
under the [Apache License 2.0](LICENSE).
