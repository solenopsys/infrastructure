//! WAL storage adapter contract and TigerBeetle zone mapping.
//!
//! Journal storage addresses the two logical WAL rings. A backend can
//! implement that contract with its own durable records, files, or tables.
//! `TigerBeetleType` maps it to TigerBeetle's existing storage-region API.
const std = @import("std");

pub const Ring = enum {
    headers,
    prepares,
};

pub fn TigerBeetleType(comptime BackingStorage: type, comptime Region: type) type {
    return struct {
        const JournalStorage = @This();

        pub const Read = BackingStorage.Read;
        pub const Write = BackingStorage.Write;
        pub const synchronicity = BackingStorage.synchronicity;
        pub const Backing = BackingStorage;

        backing: *BackingStorage,

        pub fn init(backing: *BackingStorage) JournalStorage {
            return .{ .backing = backing };
        }

        pub fn read_sectors(
            storage: *JournalStorage,
            callback: *const fn (*Read) void,
            completion: *Read,
            buffer: []u8,
            ring: Ring,
            offset: u64,
        ) void {
            storage.backing.read_sectors(callback, completion, buffer, zone(ring), offset);
        }

        pub fn write_sectors(
            storage: *JournalStorage,
            callback: *const fn (*Write) void,
            completion: *Write,
            buffer: []const u8,
            ring: Ring,
            offset: u64,
        ) void {
            storage.backing.write_sectors(callback, completion, buffer, zone(ring), offset);
        }

        fn zone(ring: Ring) Region {
            return switch (ring) {
                .headers => @field(Region, "wal_headers"),
                .prepares => @field(Region, "wal_prepares"),
            };
        }
    };
}

const TestZone = enum { wal_headers, wal_prepares };

const TestBackingStorage = struct {
    pub const Read = struct {};
    pub const Write = struct {};
    pub const Synchronicity = enum { always_synchronous, always_asynchronous };
    pub const synchronicity: Synchronicity = .always_synchronous;

    last_read_zone: ?TestZone = null,
    last_write_zone: ?TestZone = null,

    fn read_sectors(
        storage: *TestBackingStorage,
        callback: *const fn (*Read) void,
        completion: *Read,
        _: []u8,
        zone: TestZone,
        _: u64,
    ) void {
        storage.last_read_zone = zone;
        callback(completion);
    }

    fn write_sectors(
        storage: *TestBackingStorage,
        callback: *const fn (*Write) void,
        completion: *Write,
        _: []const u8,
        zone: TestZone,
        _: u64,
    ) void {
        storage.last_write_zone = zone;
        callback(completion);
    }
};

test "WAL storage adapter maps logical rings onto backend zones" {
    const Storage = TigerBeetleType(TestBackingStorage, TestZone);
    var backing: TestBackingStorage = .{};
    var storage = Storage.init(&backing);
    var read: TestBackingStorage.Read = .{};
    var write: TestBackingStorage.Write = .{};
    var read_buffer: [1]u8 = .{0};
    const write_buffer = [_]u8{1};

    storage.read_sectors(noop_read, &read, &read_buffer, .headers, 0);
    storage.write_sectors(noop_write, &write, &write_buffer, .prepares, 0);

    try std.testing.expectEqual(TestZone.wal_headers, backing.last_read_zone.?);
    try std.testing.expectEqual(TestZone.wal_prepares, backing.last_write_zone.?);
}

fn noop_read(_: *TestBackingStorage.Read) void {}
fn noop_write(_: *TestBackingStorage.Write) void {}
