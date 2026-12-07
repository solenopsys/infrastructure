//! Block parsing, construction, and store adapters.

const std = @import("std");
const format = @import("format.zig");

pub const edge_bytes = format.edge_bytes;
pub const max_block_code = format.max_block_code;

pub const Edge = format.Edge;
pub const Header = format.Header;
pub const Reference = format.Reference;
pub const NodeRef = format.NodeRef;
pub const BodyFormat = format.BodyFormat;

fn readEdge(bytes: []const u8) !Edge {
    if (bytes.len < edge_bytes) return error.InvalidEdge;
    var edge: Edge = undefined;
    edge.value = std.mem.readInt(u64, bytes[0..8], .little);
    @memcpy(edge.hash[0..], bytes[8..40]);
    return edge;
}

fn writeEdge(bytes: []u8, edge: Edge) void {
    std.debug.assert(bytes.len >= edge_bytes);
    std.mem.writeInt(u64, bytes[0..8], edge.value, .little);
    @memcpy(bytes[8..40], edge.hash[0..]);
}

pub const Block = struct {
    bytes: []const u8,
    header: Header,

    pub fn parse(bytes: []const u8) !Block {
        if (bytes.len < edge_bytes) return error.BlockTooSmall;
        const header = try Header.decodeValue(std.mem.readInt(u64, bytes[0..8], .little));
        const code = try header.blockCode();
        const physical = format.physicalSizeForCode(code);
        if (bytes.len != physical) return error.InvalidPhysicalSize;
        if (header.edge_count == 0) return error.InvalidEdgeCount;
        const edge_count: usize = header.edge_count;
        const edges = std.math.mul(usize, edge_count, edge_bytes) catch return error.InvalidBlockSize;
        const used = std.math.add(usize, edges, header.data_size) catch return error.InvalidBlockSize;
        if (used > physical) return error.BlockOverflow;
        for (bytes[used..]) |byte| if (byte != 0) return error.InvalidPadding;
        return .{ .bytes = bytes, .header = header };
    }

    pub fn edge(self: Block, index: usize) !Edge {
        if (index >= self.header.edge_count) return error.EdgeOutOfRange;
        return readEdge(self.bytes[index * edge_bytes ..][0..edge_bytes]);
    }

    pub fn reference(self: Block, index: usize) !Reference {
        if (index == 0) return error.HeaderIsNotReference;
        const item = try self.edge(index);
        return Reference.decodeValue(item.value);
    }

    pub fn schemaHash(self: Block) [32]u8 {
        var hash: [32]u8 = undefined;
        @memcpy(hash[0..], self.bytes[8..40]);
        return hash;
    }

    pub fn data(self: Block) []const u8 {
        const offset = @as(usize, self.header.edge_count) * edge_bytes;
        return self.bytes[offset .. offset + self.header.data_size];
    }
};

pub const BlockSink = struct {
    context: *anyopaque,
    put_fn: *const fn (*anyopaque, []const u8) anyerror![32]u8,

    pub fn put(self: BlockSink, bytes: []const u8) ![32]u8 {
        return self.put_fn(self.context, bytes);
    }
};

/// Adapts any store with `put([]const u8) ![32]u8` (BuddyBlocks or Ptah).
pub fn sinkFor(store: anytype) BlockSink {
    const T = @TypeOf(store);
    const P = switch (@typeInfo(T)) {
        .pointer => T,
        else => *T,
    };
    return .{
        .context = @ptrCast(@constCast(store)),
        .put_fn = struct {
            fn put(context: *anyopaque, bytes: []const u8) anyerror![32]u8 {
                const typed: P = @ptrCast(@alignCast(context));
                return typed.put(bytes);
            }
        }.put,
    };
}

pub const BlockSource = struct {
    context: *anyopaque,
    get_fn: *const fn (*anyopaque, std.mem.Allocator, [32]u8) anyerror!?[]u8,

    pub fn get(self: BlockSource, allocator: std.mem.Allocator, hash: [32]u8) !?[]u8 {
        return self.get_fn(self.context, allocator, hash);
    }
};

pub const Builder = struct {
    allocator: std.mem.Allocator,
    block_code: u4 = 0,
    body_format: BodyFormat = .raw,
    schema_hash: [32]u8 = @splat(0),
    data: []const u8 = &.{},
    references: std.ArrayList(Reference) = .empty,
    reference_hashes: std.ArrayList([32]u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) Builder {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Builder) void {
        self.references.deinit(self.allocator);
        self.reference_hashes.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addTarget(self: *Builder, relation: u16, argument: u32, target: NodeRef) !void {
        try self.references.append(self.allocator, .{
            .relation = relation,
            .argument = argument,
            .body_format = target.body_format,
            .flags = target.block_code,
        });
        try self.reference_hashes.append(self.allocator, target.hash);
    }

    pub fn build(self: *const Builder) ![]u8 {
        if (self.references.items.len != self.reference_hashes.items.len) return error.InvalidBuilder;
        const edge_count = self.references.items.len + 1;
        if (edge_count > std.math.maxInt(u16)) return error.TooManyEdges;
        if (self.data.len > std.math.maxInt(u32)) return error.DataTooLarge;
        if (self.block_code > max_block_code) return error.InvalidBlockCode;
        const physical = format.physicalSizeForCode(self.block_code);
        const edges = std.math.mul(usize, edge_count, edge_bytes) catch return error.BlockOverflow;
        const used = std.math.add(usize, edges, self.data.len) catch return error.BlockOverflow;
        if (used > physical) return error.BlockOverflow;

        const bytes = try self.allocator.alloc(u8, physical);
        errdefer self.allocator.free(bytes);
        @memset(bytes, 0);
        const header = Header{
            .edge_count = @intCast(edge_count),
            .data_size = @intCast(self.data.len),
            .body_format = self.body_format,
            .flags = @intCast(self.block_code),
        };
        writeEdge(bytes[0..edge_bytes], .{ .value = header.encodeValue(), .hash = self.schema_hash });
        for (self.references.items, self.reference_hashes.items, 0..) |reference, hash, index| {
            const offset = (index + 1) * edge_bytes;
            writeEdge(bytes[offset .. offset + edge_bytes], .{ .value = reference.encodeValue(), .hash = hash });
        }
        @memcpy(bytes[edges..used], self.data);
        return bytes;
    }

    pub fn buildWithHash(self: *const Builder) !Built {
        const bytes = try self.build();
        errdefer self.allocator.free(bytes);
        return .{ .bytes = bytes, .hash = format.sha256(bytes) };
    }

    /// Writes the padded block through a sink and returns its address.
    pub fn write(self: *const Builder, sink: BlockSink) !NodeRef {
        const built = try self.buildWithHash();
        defer self.allocator.free(built.bytes);
        const stored = try sink.put(built.bytes);
        if (!std.mem.eql(u8, &stored, &built.hash)) return error.StoreHashMismatch;
        return .{ .hash = built.hash, .body_format = self.body_format, .block_code = self.block_code };
    }
};

pub const Built = struct {
    bytes: []u8,
    hash: [32]u8,
};

test "builder round-trips through Block.parse" {
    const allocator = std.testing.allocator;
    var builder = Builder.init(allocator);
    defer builder.deinit();
    builder.body_format = .json;
    builder.schema_hash = @splat(0xaa);
    builder.data = "{\"hello\":1}";
    var target: [32]u8 = undefined;
    for (&target, 0..) |*byte, index| byte.* = @intCast(index);
    try builder.addTarget(2, 7, .{ .hash = target, .body_format = .json, .block_code = 1 });
    builder.block_code = try format.chooseBlockCode(2, builder.data.len);

    const built = try builder.buildWithHash();
    defer allocator.free(built.bytes);
    const block = try Block.parse(built.bytes);
    try std.testing.expectEqual(@as(u16, 2), block.header.edge_count);
    try std.testing.expectEqual(BodyFormat.json, block.header.body_format);
    try std.testing.expectEqualStrings(builder.data, block.data());
    try std.testing.expectEqualSlices(u8, &builder.schema_hash, &block.schemaHash());
    const reference = try block.reference(1);
    try std.testing.expectEqual(@as(u16, 2), reference.relation);
    try std.testing.expectEqual(@as(u32, 7), reference.argument);
    try std.testing.expectEqualSlices(u8, &target, &(try block.edge(1)).hash);
}

test "Block.parse rejects invalid padding, flags, and sizes" {
    const allocator = std.testing.allocator;
    var builder = Builder.init(allocator);
    defer builder.deinit();
    builder.data = "x";
    builder.block_code = try format.chooseBlockCode(1, builder.data.len);
    const bytes = try builder.build();
    defer allocator.free(bytes);

    var bad_padding = try allocator.dupe(u8, bytes);
    defer allocator.free(bad_padding);
    bad_padding[bad_padding.len - 1] = 1;
    try std.testing.expectError(error.InvalidPadding, Block.parse(bad_padding));

    var bad_flags = try allocator.dupe(u8, bytes);
    defer allocator.free(bad_flags);
    bad_flags[7] = 0x10;
    try std.testing.expectError(error.InvalidBlockFlags, Block.parse(bad_flags));

    try std.testing.expectError(error.InvalidPhysicalSize, Block.parse(bytes[0 .. bytes.len - 1]));
}

test "sinkFor adapts a pointer store and verifies the stored hash" {
    const FakeStore = struct {
        puts: usize = 0,
        fn put(self: *@This(), payload: []const u8) ![32]u8 {
            self.puts += 1;
            return format.sha256(payload);
        }
    };
    var store = FakeStore{};
    var builder = Builder.init(std.testing.allocator);
    defer builder.deinit();
    builder.data = "payload";
    builder.block_code = try format.chooseBlockCode(1, builder.data.len);
    const written = try builder.write(sinkFor(&store));
    try std.testing.expectEqual(@as(usize, 1), store.puts);
    const bytes = try builder.build();
    defer std.testing.allocator.free(bytes);
    const expected = format.sha256(bytes);
    try std.testing.expectEqualSlices(u8, &written.hash, &expected);
}
