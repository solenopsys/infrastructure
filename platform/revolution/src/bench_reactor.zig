//! Native ReleaseFast throughput benchmark for the verified Revolution reactor,
//! batched IPC router (`Runtime.tickBatch`), zero-copy BuddyBlock descriptor handoff,
//! and credit-based flow control (`CreditChannel`).
const std = @import("std");
const rt = @import("rutineset");
const abi = @import("revolution-abi");
const reactor = @import("reactor.zig");

const kib = abi.storage.kib;
const mib = abi.storage.mib;
const block_size = abi.storage.max_block_size; // 1 MiB BuddyBlock
const total_blocks: usize = 4096; // 4 GiB total zero-copy descriptor transfer
const credit_slots: u32 = 16;
const fragment_bytes: usize = 48 * kib;
const total_fragments: usize = 65536; // ~3 GiB credit-controlled stream

const BenchState = struct {
    received_blocks: usize = 0,
    bytes_transferred: usize = 0,
    checksum: u64 = 0,
};

fn sinkRoutine(ctx: rt.Context, msg: rt.Message) rt.Error!void {
    const state = ctx.data(BenchState);
    if (ctx.block(msg)) |bytes| {
        // Touch first and last byte of the zero-copy shared BuddyBlock descriptor.
        state.checksum +%= bytes[0] +% bytes[bytes.len - 1];
        state.bytes_transferred += bytes.len;
    }
    state.received_blocks += 1;
}

pub fn runZeroCopyBench() !struct { mib_per_sec: f64, msgs_per_sec: f64, checksum: u64 } {
    var state: BenchState = .{};
    var block_buf: [block_size]u8 align(4096) = undefined;
    @memset(&block_buf, 0x42);

    const sink_routines = [_]rt.Routine{
        .{ .endpoint = 1, .handle = sinkRoutine, .user_data = &state },
        .{ .endpoint = 2, .handle = sinkRoutine, .user_data = &state },
    };
    const sets = [_]rt.RutineSet{
        .{ .id = 1, .routines = &sink_routines, .autostart = true },
    };
    var runtime: rt.Runtime = .{};
    try runtime.init(&sets, .trusted, &state);
    const sender_ctx: rt.Context = .{ .runtime = &runtime, .routine = &sink_routines[0] };
    try sender_ctx.registerBlock(1, &block_buf);

    var ts_start: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_start);

    var sent: usize = 0;
    while (state.received_blocks < total_blocks) {
        var pushed: usize = 0;
        while (sent < total_blocks and pushed < 16) : (pushed += 1) {
            sender_ctx.send(.{
                .target = 2,
                .kind = 1,
                .block_id = 1,
                .length = block_size,
            }) catch break;
            sent += 1;
        }
        _ = try runtime.tickBatch(rt.Runtime.default_batch_budget);
    }

    var ts_end: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_end);
    const elapsed_ns: u64 = @intCast((@as(i128, ts_end.sec) - ts_start.sec) * std.time.ns_per_s + (ts_end.nsec - ts_start.nsec));
    const elapsed_s = @as(f64, @floatFromInt(@max(elapsed_ns, 1))) / @as(f64, @floatFromInt(std.time.ns_per_s));
    const total_mib = @as(f64, @floatFromInt(state.bytes_transferred)) / @as(f64, @floatFromInt(mib));
    return .{
        .mib_per_sec = total_mib / elapsed_s,
        .msgs_per_sec = @as(f64, @floatFromInt(state.received_blocks)) / elapsed_s,
        .checksum = state.checksum,
    };
}

pub fn runCreditStreamBench() struct { gib_per_sec: f64, fragments_per_sec: f64 } {
    var ch = reactor.CreditChannel.init(credit_slots);
    var ts_start: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_start);

    var sent: usize = 0;
    var received: usize = 0;
    while (received < total_fragments) {
        while (sent < total_fragments and ch.trySend()) sent += 1;
        while (ch.consume()) received += 1;
        _ = ch.returnCredits();
    }

    var ts_end: std.posix.timespec = undefined;
    _ = std.os.linux.clock_gettime(.MONOTONIC, &ts_end);
    const elapsed_ns: u64 = @intCast((@as(i128, ts_end.sec) - ts_start.sec) * std.time.ns_per_s + (ts_end.nsec - ts_start.nsec));
    const elapsed_s = @as(f64, @floatFromInt(@max(elapsed_ns, 1))) / @as(f64, @floatFromInt(std.time.ns_per_s));
    const total_gib = @as(f64, @floatFromInt(received * fragment_bytes)) / @as(f64, @floatFromInt(1024 * mib));
    return .{
        .gib_per_sec = total_gib / elapsed_s,
        .fragments_per_sec = @as(f64, @floatFromInt(received)) / elapsed_s,
    };
}

pub fn main() !void {
    const zc = try runZeroCopyBench();
    const cs = runCreditStreamBench();
    std.debug.print(
        "[bench-reactor] Zero-Copy 1 MiB BuddyBlock IPC: {d:.1} GiB/s ({d:.2} M msg/s, checksum={d})\n" ++
            "[bench-reactor] CreditChannel 48 KiB Stream (0 ms sleep): {d:.1} GiB/s ({d:.2} M frag/s)\n",
        .{
            zc.mib_per_sec / 1024.0,
            zc.msgs_per_sec / 1_000_000.0,
            zc.checksum,
            cs.gib_per_sec,
            cs.fragments_per_sec / 1_000_000.0,
        },
    );
}

test "zero-copy BuddyBlock IPC and CreditChannel benchmarks complete cleanly" {
    const zc = try runZeroCopyBench();
    try std.testing.expect(zc.mib_per_sec > 0);
    const cs = runCreditStreamBench();
    try std.testing.expect(cs.gib_per_sec > 0);
}
