const std = @import("std");
const stun = @import("stun.zig");

const IpAddress = std.Io.net.IpAddress;
const AllocError = std.mem.Allocator.Error;

const Transaction = struct {
    id: [12]u8,
    attempt: u8,
    deadline: i64,

    const empty = Transaction{
        .id = @splat(0),
        .attempt = 0,
        .deadline = 0,
    };
};

fn Transactions(comptime max_transactions: u32) type {
    return struct {
        const Self = @This();

        items: [max_transactions]Transaction,
        current_index: u32,

        const init = Self{ .items = @splat(.empty), .current_index = 0 };

        fn add(self: *Self) AllocError!u32 {
            if (self.current_index >= max_transactions) return error.OutOfMemory;
            const idx = self.current_index;
            self.current_index += 1;
            return @intCast(idx);
        }

        fn remove(self: *Self, idx: usize) void {
            self.current_index -= 1;
            const last = self.current_index;
            if (idx == last) return;
            self.items[idx] = self.items[last];
        }

        fn find(self: *Self, tx_id: [12]u8) ?usize {
            for (self.items[0..self.current_index], 0..) |tr, idx| if (std.mem.eql(u8, &tx_id, &tr.id)) return idx;
            return null;
        }

        fn slice(self: *Self) []Transaction {
            return self.items[0..self.current_index];
        }
    };
}

pub const Event = union(enum) {
    mapped_address: IpAddress,
    err: anyerror,
};

pub const Config = struct {
    local_addr: IpAddress,
    remote_addr: IpAddress,
    random: std.Random,
};

pub const ClientConfig = struct {
    max_transactions: u32 = 8,
};

pub fn Client(comptime config: ClientConfig) type {
    return struct {
        const Self = @This();

        pub const base_rto = 200; // milliseconds
        const max_attempts = 7;

        local_addr: IpAddress,
        remote_addr: IpAddress,
        random: std.Random,
        transactions: Transactions(config.max_transactions),
        transmits: stun.BoundedDeque(u32, config.max_transactions),
        events: stun.BoundedDeque(Event, config.max_transactions),

        pub fn init(cfg: Config) Self {
            return .{
                .local_addr = cfg.local_addr,
                .remote_addr = cfg.remote_addr,
                .random = cfg.random,
                .transactions = .init,
                .events = .empty,
                .transmits = .empty,
            };
        }

        pub fn bindingRequest(c: *Self, now: i64) AllocError!void {
            const id = try c.transactions.add();
            const tr = &c.transactions.items[id];
            c.random.bytes(&tr.id);
            tr.attempt = 0;
            tr.deadline = now + base_rto;
            try c.transmits.pushBack(@intCast(id));
        }

        pub fn handleRead(c: *Self, data: []const u8) AllocError!bool {
            const msg = stun.Message.parse(data) catch return false;
            if (c.transactions.find(msg.header.transaction_id)) |idx| {
                c.transactions.remove(idx);
                const mapped_addr = (getMappedAddress(&msg) catch return false) orelse return false;
                try c.events.pushBack(.{ .mapped_address = mapped_addr });
                return true;
            }

            return false;
        }

        pub fn handleTimeout(c: *Self, now: i64) AllocError!void {
            var idx: usize = c.transactions.current_index;
            while (idx > 0) {
                idx -= 1;
                const tr = &c.transactions.items[idx];
                if (tr.deadline > now) continue;

                tr.attempt += 1;
                if (tr.attempt >= max_attempts) {
                    try c.events.pushBack(.{ .err = error.TransactionTimeout });
                    c.transactions.remove(idx);
                } else {
                    tr.deadline = now + @as(i64, tr.attempt + 1) * base_rto;
                    try c.transmits.pushBack(@intCast(idx));
                }
            }
        }

        pub fn pollEvent(c: *Self) ?Event {
            return c.events.popFront();
        }

        pub fn pollTransmit(c: *Self, buffer: []u8) error{WriteFailed}!?stun.TransportMessage {
            const transaction_id = c.transmits.peekFront() orelse return null;
            const tr = &c.transactions.items[transaction_id];
            var out = stun.Writer.init(buffer, .{});
            try out.writeHeader(.{
                .message_type = .fromClassAndMethod(.request, .binding),
                .transaction_id = tr.id,
            });

            _ = c.transmits.popFront();
            return .{
                .from = &c.local_addr,
                .to = &c.remote_addr,
                .data = out.final(),
            };
        }

        pub fn pollTimeout(c: *Self) ?i64 {
            var next_deadline: i64 = std.math.maxInt(i64);
            for (c.transactions.slice()) |tr| next_deadline = @min(next_deadline, tr.deadline);
            if (next_deadline == std.math.maxInt(i64)) return null;
            return next_deadline;
        }
    };
}

fn getMappedAddress(msg: *const stun.Message) !?IpAddress {
    var it = msg.iterateAttributes(&.{});
    while (try it.next()) |attr| switch (attr) {
        .xor_mapped_address, .mapped_address => |addr| return addr,
        else => {},
    };
    return null;
}
