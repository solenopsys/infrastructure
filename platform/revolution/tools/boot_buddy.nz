const std = @import("std");
const format = @import("buddy_format");

/// The boot path only needs immutable, content-addressed reads.
pub fn Reader(comptime Source: type) type {
    return struct {
        source: Source,
        header: format.ContainerHeader,

        const Self = @This();

        pub fn open(source: Source) !Self {
            var header: format.ContainerHeader = undefined;
            try source.readAt(0, std.mem.asBytes(&header));
            if (!std.mem.eql(u8, &header.magic_bytes, format.magic) or
                header.version != format.format_version or header.header_bytes != @sizeOf(format.ContainerHeader) or
                header.managed_bytes < format.macro_size or header.managed_bytes % format.macro_size != 0)
                return error.InvalidBuddyHeader;
            return .{ .source = source, .header = header };
        }

        pub fn get(self: Self, digest: [32]u8, buffer: []u8) ![]u8 {
            var raw = self.header.root_ref;
            // A binary SHA-256 trie can test at most 256 bits before reaching a leaf.
            for (0..257) |_| {
                const ref = format.NodeRef.fromRaw(raw);
                if (ref.page == 0 or ref.reserved != 0) return error.InvalidBuddyReference;
                if (ref.pageKind() == .leaf) {
                    var page: format.LeafPage = undefined;
                    try self.read(ref.pageOffset(), std.mem.asBytes(&page));
                    if (page.header.kind != @backingInt(format.PageKind.leaf) or ref.slot >= page.data.len)
                        return error.InvalidBuddyLeaf;
                    const data = format.DataRef.fromRaw(page.data[ref.slot]);
                    const size: usize = @intCast(try format.classSize(data.size_class));
                    if (data.page == 0 or data.flags != 0 or page.payload_len[ref.slot] != size or size > buffer.len)
                        return error.InvalidBuddyPayload;
                    const block = buffer[0..size];
                    try self.read(data.offset(), block);
                    if (!std.mem.eql(u8, &format.hash(block), &digest)) return error.BuddyHashMismatch;
                    return block;
                }

                var page: format.BranchPage = undefined;
                try self.read(ref.pageOffset(), std.mem.asBytes(&page));
                if (page.header.kind != @backingInt(format.PageKind.branch) or ref.slot >= page.child0.len)
                    return error.InvalidBuddyBranch;
                raw = if (format.bitAt(digest, page.bit_index[ref.slot]) == 0)
                    page.child0[ref.slot]
                else
                    page.child1[ref.slot];
            }
            return error.InvalidBuddyTree;
        }

        fn read(self: Self, offset: u64, target: []u8) !void {
            if (offset > self.header.managed_bytes or target.len > self.header.managed_bytes - offset)
                return error.InvalidBuddyRange;
            try self.source.readAt(offset, target);
        }
    };
}
