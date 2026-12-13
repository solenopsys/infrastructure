//! AArch64 EL1 stage-1, 39-bit VA. Two privileged identity blocks
//! cover QEMU devices and kernel RAM. Each space has a private EL0 window.
extern fn user_probe(value: u64) callconv(.c) u64;
extern const user_probe_code: u8;
const svc = 0x15;
const data_abort = 0x24;
const mmu = @import("mmu");
pub const base = 0x80000000;
const page = 4096;
const attrs = (1 << 10) | (3 << 8); // AF, inner shareable
const xn = (1 << 54) | (1 << 53);
const Table = [512]u64;
pub const Space = struct {
    l1: Table align(page) = @splat(0),
    l2: Table align(page) = @splat(0),
    l3: Table align(page) = @splat(0),

    pub fn init(self: *Space) void {
        self.* = .{};
        self.l1[0] = xn | attrs | 5; // device nGnRE
        self.l1[1] = 0x40000000 | attrs | 1;
        self.l1[2] = @intFromPtr(&self.l2) | 3;
        self.l2[0] = @intFromPtr(&self.l3) | 3;
    }
    fn slot(self: *Space, va: usize) !*u64 {
        if (va < base or va >= base + 512 * page or va % page != 0) return error.InvalidRange;
        return &self.l3[(va - base) / page];
    }
    pub fn map(self: *Space, va: usize, pa: usize, rights: mmu.Rights) !void {
        if (pa % page != 0 or pa < 0x40000000 or pa >= base or !rights.read or !rights.user or
            rights.reserved != 0 or (rights.write and rights.execute)) return error.InvalidRange;
        const entry = try self.slot(va);
        if (entry.* != 0) return error.Busy;
        const ro: u64 = if (rights.write) 0 else 128;
        const ux: u64 = if (rights.execute) 0 else 1 << 54;
        entry.* = pa | attrs | 3 | 64 | ro | ux | (1 << 53);
        flush();
    }
    pub fn unmap(self: *Space, va: usize) !void {
        const entry = try self.slot(va);
        if (entry.* == 0) return error.Unmapped;
        entry.* = 0;
        flush();
    }
    fn flush() void {
        asm volatile ("dsb ishst\ntlbi vmalle1is\ndsb ish\nisb" ::: .{ .memory = true });
    }
    pub fn activate(self: *Space) void {
        asm volatile ("dsb sy\nmsr ttbr0_el1, %[root]\nisb"
            :
            : [root] "r" (@intFromPtr(&self.l1)),
            : .{ .memory = true });
        flush();
    }
};
fn allowed(comptime write: bool) bool {
    var par: u64 = undefined;
    asm volatile ((if (write) "at s1e0w, %[va]" else "at s1e0r, %[va]") ++ "\nisb\nmrs %[par], par_el1"
        : [par] "=r" (par),
        : [va] "r" (@as(u64, base)),
        : .{ .memory = true });
    return par & 1 == 0 and par & 0x0000fffffffff000 == @intFromPtr(&shared_page);
}
var spaces: [3]Space = undefined;
var shared_page: [page]u8 align(page) = undefined;

/// Probe permissions using the CPU's EL0 translation instructions. Leave the
/// boot mapping unchanged after running a bounded EL0 load/store routine.
pub fn check(comptime domains: type) !void {
    const first = @intFromPtr(&shared_page) / page;
    var tree = try domains.Tree.init(.{ .cpus = 15, .first_page = first, .pages = 3, .rights = domains.Grant.all, .delegate = domains.Grant.all });
    const writer = try tree.create(domains.root, .{ .cpus = 1, .first_page = first, .pages = 1, .rights = domains.Grant.share });
    const reader = try tree.create(domains.root, .{ .cpus = 2, .first_page = first + 1, .pages = 1 });
    for (&spaces) |*s| {
        s.init();
        try s.map(base + page, @intFromPtr(&user_probe_code), .{ .execute = true });
    }
    try tree.mapPage(writer, writer, &spaces[0], base, first, true);
    try tree.mapPage(writer, reader, &spaces[1], base, first, false);
    var old: u64 = undefined;
    asm volatile ("mrs %[old], sctlr_el1"
        : [old] "=r" (old),
    );
    if (old & 1 != 0) return error.AlreadyEnabled;
    asm volatile ("msr mair_el1, %[mair]\nmsr tcr_el1, %[tcr]\nisb"
        :
        : [mair] "r" (@as(u64, 0x04ff)),
          [tcr] "r" (@as(u64, 0x803519)),
        : .{ .memory = true });
    spaces[0].activate();
    asm volatile ("msr sctlr_el1, %[ctl]\nisb"
        :
        : [ctl] "r" (old | 1),
        : .{ .memory = true });
    defer asm volatile ("dsb sy\nmsr sctlr_el1, %[old]\nisb"
        :
        : [old] "r" (old),
        : .{ .memory = true });
    if (!allowed(true) or !allowed(false)) return error.NoWriter;
    if (user_probe(123) != svc or @as(*volatile u8, &shared_page[0]).* != 123) return error.WriteFailed;
    spaces[1].activate();
    if (allowed(true) or !allowed(false)) return error.NotReadOnly;
    if (user_probe(0) != svc or user_probe(124) != data_abort or @as(*volatile u8, &shared_page[0]).* != 123) return error.ReadOnlyViolation;
    try tree.revokePage(writer, &spaces[1], base);
    if (allowed(false) or user_probe(0) != data_abort) return error.NotRevoked;
    spaces[2].activate();
    if (allowed(false) or user_probe(0) != data_abort) return error.UnexpectedAccess;
    try tree.revokePage(domains.root, &spaces[0], base);
    try tree.destroy(domains.root, writer);
    try tree.destroy(domains.root, reader);
}
