const boot = @import("disk_boot_abi");
const rt = @import("rutineset");

const owner_id: rt.Endpoint = 1;
const output_block: u32 = 1;
const start: u16 = 1;
const invoke: u16 = 2;
const complete: u16 = 3;

const State = struct {
    boot_context: *boot.OwnerContext,
    next: usize = 0,
    written: usize = 0,
};

/// The manifest's first MCB is the root owner. Each following MCB is a child.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity != @sizeOf(boot.OwnerContext)) return 0;
    const context: *boot.OwnerContext = @ptrCast(@alignCast(memory));
    if (context.count == 0 or context.count > context.routines.len) return 0;
    if (context.execution_delegated) {
        const message = "[revolution] OWNER HANDOFF READY\r\n";
        @memcpy(context.output[0..message.len], message);
        return message.len;
    }
    for (context.routines[0..context.count]) |image| {
        if (image.member.endpoint != 0) return runCatalog(context) catch 0;
    }
    return run(context) catch 0;
}

fn runCatalog(context: *boot.OwnerContext) !noreturn {
    var runtime: rt.Runtime = .{};
    try runtime.init(&.{}, .trusted, context);
    try runtime.installImages(context.routines[0..context.count]);
    try runtime.tick();
    const message = "[revolution] OWNER RUTINESET CATALOG READY\r\n";
    context.report(message, message.len);
    while (true) {
        try runtime.tick();
        @import("std").atomic.spinLoopHint();
    }
}

fn run(context: *boot.OwnerContext) !usize {
    var state: State = .{ .boot_context = context };
    var runtime: rt.Runtime = .{};
    var routines: [boot.max_images]rt.Routine = undefined;
    var sets: [boot.max_images]rt.RutineSet = undefined;
    routines[0] = .{ .endpoint = owner_id, .handle = owner, .manages_sets = true };
    sets[0] = .{ .id = owner_id, .routines = routines[0..1], .autostart = true };
    for (0..context.count) |i| {
        const id = childId(i);
        routines[i + 1] = .{ .endpoint = id, .handle = child };
        sets[i + 1] = .{ .id = id, .routines = routines[i + 1 ..][0..1] };
    }

    try runtime.init(sets[0 .. context.count + 1], .trusted, &state);
    const root: rt.Context = .{ .runtime = &runtime, .routine = &routines[0] };
    try root.registerBlock(output_block, &context.output);
    try root.send(.{ .target = owner_id, .kind = start });
    for (0..(2 * context.count + 1)) |_| try runtime.tick();
    if (state.next != context.count) return error.IncompleteBoot;
    return state.written;
}

fn childId(index: usize) rt.Endpoint {
    return @intCast(index + 2);
}

fn owner(context: rt.Context, message: rt.Message) rt.Error!void {
    const state = context.data(State);
    switch (message.kind) {
        start => if (message.source != owner_id or state.next != 0) return error.InvalidConfiguration,
        complete => {
            if (message.source != childId(state.next) or message.block_id != output_block or
                message.offset != state.written or message.length == 0 or context.block(message) == null)
                return error.InvalidConfiguration;
            state.written += message.length;
            state.next += 1;
        },
        else => return error.InvalidConfiguration,
    }
    if (state.next == state.boot_context.count) return;
    const target = childId(state.next);
    try context.start(target);
    try context.send(.{
        .target = target,
        .kind = invoke,
        .block_id = output_block,
        .offset = @intCast(state.written),
        .length = @intCast(state.boot_context.output.len - state.written),
    });
}

fn child(context: rt.Context, message: rt.Message) rt.Error!void {
    if (message.kind != invoke or message.source != owner_id) return error.InvalidConfiguration;
    const state = context.data(State);
    const output = context.block(message) orelse return error.InvalidConfiguration;
    const routine = state.boot_context.routines[context.routine.endpoint - childId(0)];
    const written = routine.entry(output.ptr, output.len);
    if (written == 0 or written > output.len) return error.InvalidConfiguration;
    try context.send(.{
        .target = owner_id,
        .kind = complete,
        .block_id = message.block_id,
        .offset = message.offset,
        .length = @intCast(written),
    });
}
