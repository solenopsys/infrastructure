//! Cluster-ready RAM MemoryCache combining:
//!   1. A contiguous RAM pool managed by the BuddyBlocks power-of-two allocator
//!      (classes 0..8: 4 KiB .. 1 MiB, split on allocate, coalesce on release).
//!   2. Content-addressed BuddyBlocks storage (`BlockHash` -> Buddy RAM segment)
//!      with SHA-256 verification, TTL expiration, and LRU eviction.
//!   3. Valkey-style key-to-block references (`key -> BlockHash`) powered directly
//!      by `behemoth.KV` and `behemoth.Expiring`, giving automatic deduplication
//!      when multiple keys reference the same immutable BuddyBlocks block.
const std = @import("std");
const Allocator = std.mem.Allocator;
const blocks = @import("blocks.zig");
const KV = @import("../kv/kv.zig").KV;
const Expiring = @import("../kv/expiring.zig");
const Error = @import("../errors.zig").Error;

pub const Hash = blocks.Hash;
pub const min_block_size: usize = blocks.min_size; // 4 KiB (class 0)
pub const max_block_size: usize = blocks.max_size; // 1 MiB (class 8)
pub const class_count: usize = 9; // 4KiB, 8KiB, 16KiB, 32KiB, 64KiB, 128KiB, 256KiB, 512KiB, 1MiB

pub const Stats = struct {
    entries: usize = 0,
    bytes_used: usize = 0,
    buddy_allocated_bytes: usize = 0,
    max_bytes: usize = 0,
    hits: u64 = 0,
    misses: u64 = 0,
    evictions: u64 = 0,
    expired_evictions: u64 = 0,
    rejected_corrupt: u64 = 0,
    kv_hits: u64 = 0,
    kv_misses: u64 = 0,
};

/// Power-of-two Buddy allocator operating over a contiguous RAM buffer.
/// Matches `platform/buddy/src/allocator.zig` class layout (4 KiB .. 1 MiB).
pub const BuddyRamPool = struct {
    allocator: Allocator,
    ram: []align(min_block_size) u8,
    top_class: u4,
    free_by_class: [class_count]std.ArrayListUnmanaged(usize),
    allocated_bytes: usize = 0,

    pub fn classSize(class: u4) usize {
        return min_block_size << @intCast(class);
    }

    pub fn classForLen(len: usize) Error!u4 {
        if (len == 0 or len > max_block_size) return error.BlockTooLarge;
        var class: u4 = 0;
        while (class < class_count) : (class += 1) {
            if (classSize(class) >= len) return class;
        }
        return error.BlockTooLarge;
    }

    pub fn init(allocator: Allocator, requested_bytes: usize) Error!BuddyRamPool {
        if (requested_bytes < min_block_size) return error.InvalidValue;

        // Pick the highest Buddy class (up to 1 MiB) that fits cleanly.
        var top_class: u4 = 0;
        while (top_class < 8 and classSize(top_class + 1) <= requested_bytes) : (top_class += 1) {}
        const unit = classSize(top_class);
        const managed_bytes = (requested_bytes / unit) * unit;

        const ram = try allocator.alignedAlloc(u8, .fromByteUnits(min_block_size), managed_bytes);

        var pool = BuddyRamPool{
            .allocator = allocator,
            .ram = ram,
            .top_class = top_class,
            .free_by_class = @splat(.empty),
            .allocated_bytes = 0,
        };
        errdefer pool.deinit();

        // Evicting blocks must not allocate while the guest is under pressure.
        // At most one child of each sibling pair can be free after coalescing.
        for (0..@as(usize, top_class) + 1) |i| {
            const slots = managed_bytes / classSize(@intCast(i));
            try pool.free_by_class[i].ensureTotalCapacityPrecise(allocator, if (i == top_class) slots else slots / 2);
        }
        var offset: usize = 0;
        while (offset < managed_bytes) : (offset += unit) {
            pool.free_by_class[top_class].appendAssumeCapacity(offset);
        }
        return pool;
    }

    pub fn deinit(self: *BuddyRamPool) void {
        for (&self.free_by_class) |*list| list.deinit(self.allocator);
        self.allocator.free(self.ram);
    }

    pub fn capacity(self: *const BuddyRamPool) usize {
        return self.ram.len;
    }

    pub fn freeCount(self: *const BuddyRamPool, class: u4) usize {
        return self.free_by_class[class].items.len;
    }

    pub fn allocate(self: *BuddyRamPool, target: u4) Error!?usize {
        if (target > self.top_class) return error.BlockTooLarge;

        var class: usize = target;
        while (class <= self.top_class and self.free_by_class[class].items.len == 0) : (class += 1) {}
        if (class > self.top_class) return null; // Pool full for this class; caller should evict.

        const offset = self.free_by_class[class].pop().?;
        while (class > target) {
            class -= 1;
            const child_size = classSize(@intCast(class));
            self.free_by_class[class].appendAssumeCapacity(offset + child_size);
        }
        self.allocated_bytes += classSize(target);
        return offset;
    }

    pub fn release(self: *BuddyRamPool, offset_in: usize, class_in: u4) Error!void {
        const block_size = classSize(class_in);
        if (offset_in % block_size != 0 or offset_in + block_size > self.ram.len) {
            return error.InvalidValue;
        }
        self.allocated_bytes -= block_size;

        var offset = offset_in;
        var class = class_in;
        while (class < self.top_class) {
            const size = classSize(class);
            const buddy_offset = offset ^ size;
            if (!removeOffset(&self.free_by_class[class], buddy_offset)) break;
            offset = @min(offset, buddy_offset);
            class += 1;
        }
        self.free_by_class[class].appendAssumeCapacity(offset);
    }

    pub fn slice(self: *const BuddyRamPool, offset: usize, len: usize) []const u8 {
        return self.ram[offset .. offset + len];
    }

    pub fn sliceMut(self: *BuddyRamPool, offset: usize, len: usize) []u8 {
        return self.ram[offset .. offset + len];
    }

    fn removeOffset(list: *std.ArrayListUnmanaged(usize), value: usize) bool {
        for (list.items, 0..) |item, i| {
            if (item == value) {
                _ = list.swapRemove(i);
                return true;
            }
        }
        return false;
    }
};

const BlockEntry = struct {
    offset: usize,
    len: usize,
    class: u4,
    expires_at: u64, // 0 = no TTL expiry
    last_access: u64,
};

pub const MemoryCache = struct {
    pub const Domain = enum { application, behemoth, mosaic };
    const CacheKey = struct { domain: Domain, digest: Hash };
    pub const KeyValue = struct {
        hash: Hash,
        bytes: []const u8,
    };

    allocator: Allocator,
    pool: BuddyRamPool,
    bytes_used: usize = 0,
    access_seq: u64 = 0,
    entries: std.AutoHashMapUnmanaged(CacheKey, BlockEntry) = .empty,
    /// Behemoth KV store holding key -> BlockHash links (with TTL via `Expiring`).
    kv_store: *blocks.Store,
    kv: KV,
    hits: u64 = 0,
    misses: u64 = 0,
    evictions: u64 = 0,
    expired_evictions: u64 = 0,
    rejected_corrupt: u64 = 0,
    kv_hits: u64 = 0,
    kv_misses: u64 = 0,

    pub fn init(allocator: Allocator, max_bytes: usize) Error!MemoryCache {
        var pool = try BuddyRamPool.init(allocator, max_bytes);
        errdefer pool.deinit();

        const kv_store = try allocator.create(blocks.Store);
        errdefer allocator.destroy(kv_store);
        kv_store.* = blocks.Store.init(allocator);
        errdefer kv_store.deinit();

        const kv = try KV.create(kv_store, .{});
        return .{
            .allocator = allocator,
            .pool = pool,
            .kv_store = kv_store,
            .kv = kv,
        };
    }

    pub fn deinit(self: *MemoryCache) void {
        self.entries.deinit(self.allocator);
        self.pool.deinit();
        self.kv_store.deinit();
        self.allocator.destroy(self.kv_store);
        self.bytes_used = 0;
    }

    pub fn stats(self: *const MemoryCache) Stats {
        return .{
            .entries = self.entries.count(),
            .bytes_used = self.bytes_used,
            .buddy_allocated_bytes = self.pool.allocated_bytes,
            .max_bytes = self.pool.capacity(),
            .hits = self.hits,
            .misses = self.misses,
            .evictions = self.evictions,
            .expired_evictions = self.expired_evictions,
            .rejected_corrupt = self.rejected_corrupt,
            .kv_hits = self.kv_hits,
            .kv_misses = self.kv_misses,
        };
    }

    pub fn computeHash(data: []const u8) Hash {
        var out: Hash = undefined;
        std.crypto.hash.sha2.Sha256.hash(data, &out, .{});
        return out;
    }

    // =========================================================================
    // Layer 1: Content-addressed BuddyBlocks in Buddy RAM pool
    // =========================================================================

    /// Insert a block after verifying that SHA-256(data) == expected_hash.
    /// Rejects corrupted/tampered blocks with `error.HashCollision`.
    pub fn putVerified(
        self: *MemoryCache,
        expected_hash: Hash,
        data: []const u8,
        ttl_ms: u64,
        now_ms: u64,
    ) Error!void {
        return self.putVerifiedIn(.application, expected_hash, data, ttl_ms, now_ms);
    }

    pub fn putVerifiedIn(self: *MemoryCache, domain: Domain, expected_hash: Hash, data: []const u8, ttl_ms: u64, now_ms: u64) Error!void {
        const actual = computeHash(data);
        if (!std.mem.eql(u8, &actual, &expected_hash)) {
            self.rejected_corrupt += 1;
            return error.HashCollision;
        }
        return self.putIn(domain, expected_hash, data, ttl_ms, now_ms);
    }

    /// Store or refresh a block in the Buddy RAM pool. Evicts expired entries first,
    /// then LRU entries (coalescing freed buddies) until a segment of the needed class fits.
    pub fn put(
        self: *MemoryCache,
        hash: Hash,
        data: []const u8,
        ttl_ms: u64,
        now_ms: u64,
    ) Error!void {
        return self.putIn(.application, hash, data, ttl_ms, now_ms);
    }

    /// Only insert bytes already verified by the owning storage service.
    pub fn putIn(self: *MemoryCache, domain: Domain, digest: Hash, data: []const u8, ttl_ms: u64, now_ms: u64) Error!void {
        const hash = CacheKey{ .domain = domain, .digest = digest };
        if (data.len == 0 or data.len > self.pool.capacity()) return error.BlockTooLarge;
        const target_class = try BuddyRamPool.classForLen(data.len);
        if (target_class > self.pool.top_class) return error.BlockTooLarge;

        const expires_at: u64 = if (ttl_ms == 0) 0 else std.math.add(u64, now_ms, ttl_ms) catch std.math.maxInt(u64);

        // Refresh existing block in place if identical bytes.
        if (self.entries.getPtr(hash)) |existing| {
            self.access_seq += 1;
            existing.expires_at = expires_at;
            existing.last_access = self.access_seq;
            if (existing.len == data.len and std.mem.eql(u8, self.pool.slice(existing.offset, existing.len), data)) {
                return;
            }
            const old = existing.*;
            self.bytes_used -= old.len;
            _ = self.entries.remove(hash);
            try self.pool.release(old.offset, old.class);
        }

        // First reclaim expired entries before evicting live LRU entries.
        if (now_ms != 0) _ = self.purgeExpired(now_ms);

        var maybe_offset = try self.pool.allocate(target_class);
        while (maybe_offset == null) {
            if (!try self.evictOneLru()) return error.BlockTooLarge;
            maybe_offset = try self.pool.allocate(target_class);
        }
        const offset = maybe_offset.?;
        errdefer self.pool.release(offset, target_class) catch {};

        @memcpy(self.pool.sliceMut(offset, data.len), data);
        self.access_seq += 1;
        try self.entries.put(self.allocator, hash, .{
            .offset = offset,
            .len = data.len,
            .class = target_class,
            .expires_at = expires_at,
            .last_access = self.access_seq,
        });
        self.bytes_used += data.len;
    }

    /// Borrow a cached block slice directly from the Buddy RAM pool.
    pub fn get(self: *MemoryCache, hash: Hash, now_ms: u64) ?[]const u8 {
        return self.getIn(.application, hash, now_ms);
    }

    pub fn getIn(self: *MemoryCache, domain: Domain, digest: Hash, now_ms: u64) ?[]const u8 {
        const hash = CacheKey{ .domain = domain, .digest = digest };
        if (self.entries.getPtr(hash)) |entry| {
            if (entry.expires_at != 0 and entry.expires_at <= now_ms) {
                const expired = entry.*;
                self.bytes_used -= expired.len;
                _ = self.entries.remove(hash);
                self.pool.release(expired.offset, expired.class) catch {};
                self.expired_evictions += 1;
                self.misses += 1;
                return null;
            }
            self.access_seq += 1;
            entry.last_access = self.access_seq;
            self.hits += 1;
            return self.pool.slice(entry.offset, entry.len);
        }
        self.misses += 1;
        return null;
    }

    pub fn contains(self: *const MemoryCache, hash: Hash, now_ms: u64) bool {
        const entry = self.entries.get(.{ .domain = .application, .digest = hash }) orelse return false;
        if (entry.expires_at != 0 and entry.expires_at <= now_ms) return false;
        return true;
    }

    pub fn invalidate(self: *MemoryCache, hash: Hash) bool {
        const kv_entry = self.entries.fetchRemove(.{ .domain = .application, .digest = hash }) orelse return false;
        self.bytes_used -= kv_entry.value.len;
        self.pool.release(kv_entry.value.offset, kv_entry.value.class) catch {};
        return true;
    }

    /// Remove all expired BuddyBlocks from RAM and coalesce their Buddy segments.
    pub fn purgeExpired(self: *MemoryCache, now_ms: u64) usize {
        var removed: usize = 0;
        var to_remove: std.ArrayList(CacheKey) = .empty;
        defer to_remove.deinit(self.allocator);

        var it = self.entries.iterator();
        while (it.next()) |kv_entry| {
            if (kv_entry.value_ptr.expires_at != 0 and kv_entry.value_ptr.expires_at <= now_ms) {
                to_remove.append(self.allocator, kv_entry.key_ptr.*) catch break;
            }
        }
        for (to_remove.items) |hash| {
            if (self.entries.fetchRemove(hash)) |kv_entry| {
                self.bytes_used -= kv_entry.value.len;
                self.pool.release(kv_entry.value.offset, kv_entry.value.class) catch {};
                self.expired_evictions += 1;
                removed += 1;
            }
        }
        return removed;
    }

    // =========================================================================
    // Layer 2: Valkey-style KV references (key -> BlockHash) via Behemoth KV
    // =========================================================================

    /// Bind an arbitrary key to a BuddyBlocks `BlockHash` with optional TTL (0 = never expires).
    pub fn linkKey(self: *MemoryCache, key: []const u8, hash: Hash, ttl_ms: u64, now_ms: u64) Error!void {
        const expires_at: u64 = if (ttl_ms == 0) std.math.maxInt(u64) else std.math.add(u64, now_ms, ttl_ms) catch std.math.maxInt(u64);
        try Expiring.put(&self.kv, key, &hash, expires_at);
    }

    /// Store `data` as a deduplicated BuddyBlocks block in RAM and bind `key -> hash`.
    /// Multiple keys pointing to identical payloads share a single Buddy RAM segment.
    pub fn putKey(self: *MemoryCache, key: []const u8, data: []const u8, ttl_ms: u64, now_ms: u64) Error!Hash {
        const hash = computeHash(data);
        try self.put(hash, data, ttl_ms, now_ms);
        try self.linkKey(key, hash, ttl_ms, now_ms);
        return hash;
    }

    /// Resolve `key -> BlockHash` through `behemoth.Expiring` without touching block payload.
    pub fn resolveKeyHash(self: *MemoryCache, key: []const u8, now_ms: u64) Error!?Hash {
        const raw = (try Expiring.get(self.kv, self.allocator, key, now_ms)) orelse return null;
        defer self.allocator.free(raw);
        if (raw.len != @sizeOf(Hash)) return error.BadFormat;
        return raw[0..@sizeOf(Hash)].*;
    }

    /// Valkey-style lookup: resolve `key -> BlockHash` in Behemoth KV, then fetch block bytes from Buddy RAM.
    pub fn getKey(self: *MemoryCache, key: []const u8, now_ms: u64) Error!?KeyValue {
        const hash = (try self.resolveKeyHash(key, now_ms)) orelse {
            self.kv_misses += 1;
            return null;
        };
        const bytes = self.get(hash, now_ms) orelse {
            self.kv_misses += 1;
            return null;
        };
        self.kv_hits += 1;
        return .{ .hash = hash, .bytes = bytes };
    }

    /// Delete a KV link (leaving the underlying BuddyBlocks block intact for other keys / direct hash reads).
    pub fn deleteKey(self: *MemoryCache, key: []const u8) Error!bool {
        return self.kv.delete(key);
    }

    fn evictOneLru(self: *MemoryCache) Error!bool {
        var victim: ?CacheKey = null;
        var oldest_seq: u64 = std.math.maxInt(u64);

        var it = self.entries.iterator();
        while (it.next()) |kv_entry| {
            if (kv_entry.value_ptr.last_access < oldest_seq) {
                oldest_seq = kv_entry.value_ptr.last_access;
                victim = kv_entry.key_ptr.*;
            }
        }
        if (victim) |hash| {
            if (self.entries.fetchRemove(hash)) |kv_entry| {
                self.bytes_used -= kv_entry.value.len;
                try self.pool.release(kv_entry.value.offset, kv_entry.value.class);
                self.evictions += 1;
                return true;
            }
        }
        return false;
    }
};

test "BuddyRamPool splits and coalesces power-of-two RAM segments" {
    var pool = try BuddyRamPool.init(std.testing.allocator, 16 * 1024); // 16 KiB (top_class = 2)
    defer pool.deinit();

    try std.testing.expectEqual(@as(usize, 1), pool.freeCount(2));

    // Allocate two 4 KiB blocks (class 0) -> splits 16K -> 8K+8K -> 4K+4K+8K
    const a = (try pool.allocate(0)).?;
    const b = (try pool.allocate(0)).?;
    try std.testing.expectEqual(@as(usize, 8192), pool.allocated_bytes);
    try std.testing.expectEqual(@as(usize, 1), pool.freeCount(1)); // one 8 KiB buddy left

    // Release both -> must coalesce all the way back to a single 16 KiB block!
    try pool.release(a, 0);
    try pool.release(b, 0);
    try std.testing.expectEqual(@as(usize, 0), pool.allocated_bytes);
    try std.testing.expectEqual(@as(usize, 1), pool.freeCount(2));
}

test "MemoryCache verifies SHA-256, uses Buddy RAM pool with LRU+TTL, and deduplicates Valkey KV links" {
    const allocator = std.testing.allocator;
    // Budget for exactly 2 blocks of 4 KiB (8 KiB Buddy pool)
    var cache = try MemoryCache.init(allocator, 8192);
    defer cache.deinit();

    var blk1: [4096]u8 = @splat(0x11);
    var blk2: [4096]u8 = @splat(0x22);
    var blk3: [4096]u8 = @splat(0x33);

    const h1 = MemoryCache.computeHash(&blk1);
    const h2 = MemoryCache.computeHash(&blk2);
    const h3 = MemoryCache.computeHash(&blk3);

    // Tampered hash must be rejected
    try std.testing.expectError(error.HashCollision, cache.putVerified(h2, &blk1, 1000, 100));
    try std.testing.expectEqual(@as(u64, 1), cache.stats().rejected_corrupt);

    // Oversized block rejected
    var huge: [8193]u8 = @splat(0x44);
    try std.testing.expectError(error.BlockTooLarge, cache.put(h1, &huge, 0, 100));

    // Valkey-style KV links: two different keys pointing to identical payload share ONE Buddy RAM slot!
    const kh1 = try cache.putKey("session:alice", &blk1, 500, 100);
    const kh1_dup = try cache.putKey("session:alice:alias", &blk1, 500, 100);
    try std.testing.expectEqualSlices(u8, &h1, &kh1);
    try std.testing.expectEqualSlices(u8, &h1, &kh1_dup);
    try std.testing.expectEqual(@as(usize, 1), cache.stats().entries);
    try std.testing.expectEqual(@as(usize, 4096), cache.stats().buddy_allocated_bytes);

    // Put second block directly by hash
    try cache.putVerified(h2, &blk2, 500, 100);
    try std.testing.expectEqual(@as(usize, 8192), cache.stats().buddy_allocated_bytes);

    // Read via KV key refreshes LRU on h1 so h2 becomes LRU
    const kv_res = (try cache.getKey("session:alice:alias", 200)) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualSlices(u8, &h1, &kv_res.hash);
    try std.testing.expectEqualSlices(u8, &blk1, kv_res.bytes);

    // Delete one KV link -> other key and direct hash read still work!
    try std.testing.expect(try cache.deleteKey("session:alice"));
    try std.testing.expect((try cache.getKey("session:alice", 200)) == null);
    try std.testing.expect((try cache.getKey("session:alice:alias", 200)) != null);

    // Inserting blk3 evicts blk2 (LRU) and reuses its Buddy segment
    try cache.putVerified(h3, &blk3, 500, 200);
    try std.testing.expectEqual(@as(u64, 1), cache.stats().evictions);
    try std.testing.expect(cache.get(h2, 200) == null);
    try std.testing.expect(cache.get(h1, 200) != null);
    try std.testing.expect(cache.get(h3, 200) != null);

    // TTL expiration frees Buddy RAM segments and coalesces back to 0 allocated bytes
    try std.testing.expect(cache.get(h1, 600) == null);
    try std.testing.expect((try cache.getKey("session:alice:alias", 600)) == null);
    try std.testing.expectEqual(@as(usize, 1), cache.purgeExpired(700));
    try std.testing.expectEqual(@as(usize, 0), cache.stats().entries);
    try std.testing.expectEqual(@as(usize, 0), cache.stats().buddy_allocated_bytes);
}

test "private cache entries cannot be read or invalidated via public keys" {
    var cache = try MemoryCache.init(std.testing.allocator, 8192);
    defer cache.deinit();
    const digest = MemoryCache.computeHash("private");
    try cache.putIn(.behemoth, digest, "private", 0, 0);
    try std.testing.expect(cache.getIn(.mosaic, digest, 0) == null);
    try std.testing.expect(cache.get(digest, 0) == null);
    try std.testing.expect(!cache.invalidate(digest));
    try std.testing.expectEqualStrings("private", cache.getIn(.behemoth, digest, 0).?);
}
