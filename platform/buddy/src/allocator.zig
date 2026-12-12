const std = @import("std");
const fmt = @import("format.zig");

pub const BuddyBlocks = struct {
    allocator: std.mem.Allocator,
    free_by_class: [fmt.class_count]std.ArrayListUnmanaged(u64),
    managed_bytes: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, managed_bytes: u64) !BuddyBlocks {
        if (managed_bytes < fmt.macro_size or managed_bytes % fmt.macro_size != 0)
            return error.InvalidManagedSize;
        var self = BuddyBlocks{ .allocator = allocator, .free_by_class = std.mem.zeroes([fmt.class_count]std.ArrayListUnmanaged(u64)), .managed_bytes = managed_bytes };
        errdefer self.deinit();
        var offset: u64 = 0;
        while (offset < managed_bytes) : (offset += fmt.macro_size) {
            try self.free_by_class[8].append(allocator, offset);
        }
        return self;
    }

    pub fn deinit(self: *BuddyBlocks) void {
        for (&self.free_by_class) |*list| list.deinit(self.allocator);
    }

    pub fn grow(self: *BuddyBlocks, added_bytes: u64) !void {
        if (added_bytes == 0 or added_bytes % fmt.macro_size != 0) return error.InvalidGrowth;
        var offset = self.managed_bytes;
        const new_size = std.math.add(u64, self.managed_bytes, added_bytes) catch return error.SizeOverflow;
        while (offset < new_size) : (offset += fmt.macro_size) {
            try self.free_by_class[8].append(self.allocator, offset);
        }
        self.managed_bytes = new_size;
    }

    pub fn allocate(self: *BuddyBlocks, target: u4) !u64 {
        if (target > 8) return error.InvalidSizeClass;
        var class: usize = target;
        while (class <= 8 and self.free_by_class[class].items.len == 0) : (class += 1) {}
        if (class > 8) return error.OutOfSpace;

        // Reserve list space before removing the parent block.
        for (self.free_by_class[target..class]) |*list| try list.ensureUnusedCapacity(self.allocator, 1);
        const offset = self.free_by_class[class].pop().?;
        while (class > target) {
            class -= 1;
            const child_size = fmt.classSize(@intCast(class)) catch unreachable;
            self.free_by_class[class].appendAssumeCapacity(offset + child_size);
        }
        return offset;
    }

    pub fn reserve(self: *BuddyBlocks, offset: u64, target: u4) !void {
        if (target > 8) return error.InvalidSizeClass;
        const requested_size = try fmt.classSize(target);
        if (offset % requested_size != 0 or offset + requested_size > self.managed_bytes)
            return error.InvalidRange;

        var class: usize = target;
        while (class <= 8) : (class += 1) {
            const ancestor_size = try fmt.classSize(@intCast(class));
            const ancestor = offset & ~(ancestor_size - 1);
            if (removeValue(&self.free_by_class[class], ancestor)) {
                var parent_offset = ancestor;
                var parent_class = class;
                while (parent_class > target) {
                    parent_class -= 1;
                    const child_size = try fmt.classSize(@intCast(parent_class));
                    const right = parent_offset + child_size;
                    if (offset < right) {
                        try self.free_by_class[parent_class].append(self.allocator, right);
                    } else {
                        try self.free_by_class[parent_class].append(self.allocator, parent_offset);
                        parent_offset = right;
                    }
                }
                if (parent_offset != offset) return error.InternalAllocatorMismatch;
                return;
            }
        }
        return error.RangeAlreadyReserved;
    }

    pub fn release(self: *BuddyBlocks, offset_in: u64, class_in: u4) !void {
        if (class_in > 8) return error.InvalidSizeClass;
        const block_size = try fmt.classSize(class_in);
        if (offset_in % block_size != 0 or offset_in + block_size > self.managed_bytes)
            return error.InvalidRange;

        var offset = offset_in;
        var class = class_in;
        while (class < 8) {
            const size = try fmt.classSize(class);
            const buddy_offset = offset ^ size;
            if (!removeValue(&self.free_by_class[class], buddy_offset)) break;
            offset = @min(offset, buddy_offset);
            class += 1;
        }
        try self.free_by_class[class].append(self.allocator, offset);
    }

    pub fn freeCount(self: *const BuddyBlocks, class: u4) usize {
        return self.free_by_class[class].items.len;
    }

    fn removeValue(list: *std.ArrayListUnmanaged(u64), value: u64) bool {
        for (list.items, 0..) |item, i| {
            if (item == value) {
                _ = list.swapRemove(i);
                return true;
            }
        }
        return false;
    }
};

test "buddy split, reserve and merge" {
    var buddy = try BuddyBlocks.init(std.testing.allocator, fmt.macro_size);
    defer buddy.deinit();

    const a = try buddy.allocate(0);
    try buddy.release(a, 0);
    try std.testing.expectEqual(@as(usize, 1), buddy.freeCount(8));
    try buddy.reserve(0, 0);
    try std.testing.expectEqual(@as(usize, 0), buddy.freeCount(8));
}
