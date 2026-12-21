const abi = @import("sql_abi");
const runtime = @import("sql_runtime");
const ipc = @import("ipc_abi");
const client = @import("sql_client");
const ctype = @import("ctype_map.zig");
const tokenizer_core = @import("lexer_core.zig");
extern fn sqlite3GetToken(z: [*]const u8, token_type: *c_int) callconv(.c) i64;

comptime {
    if (ctype.sqlite3CtypeMap.len != 256) @compileError("bad SQLite ctype table");
    _ = tokenizer_core;
}

/// Current Microcore MCB ABI: caller supplies one bounded RAM block; this
/// function tokenizes its SQL slice and writes fixed-width token records back.
/// It does not parse a statement or call POSIX/libc.
fn tokenizeBlock(memory: [*]u8, capacity: usize) usize {
    if (capacity < @sizeOf(abi.TokenizeRequest)) return 1;

    const request: *align(1) abi.TokenizeRequest = @ptrCast(memory);
    request.token_count = 0;
    request.status = @backingInt(abi.Status.invalid_request);
    if (request.magic != abi.tokenize_magic) return 1;

    const sql_offset: usize = request.sql_offset;
    const sql_length: usize = request.sql_length;
    const token_offset: usize = request.token_offset;
    const token_capacity: usize = request.token_capacity;
    const header_end = @sizeOf(abi.TokenizeRequest);

    if (sql_offset < header_end or sql_offset > capacity or
        sql_length > capacity - sql_offset or capacity - sql_offset - sql_length < 4 or
        token_offset < header_end or token_offset > capacity or
        token_capacity > (capacity - token_offset) / @sizeOf(abi.TokenRecord) or
        @intFromPtr(memory + token_offset) % @alignOf(abi.TokenRecord) != 0)
    {
        request.status = @backingInt(abi.Status.malformed_block);
        return 1;
    }

    const padded_sql_end = sql_offset + sql_length + 4;
    const tokens_end = token_offset + token_capacity * @sizeOf(abi.TokenRecord);
    if (token_offset < padded_sql_end and sql_offset < tokens_end) {
        request.status = @backingInt(abi.Status.malformed_block);
        return 1;
    }

    for (memory[sql_offset + sql_length .. padded_sql_end]) |byte| {
        if (byte != 0) {
            request.status = @backingInt(abi.Status.malformed_block);
            return 1;
        }
    }

    const sql: [*]const u8 = memory + sql_offset;
    const tokens: [*]align(@alignOf(abi.TokenRecord)) abi.TokenRecord = @ptrCast(@alignCast(memory + token_offset));
    var cursor: usize = 0;
    var count: usize = 0;
    while (cursor < sql_length) {
        if (count == token_capacity) {
            request.token_count = @intCast(count);
            request.status = @backingInt(abi.Status.output_full);
            return 1;
        }

        var token_kind: c_int = 0;
        const token_length_signed = sqlite3GetToken(sql + cursor, &token_kind);
        if (token_length_signed <= 0) {
            request.token_count = @intCast(count);
            request.status = @backingInt(abi.Status.invalid_sql);
            return 1;
        }
        const token_length: usize = @intCast(token_length_signed);
        if (token_length > sql_length - cursor) {
            request.token_count = @intCast(count);
            request.status = @backingInt(abi.Status.invalid_sql);
            return 1;
        }

        tokens[count] = .{
            .kind = @intCast(token_kind),
            .offset = @intCast(cursor),
            .length = @intCast(token_length),
        };
        cursor += token_length;
        count += 1;
    }

    request.token_count = @intCast(count);
    request.status = @backingInt(abi.Status.ok);
    return 0;
}

/// IPC service entry. The request block moves from client to frontend and is
/// returned to the original sender in a completion message after in-place
/// tokenization. Message descriptors contain IDs/offsets only; no client
/// pointer crosses the service boundary.
pub export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < @sizeOf(runtime.Bus)) return 0;
    const bus: *runtime.Bus = @ptrCast(@alignCast(memory));
    if (bus.magic != runtime.magic) return 0;
    if (!ipc.register(&bus.router, ipc.Program.sql_frontend)) return 0;

    var handled: usize = 0;
    while (ipc.receive(&bus.router, ipc.Program.sql_frontend)) |message| {
        handled += 1;
        if (message.kind != ipc.Kind.sql_frontend_parse) {
            _ = client.reply(&bus.router, ipc.Program.sql_frontend, message, ipc.Kind.sql_frontend_complete, @backingInt(abi.Status.invalid_request));
            continue;
        }

        var result_status: u32 = @backingInt(abi.Status.malformed_block);
        if (message.block_id != 0) {
            if (ipc.getBlock(&bus.router, message.block_id, ipc.Program.sql_frontend, message.offset, message.length)) |block| {
                _ = tokenizeBlock(block.ptr, block.len);
                if (block.len >= @sizeOf(abi.TokenizeRequest)) {
                    const request: *align(1) abi.TokenizeRequest = @ptrCast(block.ptr);
                    result_status = request.status;
                }
            }
        }
        _ = client.reply(&bus.router, ipc.Program.sql_frontend, message, ipc.Kind.sql_frontend_complete, result_status);
    }
    return handled;
}
