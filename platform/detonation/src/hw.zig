//! The node's built-in Hello World artifact.
const std = @import("std");
const blocks = @import("block-store");
const BlockStore = @import("revolution-abi").storage.BlockStore;

pub const html = @embedFile("hw.html");
const block: blocks.Block = html.* ++ @as([blocks.block_size - html.len]u8, @splat(0));

pub fn install(store: BlockStore) !void {
    try store.put(store.context, blocks.digest(&block), &block);
}

pub fn read(store: BlockStore, stored: *blocks.Block) !usize {
    try store.get(store.context, blocks.digest(&block), stored);
    return html.len;
}

pub fn write(store: BlockStore, writer: *std.Io.Writer) !void {
    var stored: blocks.Block = undefined;
    const length = try read(store, &stored);
    const hash = blocks.digest(&stored);
    const hex = std.fmt.bytesToHex(hash, .lower);
    const encoder = std.base64.standard.Encoder;
    var encoded: [encoder.calcSize(blocks.block_size)]u8 = undefined;
    try std.json.Stringify.value(.{
        .hash = hex[0..],
        .content_type = "text/html; charset=utf-8",
        .length = length,
        .data = encoder.encode(&encoded, &stored),
    }, .{}, writer);
}
