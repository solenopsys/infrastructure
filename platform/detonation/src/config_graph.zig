//! Named configuration roots and immutable, content-addressed JSON nodes in Behemoth.
const std = @import("std");
const KV = @import("behemoth").KV;
const Allocator = std.mem.Allocator;
pub const Hash = [32]u8;
pub const root_prefix = "config/root/";
const node_prefix = "config/node/";
const Kind = enum(u8) { scalar = 1, object, array };

pub fn isReserved(key: []const u8) bool {
    return std.mem.startsWith(u8, key, root_prefix) or std.mem.startsWith(u8, key, node_prefix);
}

fn nodeKey(hash: Hash) [node_prefix.len + @sizeOf(Hash)]u8 {
    return node_prefix.* ++ hash;
}

/// Publish the entire graph and its named root as one Behemoth snapshot.
pub fn publish(kv: *KV, allocator: Allocator, key: []const u8, json: []const u8) !void {
    if (!std.mem.startsWith(u8, key, root_prefix) or key.len == root_prefix.len or json.len > 4096)
        return error.InvalidConfiguration;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    var builder: Builder = .{ .allocator = arena.allocator() };
    const parsed = std.json.parseFromSliceLeaky(std.json.Value, builder.allocator, json, .{ .parse_numbers = false }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidConfiguration,
    };
    const hash = try builder.build(parsed, 0);
    try builder.entries.append(builder.allocator, .{ .key = key, .value = &hash });
    try kv.putBatch(builder.entries.items);
}

const Builder = struct {
    allocator: Allocator,
    entries: std.ArrayList(KV.Input) = .empty,
    seen: std.AutoHashMapUnmanaged(Hash, void) = .empty,
    value_count: usize = 0,

    fn build(self: *Builder, value: std.json.Value, depth: usize) !Hash {
        self.value_count += 1;
        if (depth >= 32 or self.value_count > 128) return error.ConfigurationTooComplex;
        var bytes: std.ArrayList(u8) = .empty;
        const a = self.allocator;
        switch (value) {
            .object => |object| {
                try bytes.append(a, @backingInt(Kind.object));
                const names = try a.dupe([]const u8, object.keys());
                std.mem.sortUnstable([]const u8, names, {}, lessThan);
                for (names) |name| {
                    const child = try self.build(object.get(name).?, depth + 1);
                    var length: [2]u8 = undefined;
                    std.mem.writeInt(u16, &length, @intCast(name.len), .little);
                    try bytes.appendSlice(a, &length);
                    try bytes.appendSlice(a, name);
                    try bytes.appendSlice(a, &child);
                }
            },
            .array => |array| {
                try bytes.append(a, @backingInt(Kind.array));
                for (array.items) |item| {
                    const child = try self.build(item, depth + 1);
                    try bytes.appendSlice(a, &child);
                }
            },
            else => {
                try bytes.append(a, @backingInt(Kind.scalar));
                const json = try std.json.Stringify.valueAlloc(a, value, .{});
                try bytes.appendSlice(a, json);
            },
        }
        const hash = digest(bytes.items);
        if (!(try self.seen.getOrPut(a, hash)).found_existing) {
            const key = nodeKey(hash);
            try self.entries.append(a, .{ .key = try a.dupe(u8, &key), .value = bytes.items });
        }
        return hash;
    }

    fn lessThan(_: void, left: []const u8, right: []const u8) bool {
        return std.mem.order(u8, left, right) == .lt;
    }
};

fn digest(bytes: []const u8) Hash {
    var hash: Hash = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return hash;
}

pub fn root(kv: KV, allocator: Allocator, key: []const u8) !?Hash {
    const bytes = (try kv.get(allocator, key)) orelse return null;
    defer allocator.free(bytes);
    if (bytes.len != @sizeOf(Hash)) return error.InvalidConfiguration;
    return bytes[0..@sizeOf(Hash)].*;
}

fn readNode(kv: KV, allocator: Allocator, hash: Hash) ![]u8 {
    const bytes = (try kv.get(allocator, &nodeKey(hash))) orelse return error.MissingConfigurationNode;
    errdefer allocator.free(bytes);
    if (bytes.len == 0 or !std.mem.eql(u8, &hash, &digest(bytes))) return error.InvalidConfiguration;
    return bytes;
}

pub fn field(kv: KV, allocator: Allocator, hash: Hash, name: []const u8) !?Hash {
    const bytes = try readNode(kv, allocator, hash);
    defer allocator.free(bytes);
    if (bytes[0] != @backingInt(Kind.object)) return error.InvalidConfiguration;
    var edges: []const u8 = bytes[1..];
    while (edges.len > 0) {
        if (edges.len < 2) return error.InvalidConfiguration;
        const length = @as(usize, std.mem.readInt(u16, edges[0..2], .little));
        const end = 2 + length + @sizeOf(Hash);
        if (edges.len < end) return error.InvalidConfiguration;
        if (std.mem.eql(u8, name, edges[2..][0..length])) return edges[2 + length ..][0..@sizeOf(Hash)].*;
        edges = edges[end..];
    }
    return null;
}

pub fn readBool(kv: KV, allocator: Allocator, hash: Hash) !bool {
    const bytes = try readNode(kv, allocator, hash);
    defer allocator.free(bytes);
    if (bytes[0] != @backingInt(Kind.scalar)) return error.InvalidConfiguration;
    if (std.mem.eql(u8, bytes[1..], "true")) return true;
    if (std.mem.eql(u8, bytes[1..], "false")) return false;
    return error.InvalidConfiguration;
}

pub fn element(kv: KV, allocator: Allocator, hash: Hash, index: usize) !?Hash {
    const bytes = try readNode(kv, allocator, hash);
    defer allocator.free(bytes);
    if (bytes[0] != @backingInt(Kind.array) or (bytes.len - 1) % @sizeOf(Hash) != 0)
        return error.InvalidConfiguration;
    if (index >= (bytes.len - 1) / @sizeOf(Hash)) return null;
    return bytes[1 + index * @sizeOf(Hash) ..][0..@sizeOf(Hash)].*;
}

/// An object in a single KV snapshot. Follow every field through its hash.
pub const Object = struct {
    kv: KV,
    allocator: Allocator,
    hash: Hash,

    fn required(self: Object, name: []const u8) !Hash {
        return (try field(self.kv, self.allocator, self.hash, name)) orelse error.MissingConfigurationField;
    }

    pub fn boolean(self: Object, name: []const u8) !bool {
        return readBool(self.kv, self.allocator, try self.required(name));
    }

    pub fn unsigned(self: Object, name: []const u8) !u64 {
        const bytes = try readNode(self.kv, self.allocator, try self.required(name));
        defer self.allocator.free(bytes);
        if (bytes[0] != @backingInt(Kind.scalar)) return error.InvalidConfiguration;
        return std.fmt.parseInt(u64, bytes[1..], 10) catch error.InvalidConfiguration;
    }
};
