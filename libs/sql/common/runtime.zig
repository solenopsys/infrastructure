//! Current Microcore cooperative runtime envelope for SQL services.
//!
//! The supervisor currently invokes MCBs against a shared system bus. SQL
//! service state still belongs in each program's private context; only RouterBus
//! and explicitly transferred blocks are shared. This wrapper is a transition
//! ABI until the process/MMU launcher supplies the router as a capability.

const ipc = @import("ipc_abi");
const sql = @import("sql_abi");
const storage = @import("storage_abi");

/// SQL shares the existing system router used by buddy-memory and virtio-blk.
/// SQL does not create a parallel block allocator or disk transport.
pub const magic: u32 = storage.buddy_system_magic;
pub const Bus = storage.BuddyBlocksSystemBus;

comptime {
    if (ipc.Program.sql_client != sql.Program.client or
        ipc.Program.sql_frontend != sql.Program.frontend or
        ipc.Program.sql_planner != sql.Program.planner or
        ipc.Program.sql_vm != sql.Program.vm or
        ipc.Program.sql_catalog != sql.Program.catalog or
        ipc.Program.sql_tree != sql.Program.tree or
        ipc.Program.sql_pages != sql.Program.pages)
    {
        @compileError("SQL ProgramId values diverged from the shared SQL ABI");
    }
    if (ipc.Kind.sql_frontend_parse != @backingInt(sql.Kind.frontend_parse) or
        ipc.Kind.sql_frontend_complete != @backingInt(sql.Kind.frontend_complete) or
        ipc.Kind.sql_planner_plan != @backingInt(sql.Kind.planner_plan) or
        ipc.Kind.sql_planner_complete != @backingInt(sql.Kind.planner_complete) or
        ipc.Kind.sql_catalog_lookup != @backingInt(sql.Kind.catalog_lookup) or
        ipc.Kind.sql_catalog_create != @backingInt(sql.Kind.catalog_create) or
        ipc.Kind.sql_catalog_alter != @backingInt(sql.Kind.catalog_alter) or
        ipc.Kind.sql_catalog_drop != @backingInt(sql.Kind.catalog_drop) or
        ipc.Kind.sql_catalog_complete != @backingInt(sql.Kind.catalog_complete) or
        ipc.Kind.sql_vm_execute != @backingInt(sql.Kind.vm_execute) or
        ipc.Kind.sql_vm_fetch != @backingInt(sql.Kind.vm_fetch) or
        ipc.Kind.sql_vm_cancel != @backingInt(sql.Kind.vm_cancel) or
        ipc.Kind.sql_vm_complete != @backingInt(sql.Kind.vm_complete) or
        ipc.Kind.sql_tree_cursor_open != @backingInt(sql.Kind.tree_cursor_open) or
        ipc.Kind.sql_tree_seek != @backingInt(sql.Kind.tree_seek) or
        ipc.Kind.sql_tree_scan_batch != @backingInt(sql.Kind.tree_scan_batch) or
        ipc.Kind.sql_tree_insert != @backingInt(sql.Kind.tree_insert) or
        ipc.Kind.sql_tree_replace != @backingInt(sql.Kind.tree_replace) or
        ipc.Kind.sql_tree_delete != @backingInt(sql.Kind.tree_delete) or
        ipc.Kind.sql_tree_complete != @backingInt(sql.Kind.tree_complete) or
        ipc.Kind.sql_pages_acquire != @backingInt(sql.Kind.pages_acquire) or
        ipc.Kind.sql_pages_release != @backingInt(sql.Kind.pages_release) or
        ipc.Kind.sql_pages_mark_dirty != @backingInt(sql.Kind.pages_mark_dirty) or
        ipc.Kind.sql_pages_flush != @backingInt(sql.Kind.pages_flush) or
        ipc.Kind.sql_pages_complete != @backingInt(sql.Kind.pages_complete) or
        ipc.Kind.sql_txn_begin != @backingInt(sql.Kind.txn_begin) or
        ipc.Kind.sql_txn_savepoint != @backingInt(sql.Kind.txn_savepoint) or
        ipc.Kind.sql_txn_commit != @backingInt(sql.Kind.txn_commit) or
        ipc.Kind.sql_txn_rollback != @backingInt(sql.Kind.txn_rollback) or
        ipc.Kind.sql_txn_complete != @backingInt(sql.Kind.txn_complete))
    {
        @compileError("SQL Message.kind values diverged from the shared SQL ABI");
    }
}
