const std = @import("std");
const arch = @import("archive.zig");

/// Full deserialization from a validated `*const Archived(T)` back into an owned native `T`.
/// Recommended to pass an `ArenaAllocator` when deserializing graphs with slices/pointers.
pub fn deserialize(
    comptime T: type,
    allocator: std.mem.Allocator,
    archived: *const arch.Archived(T),
) std.mem.Allocator.Error!T {
    return switch (@typeInfo(T)) {
        .void => {},
        .bool => archived.get(),
        .int => |i| if (i.bits == 8) archived.* else archived.get(),
        .float => archived.get(),
        .@"enum" => archived.getUnchecked(),
        .array => |a| blk: {
            var out: T = undefined;
            for (0..a.len) |i| {
                out[i] = try deserialize(a.child, allocator, &archived[i]);
            }
            break :blk out;
        },
        .optional => |o| blk: {
            if (archived.get()) |inner| {
                break :blk try deserialize(o.child, allocator, inner);
            }
            break :blk null;
        },
        .pointer => |p| switch (p.size) {
            .one => blk: {
                const ptr = try allocator.create(p.child);
                ptr.* = try deserialize(p.child, allocator, archived.get());
                break :blk ptr;
            },
            .slice => blk: {
                const src = archived.slice();
                if (p.child == u8) {
                    const copy = try allocator.dupe(u8, src);
                    break :blk copy;
                }
                const out = try allocator.alloc(p.child, src.len);
                for (src, 0..) |*elem, i| {
                    out[i] = try deserialize(p.child, allocator, elem);
                }
                break :blk out;
            },
            else => @compileError("Unsupported pointer kind in deserialize"),
        },
        .@"struct" => blk: {
            switch (comptime arch.specialKind(T)) {
                .string => {
                    const copy = try allocator.dupe(u8, archived.str());
                    break :blk T.from(copy);
                },
                .hash_map => {
                    const out = try allocator.alloc(T.KV, archived.count());
                    var it = archived.iterator();
                    var i: usize = 0;
                    while (it.next()) |entry| : (i += 1) {
                        out[i] = .{
                            .key = try deserialize(T.Key, allocator, &entry.key),
                            .value = try deserialize(T.Value, allocator, &entry.value),
                        };
                    }
                    break :blk T.fromSlice(out);
                },
                .ordered_map => {
                    const src = archived.items();
                    const out = try allocator.alloc(T.KV, src.len);
                    for (src, 0..) |*entry, i| {
                        out[i] = .{
                            .key = try deserialize(T.Key, allocator, &entry.key),
                            .value = try deserialize(T.Value, allocator, &entry.value),
                        };
                    }
                    break :blk T.fromSlice(out);
                },
                .none => {},
            }
            var out: T = undefined;
            const fields = comptime arch.orderedStructFields(T);
            inline for (fields) |f| {
                @field(out, f.name) = try deserialize(f.type, allocator, &@field(archived, f.name));
            }
            break :blk out;
        },
        .@"union" => |u| blk: {
            const Tag = u.tag_type orelse @compileError("Untagged union not supported");
            const active = archived.activeTag();
            inline for (u.field_names, u.field_types) |fname, ft| {
                if (active == @field(Tag, fname)) {
                    if (ft == void) {
                        break :blk @unionInit(T, fname, {});
                    }
                    const payload = try deserialize(ft, allocator, &@field(archived.payload, fname));
                    break :blk @unionInit(T, fname, payload);
                }
            }
            unreachable;
        },
        else => @compileError("Unsupported type in deserialize: " ++ @typeName(T)),
    };
}
