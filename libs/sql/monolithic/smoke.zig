const std = @import("std");
const sqlite3 = opaque {};
const sqlite3_stmt = opaque {};
const SQLITE_OK: c_int = 0;
const SQLITE_ROW: c_int = 100;
const SQLITE_DONE: c_int = 101;
const SQLITE_MISMATCH: c_int = 20;
const SQLITE_NOMEM: c_int = 7;
const SQLITE_CORRUPT: c_int = 11;
const SQLITE_OPEN_READWRITE: c_int = 0x00000002;
const SQLITE_OPEN_CREATE: c_int = 0x00000004;
const SQLITE_DESERIALIZE_READONLY: c_uint = 0x00000004;

extern "c" fn sqlite3_initialize() c_int;
extern "c" fn sqlite3_shutdown() c_int;
extern "c" fn sqlite3_open_v2([*:0]const u8, *?*sqlite3, c_int, ?[*:0]const u8) c_int;
extern "c" fn sqlite3_exec(*sqlite3, [*:0]const u8, ?*const anyopaque, ?*anyopaque, ?*?[*:0]u8) c_int;
extern "c" fn sqlite3_errmsg(*sqlite3) [*:0]const u8;
extern "c" fn sqlite3_prepare_v2(*sqlite3, [*:0]const u8, c_int, *?*sqlite3_stmt, ?*?[*:0]const u8) c_int;
extern "c" fn sqlite3_step(*sqlite3_stmt) c_int;
extern "c" fn sqlite3_column_int(*sqlite3_stmt, c_int) c_int;
extern "c" fn sqlite3_column_text(*sqlite3_stmt, c_int) ?[*:0]const u8;
extern "c" fn sqlite3_finalize(*sqlite3_stmt) c_int;
extern "c" fn sqlite3_serialize(*sqlite3, [*:0]const u8, *i64, c_uint) ?[*]u8;
extern "c" fn sqlite3_deserialize(*sqlite3, [*:0]const u8, [*]u8, i64, i64, c_uint) c_int;
extern "c" fn sqlite3_close(*sqlite3) c_int;
extern "c" fn sqlite3_free(?*anyopaque) void;

var block_store: [2 * 4096]u8 align(16) = @splat(0);

fn fail(db: ?*sqlite3, context: []const u8, rc: c_int) noreturn {
    if (db) |handle| {
        std.debug.print("[sql-engine] {s} failed rc={d}: {s}\n", .{ context, rc, std.mem.span(sqlite3_errmsg(handle)) });
    } else {
        std.debug.print("[sql-engine] {s} failed rc={d}\n", .{ context, rc });
    }
    std.process.exit(1);
}

fn exec(db: *sqlite3, sql: [*:0]const u8) void {
    const rc = sqlite3_exec(db, sql, null, null, null);
    if (rc != SQLITE_OK) fail(db, "exec", rc);
}

fn verifyRows(db: *sqlite3, context: []const u8) void {
    var statement: ?*sqlite3_stmt = null;
    const rc = sqlite3_prepare_v2(db, "SELECT id, value FROM items ORDER BY id", -1, &statement, null);
    if (rc != SQLITE_OK) fail(db, context, rc);
    const expected_values = [_][]const u8{ "alpha", "beta" };
    var rows: usize = 0;
    while (true) {
        const step_rc = sqlite3_step(statement.?);
        if (step_rc == SQLITE_DONE) break;
        if (step_rc != SQLITE_ROW) fail(db, "select", step_rc);
        const id = sqlite3_column_int(statement.?, 0);
        const value = std.mem.span(sqlite3_column_text(statement.?, 1).?);
        if (rows >= expected_values.len or id != rows + 1 or !std.mem.eql(u8, value, expected_values[rows]))
            fail(db, "select-result", SQLITE_MISMATCH);
        rows += 1;
    }
    if (rows != expected_values.len) fail(db, "select-row-count", SQLITE_MISMATCH);
    _ = sqlite3_finalize(statement.?);
}

pub fn main() void {
    var rc = sqlite3_initialize();
    if (rc != SQLITE_OK) fail(null, "initialize", rc);

    var db: ?*sqlite3 = null;
    rc = sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, null);
    if (rc != SQLITE_OK) fail(db, "open-memory", rc);
    const handle = db.?;
    exec(handle, "CREATE TABLE items(id INTEGER PRIMARY KEY, value TEXT NOT NULL)");
    exec(handle, "INSERT INTO items VALUES(1, 'alpha'), (2, 'beta')");
    verifyRows(handle, "select-original");

    var image_size: i64 = 0;
    const image = sqlite3_serialize(handle, "main", &image_size, 0) orelse fail(handle, "serialize", SQLITE_NOMEM);
    if (image_size <= 0 or image_size > block_store.len) fail(handle, "serialized-size", SQLITE_CORRUPT);
    const image_bytes = image[0..@intCast(image_size)];
    const block_count = (image_bytes.len + 4095) / 4096;
    for (0..block_count) |block_index| {
        const start = block_index * 4096;
        const length = @min(4096, image_bytes.len - start);
        @memcpy(block_store[start .. start + length], image_bytes[start .. start + length]);
    }
    rc = sqlite3_close(handle);
    if (rc != SQLITE_OK) fail(null, "close-first", rc);
    sqlite3_free(image);

    db = null;
    rc = sqlite3_open_v2(":memory:", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, null);
    if (rc != SQLITE_OK) fail(db, "open-reload", rc);
    const reloaded = db.?;
    rc = sqlite3_deserialize(reloaded, "main", &block_store, image_size, image_size, SQLITE_DESERIALIZE_READONLY);
    if (rc != SQLITE_OK) fail(reloaded, "deserialize", rc);
    verifyRows(reloaded, "select-reloaded");
    rc = sqlite3_close(reloaded);
    if (rc != SQLITE_OK) fail(null, "close-reloaded", rc);
    _ = sqlite3_shutdown();
    std.debug.print("[sql-engine] PASS threads=0 rows=2 block-pages={d} ({d}B) reload=2 rows\n", .{ block_count, image_size });
}
