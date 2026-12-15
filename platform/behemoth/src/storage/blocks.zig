const std = @import("std");
const format = @import("format.zig");
const Error = @import("../errors.zig").Error;
const Allocator = std.mem.Allocator;

pub const Hash = [32]u8;
pub const min_size = 4 * 1024;
pub const max_size = 1024 * 1024;
const header_size = 12;
pub const small_payload = min_size - header_size;
const max_payload = max_size - header_size;
const chunk_header_size = 1 + @sizeOf(Hash);

pub const Kind = enum(u8) {
    leaf = 1,
    branch = 2,
    snapshot = 3,
    schema = 4,
    column_group = 5,
    column = 6,
    overflow = 7,
    table_snapshot = 8,
    column_table_snapshot = 9,
    partition_column_group = 10,
    kv_partitioning = 11,
    kv_snapshot = 12,
    catalog_snapshot = 13,
    indexed_table_snapshot = 14,
};

pub const Stats = struct {
    blocks: usize,
    bytes: usize,
};

pub const Backing = struct {
    context: *anyopaque,
    read: *const fn (*anyopaque, Allocator, Hash) Error!?[]u8,
    write_many: *const fn (*anyopaque, []const []const u8, []const Hash) Error!void,
    flush: *const fn (*anyopaque) Error!void,
};

pub const View = struct { kind: Kind, payload: []const u8 };

pub const Lease = struct {
    view: View,
    owned: ?[]u8 = null,

    pub fn release(self: Lease, allocator: Allocator) void {
        if (self.owned) |bytes| allocator.free(bytes);
    }
};

pub const Store = struct {
    allocator: Allocator,
    blocks: std.AutoHashMapUnmanaged(Hash, []const u8) = .empty,
    bytes: usize = 0,
    backing: ?Backing = null,
    pending: std.ArrayList(Hash) = .empty,
    borrowed: bool = false,
    /// Optional counter on an isolated read session. Includes cache hits.
    reads: ?*usize = null,

    pub fn init(allocator: Allocator) Store {
        return .{ .allocator = allocator };
    }

    pub fn initBacked(allocator: Allocator, backing: Backing) Store {
        return .{ .allocator = allocator, .backing = backing };
    }

    // A file-backed operation owns its caches and staging buffers. Memory
    // stores use their original block map directly.
    pub fn fileSession(self: *Store) ?Store {
        return if (self.backing) |backing| initBacked(self.allocator, backing) else null;
    }

    pub fn borrowMemory(source: *const Store, allocator: Allocator) Store {
        std.debug.assert(source.backing == null);
        return .{ .allocator = allocator, .blocks = source.blocks, .borrowed = true };
    }

    pub fn deinit(self: *Store) void {
        if (self.borrowed) {
            self.* = undefined;
            return;
        }
        var values = self.blocks.valueIterator();
        while (values.next()) |block| self.allocator.free(block.*);
        self.blocks.deinit(self.allocator);
        self.pending.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn stats(self: *const Store) Stats {
        return .{ .blocks = self.blocks.count(), .bytes = self.bytes };
    }

    pub fn raw(self: *Store, address: Hash) Error![]const u8 {
        if (self.reads) |counter| counter.* += 1;
        if (self.blocks.get(address)) |block| return block;
        const backing = self.backing orelse return error.MissingBlock;
        const block = (try backing.read(backing.context, self.allocator, address)) orelse return error.MissingBlock;
        errdefer self.allocator.free(block);
        try self.blocks.putNoClobber(self.allocator, address, block);
        self.bytes += block.len;
        return block;
    }

    pub fn put(self: *Store, kind: Kind, contents: []const u8) Error!Hash {
        if (self.borrowed) return error.StorageFailure;
        if (contents.len > max_payload) return error.BlockTooLarge;
        const size = std.math.ceilPowerOfTwoAssert(usize, @max(min_size, header_size + contents.len));
        const block = try self.allocator.alloc(u8, size);
        errdefer self.allocator.free(block);
        @memset(block, 0);
        @memcpy(block[0..4], "BHM1");
        block[4] = @backingInt(kind);
        format.write(u32, block[8..12], @intCast(contents.len));
        @memcpy(block[header_size..][0..contents.len], contents);

        var address: Hash = undefined;
        std.crypto.hash.sha2.Sha256.hash(block, &address, .{});
        if (self.backing != null) try self.pending.ensureUnusedCapacity(self.allocator, 1);
        const result = try self.blocks.getOrPut(self.allocator, address);
        if (result.found_existing) {
            if (!std.mem.eql(u8, result.value_ptr.*, block)) return error.HashCollision;
            self.allocator.free(block);
        } else {
            result.value_ptr.* = block;
            self.bytes += block.len;
            if (self.backing != null) self.pending.appendAssumeCapacity(address);
        }
        return address;
    }

    pub fn flush(self: *Store) Error!void {
        const backing = self.backing orelse return;
        if (self.pending.items.len == 0) return;
        const payloads = try self.allocator.alloc([]const u8, self.pending.items.len);
        defer self.allocator.free(payloads);
        for (self.pending.items, payloads) |hash, *payload_bytes| {
            payload_bytes.* = self.blocks.get(hash).?;
        }
        try backing.write_many(backing.context, payloads, self.pending.items);
        try backing.flush(backing.context);
        self.pending.clearRetainingCapacity();
    }

    pub fn view(self: *Store, address: Hash) Error!View {
        return parseBlock(try self.raw(address));
    }

    pub fn lease(self: *Store, address: Hash) Error!Lease {
        if (self.reads) |counter| counter.* += 1;
        if (self.blocks.get(address)) |block| return .{ .view = try parseBlock(block) };
        const backing = self.backing orelse return error.MissingBlock;
        const block = (try backing.read(backing.context, self.allocator, address)) orelse return error.MissingBlock;
        errdefer self.allocator.free(block);
        return .{ .view = try parseBlock(block), .owned = block };
    }

    fn parseBlock(block: []const u8) Error!View {
        if (block.len < header_size or !std.mem.eql(u8, block[0..4], "BHM1")) return error.BadFormat;
        const len = try format.read(u32, block[8..12]);
        if (len > block.len - header_size) return error.BadFormat;
        return .{ .kind = try format.tag(Kind, block[4]), .payload = block[header_size..][0..len] };
    }

    pub fn payload(self: *Store, kind: Kind, address: Hash) Error![]const u8 {
        const block = try self.view(address);
        if (block.kind != kind) return error.BadFormat;
        return block.payload;
    }

    // Inline references borrow their source on read. Overflow contents are
    // assembled in the operation's arena.
    pub fn putRef(self: *Store, allocator: Allocator, bytes: []const u8, inline_limit: usize) Error![]const u8 {
        if (bytes.len <= inline_limit) {
            const result = try allocator.alloc(u8, 1 + bytes.len);
            result[0] = 0;
            @memcpy(result[1..], bytes);
            return result;
        }

        const chunk_capacity = max_payload - chunk_header_size;
        const scratch = try self.allocator.alloc(u8, @min(bytes.len, chunk_capacity) + chunk_header_size);
        defer self.allocator.free(scratch);
        var cursor = bytes.len;
        var next: ?Hash = null;
        while (cursor != 0) {
            const len = @min(cursor, chunk_capacity);
            const start = cursor - len;
            @memset(scratch[0..chunk_header_size], 0);
            if (next) |hash| {
                scratch[0] = 1;
                @memcpy(scratch[1..chunk_header_size], &hash);
            }
            @memcpy(scratch[chunk_header_size..][0..len], bytes[start..cursor]);
            next = try self.put(.overflow, scratch[0 .. chunk_header_size + len]);
            cursor = start;
        }

        const result = try allocator.alloc(u8, 1 + @sizeOf(u64) + @sizeOf(Hash));
        result[0] = 1;
        format.write(u64, result[1..], bytes.len);
        @memcpy(result[9..], &next.?);
        return result;
    }

    pub fn readRef(self: *Store, allocator: Allocator, encoded: []const u8) Error![]const u8 {
        var reader: format.Reader = .{ .remaining = encoded };
        switch (try reader.int(u8)) {
            0 => return reader.remaining,
            1 => {},
            else => return error.BadFormat,
        }
        const len = std.math.cast(usize, try reader.int(u64)) orelse return error.BadFormat;
        const head = (try reader.take(@sizeOf(Hash)))[0..@sizeOf(Hash)].*;
        try reader.done();

        const result = try allocator.alloc(u8, len);
        errdefer allocator.free(result);
        var offset: usize = 0;
        var current = head;
        while (true) {
            const leased = try self.lease(current);
            defer leased.release(self.allocator);
            if (leased.view.kind != .overflow) return error.BadFormat;
            const chunk = leased.view.payload;
            if (chunk.len <= chunk_header_size) return error.BadFormat;
            const contents = chunk[chunk_header_size..];
            if (contents.len > result.len - offset) return error.BadFormat;
            @memcpy(result[offset..][0..contents.len], contents);
            offset += contents.len;
            switch (chunk[0]) {
                0 => {
                    if (offset != len) return error.BadFormat;
                    return result;
                },
                1 => current = chunk[1..chunk_header_size].*,
                else => return error.BadFormat,
            }
        }
    }

    pub fn putObject(self: *Store, kind: Kind, bytes: []const u8) Error!Hash {
        const encoded = try self.putRef(self.allocator, bytes, max_payload - 1);
        defer self.allocator.free(encoded);
        return self.put(kind, encoded);
    }

    pub fn readObject(self: *Store, allocator: Allocator, kind: Kind, address: Hash) Error![]const u8 {
        return self.readRef(allocator, try self.payload(kind, address));
    }
};

test "borrowed lease remains available after release and absent hash is explicit" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    const h = try store.put(.leaf, "hello");
    const ref = try store.lease(h);
    try t.expect(ref.owned == null);
    ref.release(t.allocator);
    try t.expectEqualStrings("hello", (try store.view(h)).payload);
    try t.expectError(error.MissingBlock, store.lease(@splat(0)));
}
