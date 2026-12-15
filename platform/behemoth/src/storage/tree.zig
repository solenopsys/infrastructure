const std = @import("std");
const blocks = @import("blocks.zig");
const format = @import("format.zig");
const Error = @import("../errors.zig").Error;
const Hash = blocks.Hash;
const Store = blocks.Store;
const Allocator = std.mem.Allocator;

pub const Range = struct {
    start: ?[]const u8 = null,
    end: ?[]const u8 = null,
    reverse: bool = false,
};

pub const Visitor = *const fn (?*anyopaque, []const u8, []const u8) Error!bool;

const page_limit = blocks.small_payload;
const count_size = @sizeOf(u32);
const slot_size = @sizeOf(u32);

const Entry = struct {
    key: []const u8,
    value: []const u8,

    fn size(self: Entry) usize {
        return slot_size + @sizeOf(u16) + self.key.len + self.value.len;
    }
};

const Page = struct {
    bytes: []const u8,
    kind: blocks.Kind,
    count: usize,

    fn load(store: *Store, hash: Hash) Error!Page {
        return parse(try store.view(hash));
    }

    fn parse(block: blocks.View) Error!Page {
        if (block.kind != .leaf and block.kind != .branch) return error.BadFormat;
        const count = try format.read(u32, block.payload);
        if (count == 0 or count > (block.payload.len - count_size) / slot_size) return error.BadFormat;
        return .{ .bytes = block.payload, .kind = block.kind, .count = count };
    }

    fn slot(self: Page, index: usize) Error!usize {
        if (index == self.count) return self.bytes.len;
        return try format.read(u32, self.bytes[count_size + index * slot_size ..]);
    }

    fn entry(self: Page, index: usize) Error!Entry {
        const start = try self.slot(index);
        const end = try self.slot(index + 1);
        if (start < count_size + self.count * slot_size or end > self.bytes.len or start > end) return error.BadFormat;
        var reader: format.Reader = .{ .remaining = self.bytes[start..end] };
        const key = try reader.take(try reader.int(u16));
        if (key.len == 0) return error.BadFormat;
        return .{ .key = key, .value = reader.remaining };
    }

    fn lowerBound(self: Page, store: *Store, key: []const u8) Error!usize {
        var first: usize = 0;
        var end = self.count;
        while (first < end) {
            const middle = first + (end - first) / 2;
            switch (try compare(store, (try self.entry(middle)).key, key)) {
                .lt => first = middle + 1,
                .eq, .gt => end = middle,
            }
        }
        return first;
    }
};

fn compare(store: *Store, encoded: []const u8, key: []const u8) Error!std.math.Order {
    const decoded = try store.readRef(store.allocator, encoded);
    defer if (encoded[0] == 1) store.allocator.free(decoded);
    return std.mem.order(u8, decoded, key);
}

fn address(bytes: []const u8) Error!Hash {
    if (bytes.len != @sizeOf(Hash)) return error.BadFormat;
    return bytes[0..@sizeOf(Hash)].*;
}

pub fn get(store: *Store, root: ?Hash, key: []const u8) Error!?[]const u8 {
    var current = root orelse return null;
    while (true) {
        const page = try Page.load(store, current);
        const index = try page.lowerBound(store, key);
        if (index == page.count) return null;
        const entry = try page.entry(index);
        if (page.kind == .branch) {
            current = try address(entry.value);
        } else {
            if (try compare(store, entry.key, key) != .eq) return null;
            return entry.value;
        }
    }
}

const Child = struct {
    max_key: []const u8,
    hash: Hash,

    fn entry(self: Child, allocator: Allocator) Error!Entry {
        return .{ .key = self.max_key, .value = try allocator.dupe(u8, &self.hash) };
    }
};

const Replacement = struct {
    left: ?Child = null,
    right: ?Child = null,
};

fn writePage(store: *Store, kind: blocks.Kind, entries: []const Entry) Error!Child {
    var scratch: [page_limit]u8 = undefined;
    var cursor = count_size + entries.len * slot_size;
    format.write(u32, &scratch, @intCast(entries.len));
    for (entries, 0..) |entry, index| {
        if (entry.size() - slot_size > scratch.len - cursor) return error.BlockTooLarge;
        format.write(u32, scratch[count_size + index * slot_size ..], @intCast(cursor));
        format.write(u16, scratch[cursor..], @intCast(entry.key.len));
        cursor += @sizeOf(u16);
        @memcpy(scratch[cursor..][0..entry.key.len], entry.key);
        cursor += entry.key.len;
        @memcpy(scratch[cursor..][0..entry.value.len], entry.value);
        cursor += entry.value.len;
    }
    return .{
        .max_key = entries[entries.len - 1].key,
        .hash = try store.put(kind, scratch[0..cursor]),
    };
}

fn writeReplacement(store: *Store, kind: blocks.Kind, entries: []const Entry) Error!Replacement {
    if (entries.len == 0) return .{};
    var total: usize = count_size;
    for (entries) |entry| total += entry.size();
    if (total <= page_limit) return .{ .left = try writePage(store, kind, entries) };

    // Every individual entry is well below half a page. Split by encoded bytes
    // so a long record cannot crowd out an otherwise balanced half.
    var left_size: usize = count_size;
    for (entries[0 .. entries.len - 1], 1..) |entry, split| {
        left_size += entry.size();
        if (left_size >= total / 2) return .{
            .left = try writePage(store, kind, entries[0..split]),
            .right = try writePage(store, kind, entries[split..]),
        };
    }
    return error.BlockTooLarge;
}

fn replace(
    store: *Store,
    allocator: Allocator,
    page: Page,
    key: []const u8,
    encoded_key: []const u8,
    value: ?[]const u8,
) Error!Replacement {
    var index = try page.lowerBound(store, key);
    var removed: usize = 0;
    var inserted: [2]Entry = undefined;
    var added: usize = 0;
    if (page.kind == .branch) {
        index = @min(index, page.count - 1);
        const child = try address((try page.entry(index)).value);
        const replacement = try replace(store, allocator, try Page.load(store, child), key, encoded_key, value);
        removed = 1;
        if (replacement.left) |left| {
            inserted[added] = try left.entry(allocator);
            added += 1;
        }
        if (replacement.right) |right| {
            inserted[added] = try right.entry(allocator);
            added += 1;
        }
    } else {
        if (index != page.count and try compare(store, (try page.entry(index)).key, key) == .eq) removed = 1;
        if (value) |bytes| {
            inserted[0] = .{ .key = encoded_key, .value = bytes };
            added = 1;
        }
    }

    const entries = try allocator.alloc(Entry, page.count - removed + added);
    for (entries[0..index], 0..) |*entry, old| entry.* = try page.entry(old);
    @memcpy(entries[index..][0..added], inserted[0..added]);
    for (entries[index + added ..], index + removed..) |*entry, old| entry.* = try page.entry(old);
    return writeReplacement(store, page.kind, entries);
}

// Callers encode values as bounded inline-or-overflow references. Branches
// reuse the stored encoding of the highest key in each child.
pub fn set(
    store: *Store,
    allocator: Allocator,
    root: ?Hash,
    key: []const u8,
    value: ?[]const u8,
) Error!?Hash {
    if (value) |bytes| {
        if (bytes.len > 1025) return error.BlockTooLarge;
    } else if (try get(store, root, key) == null) {
        return root;
    }
    const encoded_key = if (value != null) try store.putRef(allocator, key, 256) else &.{};
    const replacement = if (root) |hash|
        try replace(store, allocator, try Page.load(store, hash), key, encoded_key, value)
    else
        try writeReplacement(store, .leaf, &.{.{ .key = encoded_key, .value = value.? }});
    const left = replacement.left orelse return null;
    if (replacement.right) |right| {
        const children = [_]Entry{ try left.entry(allocator), try right.entry(allocator) };
        return (try writePage(store, .branch, &children)).hash;
    }
    var new_root = left.hash;
    while (true) {
        const page = try Page.load(store, new_root);
        if (page.kind == .leaf or page.count != 1) return new_root;
        new_root = try address((try page.entry(0)).value);
    }
}

pub fn scan(
    store: *Store,
    root: ?Hash,
    range: Range,
    context: ?*anyopaque,
    visitor: Visitor,
) Error!bool {
    const Scanner = struct {
        store: *Store,
        context: ?*anyopaque,
        visitor: Visitor,

        fn visit(ctx: ?*anyopaque, reference: []const u8, value: []const u8) Error!bool {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            const key = try self.store.readRef(self.store.allocator, reference);
            defer if (reference[0] == 1) self.store.allocator.free(key);
            return self.visitor(self.context, key, value);
        }
    };
    var scanner: Scanner = .{ .store = store, .context = context, .visitor = visitor };
    return scanRefs(store, root, range, &scanner, Scanner.visit);
}

pub fn countRange(store: *Store, root: ?Hash, range: Range) Error!usize {
    const Counter = struct {
        fn add(ctx: ?*anyopaque, _: []const u8, _: []const u8) Error!bool {
            const total: *usize = @ptrCast(@alignCast(ctx.?));
            total.* += 1;
            return true;
        }
    };
    var total: usize = 0;
    _ = try scanRefs(store, root, range, &total, Counter.add);
    return total;
}

fn scanRefs(
    store: *Store,
    root: ?Hash,
    range: Range,
    context: ?*anyopaque,
    visitor: Visitor,
) Error!bool {
    const hash = root orelse return true;
    const leased = try store.lease(hash);
    defer leased.release(store.allocator);
    const page = try Page.parse(leased.view);
    const start = if (range.start) |key| try page.lowerBound(store, key) else 0;
    if (range.reverse) {
        var last = page.count;
        if (range.end) |key| {
            last = try page.lowerBound(store, key);
            if (page.kind == .branch and last < page.count) last += 1;
        }
        while (last > start) {
            last -= 1;
            const entry = try page.entry(last);
            const more = if (page.kind == .branch)
                try scanRefs(store, try address(entry.value), range, context, visitor)
            else
                try visitor(context, entry.key, entry.value);
            if (!more) return false;
        }
        return true;
    }
    for (start..page.count) |index| {
        const entry = try page.entry(index);
        if (page.kind == .branch) {
            if (!try scanRefs(store, try address(entry.value), range, context, visitor)) return false;
            if (range.end) |key| {
                if (try compare(store, entry.key, key) != .lt) break;
            }
        } else {
            if (range.end) |key| {
                if (try compare(store, entry.key, key) != .lt) break;
            }
            if (!try visitor(context, entry.key, entry.value)) return false;
        }
    }
    return true;
}

pub const Write = struct {
    key: []const u8,
    value: ?[]const u8,
};

const Edit = struct {
    raw_key: []const u8,
    entry: ?Entry,
};

/// Applies sorted, unique writes and deletions. A touched page is merged and emitted once
/// for the entire batch. Child roots outside the write set are reused.
pub fn setBatch(
    store: *Store,
    temp: Allocator,
    root: ?Hash,
    writes: []const Write,
) Error!?Hash {
    if (writes.len == 0) return root;
    const edits = try temp.alloc(Edit, writes.len);
    for (writes, 0..) |write, index| {
        if (index != 0 and std.mem.order(u8, writes[index - 1].key, write.key) != .lt) return error.BadFormat;
        edits[index] = .{ .raw_key = write.key, .entry = null };
        if (write.value) |value| {
            if (value.len > 1025) return error.BlockTooLarge;
            edits[index].entry = .{ .key = try store.putRef(temp, write.key, 256), .value = value };
        }
    }
    var level = if (root) |hash|
        try mergeBatch(store, temp, try Page.load(store, hash), edits)
    else
        try mergeLeaf(store, temp, null, edits);
    while (level.len > 1) {
        const entries = try temp.alloc(Entry, level.len);
        for (entries, level) |*entry, child| entry.* = try child.entry(temp);
        level = try writePages(store, temp, .branch, entries);
    }
    if (level.len == 0) return null;
    var new_root = level[0].hash;
    while (true) {
        const page = try Page.load(store, new_root);
        if (page.kind == .leaf or page.count != 1) return new_root;
        new_root = try address((try page.entry(0)).value);
    }
}

fn writePages(store: *Store, temp: Allocator, kind: blocks.Kind, entries: []const Entry) Error![]const Child {
    var children: std.ArrayList(Child) = .empty;
    var start: usize = 0;
    var size: usize = count_size;
    for (entries, 0..) |entry, i| {
        if (size + entry.size() > page_limit) {
            if (start == i) return error.BlockTooLarge;
            try children.append(temp, try writePage(store, kind, entries[start..i]));
            start = i;
            size = count_size;
        }
        size += entry.size();
    }
    if (start < entries.len) try children.append(temp, try writePage(store, kind, entries[start..]));
    return children.items;
}

fn mergeLeaf(store: *Store, temp: Allocator, page: ?Page, edits: []const Edit) Error![]const Child {
    const count = if (page) |leaf| leaf.count else 0;
    var entries: std.ArrayList(Entry) = try .initCapacity(temp, count + edits.len);
    var write_index: usize = 0;
    for (0..count) |index| {
        const old = try page.?.entry(index);
        var replaced = false;
        while (write_index < edits.len) {
            const edit = edits[write_index];
            const order = try compare(store, old.key, edit.raw_key);
            if (order == .lt) break;
            if (edit.entry) |entry| entries.appendAssumeCapacity(entry);
            write_index += 1;
            if (order == .eq) {
                replaced = true;
                break;
            }
        }
        if (!replaced) entries.appendAssumeCapacity(old);
    }
    for (edits[write_index..]) |edit| {
        if (edit.entry) |entry| entries.appendAssumeCapacity(entry);
    }
    return writePages(store, temp, .leaf, entries.items);
}

fn endOfChild(store: *Store, edits: []const Edit, max_key: []const u8) Error!usize {
    var first: usize = 0;
    var end = edits.len;
    while (first < end) {
        const middle = first + (end - first) / 2;
        if (try compare(store, max_key, edits[middle].raw_key) == .lt) {
            end = middle;
        } else {
            first = middle + 1;
        }
    }
    return first;
}

fn mergeBatch(store: *Store, temp: Allocator, page: Page, edits: []const Edit) Error![]const Child {
    if (page.kind == .leaf) return mergeLeaf(store, temp, page, edits);

    var entries: std.ArrayList(Entry) = .empty;
    var start: usize = 0;
    for (0..page.count) |index| {
        const old = try page.entry(index);
        const end = if (index == page.count - 1) edits.len else start + try endOfChild(store, edits[start..], old.key);
        if (start == end) {
            try entries.append(temp, old);
        } else {
            const child = try Page.load(store, try address(old.value));
            const updated = try mergeBatch(store, temp, child, edits[start..end]);
            for (updated) |replacement| try entries.append(temp, try replacement.entry(temp));
        }
        start = end;
    }
    return writePages(store, temp, .branch, entries.items);
}

/// Visit one level only, without loading any descendant blocks. Returns
/// false for an indivisible data leaf. In a column directory the leaf
/// entries point to independent groups and can be split one step further.
pub fn splitPage(store: *Store, root: Hash, range: Range, column_directory: bool, context: ?*anyopaque, visitor: *const fn (?*anyopaque, Hash, ?u64) Error!void) Error!bool {
    const page_ref = try store.lease(root);
    defer page_ref.release(store.allocator);
    const page = try Page.parse(page_ref.view);
    if (page.kind == .leaf and !column_directory) return false;
    const start = if (range.start) |key| try page.lowerBound(store, key) else 0;
    for (start..page.count) |i| {
        const entry = try page.entry(i);
        const at_end = if (range.end) |end| try compare(store, entry.key, end) != .lt else false;
        if (page.kind == .leaf) {
            if (at_end) break;
            const key = try store.readRef(store.allocator, entry.key);
            defer if (entry.key[0] == 1) store.allocator.free(key);
            if (key.len != 8) return error.BadFormat;
            try visitor(context, try address(entry.value), std.mem.readInt(u64, key[0..8], .big));
        } else {
            try visitor(context, try address(entry.value), null);
            if (at_end) break;
        }
    }
    return true;
}

test "split treats a row leaf as indivisible and column refs as separate assignments" {
    const t = std.testing;
    var store = Store.init(t.allocator);
    defer store.deinit();
    const dir = @import("directory.zig");
    const key = dir.keyFor(7);
    const hash: Hash = @splat(8);
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const root = (try set(&store, arena.allocator(), null, &key, &hash)).?;
    const Sink = struct {
        fn accept(ctx: ?*anyopaque, ref: Hash, id: ?u64) Error!void {
            const seen: *usize = @ptrCast(@alignCast(ctx.?));
            if (id != 7 or ref[0] != 8) return error.BadFormat;
            seen.* += 1;
        }
    };
    var seen: usize = 0;
    try t.expect(!try splitPage(&store, root, .{}, false, &seen, Sink.accept));
    try t.expect(try splitPage(&store, root, .{ .end = &key }, true, &seen, Sink.accept));
    try t.expectEqual(0, seen);
    try t.expect(try splitPage(&store, root, .{ .start = &key }, true, &seen, Sink.accept));
    try t.expectEqual(1, seen);
}

pub fn leafWeight(store: *Store, root: Hash) Error!usize {
    const lease = try store.lease(root);
    defer lease.release(store.allocator);
    const page = try Page.parse(lease.view);
    if (page.kind != .leaf) return error.BadFormat;
    return page.count;
}
