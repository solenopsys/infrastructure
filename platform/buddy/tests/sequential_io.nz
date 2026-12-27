const std = @import("std");

extern "c" fn close(fd: c_int) c_int;
extern "c" fn fallocate(fd: c_int, mode: c_int, offset: i64, length: i64) c_int;
extern "c" fn fsync(fd: c_int) c_int;
extern "c" fn mkstemp(template: [*:0]u8) c_int;
extern "c" fn posix_fadvise(fd: c_int, offset: i64, length: i64, advice: c_int) c_int;
extern "c" fn pread(fd: c_int, buffer: [*]u8, count: usize, offset: i64) isize;
extern "c" fn pwrite(fd: c_int, buffer: [*]const u8, count: usize, offset: i64) isize;
extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn clock_gettime(clock_id: c_int, ts: *Timespec) c_int;
extern "c" fn buddy_kernel_hasher_create(lanes: usize) ?*anyopaque;
extern "c" fn buddy_kernel_hasher_destroy(context: ?*anyopaque) void;
extern "c" fn buddy_kernel_sha256_uring(context: ?*anyopaque, blocks: [*]const u8, block_size: usize, block_count: usize, digests: [*]u8) c_int;

const Timespec = extern struct { sec: i64, nsec: i64 };
const posix_fadv_dontneed: c_int = 4;

const Config = struct {
    size_mib: usize = 400,
    block_kib: usize = 16,
    hash_batch_blocks: usize = 64,
    hash_lanes: usize = 64,
};

pub fn main(init: std.process.Init) !void {
    const allocator = std.heap.page_allocator;
    var args = std.process.Args.Iterator.init(init.minimal.args);
    const config = try parseConfig(&args);
    if (config.size_mib == 0 or config.block_kib == 0 or config.hash_batch_blocks == 0)
        return error.InvalidConfig;
    if (config.hash_lanes == 0 or config.hash_lanes > 512) return error.InvalidHashLanes;
    if (config.size_mib > std.math.maxInt(usize) / (1024 * 1024) or
        config.block_kib > std.math.maxInt(usize) / 1024)
        return error.ConfigSizeOverflow;
    if (config.size_mib > @as(usize, @intCast(std.math.maxInt(i64) / (1024 * 1024))))
        return error.FileTooLarge;

    const file_size = config.size_mib * 1024 * 1024;
    const block_size = config.block_kib * 1024;
    if (file_size % block_size != 0) return error.SizeMustContainWholeBlocks;
    const block_count = file_size / block_size;

    const contents = try allocator.alloc(u8, file_size);
    defer allocator.free(contents);

    const prepare_start = nowNs();
    fillPseudoRandom(contents);
    const prepare_ns = nowNs() - prepare_start;

    const write_digests = try allocator.alloc([32]u8, block_count);
    defer allocator.free(write_digests);
    const read_digests = try allocator.alloc([32]u8, block_count);
    defer allocator.free(read_digests);
    var started = nowNs();
    const kernel_hasher = buddy_kernel_hasher_create(config.hash_lanes) orelse return error.KernelCryptoApiUnavailable;
    const kernel_setup_ns = nowNs() - started;
    defer buddy_kernel_hasher_destroy(kernel_hasher);

    var path = "tests/.buddy-sequential-XXXXXX".* ++ [_:0]u8{0};
    const fd = mkstemp(&path);
    if (fd < 0) return error.TempFileFailed;
    defer {
        _ = close(fd);
        _ = unlink(&path);
    }

    started = nowNs();
    if (fallocate(fd, 0, 0, @intCast(file_size)) != 0) return error.FallocateFailed;
    const allocation_ns = nowNs() - started;
    if (fsync(fd) != 0) return error.InitialSyncFailed;

    started = nowNs();
    var first_block: usize = 0;
    while (first_block < block_count) {
        const batch_blocks = @min(config.hash_batch_blocks, block_count - first_block);
        const first_byte = first_block * block_size;
        const hash_rc = buddy_kernel_sha256_uring(
            kernel_hasher,
            contents.ptr + first_byte,
            block_size,
            batch_blocks,
            @ptrCast(write_digests.ptr + first_block),
        );
        if (hash_rc != 0) return error.KernelHashFailed;

        for (0..batch_blocks) |batch_offset| {
            const block_index = first_block + batch_offset;
            const byte_offset = block_index * block_size;
            try writeExact(fd, contents[byte_offset .. byte_offset + block_size], byte_offset);
        }
        first_block += batch_blocks;
    }
    const write_ns = nowNs() - started;

    started = nowNs();
    if (fsync(fd) != 0) return error.WriteSyncFailed;
    const sync_ns = nowNs() - started;

    const advice_rc = posix_fadvise(fd, 0, @intCast(file_size), posix_fadv_dontneed);
    started = nowNs();
    for (0..block_count) |i| {
        const offset = i * block_size;
        try readExact(fd, contents[offset .. offset + block_size], offset);
    }
    first_block = 0;
    while (first_block < block_count) {
        const batch_blocks = @min(config.hash_batch_blocks, block_count - first_block);
        const first_byte = first_block * block_size;
        const hash_rc = buddy_kernel_sha256_uring(
            kernel_hasher,
            contents.ptr + first_byte,
            block_size,
            batch_blocks,
            @ptrCast(read_digests.ptr + first_block),
        );
        if (hash_rc != 0) return error.KernelHashFailed;
        for (0..batch_blocks) |batch_offset| {
            const block_index = first_block + batch_offset;
            if (!std.mem.eql(u8, &write_digests[block_index], &read_digests[block_index]))
                return error.ReadBackHashMismatch;
        }
        first_block += batch_blocks;
    }
    const read_ns = nowNs() - started;

    printRates("write blocks + kernel SHA-256", write_ns, file_size, block_count);
    printRates("write blocks + kernel SHA-256 + fsync", write_ns + sync_ns, file_size, block_count);
    printRates("read blocks + kernel SHA-256 + verify", read_ns, file_size, block_count);
    std.debug.print(
        "{d} MiB file, {d} KiB blocks ({d} blocks), hash batch {d}, io_uring lanes {d}; allocation {d:.3} s; data preparation {d:.3} s (outside operation rates); hash setup {d:.3} s; fsync {d:.3} s; POSIX_FADV_DONTNEED rc={d}\n",
        .{ config.size_mib, config.block_kib, block_count, config.hash_batch_blocks, config.hash_lanes, seconds(allocation_ns), seconds(prepare_ns), seconds(kernel_setup_ns), seconds(sync_ns), advice_rc },
    );
    std.debug.print("Verified {d} sequential blocks by matching SHA-256 hashes; each measured read/write operation includes kernel hashing via AF_ALG over io_uring.\n", .{block_count});
}

fn printRates(label: []const u8, elapsed_ns: i64, file_size: usize, block_count: usize) void {
    const elapsed = @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000_000.0;
    const mib_per_second = @as(f64, @floatFromInt(file_size)) / elapsed / (1024.0 * 1024.0);
    const gb_per_second = @as(f64, @floatFromInt(file_size)) / elapsed / 1_000_000_000.0;
    const ops_per_second = @as(f64, @floatFromInt(block_count)) / elapsed;
    std.debug.print("{s}: {d:.0} ops/s, {d:.1} MiB/s ({d:.3} GB/s), {d:.3} s\n", .{
        label,
        ops_per_second,
        mib_per_second,
        gb_per_second,
        elapsed,
    });
}

fn parseConfig(args: *std.process.Args.Iterator) !Config {
    var config = Config{};
    _ = args.next(); // executable path
    while (args.next()) |option| {
        if (std.mem.eql(u8, option, "--help")) {
            printUsage();
            std.process.exit(0);
        }
        const value_text = args.next() orelse return error.MissingOptionValue;
        const value = try std.fmt.parseInt(usize, value_text, 10);
        if (std.mem.eql(u8, option, "--size-mib")) {
            config.size_mib = value;
        } else if (std.mem.eql(u8, option, "--block-kib")) {
            config.block_kib = value;
        } else if (std.mem.eql(u8, option, "--hash-batch-blocks")) {
            config.hash_batch_blocks = value;
        } else if (std.mem.eql(u8, option, "--hash-lanes")) {
            config.hash_lanes = value;
        } else {
            return error.UnknownOption;
        }
    }
    return config;
}

fn printUsage() void {
    std.debug.print(
        "Usage: sequential_io [--size-mib N] [--block-kib N] [--hash-batch-blocks N] [--hash-lanes N]\nDefaults: --size-mib 400 --block-kib 16 --hash-batch-blocks 64 --hash-lanes 64\n",
        .{},
    );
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
    _ = clock_gettime(1, &ts); // CLOCK_MONOTONIC
    return ts.sec * 1_000_000_000 + ts.nsec;
}

fn seconds(ns: i64) f64 {
    return @as(f64, @floatFromInt(ns)) / 1_000_000_000.0;
}
