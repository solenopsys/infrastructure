//! metagraph: Metadata Block format v0.6 and the SCB filesystem schema.

pub const format = @import("format.zig");
pub const block = @import("block.zig");
pub const fs = @import("fs.zig");
pub const schema = @import("schema.zig");

pub const edge_bytes = format.edge_bytes;
pub const min_block_bytes = format.min_block_bytes;
pub const max_block_bytes = format.max_block_bytes;
pub const max_block_code = format.max_block_code;

pub const BodyFormat = format.BodyFormat;
pub const Edge = format.Edge;
pub const Header = format.Header;
pub const Reference = format.Reference;
pub const NodeRef = format.NodeRef;

pub const physicalSizeForCode = format.physicalSizeForCode;
pub const blockCodeForLength = format.blockCodeForLength;
pub const chooseBlockCode = format.chooseBlockCode;
pub const sha256 = format.sha256;
pub const hashHex = format.hashHex;
pub const parseHashHex = format.parseHashHex;

pub const Block = block.Block;
pub const BlockSink = block.BlockSink;
pub const BlockSource = block.BlockSource;
pub const Builder = block.Builder;
pub const Built = block.Built;
pub const sinkFor = block.sinkFor;

pub const Kind = fs.Kind;
pub const Compression = fs.Compression;
pub const Chunk = fs.Chunk;
pub const FsEntry = fs.FsEntry;
pub const FsImage = fs.FsImage;
pub const writeSchema = fs.writeSchema;
pub const writeFsTree = fs.writeFsTree;
pub const fs_relation_directory = fs.fs_relation_directory;
pub const fs_relation_file = fs.fs_relation_file;
pub const fs_relation_chunk = fs.fs_relation_chunk;
pub const fs_schema_json = fs.fs_schema_json;

pub const SchemaSource = schema.Source;
pub const SchemaHashMode = schema.HashMode;
pub const SchemaOptions = schema.Options;
pub const CompiledSchemaBlock = schema.CompiledBlock;
pub const SchemaResult = schema.Result;
pub const compileSchema = schema.compile;
pub const compileSchemaFile = schema.compileFile;
pub const canonicalizeJson = schema.canonicalize;

test "module re-exports the metadata surface" {
    try @import("std").testing.expectEqual(@as(usize, 40), edge_bytes);
    try @import("std").testing.expect(@hasDecl(@This(), "writeFsTree"));
    try @import("std").testing.expect(@hasDecl(@This(), "Block"));
    _ = @import("block.zig");
    _ = @import("fs.zig");
    _ = @import("schema.zig");
}
