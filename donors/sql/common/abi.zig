//! SQL/Microcore boundary ABI draft.
//!
//! This file contains only fixed-width values that may cross an MCB boundary.
//! It must never contain a pointer or an SQLite-internal struct. The outer
//! message and block ownership still come from Microcore's ipc_abi.Message;
//! that envelope carries request_id, kind, block_id, offset and length.
//!
//! AST, plan, schema and page references below are pointer-free wire layouts.
//! They are ABI drafts until the producer/consumer handlers are implemented
//! and versioned against real cross-service requests.

pub const version: u16 = 1;

/// Values go in ipc_abi.Message.kind. These IDs are also assigned in
/// ipc_abi.Kind where a service needs a named router command.
pub const Kind = enum(u16) {
    frontend_parse = 0x5001,
    frontend_complete = 0x5081,
    planner_plan = 0x5101,
    planner_complete = 0x5181,
    catalog_lookup = 0x5201,
    catalog_create = 0x5202,
    catalog_alter = 0x5203,
    catalog_drop = 0x5204,
    catalog_complete = 0x5281,
    vm_execute = 0x5301,
    vm_fetch = 0x5302,
    vm_cancel = 0x5303,
    vm_complete = 0x5381,
    tree_cursor_open = 0x5401,
    tree_seek = 0x5402,
    tree_scan_batch = 0x5403,
    tree_insert = 0x5404,
    tree_replace = 0x5405,
    tree_delete = 0x5406,
    tree_complete = 0x5481,
    pages_acquire = 0x5501,
    pages_release = 0x5502,
    pages_mark_dirty = 0x5503,
    pages_flush = 0x5504,
    pages_complete = 0x5581,
    txn_begin = 0x5601,
    txn_savepoint = 0x5602,
    txn_commit = 0x5603,
    txn_rollback = 0x5604,
    txn_complete = 0x5681,
};

pub const Program = struct {
    pub const client: u16 = 7;
    pub const frontend: u16 = 8;
    pub const planner: u16 = 9;
    pub const vm: u16 = 10;
    pub const catalog: u16 = 11;
    pub const tree: u16 = 12;
    pub const pages: u16 = 13;
};

pub const Status = enum(u32) {
    ok = 0,
    invalid_request = 1,
    invalid_version = 2,
    malformed_block = 3,
    not_found = 4,
    constraint = 5,
    busy = 6,
    no_memory = 7,
    io_error = 8,
    cancelled = 9,
    internal_error = 10,
    output_full = 11,
    invalid_sql = 12,
};

pub const tokenize_magic: u32 = 0x4b4f_5451; // "QTOK" in little-endian memory.

/// Input/output context for the first MCB-compatible SQL tokenizer. The SQL
/// text, NUL padding and TokenRecord array live in the caller-provided block.
pub const TokenizeRequest = extern struct {
    magic: u32 = tokenize_magic,
    sql_offset: u32 = 0,
    sql_length: u32 = 0,
    token_offset: u32 = 0,
    token_capacity: u32 = 0,
    token_count: u32 = 0,
    status: u32 = @backingInt(Status.ok),
};

pub const TokenRecord = extern struct {
    kind: u32 = 0,
    offset: u32 = 0,
    length: u32 = 0,
};

/// Small command payload. Variable-size input/output belongs in a transferred
/// block; use offsets and lengths from the IPC envelope, never process pointers.
pub const Request = extern struct {
    abi_version: u16 = version,
    flags: u16 = 0,
    reserved: u32 = 0,
    session_id: u64 = 0,
    transaction_id: u64 = 0,
    object_id: u64 = 0,
    argument0: u64 = 0,
    argument1: u64 = 0,
};

/// Fixed response header. Result rows/records are returned in a transferred
/// block; this header reports the operation status and the produced range.
pub const Response = extern struct {
    abi_version: u16 = version,
    flags: u16 = 0,
    status: u32 = @backingInt(Status.ok),
    item_count: u32 = 0,
    bytes_used: u32 = 0,
    affected_rows: u64 = 0,
    schema_version: u64 = 0,
};

/// Header for arrays/record batches stored in a transferred block. Payload
/// encoding is selected by payload_kind and remains a separately versioned
/// format; no Zig slice or pointer is part of this ABI.
pub const BatchHeader = extern struct {
    abi_version: u16 = version,
    payload_kind: u16 = 0,
    item_count: u32 = 0,
    payload_bytes: u32 = 0,
    flags: u32 = 0,
};

/// AST node references are array indices inside the same transferred block.
/// `value_offset/length` address bytes in the string arena; there are no
/// process-local pointers or parser-owned SQLite structs in this format.
pub const AstHeader = extern struct {
    magic: u32 = 0x3154_5341, // "AST1"
    abi_version: u16 = version,
    flags: u16 = 0,
    node_count: u32 = 0,
    root_index: u32 = 0,
    node_offset: u32 = 0,
    string_offset: u32 = 0,
    string_length: u32 = 0,
};

pub const AstNodeKind = enum(u16) {
    statement = 1,
    select = 2,
    insert = 3,
    update = 4,
    delete = 5,
    create_table = 6,
    column = 7,
    identifier = 8,
    integer = 9,
    real = 10,
    text = 11,
    null_value = 12,
    unary = 13,
    binary = 14,
    function = 15,
    result_column = 16,
    from = 17,
    predicate = 18,
};

pub const AstNode = extern struct {
    kind: u16 = 0,
    flags: u16 = 0,
    parent: u32 = no_index,
    first_child: u32 = no_index,
    next_sibling: u32 = no_index,
    value_offset: u32 = 0,
    value_length: u32 = 0,
    auxiliary: u32 = 0,
    integer_value: i64 = 0,
};

pub const PlanHeader = extern struct {
    magic: u32 = 0x314e_4c50, // "PLN1"
    abi_version: u16 = version,
    flags: u16 = 0,
    instruction_count: u32 = 0,
    instruction_offset: u32 = 0,
    constant_offset: u32 = 0,
    constant_length: u32 = 0,
    result_columns: u32 = 0,
};

pub const PlanOpcode = enum(u16) {
    no_op = 0,
    open_table = 1,
    scan_next = 2,
    seek = 3,
    load_column = 4,
    load_constant = 5,
    add = 6,
    subtract = 7,
    multiply = 8,
    divide = 9,
    compare = 10,
    jump = 11,
    jump_if_false = 12,
    emit_row = 13,
    insert = 14,
    update = 15,
    delete = 16,
    halt = 17,
};

pub const PlanInstruction = extern struct {
    opcode: u16 = 0,
    flags: u16 = 0,
    destination: u32 = 0,
    operand_a: u32 = 0,
    operand_b: u32 = 0,
    argument: u64 = 0,
};

pub const SchemaTable = extern struct {
    table_id: u64 = 0,
    name_offset: u32 = 0,
    name_length: u16 = 0,
    column_count: u16 = 0,
    column_offset: u32 = 0,
    flags: u32 = 0,
};

pub const SchemaColumn = extern struct {
    column_id: u32 = 0,
    name_offset: u32 = 0,
    name_length: u16 = 0,
    type_id: u16 = 0,
    flags: u32 = 0,
    reserved: u32 = 0,
};

pub const PageRef = extern struct {
    file_id: u32 = 0,
    flags: u32 = 0,
    page_number: u64 = 0,
    lease_id: u64 = 0,
    block_id: u32 = 0,
    status: u32 = 0,
};

pub const page_size: u32 = 4096;
pub const page_data_flag: u16 = 1;
pub const page_command_magic: u32 = 0x3147_5053; // "SPG1"

/// Control block for sql-pages. Acquire fills data_block_id, lease_id and
/// status; the 4 KiB page is returned separately as a transferred block.
/// mark_dirty/release put the lease token in Message.connection_id (high 32
/// bits) and Message.aux (low 32 bits), and transfer the data block back.
pub const PageCommand = extern struct {
    magic: u32 = page_command_magic,
    abi_version: u16 = version,
    flags: u16 = 0,
    file_id: u32 = 0,
    reserved: u32 = 0,
    page_number: u64 = 0,
    lease_id: u64 = 0,
    data_block_id: u32 = 0,
    status: u32 = @backingInt(Status.ok),
};

pub const no_index: u32 = 0xffff_ffff;

comptime {
    if (@sizeOf(Request) != 48) @compileError("SQL Request ABI size changed");
    if (@sizeOf(Response) != 32) @compileError("SQL Response ABI size changed");
    if (@sizeOf(BatchHeader) != 16) @compileError("SQL BatchHeader ABI size changed");
    if (@sizeOf(TokenizeRequest) != 28) @compileError("SQL TokenizeRequest ABI size changed");
    if (@sizeOf(TokenRecord) != 12) @compileError("SQL TokenRecord ABI size changed");
    if (@sizeOf(AstHeader) != 28) @compileError("SQL AstHeader ABI size changed");
    if (@sizeOf(AstNode) != 40) @compileError("SQL AstNode ABI size changed");
    if (@sizeOf(PlanHeader) != 28) @compileError("SQL PlanHeader ABI size changed");
    if (@sizeOf(PlanInstruction) != 24) @compileError("SQL PlanInstruction ABI size changed");
    if (@sizeOf(SchemaTable) != 24) @compileError("SQL SchemaTable ABI size changed");
    if (@sizeOf(SchemaColumn) != 20) @compileError("SQL SchemaColumn ABI size changed");
    if (@sizeOf(PageRef) != 32) @compileError("SQL PageRef ABI size changed");
    if (@sizeOf(PageCommand) != 40) @compileError("SQL PageCommand ABI size changed");
}
