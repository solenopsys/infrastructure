/// Stable C ABI shared by Organic and dynamically loaded native plugins.
/// Plugins receive the complete JSON request sent to zRun's plugin.call host
/// operation and return a plugin-owned JSON response buffer.
pub const abi_version: u32 = 1;

pub const Plugin = extern struct {
    abi_version: u32,
    name: [*:0]const u8,
    call: *const fn (request: [*]const u8, request_len: usize, response: *[*]u8, response_len: *usize) callconv(.c) c_int,
    free_response: *const fn (response: [*]u8, response_len: usize) callconv(.c) void,
};

pub const GetPlugin = *const fn () callconv(.c) *const Plugin;
