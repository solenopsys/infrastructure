const std = @import("std");
const ipc = @import("ipc_abi");
const wire = @import("revolution-abi").ipc;
const storage = @import("storage_abi");
const buddy_format = @import("buddy_format");

const initial_size: u32 = 256 * 1024;
const payload_size: u32 = 1024 * 1024;
const pass_status: u32 = 0x4255_4459;
const fail_status: u32 = 0x4255_44ff;
const Stage = enum { start, wait_allocate, wait_grow, wait_write, wait_flush, wait_read, wait_shrink, wait_regrow, wait_free, done, failed };

var stage: Stage = .start;
var request_id: u32 = 0;
var block_id: wire.BlockId = 0;
var block_address: u64 = 0;
var expected_hash: [32]u8 = undefined;
var expected_prefix_hash: [32]u8 = undefined;

fn send(bus: *storage.BuddyBlocksSystemBus, target: wire.ProgramId, kind: u16, with_block: bool, length: u32, aux: u32) bool {
    return ipc.send(&bus.router, .{
        .source = wire.Program.buddy,
        .target = target,
        .kind = kind,
        .request_id = request_id,
        .block_id = if (with_block) block_id else 0,
        .length = length,
        .aux = aux,
    });
}

fn fail(bus: *storage.BuddyBlocksSystemBus, code: u32) void {
    bus.error_code = code;
    bus.status = fail_status;
    stage = .failed;
}

/// Exercises stable-base grow/shrink and routed disk I/O on a RAM allocation.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(storage.BuddyBlocksSystemBus)) return 0;
    const bus: *storage.BuddyBlocksSystemBus = @ptrCast(@alignCast(memory));
    if (bus.magic != storage.buddy_system_magic) return 0;
    if (!ipc.register(&bus.router, wire.Program.buddy)) return 0;

    if (stage == .start) {
        bus.progress = 1;
        request_id = 1;
        if (send(bus, wire.Program.buddy_memory, wire.Kind.buddy_allocate, false, 0, initial_size)) stage = .wait_allocate;
    }
    while (ipc.receive(&bus.router, wire.Program.buddy)) |message| switch (message.kind) {
        wire.Kind.buddy_allocated => {
            if (stage != .wait_allocate or message.status != 0 or message.block_id == 0 or message.aux != initial_size) {
                fail(bus, message.status | 0x100);
                continue;
            }
            block_id = message.block_id;
            const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, initial_size) orelse {
                fail(bus, 0x101);
                continue;
            };
            block_address = @intFromPtr(block.ptr);
            request_id = 2;
            if (send(bus, wire.Program.buddy_memory, wire.Kind.buddy_resize, true, 0, payload_size)) stage = .wait_grow;
        },
        wire.Kind.buddy_resized => {
            if (message.status != 0 or message.block_id != block_id) {
                fail(bus, 0x110 | message.status);
                continue;
            }
            if (stage == .wait_grow) {
                if (message.aux != payload_size) {
                    fail(bus, 0x111);
                    continue;
                }
                const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, payload_size) orelse {
                    fail(bus, 0x112);
                    continue;
                };
                if (@intFromPtr(block.ptr) != block_address) {
                    fail(bus, 0x113);
                    continue;
                }
                bus.progress = 2;
                for (block, 0..) |*byte, index| byte.* = @truncate((index * 31 + index / 251 + 0x5a) & 0xff);
                expected_hash = buddy_format.hash(block);
                request_id = 3;
                if (send(bus, wire.Program.disk, wire.Kind.disk_write, true, payload_size, 0)) {
                    stage = .wait_write;
                    bus.progress = 3;
                }
            } else if (stage == .wait_shrink) {
                if (message.aux != initial_size) {
                    fail(bus, 0x114);
                    continue;
                }
                const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, initial_size) orelse {
                    fail(bus, 0x115);
                    continue;
                };
                if (@intFromPtr(block.ptr) != block_address or !std.mem.eql(u8, &buddy_format.hash(block), &expected_prefix_hash)) {
                    fail(bus, 0x116);
                    continue;
                }
                request_id = 6;
                if (send(bus, wire.Program.buddy_memory, wire.Kind.buddy_resize, true, 0, payload_size)) stage = .wait_regrow;
            } else if (stage == .wait_regrow) {
                if (message.aux != payload_size) {
                    fail(bus, 0x117);
                    continue;
                }
                const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, payload_size) orelse {
                    fail(bus, 0x118);
                    continue;
                };
                if (@intFromPtr(block.ptr) != block_address) {
                    fail(bus, 0x119);
                    continue;
                }
                for (block[initial_size..]) |byte| {
                    if (byte != 0) {
                        fail(bus, 0x11a);
                        break;
                    }
                }
                if (stage == .failed) continue;
                request_id = 7;
                if (send(bus, wire.Program.buddy_memory, wire.Kind.buddy_free, true, 0, 0)) {
                    stage = .wait_free;
                    bus.progress = 6;
                }
            }
        },
        wire.Kind.disk_complete => {
            const expected_block = if (stage == .wait_flush) 0 else block_id;
            if (message.status != 0 or message.request_id != request_id or message.block_id != expected_block) {
                fail(bus, 0x200 | message.status);
                continue;
            }
            if (stage == .wait_write) {
                request_id = 8;
                if (!send(bus, wire.Program.disk, wire.Kind.disk_flush, false, 0, 0)) {
                    fail(bus, 0x204);
                    continue;
                }
                stage = .wait_flush;
            } else if (stage == .wait_flush) {
                bus.progress = 4;
                const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, payload_size) orelse {
                    fail(bus, 0x201);
                    continue;
                };
                @memset(block, 0);
                request_id = 4;
                if (send(bus, wire.Program.disk, wire.Kind.disk_read, true, payload_size, 0)) {
                    stage = .wait_read;
                    bus.progress = 5;
                }
            } else if (stage == .wait_read) {
                const block = ipc.getBlock(&bus.router, block_id, wire.Program.buddy, 0, payload_size) orelse {
                    fail(bus, 0x202);
                    continue;
                };
                if (!std.mem.eql(u8, &buddy_format.hash(block), &expected_hash)) {
                    fail(bus, 0x203);
                    continue;
                }
                expected_prefix_hash = buddy_format.hash(block[0..initial_size]);
                request_id = 5;
                if (send(bus, wire.Program.buddy_memory, wire.Kind.buddy_resize, true, 0, initial_size)) {
                    stage = .wait_shrink;
                    bus.progress = 5;
                }
            }
        },
        wire.Kind.buddy_freed => {
            if (stage != .wait_free or message.status != 0) {
                fail(bus, 0x300 | message.status);
                continue;
            }
            bus.status = pass_status;
            bus.progress = 7;
            stage = .done;
        },
        else => {},
    };
    return if (stage == .done or stage == .failed) 1 else 0;
}
