//! Shared pointer-free SQL request/reply helpers.

const ipc = @import("ipc_abi");
const abi = @import("sql_abi");

pub const Completion = struct {
    request_id: u32,
    block_id: ipc.BlockId,
    status: abi.Status,
};

/// Submit a role-specific command. The caller owns and registers the payload
/// block before sending; delivery transfers its ownership to the service.
pub fn submit(router: *ipc.RouterBus, source: ipc.ProgramId, target: ipc.ProgramId, kind: u16, block_id: ipc.BlockId, offset: u32, length: u32, request_id: u32) bool {
    return ipc.send(router, .{
        .source = source,
        .target = target,
        .kind = kind,
        .request_id = request_id,
        .block_id = block_id,
        .offset = offset,
        .length = length,
    });
}

/// Reply with the same block range. Router delivery transfers ownership back
/// to the request sender.
pub fn reply(router: *ipc.RouterBus, source: ipc.ProgramId, request: ipc.Message, response_kind: u16, status: u32) bool {
    return ipc.send(router, .{
        .source = source,
        .target = request.source,
        .kind = response_kind,
        .request_id = request.request_id,
        .block_id = request.block_id,
        .offset = request.offset,
        .length = request.length,
        .status = status,
    });
}

/// Receive one descriptor. Callers check kind and request_id so unrelated
/// responses are not silently discarded.
pub fn receive(router: *ipc.RouterBus, recipient: ipc.ProgramId) ?ipc.Message {
    return ipc.receive(router, recipient);
}

pub fn submitTokenize(router: *ipc.RouterBus, block_id: ipc.BlockId, block_length: u32, request_id: u32) bool {
    return submit(router, ipc.Program.sql_client, ipc.Program.sql_frontend, ipc.Kind.sql_frontend_parse, block_id, 0, block_length, request_id);
}

pub fn receiveTokenizeCompletion(router: *ipc.RouterBus) ?Completion {
    const message = receive(router, ipc.Program.sql_client) orelse return null;
    if (message.kind != ipc.Kind.sql_frontend_complete) return null;
    const status: abi.Status = if (message.status <= @backingInt(abi.Status.invalid_sql))
        @fromBackingInt(@intCast(message.status))
    else
        .internal_error;
    return .{
        .request_id = message.request_id,
        .block_id = message.block_id,
        .status = status,
    };
}
