const kib: usize = 1024;
const mib: usize = 1024 * kib;
pub const max_frame_size = 8 * kib + 64;
pub const ring_capacity = 256;
pub const tcp_message_data_size = 1460;
pub const max_connections = 8;
pub const max_send_size = 1 * mib;
pub const TcpStatus = enum(u32) { ok, invalid_connection, busy, reset, timeout, invalid_request };
const ipc = @import("ipc_abi");

pub const Frame = struct {
    length: u16 = 0,
    bytes: [max_frame_size]u8 = @splat(0),
};

/// Single-producer/single-consumer queue. Driver and application are stepped
/// cooperatively by one Microcore, so ownership changes at each call boundary.
pub const FrameRing = struct {
    head: u32 = 0,
    tail: u32 = 0,
    frames: [ring_capacity]Frame = @splat(.{}),

    pub fn push(self: *FrameRing, bytes: []const u8) bool {
        if (bytes.len > max_frame_size) return false;
        const next = (self.tail + 1) % ring_capacity;
        if (next == self.head) return false;
        const frame = &self.frames[self.tail];
        @memcpy(frame.bytes[0..bytes.len], bytes);
        frame.length = @intCast(bytes.len);
        self.tail = next;
        return true;
    }

    pub fn pop(self: *FrameRing) ?[]const u8 {
        if (self.head == self.tail) return null;
        const frame = &self.frames[self.head];
        const bytes = frame.bytes[0..frame.length];
        self.head = (self.head + 1) % ring_capacity;
        return bytes;
    }
};

// MACs in this range select the three-guest UDP test.
pub const mesh_mac_prefix = [5]u8{ 0x52, 0x54, 0x00, 0x44, 0x54 };
pub const mesh_nodes = 3;

pub fn meshNode(mac: [6]u8) ?u8 {
    const id = mac[5];
    if (id == 0 or id > mesh_nodes) return null;
    for (mesh_mac_prefix, mac[0..5]) |expected, actual| {
        if (expected != actual) return null;
    }
    return id;
}

pub const NetworkBus = struct {
    rx: FrameRing = .{},
    tx: FrameRing = .{},
    local_mac: [6]u8 = @splat(0),
    link_ready: bool = false,
    driver_failed: bool = false,
    driver_error: u32 = 0,
    driver_value: u32 = 0,
    clock_ticks: u64 = 0,
    ticks_per_second: u64 = 0,
    received: u32 = 0,
    arp_replies: u32 = 0,
    echoed: u32 = 0,
    transmitted: u32 = 0,
    dropped: u32 = 0,
    router: ipc.RouterBus = .{},
    tcp_state: u32 = 0,
    tcp_bytes_received: u32 = 0,
    tcp_bytes_sent: u32 = 0,
    app_status: u32 = 0,
    mesh_replies: u8 = 0,
    acpi_rsdp: u64 = 0,
    eni: bool = false,
};
