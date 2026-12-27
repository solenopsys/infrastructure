//! Cold-boot probe for the native Owner lifecycle ABI.
const boot = @import("disk_boot_abi");
const abi = @import("revolution-abi");

const supervisor = 20;
const first_worker = 21;
const second_worker = 22;
const worker_set = 70;
const ping = 0x7101;
const pong = 0x7102;
var started = false;
var replies: u2 = 0;

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity != @sizeOf(abi.rutine.Call)) return 0;
    const call: *const abi.rutine.Call = @ptrCast(@alignCast(memory));
    if (!call.valid()) return 0;
    return if (call.endpoint == supervisor) supervise(call) else worker(call);
}

fn supervise(call: *const abi.rutine.Call) usize {
    const ops = call.operations;
    switch (call.message.kind) {
        abi.rutine_set.started => {
            if (call.message.source != 0 or ops.is_running(call.token, worker_set) or
                ops.lifecycle(call.token, .start, worker_set) != .ok or !ops.is_running(call.token, worker_set))
                return 0;
            for ([_]u16{ first_worker, second_worker }) |endpoint| {
                if (ops.send(call.token, &.{ .target = endpoint, .kind = ping }) != .ok) return 0;
            }
        },
        pong => {
            switch (call.message.source) {
                first_worker => replies |= 1,
                second_worker => replies |= 2,
                else => return 0,
            }
            if (replies == 3) {
                if (ops.lifecycle(call.token, .stop, worker_set) != .ok or ops.is_running(call.token, worker_set))
                    return 0;
                const context: *boot.OwnerContext = @ptrCast(@alignCast(ops.state(call.token)));
                const marker = "[revolution] NATIVE RUTINESET LIFECYCLE PASS\r\n";
                context.report(marker, marker.len);
            }
        },
        else => return 0,
    }
    return 1;
}

fn worker(call: *const abi.rutine.Call) usize {
    if (call.endpoint != first_worker and call.endpoint != second_worker) return 0;
    if (call.message.kind == abi.rutine_set.started and call.message.source == 0) {
        started = true;
        return 1;
    }
    if (!started or call.message.kind != ping or call.message.source != supervisor) return 0;
    return @intFromBool(call.operations.send(call.token, &.{ .target = supervisor, .kind = pong }) == .ok);
}
