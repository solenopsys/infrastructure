const std = @import("std");
const storage = @import("store.zig");

pub const max_chunk_bytes = storage.max_block_bytes;
const pending_bytes = 2 * max_chunk_bytes;

pub const PackedFile = struct {
    chunks: []storage.Block,
    size: u64,
    digest: [32]u8,
};

/// Splits a streaming byte sequence into at-most-1-MiB payloads. The final
/// one-or-two chunks are balanced, matching layerstore and avoiding a tiny
/// BuddyBlocks allocation for the tail. The caller owns the result and its hashes.
pub fn split(allocator: std.mem.Allocator, store: *storage.Store, input: []const u8) ![]storage.Block {
    var result: std.ArrayList(storage.Block) = .empty;
    errdefer result.deinit(allocator);
    if (input.len == 0) {
        try result.append(allocator, try store.put(&.{}));
        return result.toOwnedSlice(allocator);
    }

    var offset: usize = 0;
    while (input.len - offset > pending_bytes) : (offset += max_chunk_bytes) {
        try result.append(allocator, try store.put(input[offset .. offset + max_chunk_bytes]));
    }
    const tail = input[offset..];
    const count = (tail.len + max_chunk_bytes - 1) / max_chunk_bytes;
    const base = tail.len / count;
    const extra = tail.len % count;
    var tail_offset: usize = 0;
    for (0..count) |index| {
        const amount = base + @as(usize, if (index < extra) 1 else 0);
        try result.append(allocator, try store.put(tail[tail_offset .. tail_offset + amount]));
        tail_offset += amount;
    }
    return result.toOwnedSlice(allocator);
}

/// Streams a file through a bounded 2 MiB look-behind buffer. All full chunks
/// are emitted at 1 MiB; the final tail is balanced across one or two chunks.
pub fn packReader(allocator: std.mem.Allocator, store: *storage.Store, reader: *std.Io.Reader) !PackedFile {
    var result: std.ArrayList(storage.Block) = .empty;
    errdefer result.deinit(allocator);
    const pending = try allocator.alloc(u8, pending_bytes);
    defer allocator.free(pending);
    const input = try allocator.alloc(u8, 64 * 1024);
    defer allocator.free(input);
    var pending_len: usize = 0;
    var size: u64 = 0;
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});

    while (true) {
        const amount = try reader.readSliceShort(input);
        if (amount == 0) break;
        const bytes = input[0..amount];
        hasher.update(bytes);
        size += amount;

        var offset: usize = 0;
        while (offset < bytes.len) {
            const copy_len = @min(bytes.len - offset, pending.len - pending_len);
            @memcpy(pending[pending_len .. pending_len + copy_len], bytes[offset .. offset + copy_len]);
            pending_len += copy_len;
            offset += copy_len;
            if (pending_len == pending.len) {
                try result.append(allocator, try store.put(pending[0..max_chunk_bytes]));
                std.mem.copyForwards(u8, pending[0 .. pending_len - max_chunk_bytes], pending[max_chunk_bytes..pending_len]);
                pending_len -= max_chunk_bytes;
            }
        }
    }

    if (pending_len == 0 and result.items.len == 0) {
        try result.append(allocator, try store.put(&.{}));
    } else if (pending_len > 0) {
        const count = (pending_len + max_chunk_bytes - 1) / max_chunk_bytes;
        const base = pending_len / count;
        const extra = pending_len % count;
        var offset: usize = 0;
        for (0..count) |index| {
            const length = base + @as(usize, if (index < extra) 1 else 0);
            try result.append(allocator, try store.put(pending[offset .. offset + length]));
            offset += length;
        }
    }

    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return .{ .chunks = try result.toOwnedSlice(allocator), .size = size, .digest = digest };
}

pub fn classForLength(len: usize) usize {
    return storage.blockClass(len);
}
