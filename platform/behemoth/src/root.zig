const blocks = @import("storage/blocks.zig");
const entity = @import("entities/entity.zig");
const schema = @import("entities/schema.zig");
const tree = @import("storage/tree.zig");

pub const Error = @import("errors.zig").Error;
pub const Hash = blocks.Hash;
pub const Store = blocks.Store;
pub const BlockBacking = blocks.Backing;
pub const BlockKind = blocks.Kind;
pub const min_block_size = blocks.min_size;
pub const max_block_size = blocks.max_size;

pub const Table = @import("table/table.zig").Table;
pub const IndexedTable = @import("table/indexed.zig").IndexedTable;
pub const Report = @import("query/report.zig").Report;
pub const GroupQuery = @import("query/group.zig");
pub const JoinQuery = @import("query/join.zig");
pub const KV = @import("kv/kv.zig").KV;
pub const Expiring = @import("kv/expiring.zig");
pub const ChunkFiles = @import("kv/files.zig");
pub const Catalog = @import("catalog/catalog.zig").Catalog;
pub const Archive = @import("catalog/archive.zig").Archive;
pub const CatalogHead = @import("catalog/catalog.zig").Head;
pub const CatalogTransaction = @import("catalog/catalog.zig").Transaction;
pub const CatalogView = @import("catalog/catalog.zig").View;
pub const Scope = @import("catalog/catalog.zig").Scope;
pub const SecondaryIndex = @import("catalog/index.zig");
pub const Orders = @import("workloads/orders.zig");
pub const Registry = @import("workloads/registry.zig");
pub const KeyTuple = @import("storage/tuple.zig");
pub const Entity = entity.Entity;
pub const Row = entity.Row;
pub const Definition = entity.Definition;
pub const Representation = entity.Representation;
pub const Type = schema.Type;
pub const Value = schema.Value;
pub const Field = schema.Field;
pub const KeyRange = tree.Range;
pub const RowRange = entity.RowRange;
pub const KvVisitor = tree.Visitor;
pub const RowVisitor = entity.RowVisitor;

test {
    _ = Report;
    _ = @import("tests/analytics.zig");
    _ = @import("tests/reports.zig");
    _ = @import("tests/blocks.zig");
    _ = @import("tests/entities.zig");
    _ = @import("tests/catalog.zig");
    _ = @import("tests/kv.zig");
    _ = @import("tests/table.zig");
    _ = @import("tests/records.zig");
}
