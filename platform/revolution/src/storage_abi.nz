pub const block_size: usize = 4096;
pub const storage_magic: u32 = 0x524f_5453; // "STOR"
pub const buddy_system_magic: u32 = 0x5944_5542; // "BUDY"
const ipc = @import("ipc_abi");

pub const BuddyBlocksSystemBus = struct {
    magic: u32 = buddy_system_magic,
    acpi_rsdp: u64 = 0,
    router: ipc.RouterBus = .{},
    status: u32 = 0,
    progress: u32 = 0,
    error_code: u32 = 0,
};

pub const StorageBus = struct {
    magic: u32 = storage_magic,
    request_id: u32 = 0,
    completed_id: u32 = 0,
    block_index: u64 = 0,
    request_ready: bool = false,
    status: u8 = 0,
    driver_error: u8 = 0,
    driver_ready: bool = false,
    driver_failed: bool = false,
    bytes_read: u32 = 0,
    data: [block_size]u8 = @splat(0),
};
