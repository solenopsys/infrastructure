/// Program-to-program messaging ABI. Messages carry references to shared data
/// blocks; the router only copies this small descriptor between queues.
pub const ProgramId = u16;
pub const BlockId = u32;
pub const Program = struct {
    pub const tcp: ProgramId = 1;
    pub const http: ProgramId = 2;
    pub const zrun: ProgramId = 3;
    pub const disk: ProgramId = 4;
    pub const buddy: ProgramId = 5;
    pub const buddy_memory: ProgramId = 6;
    pub const sql_client: ProgramId = 7;
    pub const sql_frontend: ProgramId = 8;
    pub const sql_planner: ProgramId = 9;
    pub const sql_vm: ProgramId = 10;
    pub const sql_catalog: ProgramId = 11;
    pub const sql_tree: ProgramId = 12;
    pub const sql_pages: ProgramId = 13;
};

pub const Kind = struct {
    pub const tcp_listen: u16 = 1;
    pub const tcp_send: u16 = 2;
    pub const tcp_close: u16 = 3;
    pub const tcp_recycle: u16 = 4;
    pub const tcp_connected: u16 = 0x101;
    pub const tcp_data: u16 = 0x102;
    pub const tcp_closed: u16 = 0x103;
    pub const tcp_failure: u16 = 0x104;
    pub const tcp_peer_closed: u16 = 0x105;
    pub const tcp_send_complete: u16 = 0x106;
    pub const zrun_execute: u16 = 0x201;
    pub const zrun_complete: u16 = 0x202;
    pub const buddy_allocate: u16 = 0x301;
    pub const buddy_allocated: u16 = 0x302;
    pub const buddy_free: u16 = 0x303;
    pub const buddy_freed: u16 = 0x304;
    pub const buddy_resize: u16 = 0x305;
    pub const buddy_resized: u16 = 0x306;
    /// A shared block holds the 32-byte digest followed by the payload.
    pub const buddy_put: u16 = 0x307;
    pub const buddy_get: u16 = 0x308;
    pub const buddy_complete: u16 = 0x309;
    /// Synchronous trusted Owner channel. Only the page travels as a block.
    pub const buddy_page_get: u16 = 0x30a;
    pub const buddy_page_put: u16 = 0x30b;
    pub const buddy_verified_group: u16 = 0x30c;
    pub const buddy_not_found: u32 = 0x100;
    pub const disk_read: u16 = 0x401;
    pub const disk_write: u16 = 0x402;
    pub const disk_complete: u16 = 0x403;
    /// Persist preceding writes. The request carries no shared block or data.
    pub const disk_flush: u16 = 0x404;
    /// Reply carries the sector count in aux (low) and connection_id (high).
    pub const disk_capacity: u16 = 0x405;
    /// Internal continuation sent by the disk routine to its own mailbox.
    pub const disk_poll: u16 = 0x406;
    pub const sql_frontend_parse: u16 = 0x5001;
    pub const sql_frontend_complete: u16 = 0x5081;
    pub const sql_planner_plan: u16 = 0x5101;
    pub const sql_planner_complete: u16 = 0x5181;
    pub const sql_catalog_lookup: u16 = 0x5201;
    pub const sql_catalog_create: u16 = 0x5202;
    pub const sql_catalog_alter: u16 = 0x5203;
    pub const sql_catalog_drop: u16 = 0x5204;
    pub const sql_catalog_complete: u16 = 0x5281;
    pub const sql_vm_execute: u16 = 0x5301;
    pub const sql_vm_fetch: u16 = 0x5302;
    pub const sql_vm_cancel: u16 = 0x5303;
    pub const sql_vm_complete: u16 = 0x5381;
    pub const sql_tree_cursor_open: u16 = 0x5401;
    pub const sql_tree_seek: u16 = 0x5402;
    pub const sql_tree_scan_batch: u16 = 0x5403;
    pub const sql_tree_insert: u16 = 0x5404;
    pub const sql_tree_replace: u16 = 0x5405;
    pub const sql_tree_delete: u16 = 0x5406;
    pub const sql_tree_complete: u16 = 0x5481;
    pub const sql_pages_acquire: u16 = 0x5501;
    pub const sql_pages_release: u16 = 0x5502;
    pub const sql_pages_mark_dirty: u16 = 0x5503;
    pub const sql_pages_flush: u16 = 0x5504;
    pub const sql_pages_complete: u16 = 0x5581;
    pub const sql_txn_begin: u16 = 0x5601;
    pub const sql_txn_savepoint: u16 = 0x5602;
    pub const sql_txn_commit: u16 = 0x5603;
    pub const sql_txn_rollback: u16 = 0x5604;
    pub const sql_txn_complete: u16 = 0x5681;
};

pub const Status = enum(u32) {
    ok = 0,
    no_address = 1,
    queue_full = 2,
    no_block = 3,
    access_denied = 4,
    out_of_bounds = 5,
};

/// Router rejection is separate from the operation's result status.
pub const delivery_error: u16 = 1;

pub const Message = extern struct {
    source: ProgramId = 0,
    target: ProgramId = 0,
    kind: u16 = 0,
    flags: u16 = 0,
    request_id: u32 = 0,
    connection_id: u32 = 0,
    block_id: BlockId = 0,
    offset: u32 = 0,
    length: u32 = 0,
    status: u32 = 0,
    aux: u32 = 0,
};

comptime {
    if (@sizeOf(Message) != 36 or @offsetOf(Message, "block_id") != 16)
        @compileError("Revolution IPC v1 layout changed");
}
