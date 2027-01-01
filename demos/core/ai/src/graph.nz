//! Interpreter for the authenticated CASEGB02 graph. Batch size is one.
//! Each step runs one original ONNX node and returns control to the RutineSet.
const std = @import("std");
const Engine = @This();
pub const node_count = 1938;
const value_count = 2038;
const initializer_count = 74;
const max_rank = 5;
const Error = error{ InvalidGraph, WorkspaceFull, InvalidOutput };
const Type = enum(u32) { float = 1, int = 7, boolean = 9 };

// On-disk numbering matches blocks.py. Stored integers and booleans use i64.
const Op = enum(u32) {
    Constant,
    Shape,
    Gather,
    Cast,
    Range,
    Unsqueeze,
    ReduceMean,
    Sub,
    Pow,
    Add,
    Sqrt,
    Div,
    Mul,
    ConstantOfShape,
    GreaterOrEqual,
    And,
    Flatten,
    Reshape,
    Concat,
    Equal,
    Where,
    Expand,
    Abs,
    LessOrEqual,
    MatMul,
    Transpose,
    Cos,
    Sin,
    Split,
    Squeeze,
    Slice,
    Neg,
    Softmax,
    IsNaN,
    Sigmoid,
};
const Node = extern struct {
    op: Op,
    inputs: u32,
    outputs: u32,
    out: u32,
    in: [5]u32,
    attr: [7]i32,
};
const Stored = extern struct {
    dtype: Type,
    offset: u32,
    rank: u32,
    dims: [max_rank]u32,
};
comptime {
    if (@sizeOf(Node) != 64 or @sizeOf(Stored) != 32 or @import("builtin").cpu.arch.endian() != .little)
        @compileError("CASEGB02 requires little-endian records");
}

nodes: *const [node_count]Node,
descriptors: *const [728]Stored,
weights: []align(64) u8,
scratch: []align(64) u8,
values: [value_count]Tensor,
last: [value_count]usize,
pc: usize,
used: usize,
ids: [512]i64,
masks: [512]i64,

fn product(dims: []const usize) usize {
    var n: usize = 1;
    for (dims) |d| n *= d;
    return n;
}

fn axis(i: i64, len: usize) Error!usize {
    const size: i64 = @intCast(len);
    const pos = if (i < 0) i + size else i;
    if (pos < 0 or pos >= size) return error.InvalidGraph;
    return @intCast(pos);
}

const Tensor = struct {
    dtype: Type,
    rank: usize = 0,
    d: [max_rank]usize = @splat(1),
    n: usize = 0,
    data: []align(8) u8 = undefined,

    fn dims(self: *const Tensor) []const usize {
        return self.d[0..self.rank];
    }
    fn width(self: *const Tensor) usize {
        return if (self.dtype == .float) 4 else 8;
    }
    fn floats(self: *const Tensor) []f32 {
        return std.mem.bytesAsSlice(f32, self.data);
    }
    fn ints(self: *const Tensor) []i64 {
        return std.mem.bytesAsSlice(i64, self.data);
    }
    fn get(self: *const Tensor, i: usize) f64 {
        return if (self.dtype == .float) self.floats()[i] else @floatFromInt(self.ints()[i]);
    }
    fn set(self: *const Tensor, i: usize, v: f64) void {
        switch (self.dtype) {
            .float => self.floats()[i] = @floatCast(v),
            .int => self.ints()[i] = @intFromFloat(v),
            .boolean => self.ints()[i] = @intFromBool(v != 0),
        }
    }

    fn broadcast(y: *Tensor, a: *const Tensor) Error!void {
        if (y.rank < a.rank) {
            const pad = a.rank - y.rank;
            @memmove(y.d[pad..a.rank], y.dims());
            @memset(y.d[0..pad], 1);
            y.rank = a.rank;
        }
        for (a.dims(), y.d[y.rank - a.rank .. y.rank]) |dim, *dst| {
            if (dst.* == 1) dst.* = dim else if (dim != 1 and dim != dst.*) return error.InvalidGraph;
        }
    }

    // Trailing axes are aligned. An input dimension of one reuses index zero.
    fn index(a: *const Tensor, y: *const Tensor, k: usize) usize {
        if (a.n == 1) return 0;
        if (a.n == y.n) return k;
        var pos: usize = 0;
        var stride: usize = 1;
        var rest = k;
        var i = a.rank;
        while (i > 0) {
            i -= 1;
            const size = y.d[y.rank - a.rank + i];
            if (a.d[i] != 1) pos += stride * (rest % size);
            rest /= size;
            stride *= a.d[i];
        }
        return pos;
    }
};

fn stored(self: *Engine, i: usize) Tensor {
    const desc = &self.descriptors[i];
    var a: Tensor = .{ .dtype = desc.dtype, .rank = desc.rank };
    for (desc.dims, 0..) |d, j| a.d[j] = d;
    a.n = product(a.dims());
    a.data = @alignCast(self.weights[desc.offset..][0 .. a.n * a.width()]);
    return a;
}

fn aligned(n: usize) usize {
    return std.mem.alignForward(usize, n, 64);
}

fn allocate(self: *Engine, a: *Tensor) Error!void {
    if (a.rank > max_rank) return error.InvalidGraph;
    a.n = product(a.dims());
    if (a.n > (self.scratch.len - self.used) / a.width()) return error.WorkspaceFull;
    a.data = @alignCast(self.scratch[self.used..][0 .. a.n * a.width()]);
    self.used += aligned(a.data.len);
}

// IDs follow allocation order. Only activation tensors occupy scratch and
// every output has its own storage, so moving live ranges forward is safe.
fn compact(self: *Engine, end: usize) void {
    var head: usize = 0;
    const base = @intFromPtr(self.scratch.ptr);
    for (self.values[0..end], self.last[0..end]) |*a, last| {
        const addr = @intFromPtr(a.data.ptr);
        if (last < self.pc or addr < base or addr >= base + self.used) continue;
        const target: []align(8) u8 = @alignCast(self.scratch[head..][0..a.data.len]);
        @memmove(target, a.data);
        a.data = target;
        head += aligned(target.len);
    }
    self.used = head;
}

pub fn init(self: *Engine, graph: []const u8, weights: []align(64) u8, scratch: []align(64) u8) void {
    self.nodes = @ptrCast(@alignCast(graph.ptr));
    self.descriptors = @ptrCast(@alignCast(graph.ptr + @sizeOf(Node) * node_count));
    self.weights = weights;
    self.scratch = scratch;
    @memset(&self.last, 0);
    for (self.nodes, 0..) |*n, i| for (n.in[0..n.inputs]) |id| {
        self.last[id] = i;
    };
    for (0..initializer_count) |i| self.values[i + 2] = self.stored(i);
    @memset(&self.masks, 1);
}

pub fn begin(self: *Engine, tokens: []const i64) void {
    self.pc = 0;
    self.used = 0;
    @memcpy(self.ids[0..tokens.len], tokens);
    for ([2]*[512]i64{ &self.ids, &self.masks }, 0..) |v, i| {
        self.values[i] = .{
            .dtype = .int,
            .rank = 2,
            .d = .{ 1, tokens.len, 1, 1, 1 },
            .n = tokens.len,
            .data = std.mem.sliceAsBytes(v[0..tokens.len]),
        };
    }
}

fn elementwise(self: *Engine, n: *const Node, a: *const Tensor, b: *const Tensor, c: *const Tensor) Error!Tensor {
    var y: Tensor = .{ .dtype = switch (n.op) {
        .Where => b.dtype,
        .Cast => @fromBackingInt(@intCast(n.attr[0])),
        .IsNaN, .GreaterOrEqual, .LessOrEqual, .And, .Equal => .boolean,
        else => a.dtype,
    } };
    for (n.in[0..n.inputs]) |id| try y.broadcast(&self.values[id]);
    try self.allocate(&y);
    for (0..y.n) |i| {
        const x = a.get(a.index(&y, i));
        const z = if (n.inputs >= 2) b.get(b.index(&y, i)) else 0;
        const f: f32 = @floatCast(x);
        const v: f64 = switch (n.op) {
            .Cast => x,
            .Add => x + z,
            .Mul => x * z,
            .Div => x / z,
            .Sub => x - z,
            .Neg => -x,
            .Sqrt => @sqrt(f),
            .Abs => @abs(x),
            .Pow => if (z == 2) x * x else return error.InvalidGraph,
            .Cos => @cos(f),
            .Sin => @sin(f),
            .Sigmoid => 1 / (@as(f32, 1) + @exp(-f)),
            .Equal => if (x == z) 1 else 0,
            .IsNaN => if (std.math.isNan(x)) 1 else 0,
            .GreaterOrEqual => if (x >= z) 1 else 0,
            .LessOrEqual => if (x <= z) 1 else 0,
            .And => if (x != 0 and z != 0) 1 else 0,
            .Where => if (x != 0) z else c.get(c.index(&y, i)),
            else => return error.InvalidGraph,
        };
        y.set(i, v);
    }
    return y;
}

// Independent output columns, identical accumulation order on all targets.
// Zig lowers the vector to SIMD where available and scalar operations on RV64.
fn multiply(y: []f32, a: []const f32, b: []const f32, m: usize, k: usize, cols: usize) void {
    @memset(y, 0);
    const Vec = @Vector(4, f32);
    for (0..m) |i| {
        const row = y[i * cols ..][0..cols];
        for (a[i * k ..][0..k], 0..) |scale, p| {
            const r = b[p * cols ..][0..cols];
            var j: usize = 0;
            while (j + 4 <= cols) : (j += 4) {
                const dst: Vec = row[j..][0..4].*;
                const src: Vec = r[j..][0..4].*;
                row[j..][0..4].* = dst + src * @as(Vec, @splat(scale));
            }
            while (j < cols) : (j += 1) row[j] += scale * r[j];
        }
    }
}

fn matmul(self: *Engine, a: *const Tensor, b: *const Tensor) Error!Tensor {
    const m = a.d[a.rank - 2];
    const k = a.d[a.rank - 1];
    const cols = b.d[b.rank - 1];
    if (k != b.d[b.rank - 2] or a.dtype != .float or b.dtype != .float) return error.InvalidGraph;
    const batches = a.n / (m * k);
    if (b.n != k * cols and b.n != batches * k * cols) return error.InvalidGraph;
    var y = a.*;
    y.d[y.rank - 1] = cols;
    try self.allocate(&y);
    for (0..batches) |i| {
        const offset = if (b.n == k * cols) 0 else i * k * cols;
        multiply(y.floats()[i * m * cols ..][0 .. m * cols], a.floats()[i * m * k ..][0 .. m * k], b.floats()[offset..][0 .. k * cols], m, k, cols);
    }
    return y;
}

fn reshape(self: *Engine, n: *const Node, a: *const Tensor, b: *const Tensor) Error!Tensor {
    var y = a.*;
    switch (n.op) {
        .Flatten => {
            y.rank = 2;
            y.d[0] = product(a.d[0..@intCast(n.attr[0])]);
            y.d[1] = a.n / y.d[0];
        },
        .Reshape => {
            y.rank = b.n;
            var infer: ?usize = null;
            for (b.ints(), 0..) |d, i| {
                if (d == -1) {
                    infer = i;
                    y.d[i] = 1;
                } else y.d[i] = if (d == 0) a.d[i] else @intCast(d);
            }
            if (infer) |i| y.d[i] = a.n / product(y.dims());
        },
        .Squeeze, .Unsqueeze => {
            if (b.n != 1) return error.InvalidGraph;
            const insert = n.op == .Unsqueeze;
            const k = try axis(b.ints()[0], a.rank + @as(usize, @intFromBool(insert)));
            if (insert) {
                y.rank += 1;
                @memcpy(y.d[k + 1 .. y.rank], a.d[k..a.rank]);
                y.d[k] = 1;
            } else {
                if (a.d[k] != 1) return error.InvalidGraph;
                y.rank -= 1;
                @memcpy(y.d[k..y.rank], a.d[k + 1 .. a.rank]);
            }
        },
        else => unreachable,
    }
    if (product(y.dims()) != a.n) return error.InvalidGraph;
    try self.allocate(&y);
    @memcpy(y.data, a.data);
    return y;
}

fn reduce(self: *Engine, n: *const Node, a: *const Tensor) Error!Tensor {
    if (n.attr[0] != -1) return error.InvalidGraph;
    var y = a.*;
    const size = a.d[a.rank - 1];
    if (n.op == .ReduceMean) y.d[y.rank - 1] = 1;
    try self.allocate(&y);
    for (0..a.n / size) |i| {
        const row = a.floats()[i * size ..][0..size];
        var sum: f64 = 0;
        if (n.op == .ReduceMean) {
            for (row) |v| sum += v;
            y.set(i, sum / @as(f64, @floatFromInt(size)));
        } else {
            const dst = y.floats()[i * size ..][0..size];
            var peak = row[0];
            for (row) |v| peak = @max(peak, v);
            for (row, dst) |v, *p| {
                p.* = @exp(v - peak);
                sum += p.*;
            }
            for (dst) |*p| p.* = @floatCast(@as(f64, p.*) / sum);
        }
    }
    return y;
}

fn splitOrSlice(self: *Engine, n: *const Node, a: *const Tensor, b: *const Tensor, c: *const Tensor) Error!void {
    const split = n.op == .Split;
    const k = try axis(if (split) n.attr[0] else self.values[n.in[3]].ints()[0], a.rank);
    const rows = product(a.d[0..k]);
    const unit = a.width() * product(a.dims()[k + 1 ..]);
    var start: usize = 0;
    if (!split) {
        if (b.n != 1 or (n.inputs != 4 and self.values[n.in[4]].ints()[0] != 1)) return error.InvalidGraph;
        start = try axis(b.ints()[0], a.d[k]);
    }
    for (0..n.outputs) |j| {
        const end_index = if (split) @as(i64, @intCast(start)) + b.ints()[j] else c.ints()[0];
        const end = if (end_index < 0) try axis(end_index, a.d[k]) else @min(@as(usize, @intCast(end_index)), a.d[k]);
        if (start > end) return error.InvalidGraph;
        var y = a.*;
        y.d[k] = end - start;
        try self.allocate(&y);
        const len = unit * y.d[k];
        for (0..rows) |i| @memcpy(y.data[i * len ..][0..len], a.data[(i * a.d[k] + start) * unit ..][0..len]);
        self.values[n.out + j] = y;
        start = end;
    }
}

fn execute(self: *Engine, n: *const Node) Error!void {
    const a = &self.values[n.in[0]];
    const b = &self.values[n.in[1]];
    const c = &self.values[n.in[2]];
    const arg = n.attr[0];
    var y = a.*;
    switch (n.op) {
        .Constant => y = self.stored(@intCast(arg)),
        .Shape => {
            y = .{ .dtype = .int, .rank = 1 };
            y.d[0] = a.rank;
            try self.allocate(&y);
            for (a.dims(), y.ints()) |d, *dst| dst.* = @intCast(d);
        },
        .Gather => {
            if (arg != 0) return error.InvalidGraph;
            y.rank = b.rank + a.rank - 1;
            @memcpy(y.d[0..b.rank], b.dims());
            @memcpy(y.d[b.rank..y.rank], a.dims()[1..]);
            try self.allocate(&y);
            const size = a.data.len / a.d[0];
            for (b.ints(), 0..) |v, i| {
                const j = try axis(v, a.d[0]);
                @memcpy(y.data[i * size ..][0..size], a.data[j * size ..][0..size]);
            }
        },
        .Range => {
            if (a.get(0) != 0 or c.get(0) != 1) return error.InvalidGraph;
            y.rank = 1;
            y.d[0] = @intCast(b.ints()[0]);
            try self.allocate(&y);
            for (0..y.n) |i| y.set(i, @floatFromInt(i));
        },
        .ConstantOfShape => {
            const v = self.stored(@intCast(arg));
            y.dtype = v.dtype;
            y.rank = a.n;
            for (a.ints(), 0..) |d, i| y.d[i] = @intCast(d);
            try self.allocate(&y);
            for (0..y.n) |i| y.set(i, v.get(0));
        },
        .Flatten, .Squeeze, .Unsqueeze, .Reshape => y = try self.reshape(n, a, b),
        .Expand => {
            var shape: Tensor = .{ .dtype = a.dtype, .rank = b.n };
            for (b.ints(), 0..) |d, i| shape.d[i] = @intCast(d);
            try y.broadcast(&shape);
            try self.allocate(&y);
            for (0..y.n) |i| y.set(i, a.get(a.index(&y, i)));
        },
        .Concat => {
            const k = try axis(arg, a.rank);
            const inputs = n.in[0..n.inputs];
            y.d[k] = 0;
            for (inputs) |id| y.d[k] += self.values[id].d[k];
            try self.allocate(&y);
            const rows = product(a.d[0..k]);
            var offset: usize = 0;
            for (0..rows) |i| for (inputs) |id| {
                const src = self.values[id].data;
                const len = src.len / rows;
                @memcpy(y.data[offset..][0..len], src[i * len ..][0..len]);
                offset += len;
            };
        },
        .Transpose => {
            var strides: [max_rank]usize = undefined;
            for (0..a.rank) |i| {
                const p: usize = @intCast(n.attr[i]);
                y.d[i] = a.d[p];
                strides[i] = product(a.dims()[p + 1 ..]);
            }
            try self.allocate(&y);
            for (0..y.n) |i| {
                var pos: usize = 0;
                var rest = i;
                var j = y.rank;
                while (j > 0) {
                    j -= 1;
                    pos += rest % y.d[j] * strides[j];
                    rest /= y.d[j];
                }
                y.set(i, a.get(pos));
            }
        },
        .Split, .Slice => return self.splitOrSlice(n, a, b, c),
        .ReduceMean, .Softmax => y = try self.reduce(n, a),
        .MatMul => y = try self.matmul(a, b),
        else => y = try self.elementwise(n, a, b, c),
    }
    self.values[n.out] = y;
}

pub fn step(self: *Engine) Error!bool {
    if (self.pc >= node_count) return error.InvalidGraph;
    const n = &self.nodes[self.pc];
    if (self.used > 96 << 20) self.compact(n.out);
    try self.execute(n);
    self.pc += 1;
    return self.pc == node_count;
}

pub fn finish(self: *Engine, vector: *[384]f32) Error!void {
    const a = &self.values[value_count - 1];
    if (self.pc != node_count or a.dtype != .float or a.rank != 3 or a.d[2] != 384) return error.InvalidOutput;
    const first = a.floats()[0..384];
    var sum: f32 = 0;
    for (first) |v| sum += v * v;
    if (!(sum > 0) or !std.math.isFinite(sum)) return error.InvalidOutput;
    const scale = 1 / @sqrt(sum);
    for (vector, first) |*dst, v| dst.* = v * scale;
}

const testing = std.testing;

const Fixture = struct {
    engine: Engine = undefined,
    scratch: [4096]u8 align(64) = undefined,

    fn init(self: *Fixture) *Engine {
        self.engine.used = 0;
        self.engine.scratch = &self.scratch;
        return &self.engine;
    }

    fn put(e: *Engine, id: usize, dims: []const usize, comptime T: type, data: []const T) !void {
        var t = Tensor{ .dtype = if (T == f32) .float else .int, .rank = dims.len };
        @memcpy(t.d[0..dims.len], dims);
        try e.allocate(&t);
        try testing.expectEqual(data.len, t.n);
        @memcpy(t.data, std.mem.sliceAsBytes(data));
        e.values[id] = t;
    }

    fn node(op: Op, inputs: []const u32, out: u32, arg: i32) Node {
        var n: Node = .{
            .op = op,
            .inputs = @intCast(inputs.len),
            .outputs = 1,
            .out = out,
            .in = @splat(0),
            .attr = @splat(0),
        };
        @memcpy(n.in[0..inputs.len], inputs);
        n.attr[0] = arg;
        return n;
    }
};

test "MatMul handles vector columns and a scalar tail across rows" {
    var out: [10]f32 = undefined;
    multiply(&out, &.{ 2, -1, 0, 0, 1, 3 }, &.{
        1, 2,  3, 4,  5,
        6, 7,  8, 9,  10,
        0, -1, 2, -3, 4,
    }, 2, 3, 5);
    try testing.expectEqualSlices(f32, &.{ -4, -3, -2, -1, 0, 6, 4, 14, 0, 22 }, &out);
}

test "Add broadcasts both axes and rejects incompatible trailing dimensions" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{3}, f32, &.{ 1, 2, 3 });
    try Fixture.put(e, 1, &.{ 2, 1 }, f32, &.{ 10, 20 });
    try e.execute(&Fixture.node(.Add, &.{ 0, 1 }, 2, 0));
    try testing.expectEqualSlices(usize, &.{ 2, 3 }, e.values[2].dims());
    try testing.expectEqualSlices(f32, &.{ 11, 12, 13, 21, 22, 23 }, e.values[2].floats());
    try Fixture.put(e, 3, &.{2}, f32, &.{ 0, 1 });
    try testing.expectError(error.InvalidGraph, e.execute(&Fixture.node(.Add, &.{ 2, 3 }, 4, 0)));
}

test "Softmax subtracts each row maximum and ReduceMean keeps the last dimension" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{ 2, 2 }, f32, &.{ 1000, 1001, -1000, -1000 });
    try e.execute(&Fixture.node(.Softmax, &.{0}, 1, -1));
    for (e.values[1].floats(), [_]f32{ 0.26894143, 0.7310586, 0.5, 0.5 }) |actual, expected|
        try testing.expectApproxEqAbs(expected, actual, 1e-6);
    try e.execute(&Fixture.node(.ReduceMean, &.{0}, 2, -1));
    try testing.expectEqualSlices(usize, &.{ 2, 1 }, e.values[2].dims());
    try testing.expectEqualSlices(f32, &.{ 1000.5, -1000 }, e.values[2].floats());
}

test "Reshape copies zero dimensions, infers -1 and rejects size changes" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{ 2, 1, 3 }, i64, &.{ 0, 1, 2, 3, 4, 5 });
    try Fixture.put(e, 1, &.{2}, i64, &.{ 0, -1 });
    const reshape_node = Fixture.node(.Reshape, &.{ 0, 1 }, 2, 0);
    try e.execute(&reshape_node);
    try testing.expectEqualSlices(usize, &.{ 2, 3 }, e.values[2].dims());
    try testing.expectEqualSlices(i64, e.values[0].ints(), e.values[2].ints());
    e.values[1].ints()[1] = 4;
    try testing.expectError(error.InvalidGraph, e.execute(&reshape_node));
}

test "Split and Concat preserve row boundaries on a negative axis" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{ 2, 3 }, i64, &.{ 0, 1, 2, 3, 4, 5 });
    try Fixture.put(e, 1, &.{2}, i64, &.{ 1, 2 });
    var split = Fixture.node(.Split, &.{ 0, 1 }, 2, -1);
    split.outputs = 2;
    try e.execute(&split);
    try testing.expectEqualSlices(i64, &.{ 0, 3 }, e.values[2].ints());
    try testing.expectEqualSlices(i64, &.{ 1, 2, 4, 5 }, e.values[3].ints());
    try e.execute(&Fixture.node(.Concat, &.{ 3, 2 }, 4, -1));
    try testing.expectEqualSlices(i64, &.{ 1, 2, 0, 4, 5, 3 }, e.values[4].ints());
}

test "compact keeps values needed at the current step and releases dead storage" {
    var f: Fixture = .{};
    const e = f.init();
    e.scratch = f.scratch[0..128];
    try Fixture.put(e, 0, &.{1}, i64, &.{11});
    try Fixture.put(e, 1, &.{1}, i64, &.{22});
    try testing.expectError(error.WorkspaceFull, Fixture.put(e, 2, &.{1}, i64, &.{33}));
    e.pc = 3;
    e.last[0] = 2;
    e.last[1] = 3;
    e.compact(2);
    try testing.expectEqual(64, e.used);
    try Fixture.put(e, 2, &.{1}, i64, &.{33});
    try testing.expectEqual(22, e.values[1].ints()[0]);
}

test "finish normalizes only the first token and rejects non-finite or zero vectors" {
    var f: Fixture = .{};
    const e = f.init();
    var rows: [768]f32 = @splat(0);
    rows[0] = 3;
    rows[1] = 4;
    rows[384] = 99;
    try Fixture.put(e, value_count - 1, &.{ 1, 2, 384 }, f32, &rows);
    var vector: [384]f32 = undefined;
    e.pc = node_count - 1;
    try testing.expectError(error.InvalidOutput, e.finish(&vector));
    e.pc = node_count;
    try e.finish(&vector);
    try testing.expectApproxEqAbs(@as(f32, 0.6), vector[0], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0.8), vector[1], 1e-6);
    const data = e.values[value_count - 1].floats();
    @memset(data[0..384], 0);
    try testing.expectError(error.InvalidOutput, e.finish(&vector));
    data[0] = std.math.nan(f32);
    try testing.expectError(error.InvalidOutput, e.finish(&vector));
}

test "begin and step execute Gather, MatMul and Softmax one node per call" {
    var f: Fixture = .{};
    const e = f.init();
    var nodes: [node_count]Node = undefined;
    nodes[0] = Fixture.node(.Gather, &.{ 2, 0 }, 4, 0);
    nodes[1] = Fixture.node(.MatMul, &.{ 4, 3 }, 5, 0);
    nodes[2] = Fixture.node(.Softmax, &.{5}, 6, -1);
    e.nodes = &nodes;
    @memset(&e.masks, 1);
    try Fixture.put(e, 2, &.{ 3, 2 }, f32, &.{ 1, 0, 7, 7, 0, 1 });
    try Fixture.put(e, 3, &.{ 2, 2 }, f32, &.{ 0, 0, 1, 0 });
    // Keep both initializer matrices outside the region reset by begin().
    e.scratch = @alignCast(e.scratch[e.used..]);
    e.begin(&.{ -1, 0 });
    try testing.expect(!try e.step());
    try testing.expectEqual(1, e.pc);
    try testing.expectEqualSlices(usize, &.{ 1, 2, 2 }, e.values[4].dims());
    try testing.expectEqualSlices(f32, &.{ 0, 1, 1, 0 }, e.values[4].floats());
    try testing.expect(!try e.step());
    try testing.expectEqual(2, e.pc);
    try testing.expectEqualSlices(f32, &.{ 1, 0, 0, 0 }, e.values[5].floats());
    try testing.expect(!try e.step());
    try testing.expectEqual(3, e.pc);
    for (e.values[6].floats(), [_]f32{ 0.7310586, 0.26894143, 0.5, 0.5 }) |actual, expected|
        try testing.expectApproxEqAbs(expected, actual, 1e-6);

    e.begin(&.{3});
    try testing.expectEqual(0, e.used);
    try testing.expectEqualSlices(i64, &.{1}, e.values[1].ints());
    try testing.expectError(error.InvalidGraph, e.step());
    try testing.expectEqual(0, e.pc);
}

test "batched MatMul transposes keys and keeps attention heads independent" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{ 1, 2, 1, 2 }, f32, &.{ 1, 2, -1, 3 });
    try Fixture.put(e, 1, &.{ 1, 2, 3, 2 }, f32, &.{
        1, 0, 0, 1, 2, 3,
        2, 1, 3, 0, 1, 2,
    });
    var transpose = Fixture.node(.Transpose, &.{1}, 2, 0);
    transpose.attr[0..4].* = .{ 0, 1, 3, 2 };
    try e.execute(&transpose);
    try testing.expectEqualSlices(usize, &.{ 1, 2, 2, 3 }, e.values[2].dims());
    try e.execute(&Fixture.node(.MatMul, &.{ 0, 2 }, 3, 0));
    try testing.expectEqualSlices(usize, &.{ 1, 2, 1, 3 }, e.values[3].dims());
    try testing.expectEqualSlices(f32, &.{ 1, 2, 8, 1, -3, 5 }, e.values[3].floats());
    try testing.expectError(error.InvalidGraph, e.execute(&Fixture.node(.MatMul, &.{ 0, 1 }, 4, 0)));
}

test "IsNaN and Where replace only masked values with a broadcast scalar" {
    var f: Fixture = .{};
    const e = f.init();
    try Fixture.put(e, 0, &.{ 2, 2 }, f32, &.{ -1, std.math.nan(f32), 3, 0 });
    try Fixture.put(e, 1, &.{}, f32, &.{42});
    try e.execute(&Fixture.node(.IsNaN, &.{0}, 2, 0));
    try testing.expectEqual(Type.boolean, e.values[2].dtype);
    try testing.expectEqualSlices(i64, &.{ 0, 1, 0, 0 }, e.values[2].ints());
    try e.execute(&Fixture.node(.Where, &.{ 2, 1, 0 }, 3, 0));
    try testing.expectEqual(Type.float, e.values[3].dtype);
    try testing.expectEqualSlices(f32, &.{ -1, 42, 3, 0 }, e.values[3].floats());
}
