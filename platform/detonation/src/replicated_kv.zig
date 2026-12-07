//! Durable Behemoth application state for a VSR replica.
const std = @import("std");
const vsr = @import("vsr");
const db = @import("behemoth");

pub const Command = enum(u8) { put = 1, get = 2 };

pub const Volume = @import("behemoth-revolution").Volume;

pub const State = struct {
    volume: Volume,
    store: db.Store,
    kv: db.KV,
    required: u64 = 0,

    pub fn open(self: *State, volume: Volume) !void {
        self.volume = volume;
        self.required = 0;
        try self.volume.recover();
        errdefer self.volume.deinit();
        self.store = db.Store.initBacked(volume.allocator, self.volume.backing());
        errdefer self.store.deinit();
        if (self.volume.head.generation == 0) {
            self.kv = try db.KV.create(&self.store, .{});
            try self.volume.publish(self.kv.snapshot, 0);
        } else {
            self.kv = try db.KV.open(&self.store, self.volume.head.root);
        }
    }

    pub fn application(self: *State) vsr.application.StateMachine {
        return .{ .context = self, .apply = apply, .recovery_context = self, .restore_through = restore };
    }

    pub fn get(self: *State, allocator: std.mem.Allocator, key: []const u8) !?[]u8 {
        if (self.volume.head.operation < self.required) return error.KVRecovering;
        return self.kv.get(allocator, key);
    }

    pub fn operation(self: *const State) u64 {
        return self.volume.head.operation;
    }

    fn apply(context: ?*anyopaque, op: u64, payload: []const u8) bool {
        const self: *State = @ptrCast(@alignCast(context.?));
        if (payload.len < 4) return false;
        const command = std.enums.fromInt(Command, payload[0]) orelse return false;
        const length = std.mem.readInt(u16, payload[1..3], .little);
        const end = 3 + @as(usize, length);
        if (length == 0 or payload.len < end or (command == .get and payload.len != end)) return false;
        if (op <= self.operation()) return true;
        if (command == .put) self.kv.put(payload[3..end], payload[end..]) catch @panic("Behemoth put failed");
        self.volume.publish(self.kv.snapshot, op) catch @panic("Behemoth snapshot flush failed");
        return true;
    }

    fn restore(context: ?*anyopaque, required: u64) void {
        const self: *State = @ptrCast(@alignCast(context.?));
        self.required = @max(self.required, required);
    }
};
