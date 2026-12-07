//! Microcore page service adapter: 4 KiB database pages backed by the existing
//! buddy-memory and virtio-blk programs. SQLite's pager policy stays above this
//! block service; all I/O and ownership changes travel through RouterBus.

const std = @import("std");
const abi = @import("sql_abi");
const runtime = @import("sql_runtime");
const ipc = @import("ipc_abi");

const cache_capacity = 8;
pub const page_data_flag: u16 = abi.page_data_flag;
const device_sectors_per_page: u32 = abi.page_size / 512;

const State = enum(u8) { free, allocating, reading, ready, writing };

const CacheEntry = struct {
    state: State = .free,
    file_id: u32 = 0,
    page_number: u64 = 0,
    block_id: ipc.BlockId = 0,
    lease_id: u64 = 0,
    io_request_id: u32 = 0,
    dirty: bool = false,
    pinned: bool = false,
    client: ipc.ProgramId = 0,
    control_block: ipc.BlockId = 0,
    client_request_id: u32 = 0,
};

const FlushRequest = struct {
    active: bool = false,
    client: ipc.ProgramId = 0,
    request_id: u32 = 0,
    control_block: ipc.BlockId = 0,
};

var cache: [cache_capacity]CacheEntry = @splat(.{});
var flush_request: FlushRequest = .{};
var next_internal_request: u32 = 0x7000_0000;
var next_lease: u64 = 1;

fn allocRequestId() u32 {
    const id = next_internal_request;
    next_internal_request +%= 1;
    if (next_internal_request < 0x7000_0000) next_internal_request = 0x7000_0000;
    return id;
}

fn replyControl(bus: *runtime.Bus, request: ipc.Message, status: abi.Status, data_block: ipc.BlockId, lease_id: u64) void {
    const payload = ipc.getBlock(&bus.router, request.block_id, ipc.Program.sql_pages, request.offset, request.length) orelse return;
    if (payload.len < @sizeOf(abi.PageCommand)) return;
    const command: *align(1) abi.PageCommand = @ptrCast(payload.ptr);
    command.status = @backingInt(status);
    command.data_block_id = data_block;
    command.lease_id = lease_id;
    _ = ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = request.source,
        .kind = ipc.Kind.sql_pages_complete,
        .request_id = request.request_id,
        .block_id = request.block_id,
        .offset = request.offset,
        .length = request.length,
        .status = @backingInt(status),
    });
}

fn completeAcquire(bus: *runtime.Bus, entry: *CacheEntry) void {
    const control = ipc.getBlock(&bus.router, entry.control_block, ipc.Program.sql_pages, 0, @sizeOf(abi.PageCommand)) orelse {
        entry.pinned = false;
        entry.client = 0;
        entry.state = .ready;
        return;
    };
    const command: *align(1) abi.PageCommand = @ptrCast(control.ptr);
    command.status = @backingInt(abi.Status.ok);
    command.data_block_id = entry.block_id;
    command.lease_id = entry.lease_id;

    const control_sent = ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = entry.client,
        .kind = ipc.Kind.sql_pages_complete,
        .request_id = entry.client_request_id,
        .block_id = entry.control_block,
        .length = @sizeOf(abi.PageCommand),
    });
    const data_sent = ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = entry.client,
        .kind = ipc.Kind.sql_pages_complete,
        .flags = page_data_flag,
        .request_id = entry.client_request_id,
        .block_id = entry.block_id,
        .length = abi.page_size,
    });
    if (!control_sent or !data_sent) {
        entry.pinned = false;
        entry.client = 0;
    }
    entry.state = .ready;
    entry.control_block = 0;
    entry.client_request_id = 0;
}

fn failAcquire(bus: *runtime.Bus, entry: *CacheEntry, status: abi.Status) void {
    if (entry.control_block != 0) {
        const request = ipc.Message{
            .source = entry.client,
            .target = ipc.Program.sql_pages,
            .request_id = entry.client_request_id,
            .block_id = entry.control_block,
            .length = @sizeOf(abi.PageCommand),
        };
        replyControl(bus, request, status, 0, 0);
    }
    if (entry.block_id != 0) {
        _ = ipc.send(&bus.router, .{
            .source = ipc.Program.sql_pages,
            .target = ipc.Program.buddy_memory,
            .kind = ipc.Kind.buddy_free,
            .request_id = allocRequestId(),
            .block_id = entry.block_id,
        });
    }
    entry.* = .{};
}

fn sendDiskRead(bus: *runtime.Bus, entry: *CacheEntry) bool {
    if (entry.page_number > std.math.maxInt(u32) / device_sectors_per_page or entry.file_id != 0) return false;
    entry.io_request_id = allocRequestId();
    entry.state = .reading;
    return ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = ipc.Program.disk,
        .kind = ipc.Kind.disk_read,
        .request_id = entry.io_request_id,
        .block_id = entry.block_id,
        .length = abi.page_size,
        .aux = @intCast(entry.page_number * device_sectors_per_page),
    });
}

fn handleAcquire(bus: *runtime.Bus, message: ipc.Message) void {
    const bytes = ipc.getBlock(&bus.router, message.block_id, ipc.Program.sql_pages, message.offset, message.length) orelse return;
    if (bytes.len < @sizeOf(abi.PageCommand)) return;
    const command: *align(1) const abi.PageCommand = @ptrCast(bytes.ptr);
    if (command.magic != abi.page_command_magic or command.abi_version != abi.version or command.file_id != 0) {
        replyControl(bus, message, .invalid_request, 0, 0);
        return;
    }

    for (&cache) |*entry| {
        if (entry.state == .free or entry.file_id != command.file_id or entry.page_number != command.page_number) continue;
        if (entry.state != .ready or entry.pinned) {
            replyControl(bus, message, .busy, 0, 0);
            return;
        }
        entry.pinned = true;
        entry.client = message.source;
        entry.control_block = message.block_id;
        entry.client_request_id = message.request_id;
        entry.lease_id = next_lease;
        next_lease +%= 1;
        completeAcquire(bus, entry);
        return;
    }

    var slot: ?*CacheEntry = null;
    var reuse_block: ipc.BlockId = 0;
    for (&cache) |*entry| {
        if (entry.state == .free) {
            slot = entry;
            break;
        }
    }
    if (slot == null) {
        for (&cache) |*entry| {
            if (entry.state == .ready and !entry.pinned and !entry.dirty) {
                slot = entry;
                reuse_block = entry.block_id;
                break;
            }
        }
    }
    const entry = slot orelse {
        replyControl(bus, message, .busy, 0, 0);
        return;
    };

    entry.* = .{
        .state = .allocating,
        .file_id = command.file_id,
        .page_number = command.page_number,
        .block_id = reuse_block,
        .lease_id = next_lease,
        .io_request_id = allocRequestId(),
        .pinned = true,
        .client = message.source,
        .control_block = message.block_id,
        .client_request_id = message.request_id,
    };
    next_lease +%= 1;
    if (reuse_block != 0) {
        if (!sendDiskRead(bus, entry)) failAcquire(bus, entry, .io_error);
        return;
    }
    if (!ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = ipc.Program.buddy_memory,
        .kind = ipc.Kind.buddy_allocate,
        .request_id = entry.io_request_id,
        .aux = abi.page_size,
    })) failAcquire(bus, entry, .busy);
}

fn handleAllocation(bus: *runtime.Bus, message: ipc.Message) void {
    for (&cache) |*entry| {
        if (entry.state != .allocating or entry.io_request_id != message.request_id) continue;
        if (message.status != 0 or message.block_id == 0 or message.aux < abi.page_size) {
            failAcquire(bus, entry, .no_memory);
            return;
        }
        entry.block_id = message.block_id;
        if (!sendDiskRead(bus, entry)) failAcquire(bus, entry, .io_error);
        return;
    }
}

fn handleDiskCompletion(bus: *runtime.Bus, message: ipc.Message) void {
    for (&cache) |*entry| {
        if ((entry.state != .reading and entry.state != .writing) or entry.io_request_id != message.request_id) continue;
        if (entry.state == .reading) {
            if (message.status != 0) {
                failAcquire(bus, entry, .io_error);
                return;
            }
            completeAcquire(bus, entry);
            return;
        }
        if (message.status != 0) {
            finishFlush(bus, .io_error);
            return;
        }
        entry.dirty = false;
        entry.state = .ready;
        startNextFlush(bus);
        return;
    }
}

fn finishFlush(bus: *runtime.Bus, status: abi.Status) void {
    if (!flush_request.active) return;
    const response = ipc.Message{
        .source = flush_request.client,
        .target = ipc.Program.sql_pages,
        .request_id = flush_request.request_id,
        .block_id = flush_request.control_block,
        .length = @sizeOf(abi.PageCommand),
    };
    replyControl(bus, response, status, 0, 0);
    flush_request = .{};
}

fn startNextFlush(bus: *runtime.Bus) void {
    if (!flush_request.active) return;
    var pinned_dirty = false;
    for (&cache) |*entry| {
        if (entry.state != .ready or !entry.dirty) continue;
        if (entry.pinned) {
            pinned_dirty = true;
            continue;
        }
        if (entry.page_number > std.math.maxInt(u32) / device_sectors_per_page or entry.file_id != 0) {
            finishFlush(bus, .io_error);
            return;
        }
        entry.io_request_id = allocRequestId();
        entry.state = .writing;
        if (!ipc.send(&bus.router, .{
            .source = ipc.Program.sql_pages,
            .target = ipc.Program.disk,
            .kind = ipc.Kind.disk_write,
            .request_id = entry.io_request_id,
            .block_id = entry.block_id,
            .length = abi.page_size,
            .aux = @intCast(entry.page_number * device_sectors_per_page),
        })) {
            entry.state = .ready;
            finishFlush(bus, .busy);
        }
        return;
    }
    if (pinned_dirty) {
        finishFlush(bus, .busy);
        return;
    }
    finishFlush(bus, .ok);
}

fn handleFlush(bus: *runtime.Bus, message: ipc.Message) void {
    const bytes = ipc.getBlock(&bus.router, message.block_id, ipc.Program.sql_pages, message.offset, message.length) orelse return;
    if (bytes.len < @sizeOf(abi.PageCommand)) {
        replyControl(bus, message, .invalid_request, 0, 0);
        return;
    }
    const command: *align(1) const abi.PageCommand = @ptrCast(bytes.ptr);
    if (command.magic != abi.page_command_magic or command.abi_version != abi.version or command.file_id != 0) {
        replyControl(bus, message, .invalid_request, 0, 0);
        return;
    }
    if (flush_request.active) {
        replyControl(bus, message, .busy, 0, 0);
        return;
    }
    flush_request = .{
        .active = true,
        .client = message.source,
        .request_id = message.request_id,
        .control_block = message.block_id,
    };
    startNextFlush(bus);
}

fn handleDirty(bus: *runtime.Bus, message: ipc.Message) void {
    const lease_id = (@as(u64, message.connection_id) << 32) | message.aux;
    for (&cache) |*entry| {
        if (entry.state != .ready or entry.block_id != message.block_id or !entry.pinned or
            entry.client != message.source or entry.lease_id != lease_id) continue;
        entry.dirty = true;
        _ = ipc.send(&bus.router, .{
            .source = ipc.Program.sql_pages,
            .target = message.source,
            .kind = ipc.Kind.sql_pages_complete,
            .request_id = message.request_id,
            .block_id = message.block_id,
            .offset = message.offset,
            .length = message.length,
        });
        return;
    }
    _ = ipc.send(&bus.router, .{
        .source = ipc.Program.sql_pages,
        .target = message.source,
        .kind = ipc.Kind.sql_pages_complete,
        .request_id = message.request_id,
        .block_id = message.block_id,
        .offset = message.offset,
        .length = message.length,
        .status = @backingInt(ipc.Status.access_denied),
    });
}

fn handleRelease(bus: *runtime.Bus, message: ipc.Message) void {
    const lease_id = (@as(u64, message.connection_id) << 32) | message.aux;
    var released = false;
    for (&cache) |*entry| {
        if (entry.state == .ready and entry.block_id == message.block_id and entry.pinned and
            entry.client == message.source and entry.lease_id == lease_id)
        {
            entry.pinned = false;
            entry.client = 0;
            released = true;
            break;
        }
    }
    if (!released) {
        _ = ipc.send(&bus.router, .{
            .source = ipc.Program.sql_pages,
            .target = message.source,
            .kind = ipc.Kind.sql_pages_complete,
            .request_id = message.request_id,
            .block_id = message.block_id,
            .length = message.length,
            .status = @backingInt(ipc.Status.access_denied),
        });
    }
}

/// SQL page manager. Pages are exact 4 KiB blocks supplied by buddy-memory;
/// cache misses use virtio-blk messages and return both a control result and
/// the page data block to the caller.
pub export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(runtime.Bus)) return 0;
    const bus: *runtime.Bus = @ptrCast(@alignCast(memory));
    if (bus.magic != runtime.magic or !ipc.register(&bus.router, ipc.Program.sql_pages)) return 0;

    var handled: usize = 0;
    while (ipc.receive(&bus.router, ipc.Program.sql_pages)) |message| {
        handled += 1;
        switch (message.kind) {
            ipc.Kind.sql_pages_acquire => handleAcquire(bus, message),
            ipc.Kind.sql_pages_flush => handleFlush(bus, message),
            ipc.Kind.sql_pages_mark_dirty => handleDirty(bus, message),
            ipc.Kind.sql_pages_release => handleRelease(bus, message),
            ipc.Kind.buddy_allocated => handleAllocation(bus, message),
            ipc.Kind.disk_complete => handleDiskCompletion(bus, message),
            else => {},
        }
    }
    return handled;
}
