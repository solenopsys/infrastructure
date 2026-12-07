const std = @import("std");
const stdx = @import("stdx");
const assert = std.debug.assert;

const constants = @import("../constants.zig");

const vsr = @import("../core.zig");
const Command = vsr.Command;
const Peer = vsr.Peer;
const StorageRegion = vsr.StorageRegion;
const CommitStage = @import("../consensus/replica.zig").CommitStage;
const Duration = stdx.Duration;

// Trace labels are opaque protocol/application IDs. Keeping their numeric value
// here lets the consensus trace layer serve applications with their own enums.
const Operation = u8;
const TreeEnum = u6;
const GrooveEnum = u6;

/// Returns the count of an exhaustive enum.
fn enum_count(EnumOrUnion: type) u32 {
    const type_info = @typeInfo(EnumOrUnion);
    if (type_info == .int) return 1 << type_info.int.bits;
    assert(type_info == .@"enum" or type_info == .@"union");

    const Enum = if (type_info == .@"enum")
        type_info.@"enum"
    else
        @typeInfo(type_info.@"union".tag_type.?).@"enum";
    if (Enum.mode == .nonexhaustive) return 1 << @bitSizeOf(Enum.tag_type);
    return Enum.field_names.len;
}

/// Maps an exhaustive enum value from an enum type that might potentially start with a non-zero
/// value or be sparse to a continuous index that fits within enum_count().
fn index_from_enum(enum_tag: anytype) u32 {
    const type_info = @typeInfo(@TypeOf(enum_tag));
    if (type_info == .int) return @intCast(enum_tag);
    assert(type_info == .@"enum" or type_info == .@"union");

    const Enum = if (type_info == .@"enum")
        type_info.@"enum"
    else
        @typeInfo(type_info.@"union".tag_type.?).@"enum";
    if (Enum.mode == .nonexhaustive) return @intCast(@intFromEnum(enum_tag));

    inline for (Enum.field_values, 0..) |enum_value, i| {
        if (enum_value == @backingInt(enum_tag)) {
            return i;
        }
    } else unreachable;
}

const EventOperationData = struct {
    operation: Operation,

    pub fn from(operation: vsr.Operation) EventOperationData {
        return .{ .operation = @intCast(@backingInt(operation)) };
    }
};

// TODO: It should be possible to get rid of all unbounded cardinality (eg, level_b being a u8) and
// replace them with enums instead. This would allow for calculating the stack limit automatically.

/// Base {Timing,Tracing} Event. This is further split up into two different Events that share the
/// same tag: ones for timing and ones for tracing.
///
/// This is because there's a difference between tracing and aggregate timing. When doing tracing,
/// the code needs to worry about the static allocation required for _concurrent_ traces. That is,
/// there might be multiple `scan_tree`s, with different `index`es happening at once.
///
/// When timing, this is flipped on its head: the timing code doesn't need space for concurrency
/// because it is called once, when an event has finished, and internally aggregates. The
/// aggregation is needed because there can be an unknown number of calls between flush intervals,
/// compared to tracing which is emitted as it happens.
///
/// Rather, it needs space for the cardinality of the tags you'd like to emit. In the case of
/// `scan_tree`s, this would be the tree it's scanning over, instead of the index of the scan.
pub const Event = union(enum) {
    replica_commit: struct { stage: CommitStage.Tag, op: ?usize = null },
    replica_aof_write: struct { op: usize },
    replica_aof_checkpoint,
    replica_sync_table: struct { index: usize },
    replica_request: EventOperationData,
    replica_request_execute: EventOperationData,
    replica_request_local: EventOperationData,
    replica_prepare_ok_quorum: struct { index: usize },

    compact_beat: struct { tree: TreeEnum, level_b: u8 },
    compact_beat_merge: struct { tree: TreeEnum, level_b: u8 },
    compact_manifest,
    compact_mutable: struct { tree: TreeEnum },
    compact_mutable_suffix: struct { tree: TreeEnum },

    lookup: struct { tree: TreeEnum },
    lookup_worker: struct { index: u8, tree: TreeEnum },

    scan_tree: struct { index: u8, tree: TreeEnum },
    scan_tree_level: struct { index: u8, tree: TreeEnum, level: u8 },

    grid_read: struct { iop: usize },
    grid_write: struct { iop: usize },
    storage_read: struct { region: StorageRegion },
    storage_write: struct { region: StorageRegion },

    metrics_emit,

    client_request_round_trip: EventOperationData,

    loop_run_for_ns,
    loop_tick,
    loop_callbacks,
    loop_kernel,

    pub const Tag = std.meta.Tag(Event);

    /// Normally, Zig would stringify a union(enum) like this as `{"compact_beat": {"tree": ...}}`.
    /// Remove this extra layer of indirection.
    pub fn jsonStringify(event: Event, jw: anytype) !void {
        switch (event) {
            inline else => |payload, tag| {
                if (@TypeOf(payload) == void) {
                    try jw.write("");
                } else if (tag == .replica_commit) {
                    try jw.write(.{ .stage = @tagName(payload.stage), .op = payload.op });
                } else {
                    try jw.write(payload);
                }
            },
        }
    }

    /// Convert the base event to an EventTiming or EventMetric.
    pub fn as(event: *const Event, EventType: type) EventType {
        @setEvalBranchQuota(32_000);
        return switch (event.*) {
            inline else => |source_payload, tag| {
                const TargetPayload = @FieldType(EventType, @tagName(tag));
                const target_payload_info = @typeInfo(TargetPayload);
                assert(target_payload_info == .void or target_payload_info == .@"struct");

                const target_payload: TargetPayload = switch (@typeInfo(TargetPayload)) {
                    .void => {},
                    .@"struct" => blk: {
                        var target_payload: TargetPayload = undefined;
                        inline for (comptime std.meta.fieldNames(TargetPayload)) |field| {
                            @field(target_payload, field) = @field(source_payload, field);
                        }
                        break :blk target_payload;
                    },
                    else => unreachable,
                };

                return @unionInit(EventType, @tagName(tag), target_payload);
            },
        };
    }
};

pub const EventTiming = union(Event.Tag) {
    replica_commit: struct { stage: CommitStage.Tag },
    replica_aof_write,
    replica_aof_checkpoint,
    replica_sync_table,
    replica_request: EventOperationData,
    replica_request_execute: EventOperationData,
    replica_request_local: EventOperationData,
    replica_prepare_ok_quorum,

    compact_beat: struct { tree: TreeEnum },
    compact_beat_merge: struct { tree: TreeEnum },
    compact_manifest,
    compact_mutable: struct { tree: TreeEnum },
    compact_mutable_suffix: struct { tree: TreeEnum },

    lookup: struct { tree: TreeEnum },
    lookup_worker: struct { tree: TreeEnum },

    scan_tree: struct { tree: TreeEnum },
    scan_tree_level: struct { tree: TreeEnum },

    grid_read,
    grid_write,
    storage_read: struct { region: StorageRegion },
    storage_write: struct { region: StorageRegion },

    metrics_emit,

    client_request_round_trip: EventOperationData,

    loop_run_for_ns,
    loop_tick,
    loop_callbacks,
    loop_kernel,

    pub const slot_limits = std.enums.EnumArray(Event.Tag, u32).init(.{
        .replica_commit = enum_count(CommitStage.Tag),
        .replica_aof_write = 1,
        .replica_aof_checkpoint = 1,
        .replica_sync_table = 1,
        .replica_request = 1,
        .replica_request_execute = 1,
        .replica_request_local = 1,
        .replica_prepare_ok_quorum = 1,
        .compact_beat = 1,
        .compact_beat_merge = 1,
        .compact_manifest = 1,
        .compact_mutable = 1,
        .compact_mutable_suffix = 1,
        .lookup = 1,
        .lookup_worker = 1,
        .scan_tree = 1,
        .scan_tree_level = 1,
        .grid_read = 1,
        .grid_write = 1,
        .metrics_emit = 1,
        .storage_read = enum_count(StorageRegion),
        .storage_write = enum_count(StorageRegion),
        .client_request_round_trip = 1,
        .loop_run_for_ns = 1,
        .loop_tick = 1,
        .loop_callbacks = 1,
        .loop_kernel = 1,
    });

    pub const slot_bases = array: {
        var array = std.enums.EnumArray(Event.Tag, u32).initFill(0);
        var next: u32 = 0;
        for (std.enums.values(Event.Tag)) |event_type| {
            array.set(event_type, next);
            next += slot_limits.get(event_type);
        }
        break :array array;
    };

    pub const slot_count = count: {
        var count: u32 = 0;
        for (std.enums.values(Event.Tag)) |event_type| {
            count += slot_limits.get(event_type);
        }
        break :count count;
    };

    // Unlike with EventTracing, which neatly organizes related events underneath one another, the
    // order here does not matter.
    //
    // TODO: This could be computed automatically, at least in the cases where all, or all except
    // one of the values are enums.
    pub fn slot(event: *const EventTiming) u32 {
        switch (event.*) {
            // Single payload: CommitStage.Tag
            inline .replica_commit => |data| {
                const stage = index_from_enum(data.stage);
                assert(stage < slot_limits.get(event.*));

                return slot_bases.get(event.*) + stage;
            },
            inline .replica_request,
            .replica_request_execute,
            .replica_request_local,
            .client_request_round_trip,
            .compact_mutable,
            .compact_mutable_suffix,
            .lookup,
            .lookup_worker,
            .scan_tree,
            .scan_tree_level,
            .compact_beat,
            .compact_beat_merge,
            => return slot_bases.get(event.*),
            inline .storage_read, .storage_write => |data| {
                const region = index_from_enum(data.region);
                const offset = region;
                assert(offset < slot_limits.get(event.*));

                return slot_bases.get(event.*) + offset;
            },
            inline else => |data, event_tag| {
                comptime assert(@TypeOf(data) == void);
                comptime assert(slot_limits.get(event_tag) == 1);

                return comptime slot_bases.get(event_tag);
            },
        }
    }

    /// StatsD aggregates opaque operation and tree labels by event category.
    /// Tracing keeps the original labels in the Event arguments.
    pub fn aggregate_key(event: EventTiming) EventTiming {
        return switch (event) {
            .replica_request => .{ .replica_request = .{ .operation = 0 } },
            .replica_request_execute => .{ .replica_request_execute = .{ .operation = 0 } },
            .replica_request_local => .{ .replica_request_local = .{ .operation = 0 } },
            .client_request_round_trip => .{ .client_request_round_trip = .{ .operation = 0 } },
            .compact_beat => .{ .compact_beat = .{ .tree = 0 } },
            .compact_beat_merge => .{ .compact_beat_merge = .{ .tree = 0 } },
            .compact_mutable => .{ .compact_mutable = .{ .tree = 0 } },
            .compact_mutable_suffix => .{ .compact_mutable_suffix = .{ .tree = 0 } },
            .lookup => .{ .lookup = .{ .tree = 0 } },
            .lookup_worker => .{ .lookup_worker = .{ .tree = 0 } },
            .scan_tree => .{ .scan_tree = .{ .tree = 0 } },
            .scan_tree_level => .{ .scan_tree_level = .{ .tree = 0 } },
            else => event,
        };
    }

    pub fn format(
        event: *const EventTiming,
        comptime fmt: []const u8,
        options: std.fmt.FormatOptions,
        writer: anytype,
    ) !void {
        _ = fmt;
        _ = options;

        switch (event.*) {
            inline else => |data| {
                try format_data(data, writer);
            },
        }
    }
};

pub const EventTracing = union(Event.Tag) {
    replica_commit,
    replica_aof_write,
    replica_aof_checkpoint,
    replica_sync_table: struct { index: usize },
    replica_request,
    replica_request_execute,
    replica_request_local,
    replica_prepare_ok_quorum: struct { index: usize },

    compact_beat,
    compact_beat_merge,
    compact_manifest,
    compact_mutable,
    compact_mutable_suffix,

    lookup,
    lookup_worker: struct { index: u8 },

    scan_tree: struct { index: u8 },
    scan_tree_level: struct { index: u8, level: u8 },

    grid_read: struct { iop: usize },
    grid_write: struct { iop: usize },
    storage_read,
    storage_write,

    metrics_emit,

    client_request_round_trip,

    loop_run_for_ns,
    loop_tick,
    loop_callbacks,
    loop_kernel,

    pub const stack_limits = std.enums.EnumArray(Event.Tag, u32).init(.{
        .replica_commit = 1,
        .replica_aof_write = 1,
        .replica_aof_checkpoint = 1,
        .replica_sync_table = constants.grid_missing_tables_max,
        .replica_request = 1,
        .replica_request_execute = 1,
        .replica_request_local = 1,
        .replica_prepare_ok_quorum = constants.pipeline_prepare_queue_max,
        .compact_beat = 1,
        .compact_beat_merge = 1,
        .compact_manifest = 1,
        .compact_mutable = 1,
        .compact_mutable_suffix = 1,
        .lookup = 1,
        .lookup_worker = constants.grid_iops_read_max,
        .scan_tree = constants.trace_scans_max,
        .scan_tree_level = constants.trace_scans_max * @as(u32, constants.trace_levels_max),
        .grid_read = constants.grid_iops_read_max,
        .grid_write = constants.grid_iops_write_max,
        .storage_read = 1,
        .storage_write = 1,
        .metrics_emit = 1,
        .client_request_round_trip = 1,
        .loop_run_for_ns = 1,
        .loop_tick = 1,
        .loop_callbacks = 1,
        .loop_kernel = 1,
    });

    pub const stack_bases = array: {
        var array = std.enums.EnumArray(Event.Tag, u32).initDefault(0, .{});
        var next: u32 = 0;
        for (std.enums.values(Event.Tag)) |event_type| {
            array.set(event_type, next);
            next += stack_limits.get(event_type);
        }
        break :array array;
    };

    pub const stack_count = count: {
        var count: u32 = 0;
        for (std.enums.values(Event.Tag)) |event_type| {
            count += stack_limits.get(event_type);
        }
        break :count count;
    };

    // Stack is a u32 since it must be losslessly encoded as a JSON integer.
    pub fn stack(event: *const EventTracing) u32 {
        switch (event.*) {
            inline .replica_sync_table,
            .lookup_worker,
            => |data| {
                assert(data.index < stack_limits.get(event.*));
                const stack_base = stack_bases.get(event.*);
                return stack_base + @as(u32, @intCast(data.index));
            },
            .replica_prepare_ok_quorum => |data| {
                assert(data.index < stack_limits.get(event.*));
                const stack_base = stack_bases.get(event.*);
                return stack_base + @as(u32, @intCast(data.index));
            },
            .scan_tree => |data| {
                assert(data.index < constants.trace_scans_max);
                // This event has "nested" sub-events, so its offset is calculated
                // with padding to accommodate `scan_tree_level` events in between.
                const stack_base = stack_bases.get(event.*);
                const scan_tree_offset = (constants.trace_levels_max + 1) * data.index;
                return stack_base + scan_tree_offset;
            },
            .scan_tree_level => |data| {
                assert(data.index < constants.trace_scans_max);
                assert(data.level < constants.trace_levels_max);
                // This is a "nested" event, so its offset is calculated
                // relative to the parent `scan_tree`'s offset.
                const stack_base = stack_bases.get(.scan_tree);
                const scan_tree_offset = (constants.trace_levels_max + 1) * data.index;
                const scan_tree_level_offset = data.level + 1;
                return stack_base + scan_tree_offset + scan_tree_level_offset;
            },
            inline .grid_read, .grid_write => |data| {
                assert(data.iop < stack_limits.get(event.*));
                const stack_base = stack_bases.get(event.*);
                return stack_base + @as(u32, @intCast(data.iop));
            },
            inline else => |data, event_tag| {
                comptime assert(@TypeOf(data) == void);
                comptime assert(stack_limits.get(event_tag) == 1);
                return comptime stack_bases.get(event_tag);
            },
        }
    }

    pub fn format(
        event: *const EventTracing,
        comptime fmt: []const u8,
        options: std.fmt.FormatOptions,
        writer: anytype,
    ) !void {
        _ = fmt;
        _ = options;

        switch (event.*) {
            inline else => |data| {
                try format_data(data, writer);
            },
        }
    }

    // Some traces are very frequent, and would otherwise drown out useful information. These can be
    // captured in aggregate only, meaning that the aggregate timing statistics will still be
    // captured, but no per trace logs or JSON will be emitted.
    pub fn aggregate_only(event: *const EventTracing) bool {
        return switch (event.*) {
            .loop_run_for_ns,
            .loop_tick,
            .loop_callbacks,
            .loop_kernel,
            => true,
            else => false,
        };
    }
};

pub const EventMetric = union(enum) {
    const Tag = std.meta.Tag(EventMetric);

    table_count_visible: struct { tree: TreeEnum },
    table_count_visible_max: struct { tree: TreeEnum },
    value_count_visible: struct { tree: TreeEnum },
    replica_start,
    replica_status,
    replica_view,
    replica_log_view,
    replica_op,
    replica_op_checkpoint,
    replica_commit_min,
    replica_commit_max,
    replica_commit_timestamp,
    replica_pipeline_queue_length,
    replica_sync_stage,
    replica_sync_op_min,
    replica_sync_op_max,
    replica_messages_in: struct { command: Command },
    replica_messages_out: struct { command: Command },
    journal_dirty,
    journal_faulty,
    grid_blocks_acquired,
    grid_blocks_missing,
    grid_cache_hits,
    grid_cache_misses,
    snapshot_object_cache_entries: struct { groove: GrooveEnum },
    snapshot_object_cache_entries_max: struct { groove: GrooveEnum },
    snapshot_backend_resources_free,
    snapshot_table_chain_blocks,
    metrics_statsd_packets,
    release,
    release_seen_client_min,
    release_seen_client_max,
    clock_delta_ns,
    message_bus_connections: struct { peer: std.meta.Tag(Peer) },
    message_bus_connections_max,
    compacted_values_physical: struct { tree: TreeEnum },
    compacted_values_logical: struct { tree: TreeEnum },

    loop_syscalls,

    pub const slot_limits = std.enums.EnumArray(Tag, u32).init(.{
        .table_count_visible = enum_count(TreeEnum),
        .table_count_visible_max = enum_count(TreeEnum),
        .value_count_visible = enum_count(TreeEnum),
        .replica_start = 1,
        .replica_status = 1,
        .replica_view = 1,
        .replica_log_view = 1,
        .replica_op = 1,
        .replica_op_checkpoint = 1,
        .replica_commit_min = 1,
        .replica_commit_max = 1,
        .replica_commit_timestamp = 1,
        .replica_pipeline_queue_length = 1,
        .replica_sync_stage = 1,
        .replica_sync_op_min = 1,
        .replica_sync_op_max = 1,
        .replica_messages_in = enum_count(Command),
        .replica_messages_out = enum_count(Command),
        .journal_dirty = 1,
        .journal_faulty = 1,
        .grid_blocks_acquired = 1,
        .grid_blocks_missing = 1,
        .grid_cache_hits = 1,
        .grid_cache_misses = 1,
        .snapshot_object_cache_entries = enum_count(GrooveEnum),
        .snapshot_object_cache_entries_max = enum_count(GrooveEnum),
        .snapshot_backend_resources_free = 1,
        .snapshot_table_chain_blocks = 1,
        .metrics_statsd_packets = 1,
        .release = 1,
        .release_seen_client_min = 1,
        .release_seen_client_max = 1,
        .clock_delta_ns = 1,
        .message_bus_connections = enum_count(Peer),
        .message_bus_connections_max = 1,
        .compacted_values_physical = enum_count(TreeEnum),
        .compacted_values_logical = enum_count(TreeEnum),
        .loop_syscalls = 1,
    });

    pub const slot_bases = array: {
        var array = std.enums.EnumArray(Tag, u32).initDefault(0, .{});
        var next: u32 = 0;
        for (std.enums.values(Tag)) |event_type| {
            array.set(event_type, next);
            next += slot_limits.get(event_type);
        }
        break :array array;
    };

    pub const slot_count = count: {
        var count: u32 = 0;
        for (std.enums.values(Tag)) |event_type| {
            count += slot_limits.get(event_type);
        }
        break :count count;
    };

    pub fn slot(event: *const EventMetric) u32 {
        switch (event.*) {
            inline .table_count_visible,
            .table_count_visible_max,
            .value_count_visible,
            .compacted_values_physical,
            .compacted_values_logical,
            => |data| {
                const tree = index_from_enum(data.tree);
                assert(tree < slot_limits.get(event.*));
                return slot_bases.get(event.*) + tree;
            },
            inline .snapshot_object_cache_entries,
            .snapshot_object_cache_entries_max,
            => |data| {
                const groove = index_from_enum(data.groove);
                const offset = groove;
                assert(offset < slot_limits.get(event.*));

                return slot_bases.get(event.*) + offset;
            },
            inline .replica_messages_in, .replica_messages_out => |data| {
                const command = index_from_enum(data.command);
                const offset = command;
                assert(offset < slot_limits.get(event.*));

                return slot_bases.get(event.*) + offset;
            },
            inline .message_bus_connections => |data| {
                const peer = index_from_enum(data.peer);
                const offset = peer;
                assert(offset < slot_limits.get(event.*));

                return slot_bases.get(event.*) + offset;
            },
            else => {
                return slot_bases.get(event.*);
            },
        }
    }
};

pub fn format_data(
    data: anytype,
    writer: anytype,
) !void {
    const Data = @TypeOf(data);
    if (Data == void) return;

    const fields = stdx.fields(Data);
    inline for (fields, 0..) |data_field, i| {
        assert(data_field.type == bool or
            @typeInfo(data_field.type) == .int or
            @typeInfo(data_field.type) == .@"enum" or
            @typeInfo(data_field.type) == .@"union");

        const data_field_value = @field(data, data_field.name);
        try writer.writeAll(data_field.name);
        try writer.writeByte('=');

        if (@typeInfo(data_field.type) == .@"enum" or
            @typeInfo(data_field.type) == .@"union")
        {
            try writer.print("{s}", .{@tagName(data_field_value)});
        } else {
            try writer.print("{}", .{data_field_value});
        }

        if (i != fields.len - 1) {
            try writer.writeByte(' ');
        }
    }
}

pub const EventTimingAggregate = struct {
    event: EventTiming,
    values: struct {
        duration_min: Duration,
        duration_max: Duration,
        duration_sum: Duration,

        count: u64,
    },
};

pub const EventMetricAggregate = struct {
    pub const ValueType = i65;

    event: EventMetric,
    value: ValueType,
};

test "EventMetric slot doesn't have collisions" {
    const allocator = std.testing.allocator;
    var stacks: std.ArrayListUnmanaged(u32) = .empty;
    defer stacks.deinit(allocator);

    var g: @import("../testing/exhaustigen.zig") = .{};
    while (!g.done()) {
        const event: EventMetric = switch (g.enum_value(EventMetric.Tag)) {
            .table_count_visible => .{ .table_count_visible = .{
                .tree = g.int_inclusive(TreeEnum, 63),
            } },
            .table_count_visible_max => .{ .table_count_visible_max = .{
                .tree = g.int_inclusive(TreeEnum, 63),
            } },
            .value_count_visible => .{ .value_count_visible = .{
                .tree = g.int_inclusive(TreeEnum, 63),
            } },
            .snapshot_object_cache_entries => .{ .snapshot_object_cache_entries = .{
                .groove = g.int_inclusive(GrooveEnum, 63),
            } },
            .snapshot_object_cache_entries_max => .{ .snapshot_object_cache_entries_max = .{
                .groove = g.int_inclusive(GrooveEnum, 63),
            } },
            .compacted_values_physical => .{ .compacted_values_physical = .{
                .tree = g.int_inclusive(TreeEnum, 63),
            } },
            .compacted_values_logical => .{ .compacted_values_logical = .{
                .tree = g.int_inclusive(TreeEnum, 63),
            } },
            .replica_messages_in => .{ .replica_messages_in = .{
                .command = g.enum_value(Command),
            } },
            .replica_messages_out => .{ .replica_messages_out = .{
                .command = g.enum_value(Command),
            } },
            .message_bus_connections => .{ .message_bus_connections = .{
                .peer = g.enum_value(std.meta.Tag(Peer)),
            } },
            inline else => |tag| tag,
        };
        try stacks.append(allocator, event.slot());
    }
    for (0..stacks.items.len) |i| {
        for (0..i) |j| {
            assert(stacks.items[i] != stacks.items[j]);
        }
    }
}

test "EventTiming slot doesn't have collisions" {
    const allocator = std.testing.allocator;
    var stacks: std.ArrayListUnmanaged(u32) = .empty;
    defer stacks.deinit(allocator);

    var g: @import("../testing/exhaustigen.zig") = .{};
    while (!g.done()) {
        const event: EventTiming = switch (g.enum_value(Event.Tag)) {
            .replica_commit => .{ .replica_commit = .{ .stage = g.enum_value(CommitStage.Tag) } },
            .replica_aof_write => .replica_aof_write,
            .replica_aof_checkpoint => .replica_aof_checkpoint,
            .replica_sync_table => .replica_sync_table,
            .replica_request => .{ .replica_request = .{ .operation = 0 } },
            .replica_request_execute => .{ .replica_request_execute = .{
                .operation = 0,
            } },
            .replica_request_local => .{ .replica_request_local = .{
                .operation = 0,
            } },
            .replica_prepare_ok_quorum => .replica_prepare_ok_quorum,
            .compact_beat => .{ .compact_beat = .{
                .tree = 0,
            } },
            .compact_beat_merge => .{ .compact_beat_merge = .{
                .tree = 0,
            } },
            .compact_manifest => .compact_manifest,
            .compact_mutable => .{ .compact_mutable = .{
                .tree = 0,
            } },
            .compact_mutable_suffix => .{ .compact_mutable_suffix = .{
                .tree = 0,
            } },
            .lookup => .{ .lookup = .{
                .tree = 0,
            } },
            .lookup_worker => .{ .lookup_worker = .{
                .tree = 0,
            } },
            .scan_tree => .{ .scan_tree = .{
                .tree = 0,
            } },
            .scan_tree_level => .{ .scan_tree_level = .{
                .tree = 0,
            } },
            .grid_read => .grid_read,
            .grid_write => .grid_write,
            .storage_read => .{ .storage_read = .{ .region = g.enum_value(StorageRegion) } },
            .storage_write => .{ .storage_write = .{ .region = g.enum_value(StorageRegion) } },
            .metrics_emit => .metrics_emit,
            .client_request_round_trip => .{ .client_request_round_trip = .{
                .operation = 0,
            } },
            .loop_run_for_ns => .loop_run_for_ns,
            .loop_tick => .loop_tick,
            .loop_callbacks => .loop_callbacks,
            .loop_kernel => .loop_kernel,
        };
        try stacks.append(allocator, event.aggregate_key().slot());
    }
    for (0..stacks.items.len) |i| {
        for (0..i) |j| {
            assert(stacks.items[i] != stacks.items[j]);
        }
    }
}

test "trace keeps opaque IDs and aggregates timing by category" {
    const operation: vsr.Operation = @enumFromInt(42);
    const operation_event = EventOperationData.from(operation);
    try std.testing.expectEqual(@as(u8, 42), operation_event.operation);

    const request_a: EventTiming = .{ .replica_request = .{ .operation = 42 } };
    const request_b: EventTiming = .{ .replica_request = .{ .operation = 201 } };
    try std.testing.expectEqual(request_a.aggregate_key(), request_b.aggregate_key());
    try std.testing.expectEqual(request_a.aggregate_key().slot(), request_b.aggregate_key().slot());

    const tree_a: EventTiming = .{ .compact_beat = .{ .tree = 7 } };
    const tree_b: EventTiming = .{ .compact_beat = .{ .tree = 33 } };
    try std.testing.expectEqual(tree_a.aggregate_key(), tree_b.aggregate_key());
    try std.testing.expectEqual(tree_a.aggregate_key().slot(), tree_b.aggregate_key().slot());

    const metric_a: EventMetric = .{ .table_count_visible = .{ .tree = 7 } };
    const metric_b: EventMetric = .{ .table_count_visible = .{ .tree = 33 } };
    try std.testing.expect(metric_a.slot() != metric_b.slot());
}
