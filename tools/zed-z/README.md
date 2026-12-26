# Z for Zed

In Zed, open Extensions, click **Install Dev Extension** and select
`tools/zed-z`. Open a Native Z (`.nz`), Script Z (`.sz`) or Contract Z (`.cz`)
file. The language selector should show **Z**.

The extension provides highlighting, brackets, indentation, outlines and
text objects. It uses the current Zig-compatible syntax of Z.

The language configuration and queries are adapted from
[zed-extensions/zig](https://github.com/zed-extensions/zig/tree/996432e66cb5bb2eed5a30ad2afaaa90349a3817)
under the [Apache License 2.0](LICENSE). The original sources are in
[`../zed-zig`](../zed-zig). Zed fetches the grammar revision pinned in
`extension.toml`. Its source is also available in [`../tree-sitter-zig`](../tree-sitter-zig).
