const std = @import("std");
const parser = @import("zuno/parser.zig");
const classes = @import("zuno/class_registry.zig");
const variants = @import("zuno/variant_registry.zig");
const utils = @import("zuno/utils.zig");
const envelope = @import("nrpc_envelope");
const a = std.heap.wasm_allocator;
extern "host" fn notify(id: u32, ptr: [*]const u8, len: usize) void;
const Node = struct { live: bool = false, value: []u8 = &.{}, is_store: bool = false };
var nodes: std.ArrayList(Node) = .empty;
var output: std.ArrayList(u8) = .empty;
const Edge = struct { source: u32, target: u32, live: bool = true };
var edges: std.ArrayList(Edge) = .empty;
var propagation_depth: usize = 0;
export fn alloc(len: usize) usize { return @intFromPtr((a.alloc(u8, len) catch return 0).ptr); }
export fn dealloc(ptr: [*]u8, len: usize) void { a.free(ptr[0..len]); }
export fn node_create(is_store: u32, ptr: [*]const u8, len: usize) u32 {
    const value = a.dupe(u8, ptr[0..len]) catch return 0;
    for (nodes.items, 0..) |*n, i| {
        if (!n.live) { n.* = .{ .live = true, .value = value, .is_store = is_store != 0 }; return @intCast(i + 1); }
    }
    nodes.append(a, .{ .live = true, .value = value, .is_store = is_store != 0 }) catch { a.free(value); return 0; };
    return @intCast(nodes.items.len);
}
fn node(id: u32) ?*Node { if (id == 0 or id > nodes.items.len or !nodes.items[id-1].live) return null; return &nodes.items[id-1]; }
export fn node_delete(id: u32) void {
    const n = node(id) orelse return; a.free(n.value); n.* = .{};
    for (edges.items) |*edge| if (edge.source == id or edge.target == id) { edge.live = false; };
}
export fn node_link(source: u32, target: u32) u32 {
    if (node(source) == null or node(target) == null) return 0;
    for (edges.items) |*edge| {
        if (!edge.live) { edge.* = .{ .source = source, .target = target }; return 1; }
    }
    edges.append(a, .{ .source = source, .target = target }) catch return 0;
    return 1;
}
export fn node_write(id: u32, ptr: [*]const u8, len: usize) u32 {
    if (propagation_depth >= 256) return 0;
    const n = node(id) orelse return 0;
    const v = a.dupe(u8, ptr[0..len]) catch return 0;
    a.free(n.value); n.value = v;
    const payload = a.dupe(u8, v) catch return 0;
    defer a.free(payload);
    propagation_depth += 1;
    defer propagation_depth -= 1;
    const end = edges.items.len;
    notify(id, payload.ptr, payload.len);
    var i: usize = 0;
    while (i < end and i < edges.items.len) : (i += 1) {
        const edge = edges.items[i];
        if (edge.live and edge.source == id and node(edge.target) != null) notify(edge.target, payload.ptr, payload.len);
    }
    return 1;
}
export fn node_ptr(id: u32) usize { const n = node(id) orelse return 0; return @intFromPtr(n.value.ptr); }
export fn node_len(id: u32) usize { const n = node(id) orelse return 0; return n.value.len; }
export fn result_ptr() usize { return @intFromPtr(output.items.ptr); }
export fn result_len() usize { return output.items.len; }
export fn css_generate(ptr: [*]const u8, len: usize) u32 {
    output.clearRetainingCapacity();
    var arena = std.heap.ArenaAllocator.init(a); defer arena.deinit();
    const g = arena.allocator();
    var it = std.mem.tokenizeAny(u8, ptr[0..len], " \n\r\t");
    while (it.next()) |raw| {
        if (raw.len > 128) return 0;
        const parsed = parser.parse(g, raw) catch return 0;
        const rule = classes.generate(g, parsed.base_class) catch return 0;
        if (rule == null) continue;
        const brace = std.mem.indexOfScalar(u8, rule.?, '{') orelse return 0;
        const escaped = utils.escapeClass(g, raw) catch return 0;
        var pre: std.ArrayList(u8) = .empty; var pseudo: std.ArrayList(u8) = .empty; var media: std.ArrayList([]const u8) = .empty;
        for (parsed.variants) |v| {
            const def = variants.lookup(v) orelse return 0;
            switch (def.type) {
                .pseudo => pseudo.appendSlice(g, def.value) catch return 0,
                .data => { pre.appendSlice(g, def.value) catch return 0; pre.append(g, ' ') catch return 0; },
                .media => media.append(g, def.value) catch return 0,
            }
        }
        for (media.items) |m| { const t = std.fmt.allocPrint(g, "@media {s} {{", .{m}) catch return 0; output.appendSlice(a, t) catch return 0; }
        const text = std.fmt.allocPrint(g, "{s}.{s}{s} {s}", .{pre.items, escaped, pseudo.items, rule.?[brace..]}) catch return 0;
        output.appendSlice(a, text) catch return 0;
        for (media.items) |_| output.append(a, '}') catch return 0;
        output.append(a, '\n') catch return 0;
    }
    return 1;
}
// Detonation's cluster frame: u32 envelope length, u32 payload length, body.
export fn frame_encode(env_ptr: [*]const u8, env_len: usize, ptr: [*]const u8, len: usize) u32 {
    if (env_len > 65536 or len > 2 * 1024 * 1024) return 0;
    output.clearRetainingCapacity(); output.resize(a, env_len + len + 8) catch return 0;
    std.mem.writeInt(u32, output.items[0..4], @intCast(env_len), .big);
    std.mem.writeInt(u32, output.items[4..8], @intCast(len), .big);
    @memcpy(output.items[8..][0..env_len], env_ptr[0..env_len]);
    @memcpy(output.items[8 + env_len ..], ptr[0..len]);
    return 1;
}
// 0=incomplete, -1=invalid/oversize; otherwise bytes in one frame.
export fn frame_size(ptr: [*]const u8, len: usize) i32 {
    if (len < 8) return 0;
    const env_len = std.mem.readInt(u32, ptr[0..4], .big);
    const body_len = std.mem.readInt(u32, ptr[4..8], .big);
    if (env_len > 65536 or body_len > 2 * 1024 * 1024) return -1;
    const size = env_len + body_len + 8;
    if (len < size) return 0;
    return @intCast(size);
}
export fn envelope_encode(ptr: [*]const u8, len: usize) u32 {
    var arena = std.heap.ArenaAllocator.init(a); defer arena.deinit();
    const g = arena.allocator();
    const env = std.json.parseFromSliceLeaky(envelope.Envelope, g, ptr[0..len], .{}) catch return 0;
    const bytes = envelope.encodeAlloc(g, &env) catch return 0;
    output.clearRetainingCapacity(); output.appendSlice(a, bytes) catch return 0; return 1;
}
export fn envelope_decode(ptr: [*]const u8, len: usize) u32 {
    const env = envelope.decode(ptr[0..len]) catch return 0;
    const text = std.json.Stringify.valueAlloc(a, env, .{}) catch return 0;
    defer a.free(text);
    output.clearRetainingCapacity(); output.appendSlice(a, text) catch return 0; return 1;
}
