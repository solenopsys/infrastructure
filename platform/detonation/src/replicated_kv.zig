//! Durable Behemoth application state for a VSR replica.
const std = @import("std");
const vsr = @import("vsr");
const db = @import("behemoth");

pub const security = @import("security.zig");
pub const config = @import("config_graph.zig");
const block_store = @import("block-store");
const documents = @import("service_data.zig");
pub const catalog_key = "\x00behemoth/catalog/v1";
pub const scope = db.Scope{ .tenant = "local", .module = "orders", .store = "main" };
pub const mosaic_key_prefix = "mosaic/";

pub const Command = enum(u8) { put = 1, get = 2, mosaic_publish = 3, config_publish = 4, config_set = 5, order = 6, insert_document = 7, mosaic_group = 8, security = 9 };

pub const Volume = @import("behemoth-revolution").Volume;

pub const State = struct {
    trust: ?@import("rutineset").security.Principal = null,
    volume: Volume,
    store: db.Store,
    kv: db.KV,
    required: u64 = 0,
    service_blocks: ?@import("revolution-abi").storage.BlockStore = null,

    pub fn open(self: *State, volume: Volume) !void {
        return self.openPinned(volume, null);
    }
    pub fn openPinned(self: *State, volume: Volume, trust: ?@import("rutineset").security.Principal) !void {
        self.trust = trust;
        self.volume = volume;
        self.required = 0;
        try self.volume.recover();
        errdefer self.volume.deinit();
        self.store = db.Store.initBacked(volume.allocator, self.volume.backing());
        errdefer self.store.deinit();
        if (self.volume.head.generation == 0) {
            self.kv = try db.KV.create(&self.store, .{});
            if (trust) |pin| try self.kv.put(security.prefix ++ "pin", &(pin.id ++ pin.key));
            try self.volume.publish(self.kv.snapshot, 0);
        } else {
            self.kv = try db.KV.open(&self.store, self.volume.head.root);
            const stored = try self.kv.get(volume.allocator, security.prefix ++ "pin");
            defer if (stored) |s| volume.allocator.free(s);
            if (trust) |pin| {
                if (!std.mem.eql(u8, stored orelse return error.ClusterPinMismatch, &(pin.id ++ pin.key))) return error.ClusterPinMismatch;
            } else if (stored != null) return error.ClusterPinMismatch;
        }
    }

    pub fn application(self: *State) vsr.application.StateMachine {
        return .{ .context = self, .apply = apply, .recovery_context = self, .restore_through = restore };
    }

    pub fn get(self: *State, allocator: std.mem.Allocator, key: []const u8) !?[]u8 {
        if (self.volume.head.operation < self.required) return error.KVRecovering;
        return self.kv.get(allocator, key);
    }

    pub fn configuration(self: *State, key: []const u8) !?config.Object {
        if (self.operation() < self.required) return error.KVRecovering;
        const allocator = self.volume.allocator;
        const root = (try config.root(self.kv, allocator, key)) orelse return null;
        return .{ .kv = self.kv, .allocator = allocator, .hash = root };
    }

    pub fn writeSettings(self: *State, path: *const config.Path, writer: *std.Io.Writer) !bool {
        if (self.operation() < self.required) return error.KVRecovering;
        return config.writeSettings(self.kv, self.volume.allocator, path, writer);
    }

    pub fn settingsUpdateAccepted(self: *State, op: u64) !bool {
        const allocator = self.volume.allocator;
        const value = (try self.get(allocator, &config.rejectionKey(op))) orelse return true;
        allocator.free(value);
        return false;
    }

    pub fn operation(self: *const State) u64 {
        return self.volume.head.operation;
    }

    pub fn catalog(self: *State) !?db.Catalog {
        const bytes = (try self.get(self.volume.allocator, catalog_key)) orelse return null;
        defer self.volume.allocator.free(bytes);
        if (bytes.len != 32) return error.BadFormat;
        return try db.Catalog.fromSnapshot(&self.store, bytes[0..32].*);
    }

    fn order(self: *State, id: []const u8, status: []const u8, op: u64) !void {
        const saved = try self.kv.get(self.volume.allocator, catalog_key);
        defer if (saved) |b| self.volume.allocator.free(b);
        var cat = if (saved) |b| try db.Catalog.fromSnapshot(&self.store, b[0..32].*) else try db.Catalog.create(&self.store, null);
        var tx = try cat.begin(scope);
        defer tx.deinit();
        if (saved == null) try db.Orders.install(&tx, .{ .shards = 2, .split_keys = &.{"m"} });
        try db.Orders.putBatch(&tx, &.{.{ .id = id, .status = status, .updated_at = op }});
        try db.Orders.grantBatch(&tx, &.{.{ .order_id = id, .tag = "team" }});
        const root = try tx.commit();
        try self.kv.put(catalog_key, &root);
    }

    fn apply(context: ?*anyopaque, op: u64, payload: []const u8) bool {
        const self: *State = @ptrCast(@alignCast(context.?));
        if (payload.len < 4) return false;
        const command = std.enums.fromInt(Command, payload[0]) orelse return false;
        const length = std.mem.readInt(u16, payload[1..3], .little);
        const end = 3 + @as(usize, length);
        if (length == 0 or payload.len < end or (command == .get and payload.len != end)) return false;
        if (op <= self.operation()) return true;
        const key = payload[3..end];
        if (command == .insert_document) {
            documents.apply(self, key, payload[end..], op) catch |err| switch (err) {
                error.Invalid => return false,
                error.StorageFailure => @panic("document write failed: kv volume full"),
                error.OutOfMemory => @panic("document write failed: out of memory"),
                else => @panic("document write failed"),
            };
        }
        if (command == .order) {
            if (payload.len == end or payload.len - end > 128 or key.len > 256) return false;
            self.order(key, payload[end..], op) catch @panic("Behemoth catalog write failed");
        }
        if (command == .security) security.apply(self, payload) catch @panic("security state failed");
        if (command == .put) {
            if (std.mem.startsWith(u8, key, security.prefix)) return false;
            if (std.mem.eql(u8, key, catalog_key) or std.mem.startsWith(u8, key, documents.prefix)) return false;
            if (config.isReserved(key)) return false;
            self.kv.put(key, payload[end..]) catch @panic("Behemoth put failed");
        }
        if (command == .config_publish) {
            if (std.mem.eql(u8, key, config.settings_key)) return false;
            config.publish(&self.kv, self.volume.allocator, key, payload[end..]) catch |err| switch (err) {
                error.InvalidConfiguration, error.ConfigurationTooComplex => return false,
                else => @panic("Behemoth configuration write failed"),
            };
        }
        if (command == .config_set) {
            if (!std.mem.eql(u8, key, config.settings_key)) return false;
            config.set(&self.kv, self.volume.allocator, payload[end..]) catch |err| switch (err) {
                error.InvalidConfiguration, error.InvalidPath, error.PathConflict, error.ConfigurationTooComplex => {
                    // Persist the decision together with the apply watermark.
                    self.kv.put(&config.rejectionKey(op), &.{1}) catch @panic("Behemoth configuration write failed");
                },
                else => @panic("Behemoth configuration write failed"),
            };
        }
        if (command == .mosaic_group) {
            // Single-replica placement. Validate the entire set before applying
            // any insertion, including replays against an existing catalog.
            const limit = @import("revolution-abi").storage.group_limit;
            if (end != payload.len or key.len % 33 != 0 or key.len / 33 > limit) return false;
            var keys: [limit][mosaic_key_prefix.len + 32]u8 = undefined;
            var values: [limit][3]u8 = undefined;
            var entries: [limit]db.KV.Input = undefined;
            var n: usize = 0;
            for (0..key.len / 33) |i| {
                const record = key[i * 33 ..][0..33];
                if (record[32] > 8) return false;
                keys[i] = mosaic_key_prefix.* ++ record[0..32].*;
                for (keys[0..i]) |*prior| if (std.mem.eql(u8, prior, &keys[i])) return false;
                values[i] = .{ 1, 1, record[32] };
                const value = values[i][0..if (record[32] == 0) @as(usize, 2) else 3];
                if (self.kv.get(self.volume.allocator, &keys[i]) catch @panic("Mosaic group read failed")) |existing| {
                    defer self.volume.allocator.free(existing);
                    if (!std.mem.eql(u8, existing, value)) return false;
                } else {
                    entries[n] = .{ .key = &keys[i], .value = value };
                    n += 1;
                }
            }
            if (n != 0) self.kv.putBatch(entries[0..n]) catch @panic("Mosaic group publication failed");
        }
        if (command == .mosaic_publish) {
            const placement = payload[end..];
            const size_class: u8 = if (placement.len == 4) placement[3] else 0;
            if (key.len != mosaic_key_prefix.len + @sizeOf(block_store.Hash) or
                !std.mem.startsWith(u8, key, mosaic_key_prefix) or (placement.len != 3 and placement.len != 4) or
                size_class > 8 or
                placement[0] == 0 or placement[1] & ~@as(u8, 0b111) != 0 or
                @popCount(placement[1]) != placement[0] or
                placement[2] & ~@as(u8, 0b111) != 0 or
                (placement[2] != 0 and @popCount(placement[2]) != placement[0])) return false;
            const existing = self.kv.get(self.volume.allocator, key) catch @panic("Mosaic metadata read failed");
            defer if (existing) |value| self.volume.allocator.free(value);
            // The previous placement is a compare-and-swap precondition. An
            // empty mask is reserved for first publication.
            const matches = if (existing) |value|
                (value.len == 2 or value.len == 3) and value[0] == placement[0] and value[1] == placement[2]
            else
                placement[2] == 0;
            if (matches) {
                if (size_class == 0) {
                    self.kv.put(key, placement[0..2]) catch @panic("Mosaic metadata write failed");
                } else {
                    const meta = [3]u8{ placement[0], placement[1], size_class };
                    self.kv.put(key, &meta) catch @panic("Mosaic metadata write failed");
                }
            }
        }
        self.volume.publish(self.kv.snapshot, op) catch @panic("Behemoth snapshot flush failed");
        return true;
    }

    fn restore(context: ?*anyopaque, required: u64) void {
        const self: *State = @ptrCast(@alignCast(context.?));
        self.required = @max(self.required, required);
    }
};
