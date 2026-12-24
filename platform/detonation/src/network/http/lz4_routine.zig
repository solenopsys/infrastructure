//! Freestanding LZ4 block decompression routine for Detonation.
//!
//! Organic compresses BuddyBlocks payloads using LZ4 (1.10.0) on ingest;
//! this Detonation routine decompresses LZ4 block payloads safely on read
//! with full bounds checking (no heap allocations, safe for baremetal AArch64/x86-64/RISC-V).
const std = @import("std");
const rt = @import("rutineset");

pub const endpoint: rt.Endpoint = 28;

pub const Command = enum(u16) {
    decompress = 0x580,
    decompress_reply,
};

pub const Status = enum(u32) {
    ok = 0,
    corrupt_input = 1,
    output_too_small = 2,
    invalid_request = 3,
};

pub const Error = error{
    CorruptInput,
    OutputTooSmall,
};

/// Decompress a standard LZ4 raw block (`LZ4_compress_default` format) into `dst`.
/// Returns the exact number of decompressed bytes written to `dst`.
pub fn decompressBlock(src: []const u8, dst: []u8) Error!usize {
    var s: usize = 0;
    var d: usize = 0;

    while (s < src.len) {
        const token = src[s];
        s += 1;

        // 1. Literal length
        var lit_len: usize = token >> 4;
        if (lit_len == 15) {
            while (true) {
                if (s >= src.len) return error.CorruptInput;
                const extra = src[s];
                s += 1;
                lit_len = std.math.add(usize, lit_len, extra) catch return error.CorruptInput;
                if (extra != 255) break;
            }
        }
        if (s + lit_len > src.len) return error.CorruptInput;
        if (d + lit_len > dst.len) return error.OutputTooSmall;
        @memcpy(dst[d..][0..lit_len], src[s..][0..lit_len]);
        s += lit_len;
        d += lit_len;

        // End of block: last sequence has literals only and no match offset.
        if (s == src.len) break;

        // 2. Match offset (little-endian u16, 1..65535)
        if (s + 2 > src.len) return error.CorruptInput;
        const offset: usize = @as(usize, src[s]) | (@as(usize, src[s + 1]) << 8);
        s += 2;
        if (offset == 0 or offset > d) return error.CorruptInput;

        // 3. Match length (minimum 4)
        var match_len: usize = (token & 0x0f) + 4;
        if ((token & 0x0f) == 15) {
            while (true) {
                if (s >= src.len) return error.CorruptInput;
                const extra = src[s];
                s += 1;
                match_len = std.math.add(usize, match_len, extra) catch return error.CorruptInput;
                if (extra != 255) break;
            }
        }
        if (d + match_len > dst.len) return error.OutputTooSmall;

        // Copy byte-by-byte to support overlapping RLE matches (e.g. offset == 1).
        var m_src = d - offset;
        for (0..match_len) |_| {
            dst[d] = dst[m_src];
            d += 1;
            m_src += 1;
        }
    }
    return d;
}

/// Shared-memory request envelope for the Detonation LZ4 decompression routine:
///   [0..4]   compressed_len (u32 LE)
///   [4..8]   expected_raw_len (u32 LE)
///   [8..8+compressed_len] compressed LZ4 block bytes
/// On reply, the decompressed bytes are written into `out_buf` and `aux` holds the output length.
pub const State = struct {
    out_buf: []u8,
    decompressed_count: u64 = 0,
    error_count: u64 = 0,
};

pub fn makeService(state: *State) struct {
    routines: [1]rt.Routine,
    pub fn set(self: *const @This()) rt.RutineSet {
        return .{ .id = endpoint, .autostart = true, .routines = self.routines[0..1] };
    }
} {
    return .{
        .routines = .{.{
            .endpoint = endpoint,
            .handle = handle,
            .user_data = state,
        }},
    };
}

fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != @backingInt(Command.decompress)) return;
    const st = context.data(State);
    const in_block = context.block(message) orelse {
        st.error_count += 1;
        try context.send(.{
            .target = message.source,
            .kind = @backingInt(Command.decompress_reply),
            .request_id = message.request_id,
            .status = @backingInt(Status.invalid_request),
        });
        return;
    };
    if (in_block.len < 8) {
        st.error_count += 1;
        try context.send(.{
            .target = message.source,
            .kind = @backingInt(Command.decompress_reply),
            .request_id = message.request_id,
            .status = @backingInt(Status.invalid_request),
        });
        return;
    }
    const comp_len = std.mem.readInt(u32, in_block[0..4], .little);
    const raw_len = std.mem.readInt(u32, in_block[4..8], .little);
    if (8 + comp_len > in_block.len or raw_len > st.out_buf.len) {
        st.error_count += 1;
        try context.send(.{
            .target = message.source,
            .kind = @backingInt(Command.decompress_reply),
            .request_id = message.request_id,
            .status = @backingInt(Status.output_too_small),
        });
        return;
    }

    const written = decompressBlock(in_block[8..][0..comp_len], st.out_buf[0..raw_len]) catch |err| {
        st.error_count += 1;
        const status: Status = if (err == error.OutputTooSmall) .output_too_small else .corrupt_input;
        try context.send(.{
            .target = message.source,
            .kind = @backingInt(Command.decompress_reply),
            .request_id = message.request_id,
            .status = @backingInt(status),
        });
        return;
    };
    st.decompressed_count += 1;
    try context.send(.{
        .target = message.source,
        .kind = @backingInt(Command.decompress_reply),
        .request_id = message.request_id,
        .status = @backingInt(Status.ok),
        .aux = @intCast(written),
    });
}

test "decompressBlock handles literals, overlapping RLE matches, and rejects corrupt/truncated input" {
    // 1. Literal-only block: "HELLO" (token = 5 << 4 = 0x50)
    const lit_only = [_]u8{ 0x50, 'H', 'E', 'L', 'L', 'O' };
    var out: [64]u8 = undefined;
    const n1 = try decompressBlock(&lit_only, &out);
    try std.testing.expectEqualStrings("HELLO", out[0..n1]);

    // 2. Overlapping RLE match: literal 'A' (1 byte), offset=1, match_len=4+6=10 => 11 x 'A'
    // token = (1 << 4) | 6 = 0x16, lit = 'A', offset = 1 (0x01, 0x00)
    const rle = [_]u8{ 0x16, 'A', 0x01, 0x00 };
    const n2 = try decompressBlock(&rle, &out);
    try std.testing.expectEqualStrings("AAAAAAAAAAA", out[0..n2]);

    // 3. Corrupt offset=0 rejected
    const bad_off = [_]u8{ 0x10, 'A', 0x00, 0x00 };
    try std.testing.expectError(error.CorruptInput, decompressBlock(&bad_off, &out));

    // 4. Output buffer too small rejected
    var tiny: [3]u8 = undefined;
    try std.testing.expectError(error.OutputTooSmall, decompressBlock(&lit_only, &tiny));
}

test "LZ4 Detonation RutineSet decompresses shared IPC block" {
    const caller_ep: rt.Endpoint = 90;
    const Probe = struct {
        var status: u32 = 99;
        var out_len: u32 = 0;
        fn onReply(_: rt.Context, m: rt.Message) rt.Error!void {
            if (m.kind == @backingInt(Command.decompress_reply)) {
                status = m.status;
                out_len = m.aux;
            }
        }
    };

    var out_buf: [64]u8 = undefined;
    var st = State{ .out_buf = &out_buf };
    const svc = makeService(&st);
    const sets = [_]rt.RutineSet{
        svc.set(),
        .{ .id = caller_ep, .autostart = true, .routines = &.{.{ .endpoint = caller_ep, .handle = Probe.onReply }} },
    };

    var runtime: rt.Runtime = .{};
    try runtime.init(&sets, .trusted, &st);
    const ctx: rt.Context = .{ .runtime = &runtime, .routine = runtime.findRoutine(caller_ep).? };

    // Envelope: [comp_len=4, raw_len=11, 0x16, 'A', 0x01, 0x00]
    var req_buf: [12]u8 = undefined;
    std.mem.writeInt(u32, req_buf[0..4], 4, .little);
    std.mem.writeInt(u32, req_buf[4..8], 11, .little);
    req_buf[8..12].* = .{ 0x16, 'A', 0x01, 0x00 };
    try ctx.registerBlock(10, &req_buf);
    try ctx.send(.{
        .target = endpoint,
        .kind = @backingInt(Command.decompress),
        .request_id = 1,
        .block_id = 10,
        .length = req_buf.len,
    });
    for (0..6) |_| try runtime.tick();

    try std.testing.expectEqual(@backingInt(Status.ok), Probe.status);
    try std.testing.expectEqual(@as(u32, 11), Probe.out_len);
    try std.testing.expectEqualStrings("AAAAAAAAAAA", out_buf[0..Probe.out_len]);
    try std.testing.expectEqual(@as(u64, 1), st.decompressed_count);
}
