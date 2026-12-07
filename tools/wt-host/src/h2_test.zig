// Standalone H2 test root. Keeping it under src lets the H2 modules import
// shared HTTP semantics without widening the Zig module root.
test {
    _ = @import("wt-core").h2_root;
}
