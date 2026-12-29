//! metagraph-schema: compile dev schemas, store the blocks in Ptah, and print
//! one hash per compiled schema.

const std = @import("std");
const metagraph = @import("metagraph");
const ipc = @import("block_ipc");

extern "c" fn write(fd: c_int, buffer: [*]const u8, count: usize) isize;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, allocator);
    defer args.deinit();
    _ = args.next();
    const schema_path = args.next() orelse return usage();
    if (args.next() != null) return usage();

    const socket_path = init.minimal.environ.getPosix("PTAH_BLOCK_SOCKET") orelse "/run/ptah/blocks.sock";
    const meta_schema_hash = if (init.minimal.environ.getPosix("METAGRAPH_META_SCHEMA_HASH")) |text|
        try metagraph.parseHashHex(text)
    else
        @as([32]u8, @splat(0));

    var result = try metagraph.compileSchemaFile(allocator, init.io, schema_path, .{
        .meta_schema_hash = meta_schema_hash,
        .hash_mode = .physical,
    });
    defer result.deinit();

    for (result.blocks) |block| {
        const reply = try ipc.request(allocator, socket_path, .put, block.padded);
        defer allocator.free(reply.body);
        if (reply.status != .ok) return error.PtahBlockWriteFailed;
        if (reply.body.len != 32) return error.InvalidPtahBlockHash;
        const stored_hash: [32]u8 = reply.body[0..32].*;
        if (!std.mem.eql(u8, &stored_hash, &block.physical_hash)) return error.PtahBlockHashMismatch;
    }

    const SchemaHash = struct { name: []const u8, hash: []const u8 };
    var schemas: std.ArrayList(SchemaHash) = .empty;
    defer {
        for (schemas.items) |item| allocator.free(item.hash);
        schemas.deinit(allocator);
    }
    for (result.blocks) |block| {
        try schemas.append(allocator, .{
            .name = block.name,
            .hash = try metagraph.hashHex(allocator, block.hash),
        });
    }
    const json = try std.json.Stringify.valueAlloc(allocator, .{ .schemas = schemas.items }, .{});
    defer allocator.free(json);
    try writeStdout(json);
    try writeStdout("\n");
}

fn usage() error{InvalidArguments} {
    std.debug.print("Usage: metagraph-schema <schema.json>\n", .{});
    return error.InvalidArguments;
}

fn writeStdout(bytes: []const u8) !void {
    var offset: usize = 0;
    while (offset < bytes.len) {
        const count = write(1, bytes.ptr + offset, bytes.len - offset);
        if (count <= 0) return error.StdoutWriteFailed;
        offset += @intCast(count);
    }
}
