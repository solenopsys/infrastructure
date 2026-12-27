//! Freestanding coalescing free-list heap allocator for Detonation guest routines.
//! Replaces non-reclaiming FixedBufferAllocator in long-lived QUIC mesh and cluster
//! routines so repeated 128 KiB..1 MiB BuddyBlock transfers never exhaust guest RAM.
const std = @import("std");

pub const GuestHeap = struct {
    const min_align: usize = 16;
    const min_block_size: usize = 32;

    const FreeNode = struct {
        size: usize,
        next: ?*FreeNode,
    };

    const AllocHeader = struct {
        block_start: usize,
        block_size: usize,
    };

    comptime {
        std.debug.assert(@sizeOf(FreeNode) <= min_block_size);
        std.debug.assert(@sizeOf(AllocHeader) == min_align);
        std.debug.assert(@alignOf(FreeNode) <= min_align);
        std.debug.assert(@alignOf(AllocHeader) <= min_align);
    }

    capacity: usize = 0,
    used_bytes: usize = 0,
    free_list: ?*FreeNode = null,

    pub fn init(buffer: []u8) GuestHeap {
        const raw_start = @intFromPtr(buffer.ptr);
        const aligned_start = std.mem.alignForward(usize, raw_start, min_align);
        const raw_end = raw_start + buffer.len;
        const aligned_end = std.mem.alignBackward(usize, raw_end, min_align);
        if (aligned_end <= aligned_start or aligned_end - aligned_start < min_block_size) {
            return .{ .capacity = buffer.len, .used_bytes = 0, .free_list = null };
        }
        const node: *FreeNode = @ptrFromInt(aligned_start);
        node.* = .{
            .size = aligned_end - aligned_start,
            .next = null,
        };
        return .{
            .capacity = buffer.len,
            .used_bytes = 0,
            .free_list = node,
        };
    }

    pub fn allocator(self: *GuestHeap) std.mem.Allocator {
        return .{
            .ptr = self,
            .vtable = &.{
                .alloc = alloc,
                .resize = resize,
                .remap = remap,
                .free = free,
            },
        };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        _ = ret_addr;
        const self: *GuestHeap = @ptrCast(@alignCast(ctx));
        const req_align = @max(alignment.toByteUnits(), min_align);
        const alloc_len = @max(len, 1);

        var prev: ?*FreeNode = null;
        var curr = self.free_list;
        while (curr) |node| {
            const blk_start = @intFromPtr(node);
            const blk_end = blk_start + node.size;
            const user_start = std.mem.alignForward(usize, blk_start + @sizeOf(AllocHeader), req_align);
            const needed_end = std.mem.alignForward(usize, user_start + alloc_len, min_align);

            if (needed_end <= blk_end) {
                const remainder = blk_end - needed_end;
                var total_end = blk_end;
                if (remainder >= min_block_size) {
                    const tail: *FreeNode = @ptrFromInt(needed_end);
                    tail.* = .{ .size = remainder, .next = node.next };
                    if (prev) |p| {
                        p.next = tail;
                    } else {
                        self.free_list = tail;
                    }
                    total_end = needed_end;
                } else {
                    if (prev) |p| {
                        p.next = node.next;
                    } else {
                        self.free_list = node.next;
                    }
                }

                const block_size = total_end - blk_start;
                const hdr: *AllocHeader = @ptrFromInt(user_start - @sizeOf(AllocHeader));
                hdr.* = .{
                    .block_start = blk_start,
                    .block_size = block_size,
                };
                self.used_bytes += block_size;
                return @ptrFromInt(user_start);
            }
            prev = node;
            curr = node.next;
        }
        return null;
    }

    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        _ = alignment;
        _ = ret_addr;
        const self: *GuestHeap = @ptrCast(@alignCast(ctx));
        if (memory.len == 0) return new_len == 0;
        const user_start = @intFromPtr(memory.ptr);
        const hdr: *AllocHeader = @ptrFromInt(user_start - @sizeOf(AllocHeader));
        const blk_start = hdr.block_start;
        const blk_end = blk_start + hdr.block_size;
        const needed_end = std.mem.alignForward(usize, user_start + @max(new_len, 1), min_align);

        if (needed_end <= blk_end) {
            const remainder = blk_end - needed_end;
            if (remainder >= min_block_size) {
                hdr.block_size = needed_end - blk_start;
                self.used_bytes -= remainder;
                self.insertFree(needed_end, remainder);
            }
            return true;
        }

        const extra_needed = needed_end - blk_end;
        var prev: ?*FreeNode = null;
        var curr = self.free_list;
        while (curr) |node| {
            const node_start = @intFromPtr(node);
            if (node_start == blk_end) {
                if (node.size < extra_needed) return false;
                const remainder = node.size - extra_needed;
                var taken = node.size;
                if (remainder >= min_block_size) {
                    const tail: *FreeNode = @ptrFromInt(needed_end);
                    tail.* = .{ .size = remainder, .next = node.next };
                    if (prev) |p| {
                        p.next = tail;
                    } else {
                        self.free_list = tail;
                    }
                    taken = extra_needed;
                } else {
                    if (prev) |p| {
                        p.next = node.next;
                    } else {
                        self.free_list = node.next;
                    }
                }
                hdr.block_size += taken;
                self.used_bytes += taken;
                return true;
            }
            if (node_start > blk_end) break;
            prev = node;
            curr = node.next;
        }
        return false;
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        if (resize(ctx, memory, alignment, new_len, ret_addr)) return memory.ptr;
        const new_ptr = alloc(ctx, new_len, alignment, ret_addr) orelse return null;
        const copy_len = @min(memory.len, new_len);
        @memcpy(new_ptr[0..copy_len], memory[0..copy_len]);
        free(ctx, memory, alignment, ret_addr);
        return new_ptr;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        _ = alignment;
        _ = ret_addr;
        const self: *GuestHeap = @ptrCast(@alignCast(ctx));
        if (memory.len == 0) return;
        const user_start = @intFromPtr(memory.ptr);
        const hdr: *const AllocHeader = @ptrFromInt(user_start - @sizeOf(AllocHeader));
        const blk_start = hdr.block_start;
        const blk_size = hdr.block_size;
        self.used_bytes -= blk_size;
        self.insertFree(blk_start, blk_size);
    }

    fn insertFree(self: *GuestHeap, blk_start: usize, blk_size: usize) void {
        const blk_end = blk_start + blk_size;
        var prev: ?*FreeNode = null;
        var curr = self.free_list;
        while (curr) |node| {
            if (@intFromPtr(node) > blk_start) break;
            prev = node;
            curr = node.next;
        }

        const new_node: *FreeNode = @ptrFromInt(blk_start);
        new_node.* = .{ .size = blk_size, .next = curr };

        // Coalesce with next free block if contiguous.
        if (curr) |next_node| {
            if (blk_end == @intFromPtr(next_node)) {
                new_node.size += next_node.size;
                new_node.next = next_node.next;
            }
        }

        // Coalesce with previous free block if contiguous.
        if (prev) |prev_node| {
            if (@intFromPtr(prev_node) + prev_node.size == blk_start) {
                prev_node.size += new_node.size;
                prev_node.next = new_node.next;
            } else {
                prev_node.next = new_node;
            }
        } else {
            self.free_list = new_node;
        }
    }
};

test "reclaims repeated 1 MiB allocations without exhausting 4 MiB heap" {
    const kib: usize = 1024;
    const mib: usize = 1024 * kib;
    var backing: [4 * mib]u8 align(16) = undefined;
    var heap = GuestHeap.init(&backing);
    const a = heap.allocator();

    for (0..100) |i| {
        const buf = try a.alloc(u8, 1 * mib);
        buf[0] = @truncate(i);
        buf[buf.len - 1] = @truncate(i ^ 0xaa);
        a.free(buf);
    }
    try std.testing.expectEqual(@as(usize, 0), heap.used_bytes);
    try std.testing.expect(heap.free_list != null);
    try std.testing.expect(heap.free_list.?.next == null);
    try std.testing.expectEqual(@as(usize, 4 * mib), heap.free_list.?.size);
}

test "coalesces fragmented blocks and supports page alignment and remap" {
    const kib: usize = 1024;
    const page_size: usize = 4 * kib;
    var backing: [256 * kib]u8 align(page_size) = undefined;
    var heap = GuestHeap.init(&backing);
    const a = heap.allocator();

    const p1 = try a.alignedAlloc(u8, .fromByteUnits(page_size), page_size);
    const p2 = try a.alloc(u8, 1234);
    const p3 = try a.alignedAlloc(u8, .@"64", 8 * kib);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(p1.ptr) % page_size);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(p3.ptr) % 64);

    @memset(p2, 0x5a);
    const grown = try a.realloc(p2, 16 * kib);
    try std.testing.expectEqual(@as(u8, 0x5a), grown[0]);
    try std.testing.expectEqual(@as(u8, 0x5a), grown[1233]);

    // Free in non-linear order to exercise both forward and backward coalescing.
    a.free(p3);
    a.free(p1);
    a.free(grown);

    try std.testing.expectEqual(@as(usize, 0), heap.used_bytes);
    try std.testing.expect(heap.free_list != null);
    try std.testing.expect(heap.free_list.?.next == null);
    try std.testing.expectEqual(@as(usize, 256 * kib), heap.free_list.?.size);
}
