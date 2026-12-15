const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const tree = @import("../storage/tree.zig");
const Error = @import("../errors.zig").Error;

const Hash = blocks.Hash;
const Store = blocks.Store;

pub const Layout = enum { row, column };

pub const State = struct {
    layout: Layout,
    definition: Hash,
    partition_width: u64,
    shards: u32,
    directory: ?Hash,

    pub fn save(self: State, store: *Store) Error!Hash {
        var bytes: [77]u8 = undefined;
        @memcpy(bytes[0..32], &self.definition);
        format.write(u64, bytes[32..], self.partition_width);
        format.write(u32, bytes[40..], self.shards);
        bytes[44] = @intFromBool(self.directory != null);
        const length: usize = if (self.directory) |hash| blk: {
            @memcpy(bytes[45..77], &hash);
            break :blk 77;
        } else 45;
        const kind: blocks.Kind = switch (self.layout) {
            .row => .table_snapshot,
            .column => .column_table_snapshot,
        };
        return store.put(kind, bytes[0..length]);
    }

    pub fn load(store: *Store, hash: Hash) Error!State {
        const block = try store.view(hash);
        const layout: Layout = switch (block.kind) {
            .table_snapshot => .row,
            .column_table_snapshot => .column,
            else => return error.BadFormat,
        };
        var reader: format.Reader = .{ .remaining = block.payload };
        const definition = (try reader.take(32))[0..32].*;
        const width = try reader.int(u64);
        const shards = try reader.int(u32);
        if (width == 0 or shards == 0) return error.BadFormat;
        const directory_root: ?Hash = switch (try reader.int(u8)) {
            0 => null,
            1 => (try reader.take(32))[0..32].*,
            else => return error.BadFormat,
        };
        try reader.done();
        return .{ .layout = layout, .definition = definition, .partition_width = width, .shards = shards, .directory = directory_root };
    }
};

pub const Range = struct { start: ?u64 = null, end: ?u64 = null };

const directory = @import("../storage/directory.zig");

pub const Bounds = struct {
    partitions: KeyRange,
    rows: KeyRange,

    const KeyRange = struct {
        start: ?[8]u8,
        end: ?[8]u8,

        pub fn view(self: *const KeyRange) tree.Range {
            return .{
                .start = if (self.start) |*key| key else null,
                .end = if (self.end) |*key| key else null,
            };
        }
    };

    pub fn init(ids: Range, width: u64) ?Bounds {
        if (ids.end) |end| {
            if ((ids.start orelse 0) >= end) return null;
        }
        return .{
            .partitions = .{
                .start = if (ids.start) |start| directory.keyFor(start / width) else null,
                .end = if (ids.end) |end| directory.keyFor((end - 1) / width + 1) else null,
            },
            .rows = .{
                .start = if (ids.start) |start| directory.keyFor(start) else null,
                .end = if (ids.end) |end| directory.keyFor(end) else null,
            },
        };
    }
};

test "half open ranges stop at a partition boundary and support maximum key" {
    const t = @import("std").testing;
    const range = Bounds.init(.{ .start = 9, .end = 20 }, 10).?;
    try t.expectEqual(0, try directory.readKey(range.partitions.view().start.?));
    try t.expectEqual(2, try directory.readKey(range.partitions.view().end.?));
    try t.expect(Bounds.init(.{ .start = 3, .end = 3 }, 10) == null);
    const last = Bounds.init(.{ .start = @import("std").math.maxInt(u64) }, 1).?;
    try t.expect(last.partitions.end == null);
}
