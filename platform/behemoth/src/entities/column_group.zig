const zones = @import("bounds.zig");
const std = @import("std");
const blocks = @import("../storage/blocks.zig");
const format = @import("../storage/format.zig");
const schema = @import("schema.zig");
const column = @import("column.zig");
const Error = @import("../errors.zig").Error;

const Allocator = std.mem.Allocator;
const Hash = blocks.Hash;
const Store = blocks.Store;
const Value = schema.Value;

pub const size = 1024;
const word_bits = @bitSizeOf(u64);
const word_count = size / word_bits;
pub const Slot = std.math.IntFittingRange(0, size - 1);

const Occupancy = struct {
    words: [word_count]u64 = @splat(0),

    fn set(self: *Occupancy, slot: Slot) void {
        self.words[@as(usize, slot) / word_bits] |= slotBit(slot);
    }

    fn clear(self: *Occupancy, slot: Slot) void {
        self.words[@as(usize, slot) / word_bits] &= ~slotBit(slot);
    }

    fn has(self: Occupancy, slot: Slot) bool {
        return self.words[@as(usize, slot) / word_bits] & slotBit(slot) != 0;
    }

    fn count(self: Occupancy) usize {
        var total: usize = 0;
        for (self.words) |word| total += @popCount(word);
        return total;
    }
};

fn slotBit(slot: Slot) u64 {
    return @as(u64, 1) << @as(u6, @intCast(@as(usize, slot) % word_bits));
}

pub const Position = struct { slot: Slot, index: usize };

pub const Iterator = struct {
    words: [word_count]u64,
    word_index: usize,
    remaining: u64,
    row_index: usize,

    fn init(mask: Occupancy, start: Slot) Iterator {
        const word_index = @as(usize, start) / word_bits;
        const first_word = mask.words[word_index];
        const prefix = slotBit(start) - 1;
        var skipped: usize = @popCount(first_word & prefix);
        for (mask.words[0..word_index]) |word| skipped += @popCount(word);
        return .{
            .words = mask.words,
            .word_index = word_index,
            .remaining = first_word & ~prefix,
            .row_index = skipped,
        };
    }

    pub fn next(self: *Iterator) ?Position {
        while (self.remaining == 0) {
            self.word_index += 1;
            if (self.word_index >= word_count) return null;
            self.remaining = self.words[self.word_index];
        }
        const bit: usize = @ctz(self.remaining);
        const position: Position = .{ .slot = @intCast(self.word_index * word_bits + bit), .index = self.row_index };
        self.remaining &= self.remaining - 1;
        self.row_index += 1;
        return position;
    }
};

const OpenedColumn = struct {
    page: blocks.Lease,
    values: column.Column,
};

/// Borrows the bytes of the manifest and lazily opens individual column blocks.
/// Allocations for overflow values and the directory use the caller's scratch arena.
pub const Reader = struct {
    store: *Store,
    temp: Allocator,
    manifest: blocks.Lease,
    fields: []const schema.Field,
    occupancy: Occupancy,
    refs: []const ?Hash,
    bounds: []const ?zones.Bounds,
    opened: []?OpenedColumn,
    row_count: usize,

    pub fn open(store: *Store, temp: Allocator, hash: Hash, definition: Hash, fields: []const schema.Field) Error!Reader {
        const manifest = try store.lease(hash);
        errdefer manifest.release(store.allocator);
        if (manifest.view.kind != .partition_column_group) return error.BadFormat;
        var data: format.Reader = .{ .remaining = try store.readRef(temp, manifest.view.payload) };
        const stored_definition = (try data.take(@sizeOf(Hash)))[0..32].*;
        var occupancy: Occupancy = .{};
        for (&occupancy.words) |*word| word.* = try data.int(u64);
        const count = occupancy.count();
        if (count == 0) return error.BadFormat;
        const refs = try temp.alloc(?Hash, fields.len);
        const same_definition = std.mem.eql(u8, &stored_definition, &definition);
        const old = if (same_definition) null else try schema.load(store, temp, stored_definition);
        const nfields = if (old) |layout| layout.fields.len else fields.len;
        const hashes = try data.take(nfields * @sizeOf(Hash));
        const bounds = try temp.alloc(?zones.Bounds, fields.len);
        @memset(bounds, null);
        const has_bounds = data.remaining.len > 0;
        if (has_bounds) {
            if (!std.mem.eql(u8, try data.take(zones.magic.len), zones.magic) or data.remaining.len != nfields * zones.width) return error.BadFormat;
        }
        for (fields, refs, 0..) |field, *ref, i| {
            const index = if (old) |layout| layout.find(field.id) else i;
            ref.* = if (index) |n| hashes[n * 32 ..][0..32].* else null;
            if (has_bounds) if (index) |n| {
                bounds[i] = try zones.Bounds.decode(data.remaining[n * zones.width ..][0..zones.width]);
            };
        }
        const opened = try temp.alloc(?OpenedColumn, fields.len);
        @memset(opened, null);
        return .{
            .store = store,
            .temp = temp,
            .manifest = manifest,
            .fields = fields,
            .occupancy = occupancy,
            .refs = refs,
            .bounds = bounds,
            .opened = opened,
            .row_count = count,
        };
    }

    pub fn close(self: Reader) void {
        for (self.opened) |item| {
            if (item) |opened| opened.page.release(self.store.allocator);
        }
        self.manifest.release(self.store.allocator);
    }

    pub fn iterator(self: Reader, start: Slot) Iterator {
        return .init(self.occupancy, start);
    }

    pub fn get(self: *Reader, field_index: usize, row_index: usize) Error!Value {
        if (self.refs[field_index] == null) return self.fields[field_index].missing();
        if (self.opened[field_index] == null) {
            self.opened[field_index] = try self.loadColumn(self.temp, field_index);
        }
        return self.opened[field_index].?.values.get(row_index);
    }

    fn loadColumn(self: *const Reader, temp: Allocator, field_index: usize) Error!OpenedColumn {
        const hash = self.refs[field_index] orelse return error.BadFormat;
        const page = try self.store.lease(hash);
        errdefer page.release(self.store.allocator);
        if (page.view.kind != .column) return error.BadFormat;
        const bytes = try self.store.readRef(temp, page.view.payload);
        return .{
            .page = page,
            .values = try column.decodeColumn(self.fields[field_index].kind, self.row_count, bytes),
        };
    }
};

pub const Write = struct { slot: Slot, values: ?[]const Value };

pub fn putBatch(
    store: *Store,
    temp: Allocator,
    fields: []const schema.Field,
    definition: Hash,
    previous: ?Hash,
    writes: []const Write,
) Error!?Hash {
    const old = if (previous) |hash| try Reader.open(store, temp, hash, definition, fields) else null;
    defer if (old) |reader| reader.close();
    const old_mask: Occupancy = if (old) |reader| reader.occupancy else .{};
    var new_mask = old_mask;
    var rows: [size]?[]const Value = @splat(null);
    for (writes) |write| {
        if (write.values != null) new_mask.set(write.slot) else new_mask.clear(write.slot);
        rows[write.slot] = write.values;
    }
    if (new_mask.count() == 0) return null;

    var old_indexes: [size]usize = undefined;
    var old_positions: Iterator = .init(old_mask, 0);
    while (old_positions.next()) |position| old_indexes[position.slot] = position.index;

    var manifest: format.Bytes = .empty;
    try manifest.appendSlice(temp, &definition);
    for (new_mask.words) |word| try format.append(u64, &manifest, temp, word);
    const ranges = try temp.alloc([zones.width]u8, fields.len);
    var field_buffer = std.heap.ArenaAllocator.init(store.allocator);
    defer field_buffer.deinit();
    for (fields, 0..) |field, field_index| {
        defer _ = field_buffer.reset(.{ .retain_with_limit = 64 * 1024 });
        var previous_column: ?OpenedColumn = null;
        defer if (previous_column) |opened| opened.page.release(store.allocator);
        var values: [size]Value = undefined;
        var used: usize = 0;
        var positions: Iterator = .init(new_mask, 0);
        while (positions.next()) |position| {
            if (rows[position.slot]) |written| {
                values[used] = written[field_index];
            } else if (old.?.refs[field_index] != null) {
                if (previous_column == null) {
                    previous_column = try old.?.loadColumn(field_buffer.allocator(), field_index);
                }
                values[used] = try previous_column.?.values.get(old_indexes[position.slot]);
            } else {
                values[used] = try field.missing();
            }
            used += 1;
        }
        zones.Bounds.encode(&ranges[field_index], values[0..used]);
        const hash = try column.saveColumn(store, store.allocator, field.kind, values[0..used]);
        try manifest.appendSlice(temp, &hash);
    }
    try manifest.appendSlice(temp, zones.magic);
    try manifest.appendSlice(temp, std.mem.sliceAsBytes(ranges));
    return try store.putObject(.partition_column_group, manifest.items);
}

test "legacy manifest without bounds remains readable across schema extension" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    var temp = std.heap.ArenaAllocator.init(t.allocator);
    defer temp.deinit();
    const a = temp.allocator();
    const fields = [_]schema.Field{ .{ .id = 5, .name = "ts", .kind = .int }, .{ .id = 6, .name = "later", .kind = .uint, .nullable = true } };
    const def = try schema.save(&store, a, fields[0..1], null);
    const new_def = try schema.save(&store, a, &fields, def);
    const hash = try column.saveColumn(&store, t.allocator, .int, &.{.{ .int = -99 }});
    var bytes: format.Bytes = .empty;
    try bytes.appendSlice(a, &def);
    var mask = Occupancy{};
    mask.set(1023);
    for (mask.words) |word| try format.append(u64, &bytes, a, word);
    try bytes.appendSlice(a, &hash);
    const original = try store.putObject(.partition_column_group, bytes.items);
    var reader = try Reader.open(&store, a, original, new_def, &fields);
    defer reader.close();
    try t.expect(reader.bounds[0] == null);
    try t.expectEqual(-99, (try reader.get(0, 0)).int);
    try t.expectEqual(.null_value, try reader.get(1, 0));
    try bytes.appendSlice(a, "BHZ1");
    try t.expectError(error.BadFormat, Reader.open(&store, a, try store.putObject(.partition_column_group, bytes.items), new_def, &fields));
}

test "sparse column iteration retains dense position across bitmap words" {
    const t = std.testing;
    var mask = Occupancy{};
    for ([_]Slot{ 0, 63, 64, 65, 1023 }) |slot| mask.set(slot);
    mask.clear(64);
    var it = Iterator.init(mask, 64);
    const first = it.next().?;
    try t.expectEqual(65, first.slot);
    try t.expectEqual(2, first.index);
    try t.expectEqual(1023, it.next().?.slot);
    try t.expect(it.next() == null);
}
