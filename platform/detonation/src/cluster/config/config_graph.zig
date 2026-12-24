//! Named configuration roots and immutable, content-addressed JSON nodes in Behemoth.
const std = @import("std");
const KV = @import("behemoth").KV;
const Allocator = std.mem.Allocator;
pub const Hash = [32]u8;
pub const root_prefix = "config/root/";
pub const settings_key = root_prefix ++ "settings";
pub const max_path_bytes = 256;
const max_tree_bytes = 12 * 1024;
const node_prefix = "config/node/";
const rejected_prefix = "config/rejected/";
const Kind = enum(u8) { scalar = 1, object, array };

pub fn isReserved(key: []const u8) bool {
    return std.mem.startsWith(u8, key, root_prefix) or std.mem.startsWith(u8, key, node_prefix) or
        std.mem.startsWith(u8, key, rejected_prefix);
}

pub fn rejectionKey(op: u64) [rejected_prefix.len + 8]u8 {
    var encoded: [8]u8 = undefined;
    std.mem.writeInt(u64, &encoded, op, .big);
    return rejected_prefix.* ++ encoded;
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
    const parsed = try parseJson(arena.allocator(), json);
    try publishValue(kv, arena.allocator(), key, parsed);
}

fn parseJson(allocator: Allocator, json: []const u8) !std.json.Value {
    return std.json.parseFromSliceLeaky(std.json.Value, allocator, json, .{ .parse_numbers = false }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidConfiguration,
    };
}

fn publishValue(kv: *KV, allocator: Allocator, key: []const u8, value: std.json.Value) !void {
    var builder: Builder = .{ .allocator = allocator };
    const hash = try builder.build(value, 0);
    try builder.entries.append(allocator, .{ .key = key, .value = &hash });
    try kv.putBatch(builder.entries.items);
}

/// Parse an RFC 6901 JSON Pointer. The empty string refers to the root.
pub const Path = struct {
    bytes: [max_path_bytes]u8 = undefined,
    parts: [16]struct { start: usize, end: usize } = undefined,
    count: usize = 0,

    pub fn parse(pointer: []const u8) !Path {
        var path = Path{};
        if (pointer.len == 0) return path;
        if (pointer.len > max_path_bytes or pointer[0] != '/') return error.InvalidPath;
        var cursor: usize = 0;
        var split = std.mem.splitScalar(u8, pointer[1..], '/');
        while (split.next()) |part| {
            if (path.count == path.parts.len) return error.InvalidPath;
            const start = cursor;
            var rest = part;
            while (rest.len > 0) {
                if (rest[0] == '~') {
                    if (rest.len < 2) return error.InvalidPath;
                    path.bytes[cursor] = switch (rest[1]) {
                        '0' => '~',
                        '1' => '/',
                        else => return error.InvalidPath,
                    };
                    rest = rest[2..];
                } else {
                    path.bytes[cursor] = rest[0];
                    rest = rest[1..];
                }
                cursor += 1;
            }
            path.parts[path.count] = .{ .start = start, .end = cursor };
            path.count += 1;
        }
        return path;
    }

    fn segment(self: *const Path, index: usize) []const u8 {
        const part = self.parts[index];
        return self.bytes[part.start..part.end];
    }
};

pub const Method = enum { get, set };

pub fn parseArgs(allocator: Allocator, method: Method, json: []const u8) !struct { path: Path, value: std.json.Value } {
    const args = try parseJson(allocator, json);
    if (args != .array or args.array.items.len != @as(usize, if (method == .get) 1 else 2) or
        args.array.items[0] != .string) return error.InvalidConfiguration;
    return .{
        .path = try Path.parse(args.array.items[0].string),
        .value = if (method == .get) .null else args.array.items[1],
    };
}

fn arrayIndex(segment: []const u8) ?usize {
    if (segment.len == 0 or (segment.len > 1 and segment[0] == '0')) return null;
    for (segment) |byte| if (!std.ascii.isDigit(byte)) return null;
    return std.fmt.parseUnsigned(usize, segment, 10) catch null;
}

/// The mutation is evaluated against the current tree at VSR apply time.
pub fn set(kv: *KV, allocator: Allocator, json_args: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    const args = try parseArgs(temp, .set, json_args);
    var value: std.json.Value = .{ .object = .{} };
    if (args.path.count != 0) {
        if (try root(kv.*, temp, settings_key)) |hash|
            value = try loadValue(kv.*, temp, hash, 0);
    }
    var target = &value;
    for (0..args.path.count) |i| {
        const name = args.path.segment(i);
        switch (target.*) {
            .object => |*object| {
                const entry = try object.getOrPut(temp, name);
                if (!entry.found_existing) entry.value_ptr.* = .{ .object = .{} };
                target = entry.value_ptr;
            },
            .array => |array| {
                const index = arrayIndex(name) orelse return error.PathConflict;
                if (index >= array.items.len) return error.PathConflict;
                target = &array.items[index];
            },
            else => return error.PathConflict,
        }
    }
    target.* = args.value;
    var buffer: [max_tree_bytes]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    std.json.Stringify.value(value, .{}, &writer) catch return error.ConfigurationTooComplex;
    try publishValue(kv, temp, settings_key, value);
}

pub fn writeSettings(kv: KV, allocator: Allocator, path: *const Path, writer: *std.Io.Writer) !bool {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const temp = arena.allocator();
    var hash = (try root(kv, temp, settings_key)) orelse {
        if (path.count != 0) return false;
        try writer.writeAll("{}");
        return true;
    };
    for (0..path.count) |i| {
        const name = path.segment(i);
        const bytes = try readNode(kv, temp, hash);
        defer temp.free(bytes);
        hash = switch (try kind(bytes)) {
            .object => (try objectField(bytes[1..], name)) orelse return false,
            .array => (try arrayElement(bytes[1..], arrayIndex(name) orelse return false)) orelse return false,
            .scalar => return false,
        };
    }
    try std.json.Stringify.value(try loadValue(kv, temp, hash, 0), .{}, writer);
    return true;
}

fn kind(bytes: []const u8) !Kind {
    return std.enums.fromInt(Kind, bytes[0]) orelse error.InvalidConfiguration;
}

fn loadValue(kv: KV, temp: Allocator, hash: Hash, depth: usize) anyerror!std.json.Value {
    if (depth >= 32) return error.InvalidConfiguration;
    const bytes = try readNode(kv, temp, hash);
    switch (try kind(bytes)) {
        .scalar => return parseJson(temp, bytes[1..]),
        .object => {
            var edges: []const u8 = bytes[1..];
            var object: std.json.ObjectMap = .{};
            while (try nextEdge(&edges)) |edge|
                try object.put(temp, edge.name, try loadValue(kv, temp, edge.hash, depth + 1));
            return .{ .object = object };
        },
        .array => {
            if ((bytes.len - 1) % @sizeOf(Hash) != 0) return error.InvalidConfiguration;
            var array = std.json.Array.init(temp);
            var offset: usize = 1;
            while (offset < bytes.len) : (offset += @sizeOf(Hash))
                try array.append(try loadValue(kv, temp, bytes[offset..][0..@sizeOf(Hash)].*, depth + 1));
            return .{ .array = array };
        },
    }
}

const Builder = struct {
    allocator: Allocator,
    entries: std.ArrayList(KV.Input) = .empty,
    seen: std.AutoHashMapUnmanaged(Hash, void) = .empty,
    value_count: usize = 0,

    fn build(self: *Builder, value: std.json.Value, depth: usize) !Hash {
        self.value_count += 1;
        if (depth >= 32 or self.value_count > 512) return error.ConfigurationTooComplex;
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
    return objectField(bytes[1..], name);
}

fn objectField(bytes: []const u8, name: []const u8) !?Hash {
    var edges = bytes;
    while (try nextEdge(&edges)) |edge| {
        if (std.mem.eql(u8, name, edge.name)) return edge.hash;
    }
    return null;
}

const Edge = struct { name: []const u8, hash: Hash };

fn nextEdge(edges: *[]const u8) !?Edge {
    if (edges.len == 0) return null;
    if (edges.len < 2) return error.InvalidConfiguration;
    const length = @as(usize, std.mem.readInt(u16, edges.*[0..2], .little));
    const end = 2 + length + @sizeOf(Hash);
    if (edges.len < end) return error.InvalidConfiguration;
    const result: Edge = .{
        .name = edges.*[2..][0..length],
        .hash = edges.*[2 + length ..][0..@sizeOf(Hash)].*,
    };
    edges.* = edges.*[end..];
    return result;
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
    if (bytes[0] != @backingInt(Kind.array)) return error.InvalidConfiguration;
    return arrayElement(bytes[1..], index);
}

fn arrayElement(bytes: []const u8, index: usize) !?Hash {
    if (bytes.len % @sizeOf(Hash) != 0) return error.InvalidConfiguration;
    if (index >= bytes.len / @sizeOf(Hash)) return null;
    return bytes[index * @sizeOf(Hash) ..][0..@sizeOf(Hash)].*;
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

test "settings allow at least 43 service descriptors" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var services: std.json.Value = .{ .object = .{} };
    for (0..43) |i| {
        const name = try std.fmt.allocPrint(a, "service-{d}", .{i});
        const value = try parseJson(a, "{\"hash\":\"demo\",\"length\":8192}");
        try services.object.put(a, name, value);
    }
    var builder: Builder = .{ .allocator = a };
    _ = try builder.build(services, 0);
}
