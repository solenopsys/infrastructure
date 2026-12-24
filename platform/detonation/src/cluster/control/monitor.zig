//! Local views of cluster telemetry. Receipt time belongs to the receiving node.
const std = @import("std");
const rt = @import("rutineset");

const max_sets = 16;
pub const period_ns = std.time.ns_per_s;
pub const stale_ns = 4 * period_ns;

const Set = extern struct {
    handler_ns: u64,
    messages: u64,
    id: u16,
    routines: u16,
    running: u8,
    desired: u8,
    reserved: [2]u8,
};

pub const Report = extern struct {
    interval_ns: u64,
    kv_heap_bytes: u64,
    kv_heap_used_bytes: u64,
    state_volume_bytes: u64,
    applied_operation: u64,
    vcpus: u8,
    set_count: u8,
    reserved: [6]u8,
    sets: [max_sets]Set,

    pub fn setDesired(self: *Report, id: rt.SetId, desired: ?bool) void {
        const value = desired orelse return;
        for (self.sets[0..self.set_count]) |*set| {
            if (set.id == id) set.desired = if (value) 2 else 1;
        }
    }

    pub fn decode(bytes: []const u8) ?Report {
        if (bytes.len != @sizeOf(Report)) return null;
        var report: Report = undefined;
        @memcpy(std.mem.asBytes(&report), bytes);
        if (report.set_count > max_sets or report.vcpus == 0) return null;
        for (report.sets[0..report.set_count]) |set| {
            if (set.id == 0 or set.routines == 0 or set.running > 1 or set.desired > 2) return null;
        }
        return report;
    }
};

pub const Sampler = struct {
    previous_ns: ?u64 = null,
    ticks: [max_sets]u64 = @splat(0),

    pub fn sample(self: *Sampler, runtime: *const rt.Runtime, now: u64, frequency: u64, resources: struct {
        vcpus: u8,
        kv_heap_bytes: u64,
        kv_heap_used_bytes: u64,
        state_volume_bytes: u64,
        applied_operation: u64,
    }) ?Report {
        if (frequency == 0) return null;
        if (self.previous_ns) |previous| if (now -| previous < period_ns) return null;
        var report = std.mem.zeroes(Report);
        report.interval_ns = if (self.previous_ns) |previous| now -| previous else 0;
        report.kv_heap_bytes = resources.kv_heap_bytes;
        report.kv_heap_used_bytes = resources.kv_heap_used_bytes;
        report.state_volume_bytes = resources.state_volume_bytes;
        report.applied_operation = resources.applied_operation;
        report.vcpus = resources.vcpus;
        var rows: [max_sets]rt.Runtime.SetStats = undefined;
        const sets = runtime.snapshot(&rows);
        report.set_count = @intCast(sets.len);
        for (sets, report.sets[0..sets.len], 0..) |row, *set, index| {
            const delta = row.handler_ticks -% self.ticks[index];
            set.* = .{
                .handler_ns = if (report.interval_ns != 0) @intCast(@min(@as(u128, report.interval_ns), @as(u128, delta) * std.time.ns_per_s / frequency)) else 0,
                .messages = row.handled,
                .id = row.id,
                .routines = row.routine_count,
                .running = @intFromBool(row.running),
                .desired = 0,
                .reserved = @splat(0),
            };
            self.ticks[index] = row.handler_ticks;
        }
        self.previous_ns = now;
        return report;
    }
};

pub fn Table(comptime capacity: usize) type {
    return struct {
        const Entry = struct { report: Report, received_ns: u64 };
        const NodeView = struct {
            node_id: u8,
            role: []const u8 = "replica",
            freshness: []const u8,
            age_ms: ?u64 = null,
            vcpus: ?u8 = null,
            kv_heap_bytes: ?u64 = null,
            kv_heap_used_bytes: ?u64 = null,
            state_volume_bytes: ?u64 = null,
            applied_operation: ?u64 = null,
            sample_interval_ns: ?u64 = null,
            sets: []const SetView = &.{},
        };
        const SetView = struct { id: u16, routines: u16, observed: []const u8, desired: ?[]const u8, messages: u64, handler_ns: ?u64 };
        const Totals = struct {
            fresh_nodes: u16 = 0,
            vcpus: u32 = 0,
            kv_heap_bytes: u64 = 0,
            kv_heap_used_bytes: u64 = 0,
            state_volume_bytes: u64 = 0,
            running_sets: u32 = 0,
        };
        entries: [capacity]?Entry = @splat(null),

        pub fn record(self: *@This(), index: u8, report: Report, now: u64) void {
            if (index < capacity) self.entries[index] = .{ .report = report, .received_ns = now };
        }

        pub fn writeJson(self: *const @This(), now: u64, count: usize, writer: *std.Io.Writer) !void {
            var sets: [capacity][max_sets]SetView = undefined;
            var nodes: [capacity]NodeView = undefined;
            var totals: Totals = .{};
            for (nodes[0..count], self.entries[0..count], sets[0..count], 0..) |*node, entry, *rows, index| {
                node.* = .{ .node_id = @intCast(index), .freshness = "unknown" };
                if (entry) |sample| {
                    const report = &sample.report;
                    const age = now -| sample.received_ns;
                    node.freshness = if (age >= stale_ns) "stale" else "fresh";
                    node.age_ms = age / std.time.ns_per_ms;
                    node.vcpus = report.vcpus;
                    node.kv_heap_bytes = report.kv_heap_bytes;
                    node.kv_heap_used_bytes = report.kv_heap_used_bytes;
                    node.state_volume_bytes = report.state_volume_bytes;
                    node.applied_operation = report.applied_operation;
                    node.sample_interval_ns = report.interval_ns;
                    node.sets = rows[0..report.set_count];
                    if (age < stale_ns) {
                        totals.fresh_nodes += 1;
                        totals.vcpus += report.vcpus;
                        totals.kv_heap_bytes +|= report.kv_heap_bytes;
                        totals.kv_heap_used_bytes +|= report.kv_heap_used_bytes;
                        totals.state_volume_bytes +|= report.state_volume_bytes;
                    }
                    for (report.sets[0..report.set_count], rows[0..report.set_count]) |set, *view| {
                        if (age < stale_ns and set.running == 1) totals.running_sets += 1;
                        view.* = .{
                            .id = set.id,
                            .routines = set.routines,
                            .observed = if (set.running == 1) "running" else "stopped",
                            .desired = switch (set.desired) {
                                1 => "stopped",
                                2 => "running",
                                else => null,
                            },
                            .messages = set.messages,
                            .handler_ns = if (report.interval_ns == 0) null else set.handler_ns,
                        };
                    }
                }
            }
            try std.json.Stringify.value(.{ .version = @as(u8, 1), .totals = totals, .nodes = nodes[0..count] }, .{}, writer);
        }
    };
}
