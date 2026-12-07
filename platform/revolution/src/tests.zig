const std = @import("std");
const Message = @import("core/message.zig").Message;
const Ring = @import("core/ring.zig").Ring;
const Registry = @import("core/region.zig").Registry;
const Region = @import("core/region.zig").Region;
const Core = @import("core/microcore.zig").Core;
const ipc = @import("ipc_abi.zig");
const Q = Ring(64);

const Producer = struct {
    queue: *Q,
    producer_id: u64,
};

fn publishMany(producer: *Producer) void {
    for (0..1000) |sequence| {
        const id = producer.producer_id * 1000 + sequence;
        const message = Message{ .request_id = id };
        while (!producer.queue.push(message)) std.atomic.spinLoopHint();
    }
}

test "bounded ring preserves FIFO and reports full" {
    var ring = Q.init();
    for (0..64) |i| try std.testing.expect(ring.push(.{ .request_id = i }));
    try std.testing.expect(!ring.push(.{ .request_id = 99 }));
    for (0..64) |i| try std.testing.expectEqual(@as(u64, i), ring.pop().?.request_id);
    try std.testing.expect(ring.pop() == null);
    try std.testing.expect(ring.push(.{ .request_id = 100 }));
}

test "MPSC ring delivers concurrent producer messages once" {
    var ring = Q.init();
    var producers: [4]Producer = undefined;
    var threads: [4]std.Thread = undefined;
    for (0..4) |i| {
        producers[i] = .{ .queue = &ring, .producer_id = i };
        threads[i] = try std.Thread.spawn(.{}, publishMany, .{&producers[i]});
    }

    var seen: [4000]bool = @splat(false);
    var consumed: usize = 0;
    while (consumed < seen.len) {
        if (ring.pop()) |message| {
            const id: usize = @intCast(message.request_id);
            try std.testing.expect(id < seen.len);
            try std.testing.expect(!seen[id]);
            seen[id] = true;
            consumed += 1;
        } else {
            std.atomic.spinLoopHint();
        }
    }
    for (threads) |thread| thread.join();
    for (seen) |was_seen| try std.testing.expect(was_seen);
}

test "region checks owner permissions and bounds" {
    var bytes = [_]u8{ 1, 2, 3, 4 };
    var registry = Registry{};
    try registry.register(.{ .id = 7, .owner = 1, .bytes = &bytes, .writable = false });
    try std.testing.expectEqual(@as(usize, 2), (try registry.get(7, 1, 1, 2, .read)).len);
    try std.testing.expectError(error.OutOfBounds, registry.get(7, 1, 3, 2, .read));
    try std.testing.expectError(error.WrongOwner, registry.get(7, 2, 0, 1, .read));
    try std.testing.expectError(error.AccessDenied, registry.get(7, 1, 0, 1, .write));
}

test "four local cores route sum checksum copy and cooperative yield" {
    var requests = [4]Q{ Q.init(), Q.init(), Q.init(), Q.init() };
    var replies = [4]Q{ Q.init(), Q.init(), Q.init(), Q.init() };
    var regions = [4]Registry{ .{}, .{}, .{}, .{} };
    var src = [_]u8{ 1, 2, 3, 4 };
    var dst = [_]u8{ 0, 0, 0, 0 };
    try regions[1].register(.{ .id = 10, .owner = 1, .bytes = &src, .writable = false });
    try regions[1].register(.{ .id = 11, .owner = 1, .bytes = &dst, .readable = false });
    var cores: [4]Core = undefined;
    for (0..4) |i| {
        var outgoing: [4]*Q = undefined;
        for (0..4) |j| outgoing[j] = &replies[j];
        cores[i] = Core.init(@intCast(i), &requests[i], &replies[i], outgoing, &regions[i]);
    }

    var sum = Message{ .request_id = 100, .source_core = 0, .target_core = 1, .handler_id = 1 };
    @import("core/message.zig").setI64Pair(&sum, 19, 23);
    try std.testing.expect(requests[1].push(sum));
    try std.testing.expect(requests[1].push(.{ .request_id = 101, .source_core = 0, .target_core = 1, .handler_id = 2, .region_id = 10, .length = 4 }));
    try std.testing.expect(requests[1].push(.{ .request_id = 102, .source_core = 0, .target_core = 1, .handler_id = 3, .region_id = 10, .region_out_id = 11, .length = 4 }));
    try std.testing.expect(requests[1].push(.{ .request_id = 103, .source_core = 0, .target_core = 1, .handler_id = 4 }));
    try std.testing.expect(requests[1].push(.{ .request_id = 104, .source_core = 0, .target_core = 1, .handler_id = 1 })); // runs while delay yields
    for (0..8) |_| cores[1].step();

    var seen: [5]bool = .{ false, false, false, false, false };
    while (replies[0].pop()) |response| {
        seen[@intCast(response.request_id - 100)] = true;
        if (response.request_id == 100) try std.testing.expectEqual(@as(i64, 42), @as(*align(1) const i64, @ptrCast(&response.payload[0])).*);
        if (response.request_id == 101) try std.testing.expectEqual(@as(i64, 31810), @as(*align(1) const i64, @ptrCast(&response.payload[0])).*);
        try std.testing.expectEqual(@as(u32, 0), response.status);
    }
    try std.testing.expectEqualSlices(bool, &[_]bool{ true, true, true, true, true }, &seen);
    try std.testing.expectEqualSlices(u8, &src, &dst);
    try std.testing.expectEqual(@as(u64, 5), cores[1].completed);
}

test "unknown handler fails request without stopping core" {
    var request = Q.init();
    var response = Q.init();
    var registry = Registry{};
    const outgoing: [4]*Q = .{ &response, &response, &response, &response };
    var core = Core.init(1, &request, &response, outgoing, &registry);
    try std.testing.expect(request.push(.{ .request_id = 5, .source_core = 0, .handler_id = 99 }));
    try std.testing.expect(request.push(.{ .request_id = 6, .source_core = 0, .handler_id = 1 }));
    core.step();
    core.step();
    const failed = response.pop().?;
    const ok = response.pop().?;
    try std.testing.expectEqual(@as(u32, 1), failed.status);
    try std.testing.expectEqual(@as(u32, 0), ok.status);
}

test "program router transfers a block reference without copying its bytes" {
    var bus: ipc.RouterBus = .{};
    try std.testing.expect(ipc.register(&bus, 10));
    try std.testing.expect(ipc.register(&bus, 20));
    var payload = [_]u8{ 0x4d, 0x43, 0x42, 0x31 };
    try std.testing.expect(ipc.registerBlock(&bus, 77, 10, &payload, payload.len));

    try std.testing.expect(ipc.send(&bus, .{ .source = 10, .target = 20, .kind = 3, .request_id = 9001, .block_id = 77, .offset = 1, .length = 2 }));
    ipc.dispatch(&bus, 16);
    const request = ipc.receive(&bus, 20).?;
    try std.testing.expectEqual(@as(u32, 9001), request.request_id);
    try std.testing.expectEqual(@as(u32, 77), request.block_id);
    try std.testing.expectEqual(@as(u32, 1), request.offset);
    try std.testing.expectEqual(@as(u32, 2), request.length);
    const received = ipc.getBlock(&bus, request.block_id, 20, request.offset, request.length).?;
    try std.testing.expectEqual(@intFromPtr(&payload[1]), @intFromPtr(received.ptr));
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x43, 0x42 }, received);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0x4d, 0x43, 0x42, 0x31 }, &payload);

    try std.testing.expect(ipc.send(&bus, .{ .source = 20, .target = 10, .kind = 4, .request_id = 9001, .block_id = 77, .offset = 1, .length = 2 }));
    ipc.dispatch(&bus, 16);
    _ = ipc.receive(&bus, 10).?;
    try std.testing.expect(ipc.getBlock(&bus, 77, 10, 0, payload.len) != null);
    try std.testing.expectEqual(@as(u32, 2), bus.delivered);
}

test "router delivers an operation error with its returned block" {
    var bus: ipc.RouterBus = .{};
    try std.testing.expect(ipc.register(&bus, 10));
    try std.testing.expect(ipc.register(&bus, 20));
    var bytes: [32]u8 = @splat(0);
    try std.testing.expect(ipc.registerBlock(&bus, 77, 10, &bytes, bytes.len));
    try std.testing.expect(ipc.send(&bus, .{ .source = 10, .target = 20, .block_id = 77, .status = 123, .connection_id = 456 }));
    ipc.dispatch(&bus, 16);
    const reply = ipc.receive(&bus, 20).?;
    try std.testing.expectEqual(@as(u32, 123), reply.status);
    try std.testing.expectEqual(@as(u32, 456), reply.connection_id);
    try std.testing.expectEqual(@as(u16, 0), reply.flags);
    try std.testing.expect(ipc.getBlock(&bus, 77, 20, 0, bytes.len) != null);
}

test "router retains an accepted command when the destination is full" {
    var bus: ipc.RouterBus = .{};
    try std.testing.expect(ipc.register(&bus, 10));
    try std.testing.expect(ipc.register(&bus, 20));
    for (0..ipc.queue_capacity - 1) |_| try std.testing.expect(bus.mailboxes[1].inbox.push(.{}));
    var bytes: [32]u8 = @splat(0);
    try std.testing.expect(ipc.registerBlock(&bus, 77, 10, &bytes, bytes.len));
    try std.testing.expect(ipc.send(&bus, .{ .source = 10, .target = 20, .block_id = 77, .request_id = 99 }));
    ipc.dispatch(&bus, 16);
    try std.testing.expect(ipc.getBlock(&bus, 77, 10, 0, bytes.len) != null);
    for (0..ipc.queue_capacity - 1) |_| _ = ipc.receive(&bus, 20);
    ipc.dispatch(&bus, 16);
    try std.testing.expectEqual(@as(u32, 99), ipc.receive(&bus, 20).?.request_id);
    try std.testing.expect(ipc.getBlock(&bus, 77, 20, 0, bytes.len) != null);
}

test "router backpressure preserves recipient order and services other mailboxes" {
    var bus: ipc.RouterBus = .{};
    for ([_]ipc.ProgramId{ 10, 20, 30 }) |id| try std.testing.expect(ipc.register(&bus, id));
    for (0..ipc.queue_capacity - 1) |_| try std.testing.expect(bus.mailboxes[1].inbox.push(.{}));
    for (0..3) |index| try std.testing.expect(ipc.send(&bus, .{ .source = 10, .target = 20, .request_id = @intCast(index + 1) }));
    try std.testing.expect(ipc.send(&bus, .{ .source = 10, .target = 30, .request_id = 99 }));
    ipc.dispatch(&bus, 2);
    ipc.dispatch(&bus, 16);
    try std.testing.expectEqual(@as(u32, 99), ipc.receive(&bus, 30).?.request_id);
    for (0..ipc.queue_capacity - 1) |_| _ = ipc.receive(&bus, 20);
    ipc.dispatch(&bus, 16);
    for (0..3) |index| try std.testing.expectEqual(@as(u32, @intCast(index + 1)), ipc.receive(&bus, 20).?.request_id);
}

test "QEMU bootstrap MMU reports unsupported protected address spaces" {
    const mmu = @import("hal/mmu.zig");
    const GuestMmu = mmu.WithoutAddressSpaces(.virtual_machine);
    const space: mmu.AddressSpace = .{ .root = 0 };
    const range: mmu.Range = .{ .address = 0x1000, .length = 0x1000 };

    try std.testing.expectEqual(mmu.Platform.virtual_machine, GuestMmu.platform);
    try std.testing.expectError(error.Unsupported, GuestMmu.createAddressSpace());
    try std.testing.expectError(error.Unsupported, GuestMmu.map(space, range, 0x1000, .{}));
    try std.testing.expectError(error.Unsupported, GuestMmu.unmap(space, range));
    try std.testing.expectError(error.Unsupported, GuestMmu.protect(space, range, .{}));
    try std.testing.expectError(error.Unsupported, GuestMmu.switchAddressSpace(space));
    try std.testing.expectError(error.Unsupported, GuestMmu.tlbFlush(space, range));
}
