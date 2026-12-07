//! Dev schema compilation and RFC 8785-style canonical JSON.
//!
//! A dev schema is one JSON document per type. External `{ "ref": "./x.json" }`
//! references become local `Edge` indices, dependencies are sorted by their
//! compiled SHA-256, and Data is serialized as compact canonical JSON.

const std = @import("std");
const format = @import("format.zig");

pub const Source = struct {
    context: *anyopaque,
    read_fn: *const fn (*anyopaque, std.mem.Allocator, []const u8) anyerror![]u8,

    pub fn read(self: Source, allocator: std.mem.Allocator, path: []const u8) ![]u8 {
        return self.read_fn(self.context, allocator, path);
    }
};

pub const HashMode = enum {
    /// Hash only the exact used bytes (schema normalization docs).
    logical,
    /// Hash the padded physical BuddyBlocks block (current Ptah/BuddyBlocks store).
    physical,
};

pub const Options = struct {
    meta_schema_hash: [32]u8,
    max_schema_bytes: usize = 1024 * 1024,
    hash_mode: HashMode = .logical,
};

pub const CompiledBlock = struct {
    name: []const u8,
    /// Identity hash used by Edge references and Result.findByHash.
    hash: [32]u8,
    /// SHA-256 over the exact used bytes (edges + canonical Data).
    logical_hash: [32]u8,
    /// SHA-256 over the padded physical BuddyBlocks block.
    physical_hash: [32]u8,
    logical: []const u8,
    padded: []const u8,
    data: []const u8,
    block_code: u4,
    edge_count: u16,
};

pub const Result = struct {
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    blocks: []*CompiledBlock,
    root_index: usize,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn root(self: *const Result) *CompiledBlock {
        return self.blocks[self.root_index];
    }

    pub fn findByHash(self: *const Result, hash: [32]u8) ?*CompiledBlock {
        for (self.blocks) |block| {
            if (std.mem.eql(u8, &block.hash, &hash)) return block;
        }
        return null;
    }
};

const FileSourceContext = struct {
    io: std.Io,
};

pub fn compileFile(allocator: std.mem.Allocator, io: std.Io, root_path: []const u8, options: Options) !Result {
    var context = FileSourceContext{ .io = io };
    return compile(allocator, .{ .context = &context, .read_fn = readFile }, root_path, options);
}

fn readFile(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8 {
    const self: *FileSourceContext = @ptrCast(@alignCast(context));
    return std.Io.Dir.cwd().readFileAlloc(self.io, path, allocator, .limited(1024 * 1024));
}

pub fn compile(allocator: std.mem.Allocator, source: Source, root_path: []const u8, options: Options) !Result {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    errdefer arena_state.deinit();
    var compiler = Compiler{
        .allocator = allocator,
        .arena = arena_state.allocator(),
        .source = source,
        .options = options,
        .cache = std.StringHashMap(*CompiledBlock).init(allocator),
        .stack = std.StringHashMap(void).init(allocator),
        .blocks = .empty,
    };
    defer compiler.cache.deinit();
    defer compiler.stack.deinit();

    const root = try compiler.compilePath(root_path);
    const blocks = try compiler.blocks.toOwnedSlice(compiler.arena);
    var root_index: usize = 0;
    for (blocks, 0..) |block, index| {
        if (block == root) {
            root_index = index;
            break;
        }
    }
    return .{
        .allocator = allocator,
        .arena = arena_state,
        .blocks = blocks,
        .root_index = root_index,
    };
}

const Compiler = struct {
    allocator: std.mem.Allocator,
    arena: std.mem.Allocator,
    source: Source,
    options: Options,
    cache: std.StringHashMap(*CompiledBlock),
    stack: std.StringHashMap(void),
    blocks: std.ArrayList(*CompiledBlock),

    fn compilePath(self: *Compiler, raw_path: []const u8) anyerror!*CompiledBlock {
        const path = try normalizePath(self.arena, raw_path);
        if (self.stack.contains(path)) return error.SchemaCycle;
        if (self.cache.get(path)) |cached| return cached;
        try self.stack.put(path, {});
        defer _ = self.stack.remove(path);

        const bytes = try self.source.read(self.allocator, path);
        defer self.allocator.free(bytes);
        const parsed = try std.json.parseFromSlice(std.json.Value, self.arena, bytes, .{ .allocate = .alloc_always });
        defer parsed.deinit();
        const root = parsed.value;
        try validateRoot(root);

        var dependencies = std.AutoHashMap([32]u8, *CompiledBlock).init(self.allocator);
        defer dependencies.deinit();
        try self.collectFields(root.object.get("fields").?, path, &dependencies);

        const hashes = try self.allocator.alloc([32]u8, dependencies.count());
        defer self.allocator.free(hashes);
        var hash_index: usize = 0;
        var dependency_it = dependencies.keyIterator();
        while (dependency_it.next()) |hash| : (hash_index += 1) hashes[hash_index] = hash.*;
        std.mem.sort([32]u8, hashes, {}, lessThanHash);

        var indices = std.AutoHashMap([32]u8, u16).init(self.allocator);
        defer indices.deinit();
        const sorted = try self.allocator.alloc(*CompiledBlock, hashes.len);
        defer self.allocator.free(sorted);
        for (hashes, 0..) |hash, index| {
            sorted[index] = dependencies.get(hash).?;
            try indices.put(hash, @intCast(index + 1));
        }

        const rewritten = try self.rewriteRoot(root, path, &indices);
        const canonical = try canonicalize(self.arena, rewritten);
        if (canonical.len > self.options.max_schema_bytes) return error.SchemaTooLarge;

        const block = try self.buildBlock(root.object.get("name").?.string, canonical, sorted);
        try self.blocks.append(self.arena, block);
        try self.cache.put(path, block);
        return block;
    }

    fn buildBlock(self: *Compiler, name: []const u8, data: []const u8, dependencies: []const *CompiledBlock) !*CompiledBlock {
        const edge_count = dependencies.len + 1;
        if (edge_count > std.math.maxInt(u16)) return error.TooManyEdges;
        if (data.len > std.math.maxInt(u32)) return error.DataTooLarge;
        const edges = std.math.mul(usize, edge_count, format.edge_bytes) catch return error.SchemaTooLarge;
        const used = std.math.add(usize, edges, data.len) catch return error.SchemaTooLarge;
        const block_code = try format.blockCodeForLength(used);

        const logical = try self.arena.alloc(u8, used);
        @memset(logical, 0);
        const header = format.Header{
            .edge_count = @intCast(edge_count),
            .data_size = @intCast(data.len),
            .body_format = .json,
            .flags = @intCast(block_code),
        };
        std.mem.writeInt(u64, logical[0..8], header.encodeValue(), .little);
        @memcpy(logical[8..40], &self.options.meta_schema_hash);
        for (dependencies, 0..) |dependency, index| {
            const offset = (index + 1) * format.edge_bytes;
            const reference = format.Reference{
                .relation = 0,
                .argument = 0,
                .body_format = .json,
                .flags = @intCast(dependency.block_code),
            };
            std.mem.writeInt(u64, logical[offset..][0..8], reference.encodeValue(), .little);
            @memcpy(logical[offset + 8 .. offset + 40], &dependency.hash);
        }
        @memcpy(logical[edges..used], data);

        const physical = format.physicalSizeForCode(block_code);
        const padded = try self.arena.alloc(u8, physical);
        @memset(padded, 0);
        @memcpy(padded[0..used], logical);

        const logical_hash = format.sha256(logical);
        const physical_hash = format.sha256(padded);
        const identity_hash = switch (self.options.hash_mode) {
            .logical => logical_hash,
            .physical => physical_hash,
        };
        const block = try self.arena.create(CompiledBlock);
        block.* = .{
            .name = try self.arena.dupe(u8, name),
            .hash = identity_hash,
            .logical_hash = logical_hash,
            .physical_hash = physical_hash,
            .logical = logical,
            .padded = padded,
            .data = data,
            .block_code = block_code,
            .edge_count = @intCast(edge_count),
        };
        return block;
    }

    fn collectFields(self: *Compiler, fields: std.json.Value, current_path: []const u8, dependencies: *std.AutoHashMap([32]u8, *CompiledBlock)) !void {
        if (fields != .object) return error.InvalidSchemaFields;
        var it = fields.object.iterator();
        while (it.next()) |item| try self.collectType(item.value_ptr.*, current_path, dependencies);
    }

    fn collectType(self: *Compiler, value: std.json.Value, current_path: []const u8, dependencies: *std.AutoHashMap([32]u8, *CompiledBlock)) !void {
        switch (value) {
            .string => |primitive| try validatePrimitive(primitive),
            .array => |array| {
                for (array.items) |item| try self.collectType(item, current_path, dependencies);
            },
            .object => |object| {
                if (refValue(object)) |ref| {
                    if (isBuiltinRef(ref)) return;
                    const dependency_path = try resolveRef(self.arena, current_path, ref);
                    const dependency = try self.compilePath(dependency_path);
                    try dependencies.put(dependency.hash, dependency);
                    return;
                }
                if (object.get("enum")) |enum_value| {
                    if (enum_value != .array) return error.InvalidSchemaEnum;
                    return;
                }
                if (object.get("const")) |_| return;
                if (object.get("variant")) |variant| {
                    if (variant != .object) return error.InvalidSchemaVariant;
                    var variant_it = variant.object.iterator();
                    while (variant_it.next()) |item| try self.collectType(item.value_ptr.*, current_path, dependencies);
                    return;
                }
                var it = object.iterator();
                while (it.next()) |item| try self.collectType(item.value_ptr.*, current_path, dependencies);
            },
            else => return error.InvalidSchemaType,
        }
    }

    fn rewriteRoot(self: *Compiler, root: std.json.Value, current_path: []const u8, indices: *const std.AutoHashMap([32]u8, u16)) !std.json.Value {
        const object = root.object;
        var fields = std.json.ObjectMap{};
        var it = object.get("fields").?.object.iterator();
        while (it.next()) |item| {
            try fields.put(self.arena, try self.arena.dupe(u8, item.key_ptr.*), try self.rewriteType(item.value_ptr.*, current_path, indices));
        }
        var rewritten = std.json.ObjectMap{};
        try rewritten.put(self.arena, "name", .{ .string = try self.arena.dupe(u8, object.get("name").?.string) });
        try rewritten.put(self.arena, "version", object.get("version").?);
        try rewritten.put(self.arena, "fields", .{ .object = fields });
        return .{ .object = rewritten };
    }

    fn rewriteType(self: *Compiler, value: std.json.Value, current_path: []const u8, indices: *const std.AutoHashMap([32]u8, u16)) !std.json.Value {
        switch (value) {
            .array => |array| {
                var rewritten = std.json.Array.init(self.arena);
                for (array.items) |item| try rewritten.append(try self.rewriteType(item, current_path, indices));
                return .{ .array = rewritten };
            },
            .object => |object| {
                if (refValue(object)) |ref| {
                    if (isBuiltinRef(ref)) return value;
                    const dependency_path = try resolveRef(self.arena, current_path, ref);
                    const dependency = self.cache.get(dependency_path) orelse return error.MissingSchemaDependency;
                    const index = indices.get(dependency.hash) orelse return error.MissingSchemaDependency;
                    var rewritten = std.json.ObjectMap{};
                    try rewritten.put(self.arena, "ref", .{ .integer = index });
                    return .{ .object = rewritten };
                }
                if (object.get("enum")) |_| return value;
                if (object.get("const")) |_| return value;
                if (object.get("variant")) |variant| {
                    var rewritten_variant = std.json.ObjectMap{};
                    var variant_it = variant.object.iterator();
                    while (variant_it.next()) |item| {
                        try rewritten_variant.put(self.arena, try self.arena.dupe(u8, item.key_ptr.*), try self.rewriteType(item.value_ptr.*, current_path, indices));
                    }
                    var rewritten = std.json.ObjectMap{};
                    try rewritten.put(self.arena, "variant", .{ .object = rewritten_variant });
                    return .{ .object = rewritten };
                }
                var rewritten = std.json.ObjectMap{};
                var it = object.iterator();
                while (it.next()) |item| {
                    try rewritten.put(self.arena, try self.arena.dupe(u8, item.key_ptr.*), try self.rewriteType(item.value_ptr.*, current_path, indices));
                }
                return .{ .object = rewritten };
            },
            else => return value,
        }
    }
};

fn validateRoot(root: std.json.Value) !void {
    if (root != .object) return error.InvalidSchema;
    const object = root.object;
    const name = object.get("name") orelse return error.MissingSchemaName;
    if (name != .string or name.string.len == 0) return error.InvalidSchemaName;
    const version = object.get("version") orelse return error.MissingSchemaVersion;
    if (version != .integer or version.integer != 1) return error.UnsupportedSchemaVersion;
    const fields = object.get("fields") orelse return error.MissingSchemaFields;
    if (fields != .object) return error.InvalidSchemaFields;
}

fn validatePrimitive(value: []const u8) !void {
    const primitives = [_][]const u8{ "string", "bool", "u8", "u16", "u32", "u64", "i64", "number" };
    for (primitives) |primitive| {
        if (std.mem.eql(u8, value, primitive)) return;
    }
    return error.InvalidSchemaPrimitive;
}

fn refValue(object: std.json.ObjectMap) ?[]const u8 {
    if (object.count() != 1) return null;
    const value = object.get("ref") orelse return null;
    return if (value == .string) value.string else null;
}

fn isBuiltinRef(ref: []const u8) bool {
    return std.mem.eql(u8, ref, "self") or std.mem.eql(u8, ref, "raw");
}

fn lessThanHash(_: void, a: [32]u8, b: [32]u8) bool {
    return std.mem.lessThan(u8, &a, &b);
}

fn normalizePath(allocator: std.mem.Allocator, path: []const u8) ![]const u8 {
    const absolute = std.fs.path.isAbsolute(path);
    var parts: std.ArrayList([]const u8) = .empty;
    defer parts.deinit(allocator);
    var iterator = std.mem.splitScalar(u8, path, '/');
    while (iterator.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..")) {
            if (parts.items.len == 0) return error.PathOutsideRoot;
            _ = parts.pop();
            continue;
        }
        try parts.append(allocator, part);
    }
    const normalized = try std.fs.path.join(allocator, parts.items);
    if (!absolute) return normalized;
    const result = try std.fs.path.join(allocator, &.{ "/", normalized });
    allocator.free(normalized);
    return result;
}

fn resolveRef(allocator: std.mem.Allocator, current_path: []const u8, ref: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(ref)) return error.AbsoluteSchemaReference;
    const directory = std.fs.path.dirname(current_path) orelse "";
    const joined = if (directory.len == 0)
        try allocator.dupe(u8, ref)
    else
        try std.fs.path.join(allocator, &.{ directory, ref });
    defer allocator.free(joined);
    return normalizePath(allocator, joined);
}

pub fn canonicalize(allocator: std.mem.Allocator, value: std.json.Value) ![]u8 {
    var output = std.Io.Writer.Allocating.init(allocator);
    defer output.deinit();
    try writeCanonical(&output.writer, value, allocator);
    var list = output.toArrayList();
    return list.toOwnedSlice(allocator);
}

fn writeCanonical(writer: *std.Io.Writer, value: std.json.Value, allocator: std.mem.Allocator) !void {
    switch (value) {
        .null => try writer.writeAll("null"),
        .bool => |boolean| try writer.writeAll(if (boolean) "true" else "false"),
        .integer => |integer| try writer.print("{d}", .{integer}),
        .float => return error.UnsupportedCanonicalNumber,
        .number_string => |number| {
            _ = std.fmt.parseInt(i64, number, 10) catch return error.UnsupportedCanonicalNumber;
            try writer.writeAll(number);
        },
        .string => |string| try writeString(writer, string),
        .array => |array| {
            try writer.writeByte('[');
            for (array.items, 0..) |item, index| {
                if (index > 0) try writer.writeByte(',');
                try writeCanonical(writer, item, allocator);
            }
            try writer.writeByte(']');
        },
        .object => |object| {
            const keys = try allocator.alloc([]const u8, object.count());
            defer allocator.free(keys);
            var key_index: usize = 0;
            var it = object.iterator();
            while (it.next()) |item| : (key_index += 1) keys[key_index] = item.key_ptr.*;
            std.mem.sort([]const u8, keys, {}, jcsLessThan);
            try writer.writeByte('{');
            for (keys, 0..) |key, index| {
                if (index > 0) try writer.writeByte(',');
                try writeString(writer, key);
                try writer.writeByte(':');
                try writeCanonical(writer, object.get(key).?, allocator);
            }
            try writer.writeByte('}');
        },
    }
}

fn writeString(writer: *std.Io.Writer, string: []const u8) !void {
    if (!std.unicode.utf8ValidateSlice(string)) return error.InvalidUtf8;
    try writer.writeByte('"');
    for (string) |byte| {
        switch (byte) {
            '"' => try writer.writeAll("\\\""),
            '\\' => try writer.writeAll("\\\\"),
            0x08 => try writer.writeAll("\\b"),
            0x09 => try writer.writeAll("\\t"),
            0x0a => try writer.writeAll("\\n"),
            0x0c => try writer.writeAll("\\f"),
            0x0d => try writer.writeAll("\\r"),
            0x00...0x07, 0x0b, 0x0e...0x1f => try writer.print("\\u00{x:0>2}", .{byte}),
            else => try writer.writeByte(byte),
        }
    }
    try writer.writeByte('"');
}

fn jcsLessThan(_: void, a: []const u8, b: []const u8) bool {
    var a_view = std.unicode.Utf8View.init(a) catch return std.mem.lessThan(u8, a, b);
    var b_view = std.unicode.Utf8View.init(b) catch return std.mem.lessThan(u8, a, b);
    var a_iterator = a_view.iterator();
    var b_iterator = b_view.iterator();
    var a_pending: ?u16 = null;
    var b_pending: ?u16 = null;
    while (true) {
        const a_unit = nextUtf16Unit(&a_iterator, &a_pending);
        const b_unit = nextUtf16Unit(&b_iterator, &b_pending);
        if (a_unit == null and b_unit == null) return false;
        if (a_unit == null) return true;
        if (b_unit == null) return false;
        if (a_unit.? != b_unit.?) return a_unit.? < b_unit.?;
    }
}

fn nextUtf16Unit(view: *std.unicode.Utf8Iterator, pending: *?u16) ?u16 {
    if (pending.*) |unit| {
        pending.* = null;
        return unit;
    }
    const codepoint = view.nextCodepoint() orelse return null;
    if (codepoint <= 0xffff) return @intCast(codepoint);
    const value = codepoint - 0x10000;
    pending.* = @intCast(0xdc00 + (value & 0x3ff));
    return @intCast(0xd800 + (value >> 10));
}

test "canonical JSON sorts keys recursively and keeps arrays ordered" {
    const allocator = std.testing.allocator;
    const source = "{\"b\":2,\"a\":1,\"nested\":{\"z\":0,\"a\":[3,2,1]}}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{ .allocate = .alloc_always });
    defer parsed.deinit();
    const output = try canonicalize(allocator, parsed.value);
    defer allocator.free(output);
    try std.testing.expectEqualStrings("{\"a\":1,\"b\":2,\"nested\":{\"a\":[3,2,1],\"z\":0}}", output);
}

test "canonical JSON sorts keys by UTF-16 code units" {
    const allocator = std.testing.allocator;
    const source = "{\"\\uE000\":1,\"\\uD800\\uDC00\":2}";
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, source, .{ .allocate = .alloc_always });
    defer parsed.deinit();
    const output = try canonicalize(allocator, parsed.value);
    defer allocator.free(output);
    try std.testing.expectEqualStrings("{\"𐀀\":2,\"\":1}", output);
}

test "canonical JSON rejects floats and duplicate keys" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.DuplicateField, std.json.parseFromSlice(std.json.Value, allocator, "{\"a\":1,\"a\":2}", .{ .allocate = .alloc_always }));
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, "{\"a\":1.5}", .{ .allocate = .alloc_always });
    defer parsed.deinit();
    try std.testing.expectError(error.UnsupportedCanonicalNumber, canonicalize(allocator, parsed.value));
}

const TestSource = struct {
    files: std.StringHashMap([]const u8),

    fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8 {
        const self: *TestSource = @ptrCast(@alignCast(context));
        const bytes = self.files.get(path) orelse return error.FileNotFound;
        return allocator.dupe(u8, bytes);
    }

    fn source(self: *TestSource) Source {
        return .{ .context = self, .read_fn = read };
    }
};

fn testSource(allocator: std.mem.Allocator) !TestSource {
    var files = std.StringHashMap([]const u8).init(allocator);
    try files.put("schemas/snapshot.json",
        \\{"name":"scb.fs.snapshot","version":1,"fields":{"root":{"ref":"./directory.json"}}}
    );
    try files.put("schemas/directory.json",
        \\{"name":"scb.fs.directory","version":1,"fields":{"version":"u32","kind":{"const":"directory"},"entries":[{"name":"string","mode":"u32","item":{"variant":{"directory":{"ref":"self"},"file":{"ref":"./file.json"},"symlink":"string"}}}]}}
    );
    try files.put("schemas/file.json",
        \\{"name":"scb.fs.file","version":1,"fields":{"version":"u32","kind":{"const":"file"},"size":"u64","mode":"u32","compression":{"enum":["none","deflate"]},"chunks":[{"ref":"raw"}]}}
    );
    return .{ .files = files };
}

fn testOptions() Options {
    return .{ .meta_schema_hash = @splat(0x42) };
}

test "schema compiler replaces file refs with sorted edge indices" {
    const allocator = std.testing.allocator;
    var source = try testSource(allocator);
    defer source.files.deinit();
    var result = try compile(allocator, source.source(), "schemas/snapshot.json", testOptions());
    defer result.deinit();

    try std.testing.expectEqual(@as(usize, 3), result.blocks.len);
    const root = result.root();
    try std.testing.expectEqual(@as(u16, 2), root.edge_count);
    try std.testing.expectEqualStrings("{\"fields\":{\"root\":{\"ref\":1}},\"name\":\"scb.fs.snapshot\",\"version\":1}", root.data);

    const directory_hash: [32]u8 = root.logical[48..80].*;
    const compiled_directory = result.findByHash(directory_hash) orelse return error.TestExpectedDirectory;
    try std.testing.expectEqual(@as(u16, 2), compiled_directory.edge_count);
    try std.testing.expect(std.mem.indexOf(u8, compiled_directory.data, "\"ref\":1") != null);
    try std.testing.expect(std.mem.indexOf(u8, compiled_directory.data, "\"ref\":\"self\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, compiled_directory.data, "\"ref\":\"raw\"") == null);

    const file_hash: [32]u8 = compiled_directory.logical[48..80].*;
    const compiled_file = result.findByHash(file_hash) orelse return error.TestExpectedFile;
    try std.testing.expectEqual(@as(u16, 1), compiled_file.edge_count);
    try std.testing.expect(std.mem.indexOf(u8, compiled_file.data, "\"ref\":\"raw\"") != null);
}

test "schema compilation is deterministic across key order and whitespace" {
    const allocator = std.testing.allocator;
    var source_a = try testSource(allocator);
    defer source_a.files.deinit();
    var result_a = try compile(allocator, source_a.source(), "schemas/snapshot.json", testOptions());
    defer result_a.deinit();

    var files_b = std.StringHashMap([]const u8).init(allocator);
    defer files_b.deinit();
    try files_b.put("schemas/snapshot.json",
        \\{
        \\  "fields": { "root": { "ref": "./directory.json" } },
        \\  "version": 1,
        \\  "name": "scb.fs.snapshot"
        \\}
    );
    try files_b.put("schemas/directory.json",
        \\{"fields":{"entries":[{"item":{"variant":{"file":{"ref":"./file.json"},"symlink":"string","directory":{"ref":"self"}}},"mode":"u32","name":"string"}],"kind":{"const":"directory"},"version":"u32"},"version":1,"name":"scb.fs.directory"}
    );
    try files_b.put("schemas/file.json",
        \\{"name":"scb.fs.file","version":1,"fields":{"chunks":[{"ref":"raw"}],"compression":{"enum":["none","deflate"]},"mode":"u32","size":"u64","kind":{"const":"file"},"version":"u32"}}
    );
    var source_b = TestSource{ .files = files_b };
    var result_b = try compile(allocator, source_b.source(), "schemas/snapshot.json", testOptions());
    defer result_b.deinit();

    try std.testing.expectEqualSlices(u8, &result_a.root().hash, &result_b.root().hash);
    try std.testing.expectEqualSlices(u8, result_a.root().logical, result_b.root().logical);
}

test "schema compiler rejects cycles and absolute references" {
    const allocator = std.testing.allocator;
    var files = std.StringHashMap([]const u8).init(allocator);
    defer files.deinit();
    try files.put("a.json", "{\"name\":\"a\",\"version\":1,\"fields\":{\"b\":{\"ref\":\"./b.json\"}}}");
    try files.put("b.json", "{\"name\":\"b\",\"version\":1,\"fields\":{\"a\":{\"ref\":\"./a.json\"}}}");
    var source = TestSource{ .files = files };
    try std.testing.expectError(error.SchemaCycle, compile(allocator, source.source(), "a.json", testOptions()));

    var absolute = std.StringHashMap([]const u8).init(allocator);
    defer absolute.deinit();
    try absolute.put("a.json", "{\"name\":\"a\",\"version\":1,\"fields\":{\"b\":{\"ref\":\"/tmp/b.json\"}}}");
    var absolute_source = TestSource{ .files = absolute };
    try std.testing.expectError(error.AbsoluteSchemaReference, compile(allocator, absolute_source.source(), "a.json", testOptions()));
}

test "schema compilation is independent of the source tree location" {
    const allocator = std.testing.allocator;
    const snapshot = "{\"name\":\"scb.fs.snapshot\",\"version\":1,\"fields\":{\"root\":{\"ref\":\"./directory.json\"}}}";
    const directory = "{\"name\":\"scb.fs.directory\",\"version\":1,\"fields\":{\"item\":{\"variant\":{\"file\":{\"ref\":\"./file.json\"},\"self\":{\"ref\":\"self\"}}}}}";
    const file = "{\"name\":\"scb.fs.file\",\"version\":1,\"fields\":{\"chunks\":[{\"ref\":\"raw\"}]}}";

    var files = std.StringHashMap([]const u8).init(allocator);
    defer files.deinit();
    try files.put("a/snapshot.json", snapshot);
    try files.put("a/directory.json", directory);
    try files.put("a/file.json", file);
    try files.put("b/snapshot.json", snapshot);
    try files.put("b/directory.json", directory);
    try files.put("b/file.json", file);
    var source = TestSource{ .files = files };

    var first = try compile(allocator, source.source(), "a/snapshot.json", testOptions());
    defer first.deinit();
    var second = try compile(allocator, source.source(), "b/snapshot.json", testOptions());
    defer second.deinit();
    try std.testing.expectEqualSlices(u8, &first.root().hash, &second.root().hash);
    try std.testing.expectEqualSlices(u8, first.root().logical, second.root().logical);
}
