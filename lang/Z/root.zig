const std = @import("std");

pub const Ast = @import("Ast.zig");
pub const Tokenizer = @import("tokenizer.zig").Tokenizer;
pub const Token = @import("tokenizer.zig").Token;

pub const AstGen = @import("AstGen.zig");
pub const Zir = @import("Zir.zig");
pub const Sema = @import("vm/Sema.zig");
pub const Type = @import("vm/Type.zig");
pub const Value = @import("vm/Value.zig");
pub const InternPool = @import("vm/InternPool.zig");
pub const Air = @import("vm/Air.zig");
pub const Liveness = Air.Liveness;

test "parse a record and a field access" {
    const allocator = std.testing.allocator;
    var tree = try Ast.parse(allocator,
        \\const Order = struct { price: u64, quantity: u32 };
        \\fn price(order: Order) u64 { return order.price; }
    , .{});
    defer tree.deinit(allocator);
    try std.testing.expectEqual(0, tree.errors.len);
    try std.testing.expectEqual(2, tree.rootDecls().len);
}

test "report missing initializer" {
    const allocator = std.testing.allocator;
    var tree = try Ast.parse(allocator, "const x = ;", .{});
    defer tree.deinit(allocator);
    try std.testing.expect(tree.errors.len > 0);
}

test "generate ZIR from a local AST" {
    const allocator = std.testing.allocator;
    var tree = try Ast.parse(allocator, @embedFile("examples/price.nz"), .{});
    defer tree.deinit(allocator);
    var zir = try AstGen.generate(allocator, tree);
    defer zir.deinit(allocator);
    try std.testing.expect(!zir.hasCompileErrors());
}
