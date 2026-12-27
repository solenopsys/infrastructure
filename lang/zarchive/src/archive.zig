const std = @import("std");
const rel = @import("rel_ptr.zig");
const str_mod = @import("string.zig");
const cont = @import("containers.zig");

pub const ZArchiveKind = enum {
    none,
    string,
    hash_map,
    ordered_map,
};

pub fn specialKind(comptime T: type) ZArchiveKind {
    return switch (@typeInfo(T)) {
        .@"struct" => if (@hasDecl(T, "zarchive_kind")) switch (T.zarchive_kind) {
            .string => .string,
            .hash_map => .hash_map,
            .ordered_map => .ordered_map,
            else => .none,
        } else .none,
        else => .none,
    };
}

pub const HashMapResolver = struct {
    ctrl_pos: usize,
    entries_pos: usize,
    cap: u32,
    len: u32,
};

pub const OrderedMapResolver = struct {
    entries_pos: usize,
    len: u32,
};

/// Returns true if struct `T` declares `pub const schema`.
pub fn hasSchema(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => @hasDecl(T, "schema"),
        else => false,
    };
}

/// Returns the declared schema version for `T`, or 0 if none is declared.
pub fn schemaVersion(comptime T: type) u32 {
    if (!hasSchema(T)) return 0;
    const S = @TypeOf(T.schema);
    if (@hasField(S, "version")) {
        return @as(u32, T.schema.version);
    }
    return 0;
}

pub const FieldDesc = struct {
    name: [:0]const u8,
    type: type,
};

/// Returns struct fields ordered by `schema.fields.<name>.ordinal` when `pub const schema`
/// specifies field ordinals, or in declaration order otherwise.
pub fn orderedStructFields(comptime T: type) []const FieldDesc {
    return comptime blk: {
        const s = @typeInfo(T).@"struct";
        const len = s.field_names.len;

        if (!hasSchema(T) or !@hasField(@TypeOf(T.schema), "fields")) {
            var plain: [len]FieldDesc = undefined;
            for (0..len) |i| {
                plain[i] = .{ .name = s.field_names[i], .type = s.field_types[i] };
            }
            const final_plain = plain;
            break :blk &final_plain;
        }

        const schema_fields = T.schema.fields;
        var indexed: [len]struct {
            ordinal: usize,
            field: FieldDesc,
        } = undefined;

        for (0..len) |i| {
            const fname = s.field_names[i];
            if (!@hasField(@TypeOf(schema_fields), fname)) {
                @compileError("Field '" ++ fname ++ "' of " ++ @typeName(T) ++ " is missing from schema.fields");
            }
            const meta = @field(schema_fields, fname);
            const ord: usize = if (@typeInfo(@TypeOf(meta)) == .@"struct" and @hasField(@TypeOf(meta), "ordinal"))
                meta.ordinal
            else
                @as(usize, meta);
            indexed[i] = .{
                .ordinal = ord,
                .field = .{ .name = fname, .type = s.field_types[i] },
            };
        }

        // Insertion sort by ordinal + uniqueness check
        for (1..len) |i| {
            const key = indexed[i];
            var j = i;
            while (j > 0 and indexed[j - 1].ordinal > key.ordinal) : (j -= 1) {
                indexed[j] = indexed[j - 1];
            }
            indexed[j] = key;
        }
        for (1..len) |i| {
            if (indexed[i].ordinal == indexed[i - 1].ordinal) {
                @compileError("Duplicate schema ordinal in " ++ @typeName(T));
            }
        }

        var result: [len]FieldDesc = undefined;
        for (indexed, 0..) |item, i| {
            result[i] = item.field;
        }
        const final = result;
        break :blk &final;
    };
}

/// Generates the archived extern-ABI representation of tagged union `U`.
pub fn ArchivedUnion(comptime U: type) type {
    const info = @typeInfo(U).@"union";
    const Tag = info.tag_type orelse @compileError("Archived only supports tagged unions (union(enum)), got " ++ @typeName(U));
    const TagInt = @typeInfo(Tag).@"enum".tag_type;
    const WireInt = rel.ExternInt(TagInt);
    const StoredTag = if (@sizeOf(WireInt) == 1) WireInt else rel.Le(WireInt);

    const PayloadUnion = comptime blk: {
        var non_void_count: usize = 0;
        for (info.field_types) |ft| {
            if (ft != void) non_void_count += 1;
        }
        if (non_void_count == 0) break :blk u8;

        var names: [non_void_count][]const u8 = undefined;
        var types: [non_void_count]type = undefined;
        var idx: usize = 0;
        for (info.field_names, info.field_types) |fn_name, ft| {
            if (ft != void) {
                names[idx] = fn_name;
                types[idx] = Archived(ft);
                idx += 1;
            }
        }
        break :blk @Union(.@"extern", null, &names, &types, &@splat(.{}));
    };

    return extern struct {
        tag: StoredTag,
        payload: PayloadUnion,

        const Self = @This();
        pub const Native = U;
        pub const TagType = Tag;
        pub const WireTagInt = WireInt;

        pub inline fn rawTagInt(self: *const Self) WireInt {
            return if (@sizeOf(WireInt) == 1) self.tag else self.tag.get();
        }

        pub inline fn activeTag(self: *const Self) Tag {
            return @enumFromInt(@as(TagInt, @intCast(self.rawTagInt())));
        }

        pub fn isValidTag(self: *const Self) bool {
            const val = self.rawTagInt();
            inline for (@typeInfo(Tag).@"enum".field_values) |fv| {
                if (val == fv) return true;
            }
            return false;
        }

        /// Returns a pointer to the archived payload if `tag` is active, or null otherwise.
        pub inline fn as(self: *const Self, comptime tag: Tag) ?*const Archived(@FieldType(U, @tagName(tag))) {
            if (self.activeTag() != tag) return null;
            const FieldT = @FieldType(U, @tagName(tag));
            if (FieldT == void) return &{};
            return &@field(self.payload, @tagName(tag));
        }
    };
}

/// Comptime type transformer: maps any supported Zig type `T` to its
/// portable, C-ABI, zero-copy archived representation `Archived(T)`.
pub fn Archived(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .void => void,
        .bool => rel.ArchivedBool,
        .int => |i| blk: {
            if (i.bits == 8) break :blk T;
            if (i.bits == 16 or i.bits == 32 or i.bits == 64 or i.bits == 128) {
                break :blk rel.Le(T);
            }
            @compileError("Unsupported integer bit width in Archived: " ++ @typeName(T));
        },
        .float => |f| blk: {
            if (f.bits == 32 or f.bits == 64) break :blk rel.Le(T);
            @compileError("Unsupported float bit width in Archived: " ++ @typeName(T));
        },
        .@"enum" => rel.ArchivedEnum(T),
        .array => |a| [a.len]Archived(a.child),
        .optional => |o| rel.ArchivedOption(Archived(o.child)),
        .pointer => |p| switch (p.size) {
            .slice => rel.ArchivedSlice(Archived(p.child)),
            .one => rel.ArchivedBox(Archived(p.child)),
            else => @compileError("Unsupported pointer kind in Archived: " ++ @typeName(T)),
        },
        .@"struct" => blk: {
            switch (specialKind(T)) {
                .string => break :blk str_mod.ArchivedString,
                .hash_map => break :blk cont.ArchivedHashMap(T.Key, Archived(T.Key), Archived(T.Value)),
                .ordered_map => break :blk cont.ArchivedOrderedMap(T.Key, Archived(T.Key), Archived(T.Value)),
                .none => {},
            }
            const fields = orderedStructFields(T);
            var names: [fields.len][]const u8 = undefined;
            var types: [fields.len]type = undefined;
            for (fields, 0..) |f, i| {
                names[i] = f.name;
                types[i] = Archived(f.type);
            }
            break :blk @Struct(.@"extern", null, &names, &types, &@splat(.{}));
        },
        .@"union" => ArchivedUnion(T),
        else => @compileError("Unsupported type in Archived: " ++ @typeName(T)),
    };
}

/// Comptime-generated resolver type that carries child buffer offsets
/// from Phase 1 (`serializeChildren`) to Phase 2 (`resolveInto`).
pub fn Resolver(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .void, .bool, .int, .float, .@"enum" => void,
        .pointer => |p| switch (p.size) {
            .slice => usize,
            .one => usize,
            else => @compileError("Unsupported pointer kind in Resolver: " ++ @typeName(T)),
        },
        .optional => |o| if (Resolver(o.child) == void) void else ?Resolver(o.child),
        .array => |a| if (Resolver(a.child) == void) void else [a.len]Resolver(a.child),
        .@"struct" => blk: {
            switch (specialKind(T)) {
                .string => break :blk usize,
                .hash_map => break :blk HashMapResolver,
                .ordered_map => break :blk OrderedMapResolver,
                .none => {},
            }
            const fields = orderedStructFields(T);
            var names: [fields.len][]const u8 = undefined;
            var types: [fields.len]type = undefined;
            var any_non_void = false;
            for (fields, 0..) |f, i| {
                const R = Resolver(f.type);
                names[i] = f.name;
                types[i] = R;
                if (R != void) any_non_void = true;
            }
            if (!any_non_void) break :blk void;
            break :blk @Struct(.auto, null, &names, &types, &@splat(.{}));
        },
        .@"union" => |u| blk: {
            const Tag = u.tag_type orelse @compileError("Untagged union not supported");
            var names: [u.field_names.len][]const u8 = undefined;
            var types: [u.field_names.len]type = undefined;
            var any_non_void = false;
            for (u.field_names, u.field_types, 0..) |fname, ft, i| {
                const R = Resolver(ft);
                names[i] = fname;
                types[i] = R;
                if (R != void) any_non_void = true;
            }
            if (!any_non_void) break :blk void;
            break :blk @Union(.auto, Tag, &names, &types, &@splat(.{}));
        },
        else => @compileError("Unsupported type in Resolver: " ++ @typeName(T)),
    };
}

/// Computes a deterministic 64-bit FNV-1a schema fingerprint at compile time.
/// Captures type structure, field names, field order (respecting `schema.fields`),
/// and `schema.version` so incompatible archives are rejected cleanly.
pub fn schemaHash(comptime T: type) u64 {
    return comptime blk: {
        @setEvalBranchQuota(100_000);
        var h: u64 = 0xcbf29ce484222325;
        hashType(&h, T);
        break :blk h;
    };
}

fn fnvMix(h: *u64, bytes: []const u8) void {
    for (bytes) |b| {
        h.* ^= b;
        h.* *%= 0x100000001b3;
    }
}

fn fnvMixInt(h: *u64, val: u64) void {
    const le = std.mem.nativeToLittle(u64, val);
    fnvMix(h, std.mem.asBytes(&le));
}

fn hashType(h: *u64, comptime T: type) void {
    switch (@typeInfo(T)) {
        .void => fnvMix(h, "void"),
        .bool => fnvMix(h, "bool"),
        .int => |i| {
            fnvMix(h, if (i.signedness == .signed) "i" else "u");
            fnvMixInt(h, i.bits);
        },
        .float => |f| {
            fnvMix(h, "f");
            fnvMixInt(h, f.bits);
        },
        .@"enum" => |e| {
            fnvMix(h, "enum:");
            hashType(h, e.tag_type);
            for (e.field_names, e.field_values) |fname, fval| {
                fnvMix(h, fname);
                fnvMixInt(h, @bitCast(@as(i64, @intCast(fval))));
            }
        },
        .array => |a| {
            fnvMix(h, "arr:");
            fnvMixInt(h, a.len);
            hashType(h, a.child);
        },
        .optional => |o| {
            fnvMix(h, "opt:");
            hashType(h, o.child);
        },
        .pointer => |p| switch (p.size) {
            .slice => {
                fnvMix(h, "slice:");
                hashType(h, p.child);
            },
            .one => {
                fnvMix(h, "box:");
                hashType(h, p.child);
            },
            else => @compileError("Unsupported pointer in schemaHash"),
        },
        .@"struct" => {
            switch (specialKind(T)) {
                .string => {
                    fnvMix(h, "zstring");
                    return;
                },
                .hash_map => {
                    fnvMix(h, "zhashmap:");
                    hashType(h, T.Key);
                    fnvMix(h, "->");
                    hashType(h, T.Value);
                    return;
                },
                .ordered_map => {
                    fnvMix(h, "zorderedmap:");
                    hashType(h, T.Key);
                    fnvMix(h, "->");
                    hashType(h, T.Value);
                    return;
                },
                .none => {},
            }
            fnvMix(h, "struct:");
            fnvMixInt(h, schemaVersion(T));
            const fields = orderedStructFields(T);
            fnvMixInt(h, fields.len);
            for (fields) |f| {
                fnvMix(h, f.name);
                fnvMix(h, ":");
                hashType(h, f.type);
            }
        },
        .@"union" => |u| {
            fnvMix(h, "union:");
            fnvMixInt(h, u.field_names.len);
            for (u.field_names, u.field_types) |fname, ft| {
                fnvMix(h, fname);
                fnvMix(h, ":");
                hashType(h, ft);
            }
        },
        else => @compileError("Unsupported type in schemaHash"),
    }
}
