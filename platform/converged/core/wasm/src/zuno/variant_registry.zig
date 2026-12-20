const std = @import("std");

pub const VariantType = enum {
    pseudo,
    media,
    data,
};

pub const VariantDef = struct {
    type: VariantType,
    value: []const u8,
};

pub fn lookup(name: []const u8) ?VariantDef {
    if (std.mem.eql(u8, name, "hover")) return .{ .type = .pseudo, .value = ":hover" };
    if (std.mem.eql(u8, name, "active")) return .{ .type = .pseudo, .value = ":active" };
    if (std.mem.eql(u8, name, "focus")) return .{ .type = .pseudo, .value = ":focus" };
    if (std.mem.eql(u8, name, "focus-visible")) return .{ .type = .pseudo, .value = ":focus-visible" };
    if (std.mem.eql(u8, name, "disabled")) return .{ .type = .pseudo, .value = ":disabled" };
    if (std.mem.eql(u8, name, "sm")) return .{ .type = .media, .value = "(min-width: 640px)" };
    if (std.mem.eql(u8, name, "md")) return .{ .type = .media, .value = "(min-width: 768px)" };
    if (std.mem.eql(u8, name, "lg")) return .{ .type = .media, .value = "(min-width: 1024px)" };
    if (std.mem.eql(u8, name, "xl")) return .{ .type = .media, .value = "(min-width: 1280px)" };
    if (std.mem.eql(u8, name, "2xl")) return .{ .type = .media, .value = "(min-width: 1536px)" };
    if (std.mem.eql(u8, name, "print")) return .{ .type = .media, .value = "print" };
    if (std.mem.eql(u8, name, "actor-open")) return .{ .type = .data, .value = "[data-actor-open=\"true\"]" };
    if (std.mem.eql(u8, name, "actor-disabled")) return .{ .type = .data, .value = "[data-actor-disabled=\"true\"]" };
    return null;
}

const testing = std.testing;

test "lookup returns pseudo" {
    const def = lookup("hover").?;
    try testing.expectEqual(VariantType.pseudo, def.type);
    try testing.expectEqualStrings(":hover", def.value);
}
