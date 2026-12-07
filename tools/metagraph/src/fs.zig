//! SCB filesystem schema: directory trees and file metadata stored as blocks.

const std = @import("std");
const format = @import("format.zig");
const block = @import("block.zig");

pub const fs_relation_directory: u16 = 1;
pub const fs_relation_file: u16 = 2;
pub const fs_relation_chunk: u16 = 3;

pub const fs_schema_json = @embedFile("schemas/image/snapshot.json");

pub const Kind = enum { file, directory, symlink };
pub const Compression = enum { none, deflate };

pub const Chunk = struct {
    hash: [32]u8,
    /// Meaningful encoded bytes before BuddyBlocks zero padding.
    bytes: u32,
};

pub const FsEntry = struct {
    path: []const u8,
    kind: Kind,
    size: u64 = 0,
    mode: u32 = 0o555,
    compression: Compression = .none,
    target: ?[]const u8 = null,
    chunks: []const Chunk = &.{},
};

fn kindFromString(value: []const u8) ?Kind {
    if (std.mem.eql(u8, value, "file")) return .file;
    if (std.mem.eql(u8, value, "directory")) return .directory;
    if (std.mem.eql(u8, value, "symlink")) return .symlink;
    return null;
}

fn kindName(kind: Kind) []const u8 {
    return switch (kind) {
        .file => "file",
        .directory => "directory",
        .symlink => "symlink",
    };
}

fn compressionFromString(value: []const u8) ?Compression {
    if (std.mem.eql(u8, value, "none")) return .none;
    if (std.mem.eql(u8, value, "deflate")) return .deflate;
    return null;
}

fn compressionName(compression: Compression) []const u8 {
    return switch (compression) {
        .none => "none",
        .deflate => "deflate",
    };
}

const DirectoryData = struct {
    version: u32 = 1,
    kind: []const u8 = "directory",
    entries: []const DirEntryData = &.{},
};

const DirEntryData = struct {
    name: []const u8,
    kind: []const u8,
    ref: ?u16 = null,
    target: ?[]const u8 = null,
    mode: u32 = 0o555,
};

const FileData = struct {
    version: u32 = 1,
    kind: []const u8 = "file",
    size: u64,
    mode: u32 = 0o555,
    compression: []const u8 = "none",
};

pub fn writeSchema(allocator: std.mem.Allocator, sink: block.BlockSink) ![32]u8 {
    var builder = block.Builder.init(allocator);
    defer builder.deinit();
    builder.body_format = .json;
    builder.schema_hash = @splat(0);
    builder.data = fs_schema_json;
    builder.block_code = try format.chooseBlockCode(1, fs_schema_json.len);
    return (try builder.write(sink)).hash;
}

/// Writes a filesystem image as metadata blocks and returns the root hash.
/// Content chunks referenced by file entries must already be in the store.
pub fn writeFsTree(allocator: std.mem.Allocator, sink: block.BlockSink, input: []const FsEntry) ![32]u8 {
    const schema_hash = try writeSchema(allocator, sink);

    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const Node = struct {
        path: []const u8,
        name: []const u8,
        kind: Kind,
        size: u64,
        mode: u32,
        compression: Compression,
        target: ?[]const u8,
        chunks: []const Chunk,
    };

    var nodes = std.StringHashMap(*Node).init(arena);
    var paths: std.ArrayList([]const u8) = .empty;

    for (input) |entry| {
        const path = try normalizePath(arena, entry.path);
        if (path.len == 0) return error.InvalidPath;
        if (nodes.contains(path)) return error.DuplicatePath;
        const node = try arena.create(Node);
        node.* = .{
            .path = path,
            .name = basename(path),
            .kind = entry.kind,
            .size = entry.size,
            .mode = entry.mode,
            .compression = entry.compression,
            .target = if (entry.target) |target| try arena.dupe(u8, target) else null,
            .chunks = try duplicateChunks(arena, entry.chunks),
        };
        try nodes.put(path, node);
        try paths.append(arena, path);
    }

    var index: usize = 0;
    while (index < paths.items.len) : (index += 1) {
        const path = paths.items[index];
        var parent = dirname(path);
        while (parent.len > 0) {
            if (nodes.get(parent)) |existing| {
                if (existing.kind != .directory) return error.PathParentNotDirectory;
            } else {
                const parent_path = try arena.dupe(u8, parent);
                const node = try arena.create(Node);
                node.* = .{
                    .path = parent_path,
                    .name = basename(parent_path),
                    .kind = .directory,
                    .size = 0,
                    .mode = 0o555,
                    .compression = .none,
                    .target = null,
                    .chunks = &.{},
                };
                try nodes.put(parent_path, node);
                try paths.append(arena, parent_path);
            }
            parent = dirname(parent);
        }
    }

    var children = std.StringHashMap(std.ArrayList([]const u8)).init(arena);
    for (paths.items) |path| {
        const parent = dirname(path);
        const gop = try children.getOrPut(parent);
        if (!gop.found_existing) gop.value_ptr.* = .empty;
        try gop.value_ptr.append(arena, path);
    }
    var child_it = children.valueIterator();
    while (child_it.next()) |list| {
        std.mem.sort([]const u8, list.items, {}, struct {
            fn lessThan(_: void, a: []const u8, b: []const u8) bool {
                return std.mem.lessThan(u8, a, b);
            }
        }.lessThan);
    }

    const Context = struct {
        allocator: std.mem.Allocator,
        sink: block.BlockSink,
        schema_hash: [32]u8,
        nodes: *std.StringHashMap(*Node),
        children: *std.StringHashMap(std.ArrayList([]const u8)),

        fn writeDirectory(self: *@This(), path: []const u8) !format.NodeRef {
            const child_paths = if (self.children.get(path)) |list| list.items else &.{};
            var data_entries: std.ArrayList(DirEntryData) = .empty;
            defer data_entries.deinit(self.allocator);
            var builder = block.Builder.init(self.allocator);
            defer builder.deinit();
            builder.body_format = .json;
            builder.schema_hash = self.schema_hash;

            for (child_paths) |child_path| {
                const node = self.nodes.get(child_path).?;
                switch (node.kind) {
                    .directory => {
                        const written = try self.writeDirectory(child_path);
                        try builder.addTarget(fs_relation_directory, 0, written);
                        try data_entries.append(self.allocator, .{
                            .name = node.name,
                            .kind = kindName(.directory),
                            .ref = @intCast(builder.references.items.len),
                            .mode = node.mode,
                        });
                    },
                    .file => {
                        const written = try self.writeFile(node);
                        try builder.addTarget(fs_relation_file, 0, written);
                        try data_entries.append(self.allocator, .{
                            .name = node.name,
                            .kind = kindName(.file),
                            .ref = @intCast(builder.references.items.len),
                            .mode = node.mode,
                        });
                    },
                    .symlink => {
                        try data_entries.append(self.allocator, .{
                            .name = node.name,
                            .kind = kindName(.symlink),
                            .target = node.target orelse return error.MissingSymlinkTarget,
                            .mode = node.mode,
                        });
                    },
                }
            }

            const json = try std.json.Stringify.valueAlloc(self.allocator, DirectoryData{
                .entries = data_entries.items,
            }, .{});
            defer self.allocator.free(json);
            builder.data = json;
            builder.block_code = try format.chooseBlockCode(builder.references.items.len + 1, json.len);
            return builder.write(self.sink);
        }

        fn writeFile(self: *@This(), node: *const Node) !format.NodeRef {
            var builder = block.Builder.init(self.allocator);
            defer builder.deinit();
            builder.body_format = .json;
            builder.schema_hash = self.schema_hash;
            for (node.chunks) |chunk| {
                try builder.addTarget(fs_relation_chunk, chunk.bytes, .{
                    .hash = chunk.hash,
                    .body_format = .raw,
                    .block_code = try format.blockCodeForLength(chunk.bytes),
                });
            }
            const json = try std.json.Stringify.valueAlloc(self.allocator, FileData{
                .size = node.size,
                .mode = node.mode,
                .compression = compressionName(node.compression),
            }, .{});
            defer self.allocator.free(json);
            builder.data = json;
            builder.block_code = try format.chooseBlockCode(builder.references.items.len + 1, json.len);
            return builder.write(self.sink);
        }
    };

    var context = Context{
        .allocator = allocator,
        .sink = sink,
        .schema_hash = schema_hash,
        .nodes = &nodes,
        .children = &children,
    };
    return (try context.writeDirectory("")).hash;
}

pub const FsImage = struct {
    allocator: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    entries: []FsEntry,
    paths: std.StringHashMap(usize),
    directories: std.StringHashMap(void),

    pub fn deinit(self: *FsImage) void {
        self.paths.deinit();
        self.directories.deinit();
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn find(self: *const FsImage, path: []const u8) ?usize {
        return self.paths.get(path);
    }

    pub fn entry(self: *const FsImage, index: usize) FsEntry {
        return self.entries[index];
    }

    pub fn isDirectory(self: *const FsImage, path: []const u8) bool {
        return self.directories.contains(path);
    }

    pub fn directChild(_: *const FsImage, directory: []const u8, path: []const u8) ?[]const u8 {
        const rest = if (directory.len == 0) path else blk: {
            if (!std.mem.startsWith(u8, path, directory) or path.len <= directory.len or path[directory.len] != '/') return null;
            break :blk path[directory.len + 1 ..];
        };
        if (rest.len == 0) return null;
        const slash = std.mem.indexOfScalar(u8, rest, '/') orelse return rest;
        return if (slash == 0) null else rest[0..slash];
    }

    /// Builds an image from already-decoded entries, duplicating their memory.
    pub fn fromEntries(allocator: std.mem.Allocator, input: []const FsEntry) !FsImage {
        var image = FsImage{
            .allocator = allocator,
            .arena = std.heap.ArenaAllocator.init(allocator),
            .entries = &.{},
            .paths = std.StringHashMap(usize).init(allocator),
            .directories = std.StringHashMap(void).init(allocator),
        };
        errdefer image.deinit();
        const arena = image.arena.allocator();
        var entries: std.ArrayList(FsEntry) = .empty;
        for (input) |item| {
            try entries.append(arena, .{
                .path = try arena.dupe(u8, item.path),
                .kind = item.kind,
                .size = item.size,
                .mode = item.mode,
                .compression = item.compression,
                .target = if (item.target) |target| try arena.dupe(u8, target) else null,
                .chunks = try duplicateChunks(arena, item.chunks),
            });
        }
        const owned = try entries.toOwnedSlice(arena);
        std.mem.sort(FsEntry, owned, {}, entryLessThan);
        image.entries = owned;
        try image.buildMaps();
        return image;
    }

    /// Loads a directory tree by following metadata references.
    pub fn load(allocator: std.mem.Allocator, source: block.BlockSource, root_hash: [32]u8) !FsImage {
        var image = FsImage{
            .allocator = allocator,
            .arena = std.heap.ArenaAllocator.init(allocator),
            .entries = &.{},
            .paths = std.StringHashMap(usize).init(allocator),
            .directories = std.StringHashMap(void).init(allocator),
        };
        errdefer image.deinit();
        const arena = image.arena.allocator();
        var loader = Loader{
            .allocator = allocator,
            .source = source,
            .arena = arena,
            .entries = .empty,
            .stack = std.AutoHashMap([32]u8, void).init(allocator),
        };
        defer loader.stack.deinit();
        try loader.loadDirectory("", root_hash, 0o555);
        const owned = try loader.entries.toOwnedSlice(arena);
        std.mem.sort(FsEntry, owned, {}, entryLessThan);
        image.entries = owned;
        try image.buildMaps();
        return image;
    }

    fn buildMaps(self: *FsImage) !void {
        try self.directories.put("", {});
        for (self.entries, 0..) |item, index| {
            const path = std.mem.trimEnd(u8, item.path, "/");
            if (!validPath(path)) return error.InvalidImagePath;
            if (self.paths.contains(path)) return error.DuplicateImagePath;
            try self.paths.put(path, index);
            switch (item.kind) {
                .file => {
                    if (item.target != null) return error.InvalidFileEntry;
                    var total: u64 = 0;
                    for (item.chunks) |chunk| {
                        total = std.math.add(u64, total, chunk.bytes) catch return error.InvalidImageIndex;
                    }
                    if (item.compression == .none and total != item.size) return error.InvalidImageIndex;
                },
                .directory => {
                    if (item.target != null or item.chunks.len != 0) return error.InvalidDirectoryEntry;
                    try self.directories.put(path, {});
                },
                .symlink => {
                    if (item.target == null or item.target.?.len == 0 or item.chunks.len != 0) return error.InvalidSymlinkEntry;
                    if (std.mem.indexOfScalar(u8, item.target.?, 0) != null) return error.InvalidSymlinkEntry;
                },
            }
        }
        for (self.entries) |item| {
            const path = std.mem.trimEnd(u8, item.path, "/");
            var slash = std.mem.indexOfScalar(u8, path, '/');
            while (slash) |position| {
                const parent = path[0..position];
                if (self.paths.get(parent)) |parent_index| {
                    if (self.entries[parent_index].kind != .directory) return error.InvalidImagePath;
                }
                try self.directories.put(parent, {});
                slash = std.mem.indexOfScalarPos(u8, path, position + 1, '/');
            }
        }
    }
};

const Loader = struct {
    allocator: std.mem.Allocator,
    source: block.BlockSource,
    arena: std.mem.Allocator,
    entries: std.ArrayList(FsEntry),
    stack: std.AutoHashMap([32]u8, void),

    fn loadDirectory(self: *Loader, path: []const u8, hash: [32]u8, mode: u32) !void {
        if (self.stack.contains(hash)) return error.CyclicMetadata;
        try self.stack.put(hash, {});
        defer _ = self.stack.remove(hash);

        const bytes = (try self.source.get(self.allocator, hash)) orelse return error.MissingMetadataBlock;
        defer self.allocator.free(bytes);
        const current = try block.Block.parse(bytes);
        if (current.header.body_format != .json) return error.UnsupportedMetadataFormat;
        const parsed = try std.json.parseFromSlice(DirectoryData, self.allocator, current.data(), .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
        defer parsed.deinit();
        if (parsed.value.version != 1 or !std.mem.eql(u8, parsed.value.kind, "directory")) return error.InvalidDirectoryBlock;

        if (path.len > 0) {
            try self.entries.append(self.arena, .{
                .path = try self.arena.dupe(u8, path),
                .kind = .directory,
                .mode = mode,
            });
        }

        for (parsed.value.entries) |child| {
            if (!validName(child.name)) return error.InvalidEntryName;
            const child_path = if (path.len == 0)
                try self.arena.dupe(u8, child.name)
            else
                try std.fs.path.join(self.arena, &.{ path, child.name });
            const kind = kindFromString(child.kind) orelse return error.InvalidEntryKind;
            switch (kind) {
                .directory => {
                    const ref = child.ref orelse return error.MissingDirectoryReference;
                    if (ref == 0) return error.InvalidDirectoryReference;
                    const target = try current.edge(ref);
                    const reference = try format.Reference.decodeValue(target.value);
                    if (reference.body_format != .json) return error.InvalidDirectoryReference;
                    try self.loadDirectory(child_path, target.hash, child.mode);
                },
                .file => {
                    const ref = child.ref orelse return error.MissingFileReference;
                    if (ref == 0) return error.InvalidFileReference;
                    const target = try current.edge(ref);
                    const reference = try format.Reference.decodeValue(target.value);
                    if (reference.body_format != .json) return error.InvalidFileReference;
                    try self.loadFile(child_path, child.mode, target.hash);
                },
                .symlink => {
                    const target = child.target orelse return error.MissingSymlinkTarget;
                    try self.entries.append(self.arena, .{
                        .path = child_path,
                        .kind = .symlink,
                        .mode = child.mode,
                        .target = try self.arena.dupe(u8, target),
                    });
                },
            }
        }
    }

    fn loadFile(self: *Loader, path: []const u8, mode: u32, hash: [32]u8) !void {
        const bytes = (try self.source.get(self.allocator, hash)) orelse return error.MissingMetadataBlock;
        defer self.allocator.free(bytes);
        const current = try block.Block.parse(bytes);
        if (current.header.body_format != .json) return error.UnsupportedMetadataFormat;
        const parsed = try std.json.parseFromSlice(FileData, self.allocator, current.data(), .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
        defer parsed.deinit();
        if (parsed.value.version != 1 or !std.mem.eql(u8, parsed.value.kind, "file")) return error.InvalidFileBlock;
        const compression = compressionFromString(parsed.value.compression) orelse return error.UnsupportedImageCompression;

        var chunks: std.ArrayList(Chunk) = .empty;
        var index: usize = 1;
        while (index < current.header.edge_count) : (index += 1) {
            const edge = try current.edge(index);
            const reference = try format.Reference.decodeValue(edge.value);
            if (reference.relation != fs_relation_chunk) continue;
            try chunks.append(self.arena, .{ .hash = edge.hash, .bytes = reference.argument });
        }
        try self.entries.append(self.arena, .{
            .path = try self.arena.dupe(u8, path),
            .kind = .file,
            .size = parsed.value.size,
            .mode = if (mode == 0) parsed.value.mode else mode,
            .compression = compression,
            .chunks = try chunks.toOwnedSlice(self.arena),
        });
    }
};

fn entryLessThan(_: void, a: FsEntry, b: FsEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn duplicateChunks(allocator: std.mem.Allocator, input: []const Chunk) ![]const Chunk {
    if (input.len == 0) return &.{};
    const chunks = try allocator.alloc(Chunk, input.len);
    @memcpy(chunks, input);
    return chunks;
}

fn normalizePath(allocator: std.mem.Allocator, path: []const u8) ![]const u8 {
    const trimmed = std.mem.trim(u8, path, "/");
    if (trimmed.len == 0) return error.InvalidPath;
    if (std.mem.indexOfScalar(u8, trimmed, 0) != null) return error.InvalidPath;
    var parts = std.mem.splitScalar(u8, trimmed, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return error.InvalidPath;
    }
    return allocator.dupe(u8, trimmed);
}

fn validName(name: []const u8) bool {
    if (name.len == 0 or std.mem.indexOfScalar(u8, name, 0) != null) return false;
    if (std.mem.indexOfScalar(u8, name, '/') != null) return false;
    return !std.mem.eql(u8, name, ".") and !std.mem.eql(u8, name, "..");
}

fn validPath(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or path[path.len - 1] == '/') return false;
    if (std.mem.indexOfScalar(u8, path, 0) != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

fn dirname(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return "";
    return path[0..slash];
}

fn basename(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return path;
    return path[slash + 1 ..];
}

test "filesystem tree writes and reads through a fake block store" {
    const FakeStore = struct {
        blocks: std.AutoHashMap([32]u8, []u8),

        fn init(allocator: std.mem.Allocator) @This() {
            return .{ .blocks = std.AutoHashMap([32]u8, []u8).init(allocator) };
        }

        fn deinit(self: *@This()) void {
            var it = self.blocks.valueIterator();
            while (it.next()) |bytes| self.blocks.allocator.free(bytes.*);
            self.blocks.deinit();
        }

        pub fn put(self: *@This(), payload: []const u8) ![32]u8 {
            const hash = format.sha256(payload);
            if (!self.blocks.contains(hash)) {
                try self.blocks.put(hash, try self.blocks.allocator.dupe(u8, payload));
            }
            return hash;
        }

        fn get(self: *@This(), allocator: std.mem.Allocator, hash: [32]u8) !?[]u8 {
            const bytes = self.blocks.get(hash) orelse return null;
            return @as(?[]u8, try allocator.dupe(u8, bytes));
        }
    };

    const allocator = std.testing.allocator;
    var store = FakeStore.init(allocator);
    defer store.deinit();

    const content = "hello metadata blocks";
    const content_hash = try store.put(content);
    const chunks = [_]Chunk{.{ .hash = content_hash, .bytes = content.len }};
    const entries = [_]FsEntry{
        .{ .path = "etc", .kind = .directory, .mode = 0o555 },
        .{ .path = "etc/hello.txt", .kind = .file, .size = content.len, .mode = 0o444, .chunks = &chunks },
        .{ .path = "etc/link", .kind = .symlink, .target = "hello.txt", .mode = 0o777 },
    };
    const root_hash = try writeFsTree(allocator, block.sinkFor(&store), &entries);

    const source = block.BlockSource{
        .context = &store,
        .get_fn = struct {
            fn get(context: *anyopaque, alloc: std.mem.Allocator, hash: [32]u8) anyerror!?[]u8 {
                const typed: *FakeStore = @ptrCast(@alignCast(context));
                return typed.get(alloc, hash);
            }
        }.get,
    };
    var image = try FsImage.load(allocator, source, root_hash);
    defer image.deinit();
    try std.testing.expect(image.isDirectory(""));
    try std.testing.expect(image.isDirectory("etc"));
    const hello_index = image.find("etc/hello.txt") orelse return error.TestExpectedFile;
    const hello = image.entry(hello_index);
    try std.testing.expectEqual(Kind.file, hello.kind);
    try std.testing.expectEqual(@as(u64, content.len), hello.size);
    try std.testing.expectEqual(@as(usize, 1), hello.chunks.len);
    try std.testing.expectEqualSlices(u8, &content_hash, &hello.chunks[0].hash);
    const link_index = image.find("etc/link") orelse return error.TestExpectedSymlink;
    try std.testing.expectEqualStrings("hello.txt", image.entry(link_index).target.?);
}

test "legacy entries can be converted into an in-memory image" {
    const allocator = std.testing.allocator;
    var chunk_hash: [32]u8 = undefined;
    for (&chunk_hash, 0..) |*byte, index| byte.* = @intCast(index);
    const chunks = [_]Chunk{.{ .hash = chunk_hash, .bytes = 5 }};
    const entries = [_]FsEntry{
        .{ .path = "a", .kind = .directory },
        .{ .path = "a/b", .kind = .file, .size = 5, .chunks = &chunks },
    };
    var image = try FsImage.fromEntries(allocator, &entries);
    defer image.deinit();
    try std.testing.expect(image.isDirectory("a"));
    try std.testing.expectEqual(@as(usize, 2), image.entries.len);
}

test "filesystem writer rejects duplicate paths and non-directory parents" {
    const FakeStore = struct {
        pub fn put(_: *@This(), payload: []const u8) ![32]u8 {
            return format.sha256(payload);
        }
    };
    var store = FakeStore{};
    const duplicate = [_]FsEntry{
        .{ .path = "a", .kind = .directory },
        .{ .path = "a", .kind = .directory },
    };
    try std.testing.expectError(error.DuplicatePath, writeFsTree(std.testing.allocator, block.sinkFor(&store), &duplicate));

    const bad_parent = [_]FsEntry{
        .{ .path = "a", .kind = .file, .size = 0 },
        .{ .path = "a/b", .kind = .file, .size = 0 },
    };
    try std.testing.expectError(error.PathParentNotDirectory, writeFsTree(std.testing.allocator, block.sinkFor(&store), &bad_parent));
}

test "embedded filesystem schema is the dev snapshot schema" {
    const allocator = std.testing.allocator;
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, fs_schema_json, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(i64, 1), parsed.value.object.get("version").?.integer);
    try std.testing.expectEqualStrings("scb.fs.snapshot", parsed.value.object.get("name").?.string);
    const root = parsed.value.object.get("fields").?.object.get("root").?.object.get("ref").?.string;
    try std.testing.expectEqualStrings("./directory.json", root);
}

test "schema block contains the schema document" {
    const FakeStore = struct {
        allocator: std.mem.Allocator,
        block: ?[]u8 = null,

        fn deinit(self: *@This()) void {
            if (self.block) |bytes| self.allocator.free(bytes);
        }

        pub fn put(self: *@This(), payload: []const u8) ![32]u8 {
            if (self.block) |bytes| self.allocator.free(bytes);
            self.block = try self.allocator.dupe(u8, payload);
            return format.sha256(payload);
        }

        pub fn get(self: *@This(), allocator: std.mem.Allocator, hash: [32]u8) !?[]u8 {
            const bytes = self.block orelse return null;
            if (!std.mem.eql(u8, &hash, &format.sha256(bytes))) return null;
            return @as(?[]u8, try allocator.dupe(u8, bytes));
        }
    };

    const allocator = std.testing.allocator;
    var store = FakeStore{ .allocator = allocator };
    defer store.deinit();
    const hash = try writeSchema(allocator, block.sinkFor(&store));
    const bytes = (try store.get(allocator, hash)) orelse return error.TestExpectedSchemaBlock;
    defer allocator.free(bytes);
    const parsed = try block.Block.parse(bytes);
    try std.testing.expectEqual(format.BodyFormat.json, parsed.header.body_format);
    try std.testing.expectEqualStrings(fs_schema_json, parsed.data());
    const zero_hash: [32]u8 = @splat(0);
    try std.testing.expectEqualSlices(u8, &zero_hash, &parsed.schemaHash());
}
