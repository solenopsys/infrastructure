const std = @import("std");
const rt = @import("rt");
const testing = std.testing;
const is_test = @import("builtin").is_test;
const hal = if (is_test) TestSerial else @import("hal");
pub const enabled = true;
pub const isolation: rt.Isolation = .trusted;

const Engine = @import("graph.zig");
const board = @import("board.zig");
var engine: Engine = undefined;

const mib = 1 << 20;
const graph_offset = 4096 + 16384;
const weights_offset = graph_offset + 36 * 4096;
var bpe: [*]const u32 = undefined;
const root_hex = "13cec70fb60402d2dfcca0320f42d0ee436ab77d03c599c8399a8b8dcc1e1e03";

fn valid(data: []const u8, key: []const u8) bool {
    var h: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &h, .{});
    return std.mem.eql(u8, &h, key);
}

fn unpack(input: []const u8, output: []u8, scratch: []u8) !void {
    const zstd = std.compress.zstd;
    var source = std.Io.Reader.fixed(input);
    var decoder = zstd.Decompress.init(&source, scratch[0 .. 16 * mib], .{});
    // One frame covers every weight block. Restore the original byte order
    // without making a second full-size copy of the uncompressed stream.
    const lane = scratch[16 * mib ..][0 .. output.len / 4];
    for (0..4) |offset| {
        try decoder.reader.readSliceAll(lane);
        for (lane, 0..) |byte, i| output[i * 4 + offset] = byte;
    }
    var extra: [1]u8 = undefined;
    if (try decoder.reader.readSliceShort(&extra) != 0 or source.bufferedLen() != 0)
        return error.UnexpectedWeightLength;
}

fn verify(image: []align(64) const u8, weights: []align(64) u8, scratch: []align(64) u8) bool {
    if (image.len < weights_offset or scratch.len < 128 * mib) return false;
    const graph = image[graph_offset..weights_offset];
    const compressed = image[weights_offset..];
    var root: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&root, root_hex) catch return false;
    const index = image[4096..][0..16384];
    if (!valid(image[0..4096], &root) or !valid(index, image[8..40])) return false;
    for (0..36) |i| if (!valid(graph[i * 4096 ..][0..4096], index[i * 32 ..][0..32])) return false;
    const count: usize = std.mem.readInt(u32, image[56..60], .little);
    const size: usize = std.mem.readInt(u32, image[76..80], .little);
    const raw: usize = std.mem.readInt(u32, image[80..84], .little);
    if (count > 184 or (size + mib - 1) / mib != count or raw > weights.len or (count + 7) * mib > compressed.len or raw % 4 != 0) return false;
    for (0..count + 7) |i| if (!valid(compressed[i * mib ..][0..mib], index[(i + 36) * 32 ..][0..32])) return false;
    unpack(compressed[0..size], weights[0..raw], scratch) catch |err| {
        hal.print(@errorName(err));
        return false;
    };
    if (!valid(weights[0..raw], image[84..116])) return false;
    bpe = @ptrCast(@alignCast(compressed.ptr + count * mib));
    engine.init(graph, weights[0..raw], scratch);
    return true;
}

const none = std.math.maxInt(u32);
const Pair = struct { rank: u32 = none, result: u32 = none };
fn pair(a: u32, b: u32) Pair {
    const key = (@as(u64, a) << 32) | b;
    var lo: usize = 0;
    var hi: usize = bpe[0];
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const p = bpe + 257 + mid * 4;
        const value = (@as(u64, p[0]) << 32) | p[1];
        if (value == key) return .{ .rank = p[2], .result = p[3] };
        if (value < key) lo = mid + 1 else hi = mid;
    }
    return .{};
}

const max_bytes = 4096;
var tokens: [512]i64 = undefined;
fn tokenize(text: []const u8) usize {
    var parts: [max_bytes]u32 = undefined;
    var candidates: [max_bytes]Pair = undefined;
    var len = text.len;
    for (text, 0..) |ch, i| {
        parts[i] = bpe[1 + @as(usize, ch)];
        if (i != 0) candidates[i - 1] = pair(parts[i - 1], parts[i]);
    }
    while (len > 1) {
        var best: Pair = .{};
        var pos: usize = 0;
        for (candidates[0 .. len - 1], 0..) |p, i| if (p.rank < best.rank) {
            best = p;
            pos = i;
        };
        if (best.rank == none) break;
        parts[pos] = best.result;
        len -= 1;
        for (pos + 1..len) |i| parts[i] = parts[i + 1];
        if (pos > 0) candidates[pos - 1] = pair(parts[pos - 1], parts[pos]);
        if (pos + 1 < len) {
            candidates[pos] = pair(parts[pos], parts[pos + 1]);
            for (pos + 1..len - 1) |i| candidates[i] = candidates[i + 1];
        }
    }
    len = @min(len, 510);
    tokens[0] = 179934;
    for (parts[0..len], 0..) |p, i| {
        if (p >= 180000) return 0;
        tokens[i + 1] = p;
    }
    tokens[len + 1] = 179938;
    return len + 2;
}

const Op = enum(u16) { embed = 1, add = 2, route = 3, drop = 4, ping = 5 };
const Request = extern struct { op: u16, len: u16, context: u32, id: u32 };
const Reply = extern struct { status: u32 = 0, id: u32 = 0, score: f32 = 0 };
const Vector = [384]f32;
const Packet = extern struct { request: Request, text: [max_bytes]u8, reply: Reply, vector: Vector };
const Example = struct { context: u32 = 0, id: u32 = 0, v: Vector = undefined };
var examples: [8192]Example = undefined;
var packet: Packet = undefined;
var runtime: rt.Runtime = .{};
const gateway = 50;
const executor = 51;
const start = 1;
const step = 2;
const done = 3;

const poll = 4;
var received: usize = 0;

// One request in flight. Poll a bounded chunk so partial frames do not
// prevent other handlers in the same Runtime from being scheduled.
fn transport(ctx: rt.Context, msg: rt.Message) rt.Error!void {
    if (msg.kind == rt.started) {
        ctx.registerBlock(1, std.mem.asBytes(&packet)) catch return error.InvalidConfiguration;
        hal.print("CASE READY\n");
    } else if (msg.kind == done) {
        if (ctx.block(msg) == null) return error.InvalidConfiguration;
        hal.print(std.mem.asBytes(&packet.reply));
        if (packet.reply.status == 0 and packet.request.op == @backingInt(Op.embed)) hal.print(std.mem.asBytes(&packet.vector));
    } else if (msg.kind != poll) return error.InvalidConfiguration;

    const header = std.mem.asBytes(&packet.request);
    for (0..128) |_| {
        const byte = (if (is_test) TestSerial.receive() else board.receive()) orelse break;
        if (received < header.len) header[received] = byte else if (received - header.len < max_bytes) packet.text[received - header.len] = byte;
        received += 1;
        if (received >= header.len and received == header.len + @as(usize, packet.request.len)) break;
    }
    if (received < header.len or received != header.len + @as(usize, packet.request.len)) {
        return ctx.send(.{ .target = gateway, .kind = poll, .request_id = msg.request_id });
    }
    received = 0;
    try ctx.send(.{ .target = executor, .kind = start, .request_id = msg.request_id +% 1, .block_id = 1, .length = @sizeOf(Packet) });
}

fn match(p: *Packet, op: Op) void {
    const r = p.request;
    if (op == .add) {
        for (&examples) |*e| if (e.context == 0) {
            e.* = .{ .context = r.context, .id = r.id, .v = p.vector };
            return;
        };
        p.reply.status = 3;
    } else if (op == .route) {
        var best: f32 = -1;
        var id: u32 = none;
        for (&examples) |*e| {
            if (e.context != r.context) continue;
            var dot: f32 = 0;
            for (e.v, p.vector) |a, b| dot += a * b;
            if (dot > best) {
                best = dot;
                id = e.id;
            }
        }
        // CASE route() uses strict >0.80 and a zero margin.
        p.reply = .{ .status = if (best > 0.80) 0 else 5, .id = id, .score = if (id == none) 0 else best };
    }
}

fn advance(p: *Packet) !bool {
    if (!try engine.step()) return false;
    try engine.finish(&p.vector);
    return true;
}

fn compute(ctx: rt.Context, msg: rt.Message) rt.Error!void {
    const p: *Packet = @ptrCast(@alignCast((ctx.block(msg) orelse return error.InvalidConfiguration).ptr));
    const r = p.request;
    const op = std.enums.fromInt(Op, r.op);
    if (msg.kind == start) {
        p.reply = .{};
        if (op == null or r.context == 0 or r.len > max_bytes) {
            p.reply.status = 1;
        } else if (op.? == .ping) {
            p.reply.id = Engine.node_count;
        } else if (op.? == .drop) {
            for (&examples) |*e| if (e.context == r.context) {
                e.context = 0;
            };
        } else {
            const n = tokenize(p.text[0..r.len]);
            if (n == 0) {
                p.reply.status = 2;
            } else {
                engine.begin(tokens[0..n]);
                p.reply.id = @intCast(n);
            }
        }
    }
    if (p.reply.status == 0 and op.? != .drop and op.? != .ping) {
        const complete = advance(p) catch failed: {
            p.reply.status = 4;
            p.reply.id = @intCast(engine.pc);
            break :failed true;
        };
        if (!complete) {
            var next = msg;
            next.kind = step;
            return ctx.send(next);
        }
        if (p.reply.status == 0) match(p, op.?);
    }
    var result = msg;
    result.kind = done;
    result.target = gateway;
    try ctx.send(result);
}

pub fn run(_: u8) bool {
    if (@import("builtin").cpu.arch == .riscv64) board.enterRv64(rvEntry);
    return serve();
}

fn rvEntry() callconv(.c) noreturn {
    _ = serve();
    hal.systemOff();
}

fn serve() bool {
    // Scratch is reused for graph activations after decompression.
    const scratch: [*]align(64) u8 = @ptrFromInt(board.ram_base + 64 * mib);
    const image: [*]align(64) const u8 = @ptrFromInt(board.ram_base + 192 * mib);
    const weights: [*]align(64) u8 = @ptrFromInt(board.ram_base + 384 * mib);
    if (!verify(image[0 .. 192 * mib], weights[0 .. 372 * mib], scratch[0 .. 128 * mib])) {
        hal.print("CASE BAD BLOCK\n");
        return false;
    }
    startRuntime() catch return false;
    while (true) runtime.tick() catch |err| {
        hal.print(@errorName(err));
        return false;
    };
}

fn startRuntime() !void {
    received = 0;
    for (&examples) |*e| e.context = 0;
    try runtime.init(&.{.{ .id = 50, .autostart = true, .routines = &.{
        .{ .endpoint = gateway, .handle = transport, .notify_start = true },
        .{ .endpoint = executor, .handle = compute },
    } }}, isolation, &packet);
}

// Only UART I/O is replaced. The tests use the same packet, endpoints,
// block ownership transfers and cooperative scheduler as the guest.
const TestSerial = struct {
    var input: []const u8 = &.{};
    var output: [@sizeOf(Reply) + @sizeOf(Vector)]u8 = undefined;
    var written: usize = 0;

    fn receive() ?u8 {
        if (input.len == 0) return null;
        const byte = input[0];
        input = input[1..];
        return byte;
    }

    fn print(bytes: []const u8) void {
        @memcpy(output[written..][0..bytes.len], bytes);
        written += bytes.len;
    }

    fn boot() !void {
        input = &.{};
        written = 0;
        try startRuntime();
        try runtime.tick();
        try testing.expectEqualStrings("CASE READY\n", output[0..written]);
        written = 0;
    }

    fn send(op: u16, context: u32, id: u32, text: []const u8) !Reply {
        const header = Request{ .op = op, .context = context, .id = id, .len = @intCast(text.len) };
        written = 0;
        // Split the header across polls and supply the payload separately.
        input = std.mem.asBytes(&header)[0..3];
        try runtime.tick();
        try testing.expectEqual(3, received);
        input = std.mem.asBytes(&header)[3..];
        try runtime.tick();
        try testing.expectEqual(0, written);
        input = text;
        const polls = (text.len + 127) / 128;
        for (0..polls) |_| try runtime.tick();
        try testing.expectEqual(0, input.len);
        try testing.expectEqual(0, received);
        try testing.expectError(error.Busy, runtime.stop(50));
        var ticks: usize = 0;
        while (written == 0 and ticks < Engine.node_count + 2) {
            try runtime.tick();
            ticks += 1;
        }
        try testing.expect(written >= @sizeOf(Reply));
        const reply = std.mem.bytesToValue(Reply, output[0..@sizeOf(Reply)]);
        const embed = op == @backingInt(Op.embed) and reply.status == 0;
        try testing.expectEqual(if (embed) output.len else @sizeOf(Reply), written);
        const inference = (reply.status == 0 or reply.status == 5) and op >= @backingInt(Op.embed) and op <= @backingInt(Op.route);
        try testing.expectEqual(if (inference) @as(usize, Engine.node_count + 1) else 2, ticks);
        return reply;
    }
};

test "BPE picks the lowest rank and recomputes adjacent pairs" {
    var table: [257 + 4 * 4]u32 = @splat(none);
    table[0] = 4;
    table[1 + 'a'] = 1;
    table[1 + 'b'] = 2;
    table[1 + 'c'] = 3;
    table[257..].* = .{
        1, 2, 3, 4,
        1, 5, 2, 6,
        2, 3, 0, 5,
        6, 1, 1, 7,
    };
    bpe = &table;
    defer bpe = undefined;
    try testing.expectEqualSlices(i64, &.{ 179934, 7, 4, 179938 }, tokens[0..tokenize("abcaab")]);
    try testing.expectEqual(0, tokenize("?"));
}

test "BPE supports empty input and reserves two special tokens on truncation" {
    var table: [257]u32 = @splat(17);
    table[0] = 0;
    bpe = &table;
    defer bpe = undefined;
    try testing.expectEqualSlices(i64, &.{ 179934, 179938 }, tokens[0..tokenize("")]);
    try testing.expectEqual(512, tokenize(&@as([max_bytes]u8, @splat(97))));
    try testing.expectEqual(179934, tokens[0]);
    for (tokens[1..511]) |id| try testing.expectEqual(17, id);
    try testing.expectEqual(179938, tokens[511]);
}

test "routing isolates contexts and requires a score strictly above 0.80" {
    for (&examples) |*e| e.context = 0;
    packet.request = .{ .op = @backingInt(Op.add), .len = 0, .context = 1, .id = 42 };
    packet.vector = @splat(0);
    packet.vector[0] = 1;
    match(&packet, .add);
    packet.request.context = 2;
    match(&packet, .route);
    try testing.expectEqual(5, packet.reply.status);
    try testing.expectEqual(none, packet.reply.id);
    packet.request.context = 1;
    packet.vector[0] = 0.8;
    match(&packet, .route);
    try testing.expectEqual(5, packet.reply.status);
    packet.vector[0] = 0.80001;
    match(&packet, .route);
    try testing.expectEqual(0, packet.reply.status);
    try testing.expectEqual(42, packet.reply.id);
}

test "RutineSet drains invalid frames, returns the IPC block and accepts the next request" {
    var table: [257]u32 = @splat(none);
    table[0] = 0;
    bpe = &table;
    defer bpe = undefined;
    try TestSerial.boot();
    try testing.expectEqual(1, (try TestSerial.send(999, 1, 0, "")).status);
    try testing.expectEqual(1, (try TestSerial.send(@backingInt(Op.ping), 0, 0, "")).status);
    try testing.expectEqual(1, (try TestSerial.send(@backingInt(Op.embed), 1, 0, &@as([max_bytes + 1]u8, @splat(97)))).status);
    try testing.expectEqual(2, (try TestSerial.send(@backingInt(Op.embed), 1, 0, "a")).status);
    const reply = try TestSerial.send(@backingInt(Op.ping), 1, 0, "");
    try testing.expectEqual(0, reply.status);
    try testing.expectEqual(Engine.node_count, reply.id);
}

comptime {
    if (is_test and @import("test_options").with_model) _ = ModelTests;
}

test "UART headers match guest.py little-endian request and reply layouts" {
    const request = Request{ .op = @backingInt(Op.add), .len = 256, .context = 0x12345678, .id = 42 };
    const reply = Reply{ .status = 5, .id = 42, .score = 0.5 };
    try testing.expectEqualSlices(u8, &.{ 2, 0, 0, 1, 0x78, 0x56, 0x34, 0x12, 42, 0, 0, 0 }, std.mem.asBytes(&request));
    try testing.expectEqualSlices(u8, &.{ 5, 0, 0, 0, 42, 0, 0, 0, 0, 0, 0, 0x3f }, std.mem.asBytes(&reply));
}

const ModelTests = struct {
    fn readBlock(key: *const [32]u8, dest: []u8) !void {
        var buf: [128]u8 = undefined;
        const path = try std.fmt.bufPrint(&buf, "zig-out/model/blocks/{x}", .{key});
        const file = try std.Io.Dir.cwd().openFile(testing.io, path, .{});
        defer file.close(testing.io);
        try testing.expectEqual(dest.len, (try file.stat(testing.io)).size);
        var reader = file.reader(testing.io, &.{});
        try reader.interface.readSliceAll(dest);
    }

    fn readImage(dest: []align(64) u8) ![]align(64) u8 {
        var root: [65]u8 = undefined;
        const hex = try std.Io.Dir.cwd().readFile(testing.io, "zig-out/model/root", &root);
        try testing.expectEqualStrings(root_hex ++ "\n", hex);
        var key: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&key, root_hex);
        try readBlock(&key, dest[0..4096]);
        try testing.expect(valid(dest[0..4096], &key));
        const index = dest[4096..graph_offset];
        try readBlock(dest[8..40], index);
        const count = std.mem.readInt(u32, dest[56..60], .little);
        var offset: usize = graph_offset;
        for (0..36 + count + 7) |i| {
            const size: usize = if (i < 36) 4096 else mib;
            try readBlock(index[i * 32 ..][0..32], dest[offset..][0..size]);
            offset += size;
        }
        return dest[0..offset];
    }

    test "CASE blocks to RutineSet, ONNX reference embedding, routing and drop" {
        const alloc = std.heap.page_allocator;
        const buffer = try alloc.alignedAlloc(u8, .@"64", 192 * mib);
        defer alloc.free(buffer);
        const weights = try alloc.alignedAlloc(u8, .@"64", 372 * mib);
        defer alloc.free(weights);
        const scratch = try alloc.alignedAlloc(u8, .@"64", 128 * mib);
        defer alloc.free(scratch);
        defer bpe = undefined;
        defer engine = undefined;
        const image = try readImage(buffer);
        try testing.expect(!verify(image[0 .. image.len - 1], weights, scratch));
        for ([_]usize{ 0, 4096, graph_offset, weights_offset, image.len - 1 }) |offset| {
            image[offset] ^= 1;
            try testing.expect(!verify(image, weights, scratch));
            image[offset] ^= 1;
        }
        try testing.expect(verify(image, weights, scratch));
        try TestSerial.boot();
        const query = "открой список заказов";
        const reply = try TestSerial.send(@backingInt(Op.embed), 1, 0, query);
        try testing.expectEqual(0, reply.status);
        try testing.expectEqual(8, reply.id);
        try testing.expectEqualSlices(i64, &.{ 179934, 1474, 421, 49968, 72614, 39893, 893, 179938 }, tokens[0..reply.id]);
        try testing.expectEqual(Engine.node_count, engine.pc);
        try testing.expectError(error.InvalidGraph, engine.step());

        // Independent CPU reference from verify.Reference().embed(query)[1].
        const vector = std.mem.bytesToValue(Vector, TestSerial.output[@sizeOf(Reply)..]);
        var expected = std.mem.tokenizeAny(u8, @embedFile("testdata/orders.txt"), " \n");
        var norm: f64 = 0;
        for (vector) |v| {
            const ref = try std.fmt.parseFloat(f32, expected.next() orelse return error.MissingComponent);
            try testing.expectApproxEqAbs(ref, v, 1e-5);
            norm += @as(f64, v) * v;
        }
        try testing.expect(expected.next() == null);
        try testing.expectApproxEqAbs(@as(f64, 1), norm, 1e-5);

        try testing.expectEqual(0, (try TestSerial.send(@backingInt(Op.add), 1, 42, "покажи заказы")).status);
        try testing.expectEqual(0, (try TestSerial.send(@backingInt(Op.add), 1, 43, "открой клиентов")).status);
        const route = try TestSerial.send(@backingInt(Op.route), 1, 0, query);
        try testing.expectEqual(0, route.status);
        try testing.expectEqual(42, route.id);
        try testing.expectApproxEqAbs(@as(f32, 0.8678652), route.score, 1e-5);
        try testing.expectEqual(0, (try TestSerial.send(@backingInt(Op.drop), 1, 0, "")).status);
        const missing = try TestSerial.send(@backingInt(Op.route), 1, 0, query);
        try testing.expectEqual(5, missing.status);
        try testing.expectEqual(none, missing.id);
    }
};

test "one Zstandard frame restores four byte lanes and rejects trailing data" {
    // Single-segment Zstandard frame containing one raw block of eight bytes.
    const frame = [_]u8{ 0x28, 0xb5, 0x2f, 0xfd, 0x20, 8, 0x41, 0, 0, 1, 5, 2, 6, 3, 7, 4, 8 };
    const scratch = try testing.allocator.alloc(u8, 16 * mib + 2);
    defer testing.allocator.free(scratch);
    var raw: [8]u8 = undefined;
    try unpack(&frame, &raw, scratch);
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3, 4, 5, 6, 7, 8 }, &raw);
    try testing.expectError(error.UnexpectedWeightLength, unpack(&frame, raw[0..4], scratch));
    try testing.expectError(error.UnexpectedWeightLength, unpack(&(frame ++ frame), &raw, scratch));
}
