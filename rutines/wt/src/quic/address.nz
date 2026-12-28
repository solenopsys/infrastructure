const std = @import("std");
const builtin = @import("builtin");

/// Address storage used by the protocol. The native I/O ABI exchanges IP
/// octets and a port; it does not exchange host socket structures.
pub const layout = if (builtin.os.tag == .freestanding) struct {
    pub const AF = struct {
        pub const INET = 2;
        pub const INET6 = 10;
    };
    pub const socklen_t = u32;
    pub const sockaddr = extern struct {
        family: u16,
        data: [14]u8,

        pub const storage = extern struct {
            family: u16 align(8),
            bytes: [126]u8,
            comptime {
                std.debug.assert(@sizeOf(@This()) == 128);
            }
        };
        pub const in = extern struct {
            family: u16 = AF.INET,
            port: u16,
            addr: u32,
            padding: [8]u8 = @splat(0),
        };
        pub const in6 = extern struct {
            family: u16 = AF.INET6,
            port: u16,
            flowinfo: u32 = 0,
            addr: [16]u8,
            scope_id: u32 = 0,
        };
    };
} else std.posix;

pub fn ipv4(ip: [4]u8, port: u16) layout.sockaddr.storage {
    const address: layout.sockaddr.in = .{
        .port = std.mem.nativeToBig(u16, port),
        .addr = @bitCast(ip),
    };
    var result = std.mem.zeroes(layout.sockaddr.storage);
    const bytes = std.mem.asBytes(&address);
    @memcpy(std.mem.asBytes(&result)[0..bytes.len], bytes);
    return result;
}
