const boot = @import("disk_boot_abi");
const rt = @import("rutineset");
const scenario = @import("scenario.zig");
const disk = @import("boot_disk_probe.zig");

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity != @sizeOf(boot.OwnerContext)) return 0;
    const context: *boot.OwnerContext = @ptrCast(@alignCast(memory));
    if (context.count == 0 or context.count > context.routines.len) return 0;

    var routines: [boot.max_images - 1]rt.Routine = undefined;
    var sets: [boot.max_images - 1]rt.RutineSet = undefined;
    for (context.routines[0..context.count], 0..) |*image, i| {
        routines[i] = .{
            .endpoint = image.member.endpoint,
            .handle = handle,
            .manages_sets = image.member.flags.manages_sets,
            .user_data = image,
        };
        sets[i] = .{
            .id = image.member.endpoint,
            .routines = routines[i..][0..1],
            .autostart = image.member.flags.autostart,
        };
    }
    scenario.checkSets(context.cpu_count, sets[0..context.count]) catch return 0;
    const report = "[detonation] BUDDY SERVICES PASS\r\n";
    const disk_report = if (context.cluster) "" else disk.check(context.disk_driver orelse return 0, context.scratch_lba) catch return 0;
    @memcpy(context.output[0..report.len], report);
    @memcpy(context.output[report.len..][0..disk_report.len], disk_report);
    return report.len + disk_report.len;
}

fn handle(context: rt.Context, message: rt.Message) rt.Error!void {
    const image = context.data(boot.RoutineImage);
    var routine = context.routine.*;
    routine.user_data = null;
    try rt.invokeNative(.{ .runtime = context.runtime, .routine = &routine }, image.entry, message);
}
