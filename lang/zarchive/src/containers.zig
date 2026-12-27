const std = @import("std");
const rel = @import("rel_ptr.zig");
const str_mod = @import("string.zig");

/// Deterministic 64-bit FNV-1a hash used by `ArchivedHashMap` across all platforms.
pub fn hashKey(comptime K: type, key: K) u64 {
    var h: u64 = 0xcbf29ce484222325;
    hashMix(&h, K, key);
    // Final avalanche mix (Murmur3 fmix64) so both low bits (slot) and high 7 bits (h2 tag) are well distributed.
    h ^= h >> 33;
    h *%= 0xff51afd7ed558ccd;
    h ^= h >> 33;
    h *%= 0xc4ceb9fe1a85ec53;
    h ^= h >> 33;
    return h;
}

fn hashBytes(h: *u64, bytes: []const u8) void {
    for (bytes) |b| {
        h.* ^= b;
        h.* *%= 0x100000001b3;
    }
}

fn hashMix(h: *u64, comptime K: type, key: K) void {
    if (K == str_mod.String) {
        hashBytes(h, key.bytes);
        return;
    }
    switch (@typeInfo(K)) {
        .int => |i| {
            if (i.bits == 8) {
                hashBytes(h, std.mem.asBytes(&key));
            } else {
                const le = std.mem.nativeToLittle(K, key);
                hashBytes(h, std.mem.asBytes(&le));
            }
        },
        .@"enum" => |e| {
            const raw: e.tag_type = @intFromEnum(key);
            hashMix(h, e.tag_type, raw);
        },
        .bool => {
            const b: u8 = @intFromBool(key);
            hashBytes(h, &.{b});
        },
        .pointer => |p| {
            if (p.size == .slice and p.child == u8) {
                hashBytes(h, key);
            } else {
                @compileError("Unsupported HashMap key type: " ++ @typeName(K));
            }
        },
        .array => |a| {
            if (a.child == u8) {
                hashBytes(h, &key);
            } else {
                @compileError("Unsupported HashMap key type: " ++ @typeName(K));
            }
        },
        else => @compileError("Unsupported HashMap key type: " ++ @typeName(K)),
    }
}

/// Compares an archived key `*const ArchK` with a lookup key `query` (native `K` or `[]const u8`).
pub fn archivedKeyEql(comptime K: type, comptime ArchK: type, archived_key: *const ArchK, query: anytype) bool {
    if (K == str_mod.String) {
        const Q = @TypeOf(query);
        const q_bytes: []const u8 = if (Q == str_mod.String) query.bytes else query;
        return std.mem.eql(u8, archived_key.str(), q_bytes);
    }
    return switch (@typeInfo(K)) {
        .int => |i| (if (i.bits == 8) archived_key.* else archived_key.get()) == @as(K, query),
        .@"enum" => archived_key.getUnchecked() == @as(K, query),
        .bool => archived_key.get() == @as(bool, query),
        .pointer => |p| if (p.size == .slice and p.child == u8)
            std.mem.eql(u8, archived_key.slice(), query)
        else
            @compileError("Unsupported key type"),
        .array => |a| if (a.child == u8)
            std.mem.eql(u8, archived_key, &@as(K, query))
        else
            @compileError("Unsupported key type"),
        else => @compileError("Unsupported key type"),
    };
}

/// Ordering comparison between two native keys (used when building `OrderedMap`).
pub fn compareNativeKeys(comptime K: type, a: K, b: K) std.math.Order {
    if (K == str_mod.String) {
        return std.mem.order(u8, a.bytes, b.bytes);
    }
    return switch (@typeInfo(K)) {
        .int => std.math.order(a, b),
        .@"enum" => std.math.order(@intFromEnum(a), @intFromEnum(b)),
        .pointer => |p| if (p.size == .slice and p.child == u8)
            std.mem.order(u8, a, b)
        else
            @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
        .array => |arr| if (arr.child == u8)
            std.mem.order(u8, &a, &b)
        else
            @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
        else => @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
    };
}

/// Ordering comparison between an archived key `*const ArchK` and a native lookup query.
pub fn compareArchivedKey(comptime K: type, comptime ArchK: type, archived_key: *const ArchK, query: anytype) std.math.Order {
    if (K == str_mod.String) {
        const Q = @TypeOf(query);
        const q_bytes: []const u8 = if (Q == str_mod.String) query.bytes else query;
        return std.mem.order(u8, archived_key.str(), q_bytes);
    }
    return switch (@typeInfo(K)) {
        .int => |i| std.math.order(if (i.bits == 8) archived_key.* else archived_key.get(), @as(K, query)),
        .@"enum" => std.math.order(@intFromEnum(archived_key.getUnchecked()), @intFromEnum(@as(K, query))),
        .pointer => |p| if (p.size == .slice and p.child == u8)
            std.mem.order(u8, archived_key.slice(), query)
        else
            @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
        .array => |arr| if (arr.child == u8)
            std.mem.order(u8, archived_key, &@as(K, query))
        else
            @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
        else => @compileError("Unsupported OrderedMap key type: " ++ @typeName(K)),
    };
}

/// Key-value pair used to construct `HashMap(K, V)` and `OrderedMap(K, V)`.
pub fn Entry(comptime K: type, comptime V: type) type {
    return struct {
        key: K,
        value: V,
    };
}

/// Native input wrapper for an O(1) zero-copy `ArchivedHashMap(K, V)`.
pub fn HashMap(comptime K: type, comptime V: type) type {
    return struct {
        pub const zarchive_kind = .hash_map;
        pub const Key = K;
        pub const Value = V;
        pub const KV = Entry(K, V);

        entries: []const KV,

        pub inline fn fromSlice(items: []const KV) @This() {
            return .{ .entries = items };
        }
    };
}

/// Native input wrapper for a sorted O(log N) zero-copy `ArchivedOrderedMap(K, V)`
/// (range-queryable alternative to `rkyv`'s `ArchivedBTreeMap`).
pub fn OrderedMap(comptime K: type, comptime V: type) type {
    return struct {
        pub const zarchive_kind = .ordered_map;
        pub const Key = K;
        pub const Value = V;
        pub const KV = Entry(K, V);

        entries: []const KV,

        pub inline fn fromSlice(items: []const KV) @This() {
            return .{ .entries = items };
        }
    };
}

/// Computes Swiss-style control byte (high bit 1 = occupied, low 7 bits = h2 hash fingerprint).
pub inline fn ctrlTag(hash: u64) u8 {
    return @as(u8, @intCast((hash >> 57) & 0x7F)) | 0x80;
}

/// Computes power-of-two slot capacity for `n` items (load factor <= 0.5 for fast probing).
pub fn hashMapCapacity(n: usize) usize {
    if (n == 0) return 0;
    const min_cap = n * 2;
    return std.math.ceilPowerOfTwo(usize, @max(min_cap, 4)) catch unreachable;
}

/// Zero-copy O(1) Swiss-style open-addressing hash map stored directly inside an archive buffer.
///
/// Layout (16 bytes, align 4):
/// - `ctrl`: `RelPtr(u8)` -> `[cap]u8` control bytes (`0x00` = empty, `0x80 | h2` = occupied)
/// - `entries`: `RelPtr(ArchivedEntry)` -> `[cap]ArchivedEntry`
/// - `cap`: `Le(u32)` (0 or power of two)
/// - `len`: `Le(u32)` (number of occupied entries)
pub fn ArchivedHashMap(comptime K: type, comptime ArchK: type, comptime ArchV: type) type {
    const ArchivedEntry = extern struct {
        key: ArchK,
        value: ArchV,
    };

    return extern struct {
        ctrl: rel.RelPtr(u8),
        entries: rel.RelPtr(ArchivedEntry),
        cap: rel.Le(u32),
        len: rel.Le(u32),

        const Self = @This();
        pub const Key = K;
        pub const ArchivedKey = ArchK;
        pub const ArchivedValue = ArchV;
        pub const SlotEntry = ArchivedEntry;

        pub inline fn count(self: *const Self) usize {
            return @intCast(self.len.get());
        }

        pub inline fn capacity(self: *const Self) usize {
            return @intCast(self.cap.get());
        }

        pub inline fn isEmpty(self: *const Self) bool {
            return self.len.get() == 0;
        }

        pub inline fn ctrlSlice(self: *const Self) []const u8 {
            const c = self.capacity();
            if (c == 0) return &.{};
            return self.ctrl.resolveMany()[0..c];
        }

        pub inline fn entriesSlice(self: *const Self) []const ArchivedEntry {
            const c = self.capacity();
            if (c == 0) return &.{};
            return self.entries.resolveMany()[0..c];
        }

        /// O(1) zero-copy lookup. Accepts native key `K` (or `[]const u8` when `K == String`).
        pub fn get(self: *const Self, query: anytype) ?*const ArchV {
            const c = self.capacity();
            if (c == 0) return null;

            const normalized: K = normalizeQuery(K, query);
            const h = hashKey(K, normalized);
            const tag = ctrlTag(h);
            const mask = c - 1;
            const ctrls = self.ctrl.resolveMany();
            const ents = self.entries.resolveMany();

            var idx: usize = @as(usize, @truncate(h)) & mask;
            var probed: usize = 0;
            while (probed < c) : (probed += 1) {
                const cb = ctrls[idx];
                if (cb == 0) return null;
                if (cb == tag) {
                    if (archivedKeyEql(K, ArchK, &ents[idx].key, query)) {
                        return &ents[idx].value;
                    }
                }
                idx = (idx + 1) & mask;
            }
            return null;
        }

        pub inline fn contains(self: *const Self, query: anytype) bool {
            return self.get(query) != null;
        }

        pub const Iterator = struct {
            ctrls: []const u8,
            ents: []const ArchivedEntry,
            idx: usize,

            pub fn next(it: *Iterator) ?*const ArchivedEntry {
                while (it.idx < it.ctrls.len) {
                    const i = it.idx;
                    it.idx += 1;
                    if ((it.ctrls[i] & 0x80) != 0) {
                        return &it.ents[i];
                    }
                }
                return null;
            }
        };

        pub fn iterator(self: *const Self) Iterator {
            return .{
                .ctrls = self.ctrlSlice(),
                .ents = self.entriesSlice(),
                .idx = 0,
            };
        }
    };
}

/// Zero-copy O(log N) sorted map stored as a contiguous sorted array of entries.
/// Supports `get`, `lowerBound`, `upperBound`, `range` (returning a zero-copy slice!),
/// `min`, `max`, and sorted iteration with zero node-pointer overhead.
pub fn ArchivedOrderedMap(comptime K: type, comptime ArchK: type, comptime ArchV: type) type {
    const ArchivedEntry = extern struct {
        key: ArchK,
        value: ArchV,
    };

    return extern struct {
        entries: rel.ArchivedSlice(ArchivedEntry),

        const Self = @This();
        pub const Key = K;
        pub const ArchivedKey = ArchK;
        pub const ArchivedValue = ArchV;
        pub const SlotEntry = ArchivedEntry;

        pub inline fn count(self: *const Self) usize {
            return self.entries.lenNative();
        }

        pub inline fn isEmpty(self: *const Self) bool {
            return self.entries.isEmpty();
        }

        pub inline fn items(self: *const Self) []const ArchivedEntry {
            return self.entries.slice();
        }

        pub inline fn min(self: *const Self) ?*const ArchivedEntry {
            const s = self.items();
            return if (s.len == 0) null else &s[0];
        }

        pub inline fn max(self: *const Self) ?*const ArchivedEntry {
            const s = self.items();
            return if (s.len == 0) null else &s[s.len - 1];
        }

        /// Returns index of the first entry with `entry.key >= query`.
        pub fn lowerBound(self: *const Self, query: anytype) usize {
            const s = self.items();
            var lo: usize = 0;
            var hi: usize = s.len;
            while (lo < hi) {
                const mid = lo + (hi - lo) / 2;
                if (compareArchivedKey(K, ArchK, &s[mid].key, query) == .lt) {
                    lo = mid + 1;
                } else {
                    hi = mid;
                }
            }
            return lo;
        }

        /// Returns index of the first entry with `entry.key > query`.
        pub fn upperBound(self: *const Self, query: anytype) usize {
            const s = self.items();
            var lo: usize = 0;
            var hi: usize = s.len;
            while (lo < hi) {
                const mid = lo + (hi - lo) / 2;
                if (compareArchivedKey(K, ArchK, &s[mid].key, query) != .gt) {
                    lo = mid + 1;
                } else {
                    hi = mid;
                }
            }
            return lo;
        }

        /// O(log N) binary search lookup.
        pub fn get(self: *const Self, query: anytype) ?*const ArchV {
            const s = self.items();
            const idx = self.lowerBound(query);
            if (idx < s.len and compareArchivedKey(K, ArchK, &s[idx].key, query) == .eq) {
                return &s[idx].value;
            }
            return null;
        }

        pub inline fn contains(self: *const Self, query: anytype) bool {
            return self.get(query) != null;
        }

        /// Zero-copy inclusive range slice `[min_key, max_key]`.
        pub fn range(self: *const Self, min_key: anytype, max_key: anytype) []const ArchivedEntry {
            const s = self.items();
            const lo = self.lowerBound(min_key);
            const hi = self.upperBound(max_key);
            if (lo >= hi) return &.{};
            return s[lo..hi];
        }
    };
}

fn normalizeQuery(comptime K: type, query: anytype) K {
    if (K == str_mod.String) {
        const Q = @TypeOf(query);
        if (Q == str_mod.String) return query;
        return str_mod.String.from(query);
    }
    return @as(K, query);
}
