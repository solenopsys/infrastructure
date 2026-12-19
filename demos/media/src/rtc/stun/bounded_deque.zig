const std = @import("std");

pub fn BoundedDeque(comptime T: type, comptime capacity: usize) type {
    return struct {
        buffer: [capacity]T = undefined,
        head: usize = 0,
        len: usize = 0,

        const Self = @This();

        pub const empty: Self = .{ .buffer = undefined, .head = 0, .len = 0 };

        pub fn pushBack(self: *Self, value: T) error{OutOfMemory}!void {
            if (self.len == capacity) return error.OutOfMemory;
            self.buffer[(self.head + self.len) % capacity] = value;
            self.len += 1;
        }

        pub fn pushBackAssumeCapacity(self: *Self, value: T) void {
            self.buffer[(self.head + self.len) % capacity] = value;
            self.len += 1;
        }

        pub fn popFront(self: *Self) ?T {
            if (self.len == 0) return null;
            const value = self.buffer[self.head];
            self.head = (self.head + 1) % capacity;
            self.len -= 1;
            return value;
        }

        pub fn peekFront(self: *const Self) ?T {
            if (self.len == 0) return null;
            return self.buffer[self.head];
        }

        pub fn clear(self: *Self) void {
            self.head = 0;
            self.len = 0;
        }

        pub fn ensureUnusedCapacity(self: *Self, required_capacity: usize) error{OutOfMemory}!void {
            if (capacity - self.len < required_capacity) return error.OutOfMemory;
        }
    };
}
