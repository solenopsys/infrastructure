pub const Id = u16;
pub const Message = extern struct {
    request_id: u64 = 0,
    source_core: Id = 0,
    target_core: Id = 0,
    handler_id: u16 = 0,
    opcode: u16 = 0,
    flags: u32 = 0,
    region_id: u32 = 0,
    offset: u32 = 0,
    length: u32 = 0,
    status: u32 = 0,
    region_out_id: u32 = 0,
    offset_out: u32 = 0,
    payload: [16]u8 = @splat(0),
};

pub const Status = enum(u32) {
    ok = 0,
    unknown_handler = 1,
    bad_message = 2,
    access_denied = 3,
    queue_full = 4,
    process_stopped = 5,
};

pub fn check(comptime T: type) void {
    const step: *const fn (*T) void = T.step;
    _ = step;
}
