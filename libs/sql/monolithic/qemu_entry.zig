const std = @import("std");
const abi = @import("abi");

const sqlite3 = opaque {};
const sqlite3_stmt = opaque {};
const SQLITE_OK: c_int = 0;
const SQLITE_ROW: c_int = 100;
const SQLITE_DONE: c_int = 101;
const SQLITE_OPEN_READWRITE: c_int = 0x00000002;
const SQLITE_OPEN_CREATE: c_int = 0x00000004;
const SQLITE_DESERIALIZE_READONLY: c_uint = 0x00000004;

extern fn sqlite3_initialize() callconv(.c) c_int;
extern fn sqlite3_open_v2([*:0]const u8, *?*sqlite3, c_int, ?[*:0]const u8) callconv(.c) c_int;
extern fn sqlite3_exec(*sqlite3, [*:0]const u8, ?*const anyopaque, ?*anyopaque, ?*?[*:0]u8) callconv(.c) c_int;
extern fn sqlite3_prepare_v2(*sqlite3, [*:0]const u8, c_int, *?*sqlite3_stmt, ?*?[*:0]const u8) callconv(.c) c_int;
extern fn sqlite3_step(*sqlite3_stmt) callconv(.c) c_int;
extern fn sqlite3_column_int(*sqlite3_stmt, c_int) callconv(.c) c_int;
extern fn sqlite3_column_text(*sqlite3_stmt, c_int) callconv(.c) ?[*:0]const u8;
extern fn sqlite3_finalize(*sqlite3_stmt) callconv(.c) c_int;
extern fn sqlite3_serialize(*sqlite3, [*:0]const u8, *i64, u32) callconv(.c) ?[*]u8;
extern fn sqlite3_deserialize(*sqlite3, [*:0]const u8, [*]u8, i64, i64, u32) callconv(.c) c_int;
extern fn sqlite3_close(*sqlite3) callconv(.c) c_int;
extern fn sqlite3_free(?*anyopaque) callconv(.c) void;

const heap_size = 6 * 1024 * 1024;
var heap: [heap_size]u8 align(16) = undefined;
var heap_offset: usize = 0;
var sqlite_initialized = false;

fn allocate(size: usize) ?[*]u8 {
    const header_size = @sizeOf(usize);
    const aligned_size = std.mem.alignForward(usize, @max(size, 1), 16);
    const start = std.mem.alignForward(usize, heap_offset + header_size, 16) - header_size;
    const end = std.math.add(usize, start, header_size + aligned_size) catch return null;
    if (end > heap.len) return null;
    const header: *usize = @ptrCast(@alignCast(&heap[start]));
    header.* = size;
    heap_offset = end;
    return heap[start + header_size ..].ptr;
}

export fn malloc(size: usize) callconv(.c) ?*anyopaque {
    const p = allocate(size) orelse return null;
    return @ptrCast(p);
}

export fn free(pointer: ?*anyopaque) callconv(.c) void {
    _ = pointer;
}

export fn calloc(count: usize, size: usize) callconv(.c) ?*anyopaque {
    const bytes = std.math.mul(usize, count, size) catch return null;
    const p = allocate(bytes) orelse return null;
    @memset(p[0..bytes], 0);
    return @ptrCast(p);
}

export fn realloc(pointer: ?*anyopaque, new_size: usize) callconv(.c) ?*anyopaque {
    const old = pointer orelse return malloc(new_size);
    const old_bytes: [*]u8 = @ptrCast(old);
    const old_size = (@as(*const usize, @ptrCast(@alignCast(old_bytes - @sizeOf(usize))))).*;
    const replacement = allocate(new_size) orelse return null;
    @memcpy(replacement[0..@min(old_size, new_size)], old_bytes[0..@min(old_size, new_size)]);
    return @ptrCast(replacement);
}

export fn memcpy(destination: ?*anyopaque, source: ?*const anyopaque, count: usize) callconv(.c) ?*anyopaque {
    const dst: [*]volatile u8 = @ptrCast(destination.?);
    const src: [*]const volatile u8 = @ptrCast(source.?);
    for (0..count) |i| dst[i] = src[i];
    return destination;
}

export fn memset(destination: ?*anyopaque, value: c_int, count: usize) callconv(.c) ?*anyopaque {
    const dst: [*]volatile u8 = @ptrCast(destination.?);
    for (0..count) |i| dst[i] = @truncate(@as(u32, @bitCast(value)));
    return destination;
}

export fn memmove(destination: ?*anyopaque, source: ?*const anyopaque, count: usize) callconv(.c) ?*anyopaque {
    const dst: [*]volatile u8 = @ptrCast(destination.?);
    const src: [*]const volatile u8 = @ptrCast(source.?);
    if (@intFromPtr(dst) <= @intFromPtr(src)) {
        for (0..count) |i| dst[i] = src[i];
    } else {
        var i = count;
        while (i > 0) { i -= 1; dst[i] = src[i]; }
    }
    return destination;
}

export fn memcmp(left: ?*const anyopaque, right: ?*const anyopaque, count: usize) callconv(.c) c_int {
    const a: [*]const volatile u8 = @ptrCast(left.?);
    const b: [*]const volatile u8 = @ptrCast(right.?);
    for (0..count) |i| if (a[i] != b[i]) return @as(c_int, a[i]) - @as(c_int, b[i]);
    return 0;
}

export fn strlen(string: [*:0]const u8) callconv(.c) usize {
    var i: usize = 0;
    while (string[i] != 0) : (i += 1) {}
    return i;
}

export fn strcmp(left: [*:0]const u8, right: [*:0]const u8) callconv(.c) c_int {
    var i: usize = 0;
    while (left[i] == right[i] and left[i] != 0) : (i += 1) {}
    return @as(c_int, left[i]) - @as(c_int, right[i]);
}

export fn strncmp(left: [*:0]const u8, right: [*:0]const u8, limit: usize) callconv(.c) c_int {
    for (0..limit) |i| {
        if (left[i] != right[i]) return @as(c_int, left[i]) - @as(c_int, right[i]);
        if (left[i] == 0) return 0;
    }
    return 0;
}

export fn strchr(string: [*:0]const u8, value: c_int) callconv(.c) ?[*:0]u8 {
    const target: u8 = @truncate(@as(u32, @bitCast(value)));
    var i: usize = 0;
    while (true) : (i += 1) {
        if (string[i] == target) return @ptrCast(@constCast(string + i));
        if (string[i] == 0) return null;
    }
}

export fn strrchr(string: [*:0]const u8, value: c_int) callconv(.c) ?[*:0]u8 {
    const target: u8 = @truncate(@as(u32, @bitCast(value)));
    var last: ?[*:0]u8 = null;
    var i: usize = 0;
    while (true) : (i += 1) {
        if (string[i] == target) last = @ptrCast(@constCast(string + i));
        if (string[i] == 0) return last;
    }
}

export fn strspn(string: [*:0]const u8, accept: [*:0]const u8) callconv(.c) usize {
    var i: usize = 0;
    outer: while (string[i] != 0) : (i += 1) {
        var j: usize = 0;
        while (accept[j] != 0) : (j += 1) if (string[i] == accept[j]) continue :outer;
        break;
    }
    return i;
}

export fn strcspn(string: [*:0]const u8, reject: [*:0]const u8) callconv(.c) usize {
    var i: usize = 0;
    outer: while (string[i] != 0) : (i += 1) {
        var j: usize = 0;
        while (reject[j] != 0) : (j += 1) if (string[i] == reject[j]) break :outer;
    }
    return i;
}

export fn memchr(memory: ?*const anyopaque, value: c_int, count: usize) callconv(.c) ?*anyopaque {
    const bytes: [*]const volatile u8 = @ptrCast(memory.?);
    const target: u8 = @truncate(@as(u32, @bitCast(value)));
    for (0..count) |i| if (bytes[i] == target) return @ptrCast(@constCast(@volatileCast(bytes + i)));
    return null;
}

export fn time(result: ?*i64) callconv(.c) i64 {
    if (result) |out| out.* = 0;
    return 0;
}

export fn gmtime(_: *const i64) callconv(.c) ?*anyopaque {
    const Tm = extern struct { sec: c_int, min: c_int, hour: c_int, mday: c_int, mon: c_int, year: c_int, wday: c_int, yday: c_int, isdst: c_int };
    var value: Tm = .{ .sec = 0, .min = 0, .hour = 0, .mday = 1, .mon = 0, .year = 70, .wday = 4, .yday = 0, .isdst = 0 };
    return @ptrCast(&value);
}

export fn strftime(_: [*]u8, _: usize, _: [*:0]const u8, _: *const anyopaque) callconv(.c) usize {
    return 0;
}

fn stringEquals(maybe_text: ?[*:0]const u8, expected: [*:0]const u8) bool {
    const text = maybe_text orelse return false;
    var i: usize = 0;
    while (text[i] == expected[i] and text[i] != 0) : (i += 1) {}
    return text[i] == 0 and expected[i] == 0;
}

fn rows(db: *sqlite3, request: *abi.Request) c_int {
    var statement: ?*sqlite3_stmt = null;
    var rc = sqlite3_prepare_v2(db, "SELECT id, value FROM items ORDER BY id", -1, &statement, null);
    if (rc != SQLITE_OK) return rc;
    var count: u32 = 0;
    while (true) {
        rc = sqlite3_step(statement.?);
        if (rc == SQLITE_DONE) break;
        if (rc != SQLITE_ROW) break;
        if (count == 0) {
            if (sqlite3_column_int(statement.?, 0) != 1 or !stringEquals(sqlite3_column_text(statement.?, 1), "alpha")) { rc = 20; break; }
        } else if (count == 1) {
            if (sqlite3_column_int(statement.?, 0) != 2 or !stringEquals(sqlite3_column_text(statement.?, 1), "beta")) { rc = 20; break; }
        } else { rc = 20; break; }
        count += 1;
    }
    _ = sqlite3_finalize(statement.?);
    if (rc != SQLITE_DONE) return rc;
    if (count != 2) return 20;
    request.row_count = count;
    return SQLITE_OK;
}

pub export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(abi.Request)) return 0;
    const request: *abi.Request = @ptrCast(@alignCast(memory));
    if (!std.mem.eql(u8, &request.magic_bytes, abi.magic)) return 0;
    request.status = 0;
    request.error_code = 0;
    request.row_count = 0;
    if (!sqlite_initialized) {
        const init_rc = sqlite3_initialize();
        if (init_rc != SQLITE_OK) { request.error_code = init_rc; return 1; }
        sqlite_initialized = true;
    }
    var db: ?*sqlite3 = null;
    var rc = sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, null);
    if (rc != SQLITE_OK) { request.error_code = rc; return 1; }
    const handle = db.?;
    if (request.mode == 1) {
        rc = sqlite3_exec(handle, "CREATE TABLE items(id INTEGER PRIMARY KEY, value TEXT NOT NULL); INSERT INTO items VALUES(1, 'alpha'), (2, 'beta')", null, null, null);
        if (rc == SQLITE_OK) rc = rows(handle, request);
        if (rc == SQLITE_OK) {
            var image_size: i64 = 0;
            const image = sqlite3_serialize(handle, "main", &image_size, 0) orelse {
                request.error_code = 7; _ = sqlite3_close(handle); return 1;
            };
            if (image_size <= 0 or image_size > abi.database_capacity) {
                request.error_code = 11; sqlite3_free(image); _ = sqlite3_close(handle); return 1;
            }
            @memcpy(request.image[0..@intCast(image_size)], image[0..@intCast(image_size)]);
            request.image_size = @intCast(image_size);
            sqlite3_free(image);
        }
    } else if (request.mode == 2) {
        rc = sqlite3_deserialize(handle, "main", &request.image, request.image_size, request.image_size, SQLITE_DESERIALIZE_READONLY);
        if (rc == SQLITE_OK) rc = rows(handle, request);
    } else {
        rc = 21;
    }
    const close_rc = sqlite3_close(handle);
    if (rc == SQLITE_OK) rc = close_rc;
    request.error_code = rc;
    request.status = if (rc == SQLITE_OK) request.mode else 0;
    return 1;
}
