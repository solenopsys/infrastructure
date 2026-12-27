const net = @import("net_abi");
const rt = @import("rutineset");

pub const endpoint: rt.Endpoint = 42;
pub const tick: u16 = 0x7400;
pub const State = struct {
    bus: *net.NetworkBus,
    data: [4096]u8,
    length: usize,
};
