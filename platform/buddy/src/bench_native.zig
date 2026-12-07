const std = @import("std");
const store_module = @import("store.zig");
const Store = store_module.Store;
const IoUring = std.os.linux.IoUring;

extern "c" fn close(fd: c_int) c_int;
extern "c" fn fallocate(fd: c_int, mode: c_int, offset: i64, length: i64) c_int;
extern "c" fn fsync(fd: c_int) c_int;
extern "c" fn mkstemp(template: [*:0]u8) c_int;
extern "c" fn posix_fadvise(fd: c_int, offset: i64, length: i64, advice: c_int) c_int;
extern "c" fn pread(fd: c_int, buffer: [*]u8, count: usize, offset: i64) isize;
extern "c" fn pwrite(fd: c_int, buffer: [*]const u8, count: usize, offset: i64) isize;
extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn clock_gettime(clock_id: c_int, ts: *Timespec) c_int;

const Timespec = extern struct { sec: i64, nsec: i64 };
const digest_size = 32;
const posix_fadv_dontneed: c_int = 4;

const Config = struct {
    size_mib: usize = 400,
    block_kib: usize = 16,
    profile: bool = false,
};

pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    const config = try parseConfig(&args);
    if (config.size_mib == 0) return error.SizeMustBePositive;
    if (config.size_mib > @as(usize, @intCast(std.math.maxInt(i64) / (1024 * 1024))))
        return error.FileTooLarge;
    if (config.block_kib < 4 or config.block_kib > 1024 or !std.math.isPowerOfTwo(config.block_kib))
        return error.InvalidStoreBlockSize;
    if (config.block_kib > std.math.maxInt(usize) / 1024) return error.BlockSizeOverflow;

    const file_size = config.size_mib * 1024 * 1024;
    const block_size = config.block_kib * 1024;
    if (file_size % block_size != 0) return error.SizeMustContainWholeBlocks;
    const block_count = file_size / block_size;

    const allocator = std.heap.page_allocator;
    const contents = try allocator.alloc(u8, file_size);
    defer allocator.free(contents);
    const hashes = try allocator.alloc([digest_size]u8, block_count);
    defer allocator.free(hashes);
    const payload_slices = try allocator.alloc([]const u8, block_count);
    defer allocator.free(payload_slices);
    const output_slices = try allocator.alloc([]u8, block_count);
    defer allocator.free(output_slices);
    const readback = try allocator.alloc(u8, file_size);
    defer allocator.free(readback);
    var raw_ring = try IoUring.init(256, 0);
    defer raw_ring.deinit();

    const prepare_started = nowNs();
    fillPseudoRandom(contents);
    for (0..block_count) |index| {
        const offset = index * block_size;
        payload_slices[index] = contents[offset .. offset + block_size];
        output_slices[index] = readback[offset .. offset + block_size];
    }
    const prepare_ns = nowNs() - prepare_started;

    var raw_path = "tests/.buddy-native-raw-XXXXXX".* ++ [_:0]u8{0};
    const raw_fd = mkstemp(&raw_path);
    if (raw_fd < 0) return error.RawTempFileFailed;
    defer {
        _ = close(raw_fd);
        _ = unlink(&raw_path);
    }
    var started = nowNs();
    if (fallocate(raw_fd, 0, 0, @intCast(file_size)) != 0) return error.RawPreallocationFailed;
    const raw_prealloc_ns = nowNs() - started;
    try ringFsync(&raw_ring, raw_fd);

    started = nowNs();
    for (0..block_count) |index| {
        const offset = index * block_size;
        std.crypto.hash.sha2.Sha256.hash(contents[offset .. offset + block_size], &hashes[index], .{});
    }
    var first: usize = 0;
    while (first < block_count) {
        const end = @min(first + 128, block_count);
        try ringWriteBatch(&raw_ring, raw_fd, payload_slices[first..end], first * block_size, block_size);
        first = end;
    }
    const raw_write_ns = nowNs() - started;

    started = nowNs();
    try ringFsync(&raw_ring, raw_fd);
    const raw_sync_ns = nowNs() - started;

    const raw_advice_rc = posix_fadvise(raw_fd, 0, @intCast(file_size), posix_fadv_dontneed);
    started = nowNs();
    first = 0;
    while (first < block_count) {
        const end = @min(first + 128, block_count);
        try ringReadBatch(&raw_ring, raw_fd, output_slices[first..end], first * block_size, block_size);
        for (first..end) |index| {
            var digest: [digest_size]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(output_slices[index], &digest, .{});
            if (!std.mem.eql(u8, &digest, &hashes[index])) return error.RawReadHashMismatch;
            const offset = index * block_size;
            if (!std.mem.eql(u8, output_slices[index], contents[offset .. offset + block_size]))
                return error.RawReadByteMismatch;
        }
        first = end;
    }
    const raw_read_ns = nowNs() - started;

    const initial_store_mib = @max(@as(usize, 512), config.size_mib * 3 + 16);
    var store_path = "tests/.buddy-native-store-XXXXXX".* ++ [_:0]u8{0};
    const store_tmp_fd = mkstemp(&store_path);
    if (store_tmp_fd < 0) return error.StoreTempFileFailed;
    _ = close(store_tmp_fd);
    defer _ = unlink(&store_path);

    var store = try Store.openFile(allocator, &store_path, initial_store_mib);
    var store_open = true;
    defer if (store_open) store.deinit();
    store.enableProfiling(config.profile);
    started = nowNs();
    try store.putMany(payload_slices, hashes);
    const store_put_ns = nowNs() - started;
    const put_profile = store.profile;
    const put_details = store.profile_details;

    started = nowNs();
    try store.flush();
    const store_sync_ns = nowNs() - started;

    // Ask the OS to evict clean Store pages before measuring startup. This is
    // best-effort and keeps reopen from merely measuring an already-hot cache.
    const store_advice_rc = posix_fadvise(store.fd, 0, 0, posix_fadv_dontneed);
    store.deinit();
    store_open = false;
    started = nowNs();
    store = if (config.profile)
        try Store.openFileProfiled(allocator, &store_path, initial_store_mib)
    else
        try Store.openFile(allocator, &store_path, initial_store_mib);
    const store_reopen_ns = nowNs() - started;
    store_open = true;
    const startup_profile = store.profile;
    const startup_details = store.profile_details;
    store.enableProfiling(config.profile);

    store.resetProfile();
    started = nowNs();
    try store.getMany(hashes, output_slices);
    for (0..block_count) |index| {
        const offset = index * block_size;
        if (!std.mem.eql(u8, output_slices[index], contents[offset .. offset + block_size]))
            return error.StoreReadMismatch;
    }
    const store_get_ns = nowNs() - started;
    const get_profile = store.profile;

    printRates("raw file: write + Zig SHA-256", raw_write_ns, file_size, block_count);
    printRates("raw file: write + SHA-256 + fsync", raw_write_ns + raw_sync_ns, file_size, block_count);
    printRates("raw file: read + Zig SHA-256 + verify", raw_read_ns, file_size, block_count);
    printRates("Store: put (Zig call, includes SHA/tree/metadata writes)", store_put_ns, file_size, block_count);
    printRates("Store: put + flush/fsync", store_put_ns + store_sync_ns, file_size, block_count);
    printRates("Store: batched getMany via io_uring into caller buffers + verify", store_get_ns, file_size, block_count);
    printRates("Store: reopen + index rebuild", store_reopen_ns, file_size, block_count);
    std.debug.print(
        "Lifecycle round-trip: putMany -> flush/fsync -> close -> open and rebuild the in-memory index -> getMany and verify every byte. Native Zig Store calls; no Python, ctypes, buddy C ABI, or custom shared library. Dataset {d} MiB / {d} KiB blocks / {d} blocks. Preparation {d:.3} s outside rates; raw allocation {d:.3} s; Store file {d} MiB; fsync raw {d:.3} s, Store flush {d:.3} s, Store startup/index rebuild {d:.3} s; cache advice raw={d}, Store={d}.\n",
        .{ config.size_mib, config.block_kib, block_count, seconds(prepare_ns), seconds(raw_prealloc_ns), initial_store_mib, seconds(raw_sync_ns), seconds(store_sync_ns), seconds(store_reopen_ns), raw_advice_rc, store_advice_rc },
    );
    if (config.profile) {
        printStoreProfile("Store startup index rebuild", startup_profile, store_reopen_ns);
        printStoreDetails("Store startup detail", startup_details);
        printStoreProfile("Store put", put_profile, store_put_ns);
        printStoreDetails("Store put detail (some timers are nested in tree insert)", put_details);
        printStoreProfile("Store get", get_profile, store_get_ns);
        printStoreDetails("Store get detail", store.profile_details);
    }
    std.debug.print("Verified all raw-file SHA-256 values and all Store readbacks.\n", .{});
}

fn ringWriteBatch(ring: *IoUring, fd: c_int, blocks: []const []const u8, first_offset: usize, block_size: usize) !void {
    for (blocks, 0..) |block, i| {
        const offset = first_offset + i * block_size;
        const sqe = try ring.write(0, fd, block, offset);
        sqe.user_data = block.len;
    }
    try ringCompleteBatch(ring, blocks.len);
}

fn ringReadBatch(ring: *IoUring, fd: c_int, blocks: []const []u8, first_offset: usize, block_size: usize) !void {
    for (blocks, 0..) |block, i| {
        const offset = first_offset + i * block_size;
        const sqe = try ring.read(0, fd, .{ .buffer = block }, offset);
        sqe.user_data = block.len;
    }
    try ringCompleteBatch(ring, blocks.len);
}

fn ringCompleteBatch(ring: *IoUring, count: usize) !void {
    const submitted = try ring.submit_and_wait(@intCast(count));
    if (submitted != count) return error.RingSubmitFailed;
    for (0..count) |_| {
        const cqe = try ring.copy_cqe();
        if (cqe.res < 0 or cqe.res == 0 or @as(usize, @intCast(cqe.res)) != cqe.user_data)
            return error.RingIoFailed;
    }
}

fn ringFsync(ring: *IoUring, fd: c_int) !void {
    _ = try ring.fsync(0, fd, 0);
    const submitted = try ring.submit_and_wait(1);
    if (submitted != 1) return error.RingSubmitFailed;
    const cqe = try ring.copy_cqe();
    if (cqe.res != 0) return error.SyncFailed;
}

fn printStoreDetails(label: []const u8, details: store_module.ProfileDetails) void {
    const rows = [_]struct { name: []const u8, ns: u64, calls: u64 }{
        .{ .name = "payload allocation + zero + copy", .ns = details.payload_buffer_ns, .calls = details.payload_buffer_ops },
        .{ .name = "leaf page preparation", .ns = details.leaf_page_prepare_ns, .calls = details.leaf_page_prepare_ops },
        .{ .name = "branch page preparation", .ns = details.branch_page_prepare_ns, .calls = details.branch_page_prepare_ops },
        .{ .name = "tree insertion (includes tree writes)", .ns = details.tree_insert_ns, .calls = details.tree_insert_ops },
        .{ .name = "hashmap updates", .ns = details.index_update_ns, .calls = details.index_update_ops },
        .{ .name = "branch cache page copy", .ns = details.branch_cache_copy_ns, .calls = details.branch_cache_copy_ops },
        .{ .name = "payload read buffer allocation", .ns = details.get_buffer_alloc_ns, .calls = details.get_buffer_alloc_ops },
        .{ .name = "io_uring write batches", .ns = details.write_batch_ns, .calls = details.write_batch_ops },
        .{ .name = "io_uring read batches", .ns = details.read_batch_ns, .calls = details.read_batch_ops },
        .{ .name = "startup branch metadata pages read", .ns = 0, .calls = details.startup_branch_page_reads },
        .{ .name = "startup leaf metadata pages read", .ns = 0, .calls = details.startup_leaf_page_reads },
        .{ .name = "startup hash-to-leaf route", .ns = details.startup_route_ns, .calls = details.startup_route_ops },
        .{ .name = "startup hashmap insert", .ns = details.startup_index_insert_ns, .calls = details.startup_index_insert_ops },
        .{ .name = "startup payload io_uring batches", .ns = 0, .calls = details.startup_payload_read_batches },
    };
    std.debug.print("\n{s}:\n| Component | Calls | Total ms | Average us/call |\n|---|---:|---:|---:|\n", .{label});
    for (rows) |row| {
        const avg = if (row.calls == 0) 0 else @as(f64, @floatFromInt(row.ns)) / @as(f64, @floatFromInt(row.calls)) / 1000.0;
        std.debug.print("| {s} | {d} | {d:.3} | {d:.3} |\n", .{ row.name, row.calls, @as(f64, @floatFromInt(row.ns)) / 1_000_000.0, avg });
    }
}

fn parseConfig(args: *std.process.Args.Iterator) !Config {
    var config = Config{};
    _ = args.next();
    while (args.next()) |option| {
        if (std.mem.eql(u8, option, "--help")) {
            std.debug.print("Usage: bench_native [--size-mib N] [--block-kib N] [--profile]\nDefaults: --size-mib 400 --block-kib 16\n", .{});
            std.process.exit(0);
        }
        if (std.mem.eql(u8, option, "--profile")) {
            config.profile = true;
            continue;
        }
        const value_text = args.next() orelse return error.MissingOptionValue;
        const value = try std.fmt.parseInt(usize, value_text, 10);
        if (std.mem.eql(u8, option, "--size-mib")) {
            config.size_mib = value;
        } else if (std.mem.eql(u8, option, "--block-kib")) {
            config.block_kib = value;
        } else {
            return error.UnknownOption;
        }
    }
    return config;
}

fn printStoreProfile(label: []const u8, stats: store_module.ProfileStats, elapsed_ns: i64) void {
    const categories = [_]struct { name: []const u8, ns: u64, calls: u64 }{
        .{ .name = "allocator", .ns = stats.allocator_ns, .calls = stats.allocator_ops },
        .{ .name = "SHA-256", .ns = stats.hash_ns, .calls = stats.hash_ops },
        .{ .name = "tree reads", .ns = stats.tree_read_ns, .calls = stats.tree_read_ops },
        .{ .name = "payload reads", .ns = stats.payload_read_ns, .calls = stats.payload_read_ops },
        .{ .name = "tree writes", .ns = stats.tree_write_ns, .calls = stats.tree_write_ops },
        .{ .name = "payload writes", .ns = stats.payload_write_ns, .calls = stats.payload_write_ops },
        .{ .name = "header writes", .ns = stats.header_write_ns, .calls = stats.header_write_ops },
    };
    var measured_ns: u64 = 0;
    std.debug.print("\n{s} internal profile (per-call timings; residual is not tree-only):\n", .{label});
    std.debug.print("| Component | Calls | Total ms | Average us/call |\n|---|---:|---:|---:|\n", .{});
    for (categories) |category| {
        measured_ns += category.ns;
        const average_us = if (category.calls == 0) 0 else @as(f64, @floatFromInt(category.ns)) / @as(f64, @floatFromInt(category.calls)) / 1000.0;
        std.debug.print("| {s} | {d} | {d:.3} | {d:.3} |\n", .{
            category.name,
            category.calls,
            @as(f64, @floatFromInt(category.ns)) / 1_000_000.0,
            average_us,
        });
    }
    const elapsed_u64: u64 = @intCast(@max(0, elapsed_ns));
    const residual_ns = elapsed_u64 -| measured_ns;
    std.debug.print("| Store work outside these timers | — | {d:.3} | — |\n", .{@as(f64, @floatFromInt(residual_ns)) / 1_000_000.0});
}

fn printRates(label: []const u8, elapsed_ns: i64, file_size: usize, block_count: usize) void {
    const elapsed = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000_000.0;
    const operations_per_second = @as(f64, @floatFromInt(block_count)) / elapsed;
    const mib_per_second = @as(f64, @floatFromInt(file_size)) / elapsed / (1024.0 * 1024.0);
    std.debug.print("{s}: {d:.0} ops/s, {d:.1} MiB/s, {d:.3} s\n", .{ label, operations_per_second, mib_per_second, elapsed });
}

fn writeExact(fd: c_int, bytes: []const u8, offset: usize) !void {
    var done: usize = 0;
    while (done < bytes.len) {
        const result = pwrite(fd, bytes.ptr + done, bytes.len - done, @intCast(offset + done));
        if (result <= 0) return error.WriteFailed;
        done += @intCast(result);
    }
}

fn readExact(fd: c_int, bytes: []u8, offset: usize) !void {
    var done: usize = 0;
    while (done < bytes.len) {
        const result = pread(fd, bytes.ptr + done, bytes.len - done, @intCast(offset + done));
        if (result <= 0) return error.ReadFailed;
        done += @intCast(result);
    }
}

fn fillPseudoRandom(bytes: []u8) void {
    var state: u64 = 0x9e3779b97f4a7c15;
    for (bytes) |*byte| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        byte.* = @truncate(state >> 24);
    }
}

fn nowNs() i64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(1, &ts);
    return ts.sec * 1_000_000_000 + ts.nsec;
}

fn seconds(ns: i64) f64 {
    return @as(f64, @floatFromInt(ns)) / 1_000_000_000.0;
}
