//! One IPC block per active stream. Only the bytecode knows the service API.
const std = @import("std");
const kv = @import("../replicated_kv.zig");
const rt = @import("rutineset");
const vm_mod = @import("service_vm.zig");
const data = @import("service_data.zig");
const storage = @import("revolution-abi").storage;
const Writer = std.Io.Writer;
const ipc_block_bytes = 64 * storage.kib;
const temp_bytes = 512 * storage.kib;
const Action = struct { query: ?data.Query = null, state: std.json.Value = .null };
pub const vm_endpoint = 26;
pub const db_endpoint = 27;
const gate = 12;
const block_id = 52;
const Status = enum(u32) { ok, not_found, conflict, unavailable, response_too_large, outcome_unknown, script_error, invalid_arguments };
pub const Service = struct {
    vm: vm_mod.Vm = .{},
    store: @import("revolution-abi").storage.BlockStore = undefined,
    service: [64]u8 = undefined,
    service_len: usize = 0,
    descriptor: [256]u8 = undefined,
    descriptor_len: usize = 0,
    state: *kv.State,
    submit: *const fn (u32, []const u8) bool,
    clock: *const u64,
    epoch: *const u64 = &0,
    // Gates currently allows one active stream. The block moves through all
    // three endpoints. Only its current owner may read or write the contents.
    bytes: [ipc_block_bytes]u8 = undefined,
    work: [ipc_block_bytes]u8 = undefined,
    temp: [temp_bytes]u8 = undefined,
    connection: ?u64 = null,
    serial: u32 = 0,
    queries: u8 = 0,
    deadline: u64 = 0,
    done: ?rt.Message = null,
    pending: ?rt.Message = null,
    submitted: bool = false,
    revision: ?u64 = null,
    vm_retry: ?rt.Message = null,
    db_retry: ?rt.Message = null,

    pub fn request(self: *Service, ctx: rt.Context, id: u64, service: []const u8, name: []const u8, body: []const u8, w: *Writer) !?[]const u8 {
        if (self.connection != null) {
            if (self.done) |reply| {
                const same = self.connection.? == id;
                self.connection = null;
                self.done = null;
                if (same) {
                    const status = std.enums.fromInt(Status, reply.status) orelse return "unavailable";
                    if (status == .script_error) return self.bytes[0..reply.aux];
                    if (status != .ok) return @tagName(status);
                    try w.writeAll(self.bytes[0..reply.aux]);
                    return "";
                }
            } else return null;
        }
        if (!data.nameValid(service)) return "unknown_method";
        var path_buf: [96]u8 = undefined;
        const path = try kv.config.Path.parse(try std.fmt.bufPrint(&path_buf, "/services/{s}", .{service}));
        var desc = Writer.fixed(&self.descriptor);
        if (!(self.state.writeSettings(&path, &desc) catch return "unavailable")) return "unknown_method";
        self.descriptor_len = desc.end;
        @memcpy(self.service[0..service.len], service);
        self.service_len = service.len;
        var fixed = std.heap.FixedBufferAllocator.init(&self.temp);
        const args = std.json.parseFromSliceLeaky(std.json.Value, fixed.allocator(), body, .{}) catch return "invalid_arguments";
        if (args != .array) return "invalid_arguments";
        var input = Writer.fixed(&self.bytes);
        const ns = self.epoch.* +| self.clock.*;
        const epoch = std.time.epoch.EpochSeconds{ .secs = ns / std.time.ns_per_s };
        const year = epoch.getEpochDay().calculateYearDay();
        const month = year.calculateMonthDay();
        const day = epoch.getDaySeconds();
        var stamp: [32]u8 = undefined;
        const iso = try std.fmt.bufPrint(&stamp, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}Z", .{
            year.year,                month.month.numeric(),      month.day_index + 1,            day.getHoursIntoDay(),
            day.getMinutesIntoHour(), day.getSecondsIntoMinute(), ns / std.time.ns_per_ms % 1000,
        });
        std.json.Stringify.value(.{ .phase = "request", .method = name, .args = args, .time = iso, .epochMs = ns / std.time.ns_per_ms }, .{}, &input) catch return "invalid_arguments";
        self.queries = 0;
        self.serial +%= 1;
        ctx.send(.{ .target = vm_endpoint, .kind = 1, .request_id = self.serial, .block_id = block_id, .length = self.bytes.len, .aux = @intCast(input.end) }) catch return "unavailable";
        self.connection = id;
        self.deadline = self.clock.* + 8 * std.time.ns_per_s;
        return null;
    }

    pub fn register(self: *Service, ctx: rt.Context) !void {
        try ctx.registerBlock(block_id, &self.bytes);
    }

    pub fn complete(self: *Service, m: rt.Message) void {
        if (m.source == vm_endpoint and m.block_id == block_id and m.request_id == self.serial and m.aux <= self.bytes.len)
            self.done = m;
    }

    pub fn committed(self: *Service, id: u32, revision: u64) void {
        if (self.pending) |m| if (m.request_id == id) {
            self.revision = revision;
        };
    }

    fn forward(ctx: rt.Context, m: rt.Message, retry: *?rt.Message) rt.Error!void {
        ctx.send(m) catch |err| switch (err) {
            error.QueueFull => {
                retry.* = m;
                return;
            },
            else => return err,
        };
        retry.* = null;
    }

    pub fn run(ctx: rt.Context, m: rt.Message) rt.Error!void {
        const self = ctx.data(Service);
        if (m.source == 1) {
            if (self.vm_retry) |msg| try forward(ctx, msg, &self.vm_retry);
            return;
        }
        if ((m.source != gate and m.source != db_endpoint) or m.block_id != block_id or m.request_id != self.serial) return;
        const block = ctx.block(m) orelse return error.InvalidConfiguration;
        var reply = m;
        reply.target = gate;
        if (m.status == 0) {
            self.execute(m, block, &reply) catch {
                reply.status = @backingInt(Status.unavailable);
                reply.target = gate;
            };
        }
        try forward(ctx, reply, &self.vm_retry);
    }

    fn execute(self: *Service, m: rt.Message, block: []u8, reply: *rt.Message) !void {
        var fixed = std.heap.FixedBufferAllocator.init(&self.temp);
        const a = fixed.allocator();
        if (m.source == gate) {
            const desc = try std.json.parseFromSliceLeaky(vm_mod.Descriptor, a, self.descriptor[0..self.descriptor_len], .{});
            try self.vm.select(self.store, desc);
        }
        const output = try self.vm.run(block[0..m.aux], &self.work);
        const action = try std.json.parseFromSliceLeaky(std.json.Value, a, output, .{});
        if (action != .object) return error.Invalid;
        var writer = Writer.fixed(block);
        if (action.object.get("error")) |code| {
            if (code != .string or !data.nameValid(code.string)) return error.Invalid;
            reply.status = @backingInt(Status.script_error);
            try writer.writeAll(code.string);
        } else if (action.object.get("reply")) |value| {
            try std.json.Stringify.value(value, .{}, &writer);
        } else if (action.object.contains("query")) {
            if (self.queries == 8) return error.QueryLimit;
            self.queries += 1;
            try writer.writeAll(output);
            reply.target = db_endpoint;
        } else return error.Invalid;
        reply.aux = @intCast(writer.end);
    }

    pub fn database(ctx: rt.Context, m: rt.Message) rt.Error!void {
        const self = ctx.data(Service);
        if (m.source == vm_endpoint and m.block_id == block_id and m.request_id == self.serial) {
            self.pending = m;
            self.submitted = false;
            self.revision = null;
        } else if (m.source != 1) return;
        if (self.db_retry) |msg| return forward(ctx, msg, &self.db_retry);
        var reply = self.pending orelse return;
        const block = ctx.block(reply) orelse return error.InvalidConfiguration;
        reply.target = vm_endpoint;
        const status = self.pollDb(&reply, block) catch |err| switch (err) {
            error.Invalid => Status.invalid_arguments,
            error.NotFound => Status.not_found,
            error.Conflict => Status.conflict,
            error.BlockTooLarge, error.WriteFailed => Status.response_too_large,
            else => Status.unavailable,
        };
        reply.status = @backingInt(status orelse return);
        self.pending = null;
        try forward(ctx, reply, &self.db_retry);
    }

    fn pollDb(self: *Service, m: *rt.Message, block: []u8) !?Status {
        if (self.submitted and self.revision == null and self.clock.* < self.deadline) return null;
        var fixed = std.heap.FixedBufferAllocator.init(&self.temp);
        const a = fixed.allocator();
        const action = try std.json.parseFromSliceLeaky(Action, a, block[0..m.aux], .{});
        const q = action.query orelse return error.Invalid;
        try q.validate();
        if (self.clock.* >= self.deadline) return if (self.submitted and q.writes()) .outcome_unknown else .unavailable;
        var root_buf: [160]u8 = undefined;
        const root = try data.scope(&root_buf, self.service[0..self.service_len], q.entity);
        // Read-only queries (.get / .scan) read directly from the locally committed
        // Behemoth snapshot instead of paying a full 3-node VSR write round-trip.
        if (q.writes()) {
            if (!self.submitted) {
                var packet: [4608]u8 = undefined;
                self.submitted = self.submit(m.request_id, try data.packet(&packet, root, q));
                return null;
            }
            const op = self.revision.?;
            if (op == 0) return .unavailable;
            if (self.state.operation() < op) return null;
            if (q.op == .commitRows) try data.verifyCommit(self.state, root, op, a);
            if (q.op == .commitBlock and try data.blockHead(self.state, root, a) != op) return .conflict;
        }
        var writer = Writer.fixed(&self.work);
        try writer.writeAll("{\"phase\":\"result\",\"state\":");
        try std.json.Stringify.value(action.state, .{}, &writer);
        try writer.writeAll(",\"result\":");
        if (q.op == .sqlRead or q.op == .sqlWrite) {
            const dir = try data.open(self.state, root, a) orelse return error.NotFound;
            try data.sql.result(a, dir, q, self.revision, &writer);
        } else if (q.columnQuery()) {
            const dir = try data.open(self.state, root, a) orelse return error.NotFound;
            try data.columns.result(a, dir, q, self.revision, &writer);
        } else try data.result(self.state, root, q, a, &writer);
        try writer.writeByte('}');
        @memcpy(block[0..writer.end], writer.buffered());
        m.aux = @intCast(writer.end);
        return .ok;
    }
};

test "one submission per pending query and unknown outcome on timeout" {
    const Probe = struct {
        var count: usize = 0;
        fn submit(_: u32, packet: []const u8) bool {
            if (packet[0] != @backingInt(kv.Command.insert_document)) return false;
            count += 1;
            return true;
        }
    };
    const s = try std.testing.allocator.create(Service);
    defer std.testing.allocator.destroy(s);
    var clock: u64 = 0;
    s.* = .{ .state = undefined, .submit = Probe.submit, .clock = &clock, .deadline = 10, .service_len = 1 };
    s.service[0] = 'a';
    const input = "{\"query\":{\"entity\":\"docs\",\"op\":\"insert\",\"key\":\"x\",\"operationId\":\"1\",\"value\":{}}}";
    @memcpy(s.bytes[0..input.len], input);
    var msg = rt.Message{ .request_id = 1, .aux = input.len };
    for (0..3) |_| try std.testing.expect(try s.pollDb(&msg, &s.bytes) == null);
    try std.testing.expectEqual(1, Probe.count);
    clock = 10;
    try std.testing.expectEqual(Status.outcome_unknown, (try s.pollDb(&msg, &s.bytes)).?);
}
