pub const Platform = enum(u8) { hosted, virtual_machine, bare_metal };
pub const AddressSpace = extern struct { root: usize };
pub const Range = extern struct { address: usize, length: usize };
pub const Rights = packed struct(u8) {
    read: bool = true,
    write: bool = false,
    execute: bool = false,
    user: bool = true,
    reserved: u4 = 0,
};

pub fn check(comptime T: type) void {
    const counter: *const fn () u64 = T.readCounter;
    const frequency: @TypeOf(counter) = T.readCounterFrequency;
    const relax: *const fn () void = T.cpuRelax;
    const console: *const fn ([]const u8) void = T.print;
    const boot_cpu: *const fn (u8) i64 = T.startSecondary;
    const shutdown: *const fn () noreturn = T.systemOff;
    const map: *const fn (AddressSpace, Range, usize, Rights) anyerror!void = T.mmu.map;
    _ = .{ counter, frequency, relax, console, boot_cpu, shutdown, map };
}
