//! Fixtures for tests of the generic trace protocol.
const std = @import("std");
const stdx = @import("stdx");
const constants = @import("../constants.zig");
const Tracer = @import("../trace.zig").Tracer;

const TimeSim = stdx.TimeSim;

pub const cluster: u128 = 0;
pub const replica: u8 = 0;

pub fn init_time(options: struct {
    resolution: u64 = constants.tick_ms * std.time.ns_per_ms,
    offset_type: TimeSim.OffsetType = .linear,
    offset_coefficient_A: i64 = 0,
    offset_coefficient_B: i64 = 0,
    offset_coefficient_C: u32 = 0,
}) TimeSim {
    return .{
        .resolution = options.resolution,
        .offset_type = options.offset_type,
        .offset_coefficient_A = options.offset_coefficient_A,
        .offset_coefficient_B = options.offset_coefficient_B,
        .offset_coefficient_C = options.offset_coefficient_C,
    };
}

pub fn init_tracer(gpa: std.mem.Allocator, time: stdx.Time, options: struct {
    writer: ?*std.Io.Writer = null,
    process_id: Tracer.ProcessID = .{ .replica = .{ .cluster = cluster, .replica = replica } },
}) !Tracer {
    return Tracer.init(gpa, time, options.process_id, .{ .writer = options.writer });
}
