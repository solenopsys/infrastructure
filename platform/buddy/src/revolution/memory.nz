const ipc = @import("ipc_abi");
const wire = @import("revolution-abi").ipc;
const storage = @import("storage_abi");

const pool_size: usize = 8 * 1024 * 1024;
const page_size: usize = 4096;
const page_count = pool_size / page_size;
const tree_node_count = page_count * 2 - 1;
const max_class: u4 = 8; // 4 KiB << 8 = 1 MiB.
const error_invalid_size: u32 = 1;
const error_out_of_memory: u32 = 2;
const error_invalid_free: u32 = 3;

// A full subtree still contains independent allocations.
const Node = enum(u8) { free, split, allocated, full };
var pool: [pool_size]u8 align(4096) = undefined;
var tree: [tree_node_count]Node = @splat(.free);
var initialized = false;
var next_block_id: wire.BlockId = 0x1000;

fn classForSize(size: u32) ?u4 {
    if (size < page_size or size > 1024 * 1024) return null;
    var bytes: u32 = page_size;
    var class: u4 = 0;
    while (bytes < size and class < max_class) : (class += 1) bytes <<= 1;
    return if (bytes == size) class else null;
}

fn refresh(node: usize) void {
    const left = tree[node * 2 + 1];
    const right = tree[node * 2 + 2];
    tree[node] = if (left == .free and right == .free)
        .free
    else if ((left == .allocated or left == .full) and (right == .allocated or right == .full))
        .full
    else
        .split;
}

fn allocateNode(node: usize, order: u4, target: u4, first_page: usize) ?usize {
    if (tree[node] == .allocated or tree[node] == .full) return null;
    if (order == target) {
        if (tree[node] != .free) return null;
        tree[node] = .allocated;
        return first_page;
    }
    const left = node * 2 + 1;
    if (tree[node] == .free) {
        tree[left] = .free;
        tree[left + 1] = .free;
    }
    const half_pages = @as(usize, 1) << (order - 1);
    const page = allocateNode(left, order - 1, target, first_page) orelse
        allocateNode(left + 1, order - 1, target, first_page + half_pages);
    refresh(node);
    return page;
}

fn releaseNode(node: usize, order: u4, target: u4, first_page: usize, requested_page: usize) bool {
    if (order == target) {
        if (tree[node] != .allocated or first_page != requested_page) return false;
        tree[node] = .free;
        return true;
    }
    if (tree[node] != .split and tree[node] != .full) return false;
    const half_pages = @as(usize, 1) << (order - 1);
    const left = node * 2 + 1;
    const released = if (requested_page < first_page + half_pages)
        releaseNode(left, order - 1, target, first_page, requested_page)
    else
        releaseNode(left + 1, order - 1, target, first_page + half_pages, requested_page);
    if (!released) return false;
    refresh(node);
    return true;
}

fn growNode(node: usize, order: u4, current: u4, target: u4, first_page: usize, requested_page: usize, apply: bool) bool {
    if (order == current) return tree[node] == .allocated and requested_page == first_page;
    if (tree[node] != .split and tree[node] != .full) return false;
    const half_pages = @as(usize, 1) << (order - 1);
    const left = node * 2 + 1;
    const changed = if (requested_page < first_page + half_pages)
        growNode(left, order - 1, current, target, first_page, requested_page, apply)
    else
        growNode(left + 1, order - 1, current, target, first_page + half_pages, requested_page, apply);
    if (!changed) return false;
    if (order <= target) {
        // Keep the virtual base stable: only absorb a free right-hand buddy.
        if (requested_page != first_page or tree[left + 1] != .free) return false;
        if (apply) {
            if (tree[left] != .allocated) return false;
            tree[node] = .allocated;
        }
    } else if (apply) refresh(node);
    return true;
}

fn setAllocatedPrefix(node: usize, order: u4, target: u4) void {
    if (order == target) {
        tree[node] = .allocated;
        return;
    }
    tree[node] = .split;
    const left = node * 2 + 1;
    setAllocatedPrefix(left, order - 1, target);
    tree[left + 1] = .free;
}

fn shrinkNode(node: usize, order: u4, current: u4, target: u4, first_page: usize, requested_page: usize) bool {
    if (order == current) {
        if (tree[node] != .allocated or first_page != requested_page) return false;
        setAllocatedPrefix(node, current, target);
        return true;
    }
    if (tree[node] != .split and tree[node] != .full) return false;
    const half_pages = @as(usize, 1) << (order - 1);
    const left = node * 2 + 1;
    const changed = if (requested_page < first_page + half_pages)
        shrinkNode(left, order - 1, current, target, first_page, requested_page)
    else
        shrinkNode(left + 1, order - 1, current, target, first_page + half_pages, requested_page);
    if (!changed) return false;
    refresh(node);
    return true;
}

fn reply(bus: *storage.BuddyBlocksSystemBus, request: wire.Message, kind: u16, block_id: wire.BlockId, size: u32, status: u32) void {
    _ = ipc.send(&bus.router, .{
        .source = wire.Program.buddy_memory,
        .target = request.source,
        .kind = kind,
        .request_id = request.request_id,
        .block_id = block_id,
        .aux = size,
        .status = status,
    });
}

fn allocate(bus: *storage.BuddyBlocksSystemBus, request: wire.Message) void {
    const class = classForSize(request.aux) orelse {
        reply(bus, request, wire.Kind.buddy_allocated, 0, 0, error_invalid_size);
        return;
    };
    const page = allocateNode(0, 11, class, 0) orelse {
        reply(bus, request, wire.Kind.buddy_allocated, 0, 0, error_out_of_memory);
        return;
    };
    const size: u32 = @as(u32, page_size) << class;
    const offset = page * page_size;
    var id = next_block_id;
    var registered = false;
    for (0..ipc.block_capacity) |_| {
        if (id == 0) id = 0x1000;
        if (ipc.registerBlock(&bus.router, id, wire.Program.buddy_memory, pool[offset..].ptr, size)) {
            registered = true;
            break;
        }
        id +%= 1;
    }
    if (!registered) {
        _ = releaseNode(0, 11, class, 0, page);
        reply(bus, request, wire.Kind.buddy_allocated, 0, 0, error_out_of_memory);
        return;
    }
    next_block_id = id +% 1;
    const block = ipc.getBlock(&bus.router, id, wire.Program.buddy_memory, 0, size) orelse {
        _ = ipc.unregisterBlock(&bus.router, id, wire.Program.buddy_memory);
        _ = releaseNode(0, 11, class, 0, page);
        return;
    };
    @memset(block, 0);
    if (!ipc.send(&bus.router, .{ .source = wire.Program.buddy_memory, .target = request.source, .kind = wire.Kind.buddy_allocated, .request_id = request.request_id, .block_id = id, .aux = size })) {
        _ = ipc.unregisterBlock(&bus.router, id, wire.Program.buddy_memory);
        _ = releaseNode(0, 11, class, 0, page);
    }
}

fn resize(bus: *storage.BuddyBlocksSystemBus, request: wire.Message) void {
    var slot: ?*ipc.MemoryBlock = null;
    for (&bus.router.blocks) |*block| {
        if (block.registered and block.id == request.block_id and block.owner == wire.Program.buddy_memory) {
            slot = block;
            break;
        }
    }
    const block = slot orelse {
        reply(bus, request, wire.Kind.buddy_resized, 0, 0, error_invalid_free);
        return;
    };
    const old_class = classForSize(block.length) orelse {
        reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_invalid_free);
        return;
    };
    const new_class = classForSize(request.aux) orelse {
        reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_invalid_size);
        return;
    };
    const base = @intFromPtr(&pool);
    if (block.address < base) {
        reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_invalid_free);
        return;
    }
    const offset: usize = @intCast(block.address - base);
    const page = offset / page_size;
    if (offset % page_size != 0 or offset > pool.len or block.length > pool.len - offset) {
        reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_invalid_free);
        return;
    }
    if (new_class > old_class) {
        if (!growNode(0, 11, old_class, new_class, 0, page, false)) {
            reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_out_of_memory);
            return;
        }
        _ = growNode(0, 11, old_class, new_class, 0, page, true);
        const new_size: u32 = @as(u32, page_size) << new_class;
        @memset(pool[offset + block.length .. offset + new_size], 0);
        block.length = new_size;
    } else if (new_class < old_class) {
        if (!shrinkNode(0, 11, old_class, new_class, 0, page)) {
            reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, error_invalid_free);
            return;
        }
        const new_size: u32 = @as(u32, page_size) << new_class;
        @memset(pool[offset + new_size .. offset + block.length], 0);
        block.length = new_size;
    }
    reply(bus, request, wire.Kind.buddy_resized, block.id, block.length, 0);
}

fn release(bus: *storage.BuddyBlocksSystemBus, request: wire.Message) void {
    var found: ?ipc.MemoryBlock = null;
    for (bus.router.blocks) |block| {
        if (block.registered and block.id == request.block_id and block.owner == wire.Program.buddy_memory) {
            found = block;
            break;
        }
    }
    const block = found orelse {
        bus.error_code = error_invalid_free;
        return;
    };
    const base = @intFromPtr(&pool);
    if (block.address < base) {
        bus.error_code = error_invalid_free;
        return;
    }
    const offset: usize = @intCast(block.address - base);
    const size_class = classForSize(block.length) orelse {
        bus.error_code = error_invalid_free;
        return;
    };
    if (offset > pool.len or block.length > pool.len - offset or offset % block.length != 0 or
        !releaseNode(0, 11, size_class, 0, offset / page_size))
    {
        bus.error_code = error_invalid_free;
        return;
    }
    if (!ipc.unregisterBlock(&bus.router, request.block_id, wire.Program.buddy_memory)) {
        bus.error_code = error_invalid_free;
        return;
    }
    reply(bus, request, wire.Kind.buddy_freed, 0, 0, 0);
}

/// RAM allocation service. Requests are power-of-two blocks from 4 KiB to 1 MiB.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(storage.BuddyBlocksSystemBus)) return 0;
    const bus: *storage.BuddyBlocksSystemBus = @ptrCast(@alignCast(memory));
    if (bus.magic != storage.buddy_system_magic) return 0;
    if (!initialized) {
        @memset(&tree, .free);
        initialized = true;
    }
    if (!ipc.register(&bus.router, wire.Program.buddy_memory)) return 0;
    while (ipc.receive(&bus.router, wire.Program.buddy_memory)) |message| switch (message.kind) {
        wire.Kind.buddy_allocate => allocate(bus, message),
        wire.Kind.buddy_resize => resize(bus, message),
        wire.Kind.buddy_free => release(bus, message),
        else => {},
    };
    return 0;
}

test "larger allocation skips a partially occupied buddy pair" {
    const expect = @import("std").testing.expect;
    @memset(&tree, .free);
    try expect(allocateNode(0, 11, 0, 0) == 0);
    try expect(allocateNode(0, 11, 1, 0) == 2);
    try expect(releaseNode(0, 11, 0, 0, 0));
    try expect(releaseNode(0, 11, 1, 0, 2));
    try expect(tree[0] == .free);
}

test "full split subtree keeps independent allocations" {
    const expect = @import("std").testing.expect;
    @memset(&tree, .free);
    for (0..8) |i| try expect(allocateNode(0, 11, 8, 0) == i * 256);
    try expect(allocateNode(0, 11, 0, 0) == null);
    try expect(!releaseNode(0, 11, 9, 0, 0));
    try expect(shrinkNode(0, 11, 8, 0, 0, 0));
    try expect(growNode(0, 11, 0, 8, 0, 0, false));
    try expect(growNode(0, 11, 0, 8, 0, 0, true));
    for (0..8) |i| try expect(releaseNode(0, 11, 8, 0, i * 256));
    try expect(tree[0] == .free);
}
