//! Host-side, single-owner allocation quotas. Spill is an unlinked temporary
//! file. File-backed pages use the kernel page cache outside the heap quota.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const Io = std.Io;

pub const Node = struct {
    cache: Pool,
    cursors: Pool,
    queues: Pool,
    aggregates: Pool,
    pub const Limits = struct { cache: usize, cursors: usize, queues: usize, aggregates: usize };
    pub fn init(parent: Allocator, total: usize, limits: Limits) !Node {
        var remaining = total;
        var node: Node = undefined;
        inline for (.{ "cache", "cursors", "queues", "aggregates" }) |f| {
            const bytes = @field(limits, f);
            if (bytes > remaining) return error.InvalidBudget;
            remaining -= bytes;
            @field(node, f) = .{ .parent = parent, .limit = bytes };
        }
        return node;
    }
};

pub const Pool = struct {
    parent: Allocator,
    limit: usize,
    live: usize = 0,
    peak: usize = 0,
    spill: ?*Spill = null,
    cancelled: bool = false,

    pub fn allocator(self: *Pool) Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = Allocator.noResize, .remap = Allocator.noRemap, .free = free } };
    }

    fn alloc(ptr: *anyopaque, n: usize, alignment: Alignment, ra: usize) ?[*]u8 {
        const self: *Pool = @ptrCast(@alignCast(ptr));
        if (self.cancelled) return null;
        if (n > self.limit - self.live) {
            const spill = self.spill orelse return null;
            if (n > spill.fixed.buffer.len - spill.fixed.end_index) return null;
            const result = spill.fixed.allocator().rawAlloc(n, alignment, ra) orelse return null;
            spill.live += n;
            spill.peak = @max(spill.peak, spill.live);
            return result;
        }
        const p = self.parent.rawAlloc(n, alignment, ra) orelse return null;
        self.live += n;
        self.peak = @max(self.live, self.peak);
        return p;
    }
    fn free(ptr: *anyopaque, bytes: []u8, alignment: Alignment, ra: usize) void {
        const self: *Pool = @ptrCast(@alignCast(ptr));
        if (self.spill) |spill| {
            if (spill.fixed.ownsPtr(bytes.ptr)) {
                spill.fixed.allocator().rawFree(bytes, alignment, ra);
                spill.live -= bytes.len;
                if (spill.live == 0) spill.fixed.reset();
                return;
            }
        }
        self.live -= bytes.len;
        self.parent.rawFree(bytes, alignment, ra);
    }
};

/// One mapping per query. Release all query values before closing this handle.
pub const Spill = struct {
    live: usize = 0,
    peak: usize = 0,
    io: Io,
    map: Io.File.MemoryMap,
    fixed: std.heap.FixedBufferAllocator,
    pub fn open(io: Io, dir: Io.Dir, name: []const u8, blocks: usize) !Spill {
        if (blocks == 0) return error.InvalidBudget;
        const bytes = try std.math.mul(usize, blocks, @import("../storage/blocks.zig").min_size);
        const file = try dir.createFile(io, name, .{ .exclusive = true, .read = true });
        errdefer file.close(io);
        try dir.deleteFile(io, name);
        try file.setLength(io, bytes);
        if (@import("builtin").os.tag == .linux) {
            const linux = std.os.linux;
            if (linux.fallocate(file.handle, 0, 0, @intCast(bytes)) != 0) return error.StorageFailure;
        }
        var map = try file.createMemoryMap(io, .{ .len = bytes, .populate = false, .undefined_contents = true });
        errdefer map.destroy(io);
        if (map.section == null) return error.Unsupported;
        return .{ .io = io, .map = map, .fixed = .init(map.memory) };
    }
    pub fn deinit(self: *Spill) void {
        std.debug.assert(self.live == 0);
        const file = self.map.file;
        self.map.destroy(self.io);
        file.close(self.io);
        self.* = undefined;
    }
};

test "independent quotas and cancellation with unlinked temporary blocks" {
    const t = std.testing;
    const limits = Node.Limits{ .cache = 256, .cursors = 256, .queues = 256, .aggregates = 256 };
    try t.expectError(error.InvalidBudget, Node.init(t.allocator, 1023, limits));
    var node = try Node.init(t.allocator, 1024, limits);
    const a = node.aggregates.allocator();
    try t.expectError(error.OutOfMemory, a.alloc(u8, 257));
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var spill = try Spill.open(t.io, tmp.dir, "query", 2);
    defer spill.deinit();
    node.aggregates.spill = &spill;
    const data = try a.alloc(u8, 4096);
    @memset(data, 42);
    try t.expectEqual(4096, spill.fixed.end_index);
    node.aggregates.cancelled = true;
    try t.expectError(error.OutOfMemory, a.alloc(u8, 1));
    a.free(data);
    try t.expectError(error.FileNotFound, tmp.dir.access(t.io, "query", .{}));
    const q = node.queues.allocator();
    const item = try q.alloc(u8, 256);
    q.free(item);
    try t.expectEqual(0, node.queues.live);
}
