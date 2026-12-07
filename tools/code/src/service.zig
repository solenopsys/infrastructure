const std = @import("std");
const block_store = @import("store.zig");
const chunker = @import("chunk.zig");

pub const Context = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    dir: std.Io.Dir,
    mosaic_key: []const u8,
    output: std.Io.Writer.Allocating,
    output_failed: bool = false,

    pub fn open(allocator: std.mem.Allocator, io: std.Io, workdir: []const u8, mosaic_key: []const u8) !Context {
        const path = if (workdir.len == 0) "." else workdir;
        const dir = try std.Io.Dir.cwd().openDir(io, path, .{});
        errdefer dir.close(io);
        return .{
            .allocator = allocator,
            .io = io,
            .dir = dir,
            .mosaic_key = try allocator.dupe(u8, mosaic_key),
            .output = std.Io.Writer.Allocating.init(allocator),
        };
    }

    pub fn deinit(self: *Context) void {
        self.dir.close(self.io);
        self.allocator.free(self.mosaic_key);
        self.output.deinit();
        self.* = undefined;
    }

    fn print(self: *Context, comptime format: []const u8, args: anytype) void {
        self.output.writer.print(format, args) catch {
            self.output_failed = true;
        };
    }

    pub fn takeOutput(self: *Context) ![]u8 {
        if (self.output_failed) return error.OutputWriteFailed;
        var list = self.output.toArrayList();
        return list.toOwnedSlice(self.allocator);
    }
};

const State = struct {
    head: ?[]const u8 = null,
    staged: ?[]const u8 = null,
    version: u32 = 1,
};

const StateDisk = struct {
    head: ?[]const u8 = null,
    staged: ?std.json.Value = null,
    version: u32 = 1,
};

const legacy_default_mosaic_url = "http://127.0.0.1:8089/mosaic/blocks";

const Config = struct {
    store: []const u8 = "",
    mosaic_url: ?[]const u8 = null,
    version: u32 = 1,

    fn location(self: Config) []const u8 {
        if (self.store.len > 0) return self.store;
        // Older repositories wrote the old default Mosaic URL implicitly.
        // Treat that value as "not specified" and use the local Ptah socket.
        if (self.mosaic_url) |url| {
            if (!std.mem.eql(u8, url, legacy_default_mosaic_url)) return url;
        }
        return block_store.default_local_socket;
    }
};

const FileRef = struct {
    hash: ?[]const u8 = null,
    kind: []const u8 = "file",
    mode: ?[]const u8 = null,
    op: []const u8 = "put",
    path: []const u8,
};

const ChunkRef = struct {
    bytes: usize,
    hash: []const u8,
};

const FileObject = struct {
    chunks: []const ChunkRef,
    codec: []const u8 = "none",
    digest: []const u8,
    size: u64,
    type: []const u8 = "file",
    v: u32 = 1,
};

const TreeEntry = struct {
    hash: []const u8,
    kind: []const u8,
    mode: []const u8 = "0755",
    name: []const u8,
};

const TreeObject = struct {
    entries: []const TreeEntry,
    type: []const u8 = "tree",
    v: u32 = 1,
};

const CommitObject = struct {
    author: []const u8 = "",
    message: []const u8,
    parent: []const u8 = "",
    time_ns: []const u8,
    tree: []const u8,
    type: []const u8 = "commit",
    status: []const u8 = "committed",
    v: u32 = 1,
};

const ParsedCommit = struct {
    type: []const u8,
    v: u32,
    parent: []const u8 = "",
    tree: []const u8,
    message: []const u8,
    author: []const u8 = "",
    time_ns: []const u8,
    status: []const u8 = "committed",
};

const ParsedTree = struct {
    type: []const u8,
    v: u32,
    entries: []const TreeEntry,
};

const ParsedFile = struct {
    type: []const u8,
    v: u32,
    codec: []const u8,
    size: u64,
    digest: []const u8,
    chunks: []const ChunkRef,
};

pub fn initialize(ctx: *Context, allocator: std.mem.Allocator, target: []const u8) !void {
    try ctx.dir.createDirPath(ctx.io, ".repo");
    if (ctx.dir.access(ctx.io, ".repo/state.json", .{})) |_| return error.RepositoryAlreadyExists else |_| {}

    const config = try stringify(allocator, Config{ .store = target });
    defer allocator.free(config);
    const state = try stringify(allocator, State{});
    defer allocator.free(state);
    try writeFile(ctx, ".repo/config.json", config);
    try writeFile(ctx, ".repo/state.json", state);

    ctx.print("Initialized CODE repository (store: {s})\n", .{if (target.len == 0) block_store.default_local_socket else target});
}

pub fn addFiles(ctx: *Context, allocator: std.mem.Allocator, paths: []const []const u8) !void {
    var state = try loadState(ctx, allocator);
    defer freeState(allocator, &state);
    var store = try openStore(ctx, allocator);
    defer store.deinit();

    var files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, files.items);
        files.deinit(allocator);
    }
    try loadStagedOrHeadFiles(allocator, &store, state, &files);
    var added: usize = 0;

    for (paths) |path| {
        try validatePath(path);
        try addPathRecursive(ctx, allocator, &store, &files, &added, path);
    }
    if (added == 0) return error.NoPathsProvided;

    try writeStagedTree(ctx, allocator, &store, &state, files.items);
    try saveState(ctx, allocator, &state);
}

fn addPathRecursive(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, files: *std.ArrayList(FileRef), added: *usize, path: []const u8) !void {
    const stat = ctx.dir.statFile(ctx.io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    switch (stat.kind) {
        .file => try stageFile(ctx, allocator, store, files, added, path),
        .directory => {
            var directory = try ctx.dir.openDir(ctx.io, path, .{ .iterate = true });
            defer directory.close(ctx.io);
            var iterator = directory.iterate();
            while (try iterator.next(ctx.io)) |entry| {
                if (skipRecursiveEntry(entry.name)) continue;
                const child = try std.fs.path.join(allocator, &.{ path, entry.name });
                defer allocator.free(child);
                try validatePath(child);
                try addPathRecursive(ctx, allocator, store, files, added, child);
            }
        },
        else => {},
    }
}

fn skipRecursiveEntry(name: []const u8) bool {
    const skipped = [_][]const u8{ ".repo", ".git", ".zig-cache", "zig-out", "node_modules" };
    for (skipped) |entry| if (std.mem.eql(u8, name, entry)) return true;
    return false;
}

fn stageFile(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, files: *std.ArrayList(FileRef), added: *usize, path: []const u8) !void {
    var file = try ctx.dir.openFile(ctx.io, path, .{});
    defer file.close(ctx.io);
    var source_buffer: [64 * 1024]u8 = undefined;
    var source = file.readerStreaming(ctx.io, &source_buffer);
    const packed_file = try chunker.packReader(allocator, store, &source.interface);
    defer allocator.free(packed_file.chunks);
    const chunk_refs = try allocator.alloc(ChunkRef, packed_file.chunks.len);
    defer allocator.free(chunk_refs);
    for (packed_file.chunks, 0..) |item, index| {
        const hash = try block_store.hashText(allocator, item.hash);
        chunk_refs[index] = .{ .hash = hash, .bytes = item.bytes };
    }
    defer for (chunk_refs) |item| allocator.free(@constCast(item.hash));

    const digest_text = try block_store.hashText(allocator, packed_file.digest);
    defer allocator.free(digest_text);
    const manifest_json = try stringify(allocator, FileObject{
        .size = packed_file.size,
        .digest = digest_text,
        .chunks = chunk_refs,
    });
    defer allocator.free(manifest_json);
    const manifest = try store.put(manifest_json);
    const manifest_hash = try block_store.hashText(allocator, manifest.hash);

    var replaced = false;
    for (files.items) |*record| {
        if (std.mem.eql(u8, record.path, path)) {
            if (record.hash) |old_hash| allocator.free(@constCast(old_hash));
            if (record.mode) |old_mode| allocator.free(@constCast(old_mode));
            allocator.free(@constCast(record.op));
            record.hash = manifest_hash;
            record.mode = try allocator.dupe(u8, "0644");
            record.op = try allocator.dupe(u8, "put");
            replaced = true;
            break;
        }
    }
    if (!replaced) try files.append(allocator, .{
        .path = try allocator.dupe(u8, path),
        .hash = manifest_hash,
        .kind = try allocator.dupe(u8, "file"),
        .mode = try allocator.dupe(u8, "0644"),
        .op = try allocator.dupe(u8, "put"),
    });
    added.* += 1;
    ctx.print("staged {s}\n", .{path});
}

fn loadStagedOrHeadFiles(allocator: std.mem.Allocator, store: *block_store.Store, state: State, files: *std.ArrayList(FileRef)) !void {
    if (state.staged) |staged| {
        try collectCommitFiles(allocator, store, staged, files);
    } else if (state.head) |head| {
        try collectCommitFiles(allocator, store, head, files);
    }
}

fn writeStagedTree(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, state: *State, files: []const FileRef) !void {
    const tree_hash = try buildTree(allocator, store, files, "");
    defer allocator.free(tree_hash);
    const now = try std.fmt.allocPrint(allocator, "{d}", .{std.Io.Timestamp.now(ctx.io, .real).nanoseconds});
    defer allocator.free(now);
    const json = try stringify(allocator, CommitObject{
        .parent = state.head orelse "",
        .tree = tree_hash,
        .message = "",
        .time_ns = now,
        .status = "staged",
    });
    defer allocator.free(json);
    const stored = try store.put(json);
    const staged_hash = try block_store.hashText(allocator, stored.hash);
    try store.setReference("code-staged", staged_hash, try logicalSize(allocator, store, files));
    if (state.staged) |old| allocator.free(@constCast(old));
    state.staged = staged_hash;
}

fn logicalSize(allocator: std.mem.Allocator, store: *block_store.Store, files: []const FileRef) !u64 {
    var total: u64 = 0;
    for (files) |file| {
        const manifest_json = try store.getJson(try block_store.parseHash(file.hash orelse continue));
        defer allocator.free(manifest_json);
        const parsed = try std.json.parseFromSlice(ParsedFile, allocator, manifest_json, .{});
        defer parsed.deinit();
        total = std.math.add(u64, total, parsed.value.size) catch return error.SizeOverflow;
    }
    return total;
}

pub fn removeFiles(ctx: *Context, allocator: std.mem.Allocator, paths: []const []const u8) !void {
    var state = try loadState(ctx, allocator);
    defer freeState(allocator, &state);
    var store = try openStore(ctx, allocator);
    defer store.deinit();

    var files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, files.items);
        files.deinit(allocator);
    }
    try loadStagedOrHeadFiles(allocator, &store, state, &files);
    var removed: usize = 0;
    for (paths) |path| {
        try validatePath(path);
        var index: usize = 0;
        while (index < files.items.len) : (index += 1) {
            if (!std.mem.eql(u8, files.items[index].path, path)) continue;
            freeFileRef(allocator, files.items[index]);
            _ = files.orderedRemove(index);
            removed += 1;
            break;
        }
    }
    if (removed == 0) return error.NoPathsProvided;

    try writeStagedTree(ctx, allocator, &store, &state, files.items);
    try saveState(ctx, allocator, &state);
    ctx.print("staged deletion of {d} path(s)\n", .{removed});
}

pub fn status(ctx: *Context, allocator: std.mem.Allocator) !void {
    const state = try loadState(ctx, allocator);
    defer freeState(allocator, @constCast(&state));
    var store = try openStore(ctx, allocator);
    defer store.deinit();
    if (state.head) |head| ctx.print("HEAD {s}\n", .{head});

    var files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, files.items);
        files.deinit(allocator);
    }

    if (state.staged) |staged| {
        try collectCommitFiles(allocator, &store, staged, &files);
        ctx.print("Staged snapshot {s}\n", .{staged});
        ctx.print("Staged files ({d}):\n", .{files.items.len});
        for (files.items) |file| ctx.print("  {s}\n", .{file.path});
        return;
    }

    if (state.head) |head| {
        try collectCommitFiles(allocator, &store, head, &files);
        var changed: usize = 0;
        for (files.items) |file| {
            const manifest_json = try store.getJson(try block_store.parseHash(file.hash orelse return error.InvalidTreeEntry));
            defer allocator.free(manifest_json);
            const manifest = try std.json.parseFromSlice(ParsedFile, allocator, manifest_json, .{});
            defer manifest.deinit();
            const actual = hashFile(ctx, allocator, file.path) catch |err| switch (err) {
                error.FileNotFound => {
                    ctx.print("deleted  {s}\n", .{file.path});
                    changed += 1;
                    continue;
                },
                else => return err,
            };
            const expected_digest = try block_store.parseHash(manifest.value.digest);
            if (actual.size != manifest.value.size or !std.mem.eql(u8, &actual.digest, &expected_digest)) {
                ctx.print("modified {s}\n", .{file.path});
                changed += 1;
            }
        }
        if (changed == 0) ctx.print("Working tree clean for tracked files\n", .{});
    } else {
        ctx.print("No commits yet\n", .{});
    }
    ctx.print("No staged files\n", .{});
}

pub fn commit(ctx: *Context, allocator: std.mem.Allocator, message: []const u8) !void {
    var state = try loadState(ctx, allocator);
    defer freeState(allocator, &state);
    const staged_hash = state.staged orelse return error.NothingToCommit;

    var store = try openStore(ctx, allocator);
    defer store.deinit();
    const staged_json = try store.getJson(try block_store.parseHash(staged_hash));
    defer allocator.free(staged_json);
    const staged = try std.json.parseFromSlice(ParsedCommit, allocator, staged_json, .{});
    defer staged.deinit();
    if (!std.mem.eql(u8, staged.value.status, "staged")) return error.InvalidStagedBlock;

    const now = try std.fmt.allocPrint(allocator, "{d}", .{std.Io.Timestamp.now(ctx.io, .real).nanoseconds});
    defer allocator.free(now);
    const commit_json = try stringify(allocator, CommitObject{
        .parent = state.head orelse "",
        .tree = staged.value.tree,
        .message = message,
        .time_ns = now,
        .status = "committed",
    });
    defer allocator.free(commit_json);
    const stored_commit = try store.put(commit_json);
    const new_head = try block_store.hashText(allocator, stored_commit.hash);
    errdefer allocator.free(new_head);
    var committed_files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, committed_files.items);
        committed_files.deinit(allocator);
    }
    try collectTreeFiles(allocator, &store, staged.value.tree, "", &committed_files);
    try store.setReference("code", new_head, try logicalSize(allocator, &store, committed_files.items));
    if (state.head) |old_head| allocator.free(@constCast(old_head));
    state.head = new_head;
    allocator.free(@constCast(staged_hash));
    state.staged = null;
    try saveState(ctx, allocator, &state);
    ctx.print("[{s}] {s}\n", .{ new_head, message });
}

pub fn showLog(ctx: *Context, allocator: std.mem.Allocator) !void {
    const state = try loadState(ctx, allocator);
    defer freeState(allocator, @constCast(&state));
    var store = try openStore(ctx, allocator);
    defer store.deinit();
    var cursor: ?[]u8 = if (state.head) |head| try allocator.dupe(u8, head) else null;
    while (cursor) |hash_text| {
        defer allocator.free(hash_text);
        const digest = try block_store.parseHash(hash_text);
        const json = try store.getJson(digest);
        defer allocator.free(json);
        const parsed = try std.json.parseFromSlice(ParsedCommit, allocator, json, .{});
        defer parsed.deinit();
        ctx.print("commit {s}\n    {s}\n\n", .{ hash_text, parsed.value.message });
        cursor = if (parsed.value.parent.len == 0) null else try allocator.dupe(u8, parsed.value.parent);
    }
}

pub fn verifyRoot(ctx: *Context, allocator: std.mem.Allocator, root_hash: []const u8) !void {
    _ = try block_store.parseHash(root_hash);
    var store = try openStore(ctx, allocator);
    defer store.deinit();
    try verifyClosure(allocator, &store, root_hash);
    ctx.print("verified {s}\n", .{root_hash});
}

pub fn checkout(ctx: *Context, allocator: std.mem.Allocator, target_hash: []const u8) !void {
    _ = try block_store.parseHash(target_hash);
    var state = try loadState(ctx, allocator);
    defer freeState(allocator, &state);
    if (state.staged != null) return error.StagedChanges;
    var store = try openStore(ctx, allocator);
    defer store.deinit();
    try restoreCommit(ctx, allocator, &store, state.head, target_hash);
    try replaceOptional(allocator, &state.head, target_hash);
    try saveState(ctx, allocator, &state);
    ctx.print("checked out {s}\n", .{target_hash});
}

pub fn reset(ctx: *Context, allocator: std.mem.Allocator) !void {
    var state = try loadState(ctx, allocator);
    defer freeState(allocator, &state);
    if (state.staged) |staged| {
        allocator.free(@constCast(staged));
        state.staged = null;
    }
    try saveState(ctx, allocator, &state);
    ctx.print("staged changes cleared\n", .{});
}

fn restoreCommit(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, old_head: ?[]const u8, target: []const u8) !void {
    var current_files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, current_files.items);
        current_files.deinit(allocator);
    }
    if (old_head) |head| try collectCommitFiles(allocator, store, head, &current_files);
    var target_files: std.ArrayList(FileRef) = .empty;
    defer {
        freeFileList(allocator, target_files.items);
        target_files.deinit(allocator);
    }
    try collectCommitFiles(allocator, store, target, &target_files);

    try assertCleanAndNoCollisions(ctx, allocator, store, current_files.items, target_files.items);
    for (target_files.items) |file| try restoreFile(ctx, allocator, store, file);

    for (current_files.items) |old_file| {
        if (containsPath(target_files.items, old_file.path)) continue;
        ctx.dir.deleteFile(ctx.io, old_file.path) catch |err| switch (err) {
            error.FileNotFound => {},
            else => return err,
        };
    }
}

fn assertCleanAndNoCollisions(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, current: []const FileRef, target: []const FileRef) !void {
    for (current) |file| {
        const path = file.path;
        const expected_hash = file.hash orelse return error.InvalidTreeEntry;
        const manifest_json = try store.getJson(try block_store.parseHash(expected_hash));
        defer allocator.free(manifest_json);
        const parsed = try std.json.parseFromSlice(ParsedFile, allocator, manifest_json, .{});
        defer parsed.deinit();
        const actual = hashFile(ctx, allocator, path) catch return error.DirtyWorktree;
        if (actual.size != parsed.value.size or !std.mem.eql(u8, &actual.digest, &try block_store.parseHash(parsed.value.digest))) return error.DirtyWorktree;
    }
    for (target) |file| {
        if (!pathExists(ctx, file.path)) continue;
        if (!containsPath(current, file.path)) return error.UntrackedCollision;
    }
}

const FileDigest = struct { size: u64, digest: [32]u8 };

fn hashFile(ctx: *Context, allocator: std.mem.Allocator, path: []const u8) !FileDigest {
    var file = try ctx.dir.openFile(ctx.io, path, .{});
    defer file.close(ctx.io);
    var input: [64 * 1024]u8 = undefined;
    var source = file.readerStreaming(ctx.io, &input);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var size: u64 = 0;
    const buffer = try allocator.alloc(u8, 64 * 1024);
    defer allocator.free(buffer);
    while (true) {
        const amount = try source.interface.readSliceShort(buffer);
        if (amount == 0) break;
        hasher.update(buffer[0..amount]);
        size += amount;
    }
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return .{ .size = size, .digest = digest };
}

fn restoreFile(ctx: *Context, allocator: std.mem.Allocator, store: *block_store.Store, file_ref: FileRef) !void {
    const manifest_hash = file_ref.hash orelse return error.InvalidTreeEntry;
    const manifest_json = try store.getJson(try block_store.parseHash(manifest_hash));
    defer allocator.free(manifest_json);
    const parsed = try std.json.parseFromSlice(ParsedFile, allocator, manifest_json, .{});
    defer parsed.deinit();
    if (!std.mem.eql(u8, parsed.value.type, "file") or parsed.value.v != 1 or !std.mem.eql(u8, parsed.value.codec, "none")) return error.UnsupportedFileObject;
    try validatePath(file_ref.path);
    if (std.fs.path.dirname(file_ref.path)) |parent| try ctx.dir.createDirPath(ctx.io, parent);
    const suffix = manifest_hash[manifest_hash.len - 12 ..];
    const temporary = try std.fmt.allocPrint(allocator, "{s}.code-tmp-{s}", .{ file_ref.path, suffix });
    defer allocator.free(temporary);
    var output = try ctx.dir.createFile(ctx.io, temporary, .{ .truncate = true });
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var total: u64 = 0;
    for (parsed.value.chunks) |chunk| {
        const bytes = try store.get(try block_store.parseHash(chunk.hash), chunk.bytes);
        defer allocator.free(bytes);
        try output.writeStreamingAll(ctx.io, bytes);
        hasher.update(bytes);
        total += bytes.len;
    }
    output.close(ctx.io);
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    const expected = try block_store.parseHash(parsed.value.digest);
    if (total != parsed.value.size or !std.mem.eql(u8, &digest, &expected)) {
        ctx.dir.deleteFile(ctx.io, temporary) catch {};
        return error.FileIntegrityError;
    }
    try std.Io.Dir.rename(ctx.dir, temporary, ctx.dir, file_ref.path, ctx.io);
}

fn verifyClosure(allocator: std.mem.Allocator, store: *block_store.Store, head: []const u8) !void {
    var cursor: ?[]u8 = try allocator.dupe(u8, head);
    while (cursor) |commit_hash| {
        defer allocator.free(commit_hash);
        const json = try store.getJson(try block_store.parseHash(commit_hash));
        defer allocator.free(json);
        const parsed = try std.json.parseFromSlice(ParsedCommit, allocator, json, .{});
        defer parsed.deinit();
        try verifyTree(allocator, store, parsed.value.tree);
        cursor = if (parsed.value.parent.len == 0) null else try allocator.dupe(u8, parsed.value.parent);
    }
}

fn verifyTree(allocator: std.mem.Allocator, store: *block_store.Store, hash: []const u8) anyerror!void {
    const json = try store.getJson(try block_store.parseHash(hash));
    defer allocator.free(json);
    const parsed = try std.json.parseFromSlice(ParsedTree, allocator, json, .{});
    defer parsed.deinit();
    for (parsed.value.entries) |entry| {
        if (std.mem.eql(u8, entry.kind, "dir")) {
            try verifyTree(allocator, store, entry.hash);
        } else if (std.mem.eql(u8, entry.kind, "file")) {
            const manifest = try store.getJson(try block_store.parseHash(entry.hash));
            defer allocator.free(manifest);
            const parsed_file = try std.json.parseFromSlice(ParsedFile, allocator, manifest, .{});
            defer parsed_file.deinit();
            if (!std.mem.eql(u8, parsed_file.value.type, "file") or parsed_file.value.v != 1) return error.InvalidFileObject;
            for (parsed_file.value.chunks) |chunk| {
                const bytes = try store.get(try block_store.parseHash(chunk.hash), chunk.bytes);
                allocator.free(bytes);
            }
        } else return error.UnsupportedTreeEntry;
    }
}

fn saveState(ctx: *Context, allocator: std.mem.Allocator, state: *const State) !void {
    const json = try stringify(allocator, state.*);
    defer allocator.free(json);
    try writeFile(ctx, ".repo/state.json", json);
}

fn replaceOptional(allocator: std.mem.Allocator, target: *?[]const u8, value: []const u8) !void {
    if (target.*) |old| allocator.free(@constCast(old));
    target.* = try allocator.dupe(u8, value);
}

fn pathExists(ctx: *Context, path: []const u8) bool {
    ctx.dir.access(ctx.io, path, .{}) catch return false;
    return true;
}

fn containsPath(files: []const FileRef, path: []const u8) bool {
    for (files) |file| if (std.mem.eql(u8, file.path, path)) return true;
    return false;
}

fn buildTree(allocator: std.mem.Allocator, store: *block_store.Store, files: []const FileRef, prefix: []const u8) anyerror![]u8 {
    var entries: std.ArrayList(TreeEntry) = .empty;
    defer {
        for (entries.items) |entry| {
            allocator.free(entry.name);
            allocator.free(entry.hash);
        }
        entries.deinit(allocator);
    }
    var seen = std.StringHashMap(void).init(allocator);
    defer seen.deinit();

    for (files) |file| {
        if (!std.mem.startsWith(u8, file.path, prefix)) continue;
        const rest = file.path[prefix.len..];
        if (rest.len == 0) continue;
        const slash = std.mem.indexOfScalar(u8, rest, '/');
        const name = if (slash) |at| rest[0..at] else rest;
        if (seen.contains(name)) continue;
        try seen.put(name, {});
        if (slash) |_| {
            const child_prefix = try std.fmt.allocPrint(allocator, "{s}{s}/", .{ prefix, name });
            defer allocator.free(child_prefix);
            const child_hash = try buildTree(allocator, store, files, child_prefix);
            try entries.append(allocator, .{
                .name = try allocator.dupe(u8, name),
                .kind = "dir",
                .hash = child_hash,
                .mode = "0755",
            });
        } else {
            const file_hash = try allocator.dupe(u8, file.hash orelse return error.InvalidTreeEntry);
            try entries.append(allocator, .{
                .name = try allocator.dupe(u8, name),
                .kind = "file",
                .hash = file_hash,
                .mode = file.mode orelse "0644",
            });
        }
    }

    std.mem.sort(TreeEntry, entries.items, {}, struct {
        fn lessThan(_: void, a: TreeEntry, b: TreeEntry) bool {
            return std.mem.lessThan(u8, a.name, b.name);
        }
    }.lessThan);
    const json = try stringify(allocator, TreeObject{ .entries = entries.items });
    defer allocator.free(json);
    const block = try store.put(json);
    return try block_store.hashText(allocator, block.hash);
}

fn collectCommitFiles(allocator: std.mem.Allocator, store: *block_store.Store, commit_hash: []const u8, files: *std.ArrayList(FileRef)) anyerror!void {
    const commit_digest = try block_store.parseHash(commit_hash);
    const commit_json = try store.getJson(commit_digest);
    defer allocator.free(commit_json);
    const parsed_commit = try std.json.parseFromSlice(ParsedCommit, allocator, commit_json, .{});
    defer parsed_commit.deinit();
    try collectTreeFiles(allocator, store, parsed_commit.value.tree, "", files);
}

fn collectTreeFiles(allocator: std.mem.Allocator, store: *block_store.Store, tree_hash: []const u8, prefix: []const u8, files: *std.ArrayList(FileRef)) anyerror!void {
    const digest = try block_store.parseHash(tree_hash);
    const json = try store.getJson(digest);
    defer allocator.free(json);
    const parsed = try std.json.parseFromSlice(ParsedTree, allocator, json, .{});
    defer parsed.deinit();
    for (parsed.value.entries) |entry| {
        const path = try std.fmt.allocPrint(allocator, "{s}{s}", .{ prefix, entry.name });
        defer allocator.free(path);
        if (std.mem.eql(u8, entry.kind, "dir")) {
            const child_prefix = try std.fmt.allocPrint(allocator, "{s}/", .{path});
            defer allocator.free(child_prefix);
            try collectTreeFiles(allocator, store, entry.hash, child_prefix, files);
        } else if (std.mem.eql(u8, entry.kind, "file")) {
            try files.append(allocator, .{
                .path = try allocator.dupe(u8, path),
                .hash = try allocator.dupe(u8, entry.hash),
                .kind = try allocator.dupe(u8, "file"),
                .mode = try allocator.dupe(u8, entry.mode),
                .op = try allocator.dupe(u8, "put"),
            });
        } else return error.UnsupportedTreeEntry;
    }
}

fn openStore(ctx: *Context, allocator: std.mem.Allocator) !block_store.Store {
    const contents = try ctx.dir.readFileAlloc(ctx.io, ".repo/config.json", allocator, .limited(1024 * 1024));
    defer allocator.free(contents);
    const parsed = try std.json.parseFromSlice(Config, allocator, contents, .{});
    defer parsed.deinit();
    const key = ctx.mosaic_key;
    return block_store.Store.open(allocator, ctx.io, parsed.value.location(), key);
}

fn loadState(ctx: *Context, allocator: std.mem.Allocator) !State {
    const contents = try ctx.dir.readFileAlloc(ctx.io, ".repo/state.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(contents);
    const parsed = try std.json.parseFromSlice(StateDisk, allocator, contents, .{});
    defer parsed.deinit();
    var staged: ?[]const u8 = null;
    if (parsed.value.staged) |value| {
        switch (value) {
            .string => |hash| staged = try allocator.dupe(u8, hash),
            // Legacy state stored the staged file list directly. It has no
            // block reference to clean up, so start with an empty staged tree.
            .array => {},
            else => return error.InvalidRepositoryState,
        }
    }
    return .{
        .version = parsed.value.version,
        .head = if (parsed.value.head) |head| try allocator.dupe(u8, head) else null,
        .staged = staged,
    };
}

fn freeFileRef(allocator: std.mem.Allocator, file: FileRef) void {
    allocator.free(@constCast(file.path));
    if (file.hash) |hash| allocator.free(@constCast(hash));
    if (file.mode) |mode| allocator.free(@constCast(mode));
    allocator.free(@constCast(file.kind));
    allocator.free(@constCast(file.op));
}

fn freeFileList(allocator: std.mem.Allocator, files: []const FileRef) void {
    for (files) |file| freeFileRef(allocator, file);
}

fn freeState(allocator: std.mem.Allocator, state: *const State) void {
    if (state.head) |head| allocator.free(@constCast(head));
    if (state.staged) |staged| allocator.free(@constCast(staged));
}

fn cloneFiles(allocator: std.mem.Allocator, files: []const FileRef) ![]FileRef {
    const copy = try allocator.alloc(FileRef, files.len);
    errdefer allocator.free(copy);
    for (files, 0..) |file, index| {
        copy[index] = .{
            .path = try allocator.dupe(u8, file.path),
            .hash = if (file.hash) |hash| try allocator.dupe(u8, hash) else null,
            .kind = try allocator.dupe(u8, file.kind),
            .mode = if (file.mode) |mode| try allocator.dupe(u8, mode) else null,
            .op = try allocator.dupe(u8, file.op),
        };
    }
    return copy;
}

fn cloneFileRef(allocator: std.mem.Allocator, file: FileRef) !FileRef {
    return .{
        .path = try allocator.dupe(u8, file.path),
        .hash = if (file.hash) |hash| try allocator.dupe(u8, hash) else null,
        .kind = try allocator.dupe(u8, file.kind),
        .mode = if (file.mode) |mode| try allocator.dupe(u8, mode) else null,
        .op = try allocator.dupe(u8, file.op),
    };
}

fn writeFile(ctx: *Context, path: []const u8, contents: []const u8) !void {
    const temporary = try std.fmt.allocPrint(ctx.allocator, "{s}.tmp", .{path});
    defer ctx.allocator.free(temporary);
    try ctx.dir.writeFile(ctx.io, .{ .sub_path = temporary, .data = contents });
    try std.Io.Dir.rename(ctx.dir, temporary, ctx.dir, path, ctx.io);
}

fn stringify(allocator: std.mem.Allocator, value: anytype) ![]u8 {
    return try std.json.Stringify.valueAlloc(allocator, value, .{ .emit_null_optional_fields = false });
}

fn validatePath(path: []const u8) !void {
    if (path.len == 0 or std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidPath;
    var components = std.mem.splitScalar(u8, path, '/');
    while (components.next()) |component| {
        if (component.len == 0 or std.mem.eql(u8, component, ".") or std.mem.eql(u8, component, "..")) return error.InvalidPath;
    }
    if (std.mem.eql(u8, path, ".repo") or std.mem.startsWith(u8, path, ".repo/")) return error.ReservedPath;
}
