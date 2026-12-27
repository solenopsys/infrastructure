//! AArch64 EL1 Stage-1 MMU backend (39-bit VA, 4 KiB granule, ASID-tagged).
//!
//! Layout per AddressSpace:
//!   - L1[0] (0x0000_0000 .. 0x3fff_ffff): QEMU MMIO devices (nGnRE, EL1-only, PXN|UXN)
//!   - L1[1] (0x4000_0000 .. 0x7fff_ffff): Kernel RAM (Normal WBWA, EL1-only, UXN)
//!   - L1[2] (0x8000_0000 .. 0x801f_ffff): Private EL0 user window (512 x 4 KiB pages)
//!
//! All entries in L3 are marked non-global (nG=1) and tagged with the space's ASID
//! in TTBR0_EL1[63:48] so switching address spaces does not require a global TLB flush.
const mmu = @import("mmu");

pub const user_base: usize = 0x8000_0000;
pub const user_window_pages: usize = 512;
pub const user_limit: usize = user_base + user_window_pages * mmu.page_size;

const ram_base: usize = 0x4000_0000;
const ram_limit: usize = 0x8000_0000;

const max_spaces: usize = 16;

// AArch64 Stage-1 descriptor bits
const desc_block: u64 = 1;
const desc_table_or_page: u64 = 3;
const attr_normal: u64 = 0 << 2; // MAIR index 0 (0xff = Normal WBWA)
const attr_device: u64 = 1 << 2; // MAIR index 1 (0x04 = Device-nGnRE)
const ap_user: u64 = 1 << 6; // AP[1] = 1 -> EL0 accessible
const ap_ro: u64 = 1 << 7; // AP[2] = 1 -> Read-Only
const sh_inner: u64 = 3 << 8; // Inner Shareable
const flag_af: u64 = 1 << 10; // Access Flag
const flag_ng: u64 = 1 << 11; // Non-Global (ASID-tagged)
const flag_pxn: u64 = 1 << 53; // Privileged Execute Never (kernel never executes user pages)
const flag_uxn: u64 = 1 << 54; // Unprivileged Execute Never (W^X)

const Table = [512]u64;

const SpaceSlot = struct {
    l1: Table align(mmu.page_size) = @splat(0),
    l2: Table align(mmu.page_size) = @splat(0),
    l3: Table align(mmu.page_size) = @splat(0),
    asid: u16 = 0,
    in_use: bool = false,
    mapped_pages: usize = 0,

    fn initTables(self: *SpaceSlot, asid: u16) void {
        self.l1 = @splat(0);
        self.l2 = @splat(0);
        self.l3 = @splat(0);
        self.asid = asid;
        self.in_use = true;
        self.mapped_pages = 0;

        // L1[0]: 1 GiB Device MMIO block, EL1-only, no execute
        self.l1[0] = flag_uxn | flag_pxn | flag_af | sh_inner | attr_device | desc_block;
        // L1[1]: 1 GiB Kernel RAM block (0x4000_0000), EL1-only (AP[1]=0), UXN
        self.l1[1] = ram_base | flag_uxn | flag_af | sh_inner | attr_normal | desc_block;
        // L1[2]: Table descriptor -> L2 -> L3 (2 MiB private EL0 window at 0x8000_0000)
        self.l1[2] = @intFromPtr(&self.l2) | desc_table_or_page;
        self.l2[0] = @intFromPtr(&self.l3) | desc_table_or_page;
    }

    fn ttbr0Value(self: *const SpaceSlot) u64 {
        return (@as(u64, self.asid) << 48) | @as(u64, @intFromPtr(&self.l1));
    }

    fn l3Slot(self: *SpaceSlot, va: usize) mmu.Error!*u64 {
        if (va < user_base or va >= user_limit or va % mmu.page_size != 0) return error.InvalidRange;
        return &self.l3[(va - user_base) / mmu.page_size];
    }
};

var pool: [max_spaces]SpaceSlot = @splat(.{});
var active_root: usize = 0;
var mmu_enabled: bool = false;
var saved_sctlr_el1: u64 = 0;

fn findSlot(space: mmu.AddressSpace) mmu.Error!*SpaceSlot {
    for (&pool) |*slot| {
        if (slot.in_use and @intFromPtr(&slot.l1) == space.root) return slot;
    }
    return error.InvalidSpace;
}

fn encodeUserPte(pa: usize, rights: mmu.Rights) u64 {
    const ro: u64 = if (rights.write) 0 else ap_ro;
    const uxn: u64 = if (rights.execute) 0 else flag_uxn;
    return @as(u64, pa) | attr_normal | desc_table_or_page | ap_user | ro | sh_inner | flag_af | flag_ng | flag_pxn | uxn;
}

fn flushAsid(asid: u16) void {
    const operand: u64 = @as(u64, asid) << 48;
    asm volatile (
        \\dsb ishst
        \\tlbi aside1is, %[asid]
        \\dsb ish
        \\isb
        :
        : [asid] "r" (operand),
        : .{ .memory = true });
}

fn flushAll() void {
    asm volatile ("dsb ishst\ntlbi vmalle1is\ndsb ish\nisb" ::: .{ .memory = true });
}

pub const Backend = struct {
    pub const platform: mmu.Platform = .virtual_machine;
    pub const supports_address_spaces: bool = true;

    pub fn createAddressSpace() mmu.Error!mmu.AddressSpace {
        for (&pool, 0..) |*slot, idx| {
            if (!slot.in_use) {
                slot.initTables(@intCast(idx + 1));
                return .{ .root = @intFromPtr(&slot.l1) };
            }
        }
        return error.Exhausted;
    }

    pub fn destroyAddressSpace(space: mmu.AddressSpace) mmu.Error!void {
        const slot = try findSlot(space);
        if (mmu_enabled and active_root == space.root) return error.Busy;
        if (slot.mapped_pages != 0) return error.Busy;
        const asid = slot.asid;
        slot.in_use = false;
        slot.asid = 0;
        if (mmu_enabled) flushAsid(asid);
    }

    pub fn map(space: mmu.AddressSpace, range: mmu.Range, physical: usize, rights: mmu.Rights) mmu.Error!void {
        if (!rights.user) return error.InvalidRights;
        if (physical < ram_base or physical >= ram_limit or range.length > ram_limit - physical) return error.InvalidRange;
        if (range.address < user_base or range.address >= user_limit or range.length > user_limit - range.address) return error.InvalidRange;

        const slot = try findSlot(space);
        const page_count = range.length / mmu.page_size;

        // Pass 1: verify all target PTEs are free before mutating anything.
        var i: usize = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            if (entry.* != 0) return error.Busy;
        }

        // Pass 2: commit PTEs atomically.
        i = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            entry.* = encodeUserPte(physical + i * mmu.page_size, rights);
            slot.mapped_pages += 1;
        }
        if (mmu_enabled) flushAsid(slot.asid);
    }

    pub fn unmap(space: mmu.AddressSpace, range: mmu.Range) mmu.Error!void {
        if (range.address < user_base or range.address >= user_limit or range.length > user_limit - range.address) return error.InvalidRange;

        const slot = try findSlot(space);
        const page_count = range.length / mmu.page_size;

        // Pass 1: verify all target PTEs are currently mapped.
        var i: usize = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            if (entry.* == 0) return error.Unmapped;
        }

        // Pass 2: clear PTEs.
        i = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            entry.* = 0;
            slot.mapped_pages -= 1;
        }
        if (mmu_enabled) flushAsid(slot.asid);
    }

    pub fn protect(space: mmu.AddressSpace, range: mmu.Range, rights: mmu.Rights) mmu.Error!void {
        if (!rights.user) return error.InvalidRights;
        if (range.address < user_base or range.address >= user_limit or range.length > user_limit - range.address) return error.InvalidRange;

        const slot = try findSlot(space);
        const page_count = range.length / mmu.page_size;

        var i: usize = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            if (entry.* == 0) return error.Unmapped;
        }

        i = 0;
        while (i < page_count) : (i += 1) {
            const entry = try slot.l3Slot(range.address + i * mmu.page_size);
            const pa: usize = @intCast(entry.* & 0x0000_ffff_ffff_f000);
            entry.* = encodeUserPte(pa, rights);
        }
        if (mmu_enabled) flushAsid(slot.asid);
    }

    pub fn switchAddressSpace(space: mmu.AddressSpace) mmu.Error!void {
        const slot = try findSlot(space);
        active_root = space.root;
        asm volatile (
            \\dsb sy
            \\msr ttbr0_el1, %[ttbr]
            \\isb
            :
            : [ttbr] "r" (slot.ttbr0Value()),
            : .{ .memory = true });
    }

    pub fn tlbFlush(space: mmu.AddressSpace, _: mmu.Range) mmu.Error!void {
        const slot = try findSlot(space);
        if (mmu_enabled) flushAsid(slot.asid);
    }

    pub fn enable(space: mmu.AddressSpace) mmu.Error!void {
        if (mmu_enabled) return error.AlreadyEnabled;
        const slot = try findSlot(space);

        var old: u64 = undefined;
        asm volatile ("mrs %[old], sctlr_el1"
            : [old] "=r" (old),
        );
        if (old & 1 != 0) return error.AlreadyEnabled;
        saved_sctlr_el1 = old;

        // MAIR_EL1: Attr0 = 0xff (Normal WBWA), Attr1 = 0x04 (Device-nGnRE)
        // TCR_EL1:  T0SZ=25 (39-bit VA), IRGN0=01, ORGN0=01, SH0=11, TG0=00 (4KiB), EPD1=1, A1=0 (TTBR0 ASID)
        asm volatile (
            \\msr mair_el1, %[mair]
            \\msr tcr_el1, %[tcr]
            \\isb
            :
            : [mair] "r" (@as(u64, 0x04ff)),
              [tcr] "r" (@as(u64, 0x803519)),
            : .{ .memory = true });

        active_root = space.root;
        asm volatile (
            \\dsb sy
            \\msr ttbr0_el1, %[ttbr]
            \\isb
            :
            : [ttbr] "r" (slot.ttbr0Value()),
            : .{ .memory = true });
        flushAll();

        asm volatile (
            \\msr sctlr_el1, %[ctl]
            \\isb
            :
            : [ctl] "r" (old | 1),
            : .{ .memory = true });
        mmu_enabled = true;
    }

    pub fn disable() void {
        if (!mmu_enabled) return;
        asm volatile (
            \\dsb sy
            \\msr sctlr_el1, %[old]
            \\isb
            :
            : [old] "r" (saved_sctlr_el1),
            : .{ .memory = true });
        flushAll();
        mmu_enabled = false;
        active_root = 0;
    }

    pub fn isEnabled() bool {
        return mmu_enabled;
    }
};

/// Result returned when an EL0 routine exits via SVC or traps on a hardware fault.
pub const El0Exit = extern struct {
    return_value: u64 = 0,
    esr: u64 = 0,
    far: u64 = 0,
    elr: u64 = 0,

    pub const ec_svc: u64 = 0x15;
    pub const ec_insn_abort_lower: u64 = 0x20;
    pub const ec_data_abort_lower: u64 = 0x24;

    pub fn exceptionClass(self: El0Exit) u64 {
        return (self.esr >> 26) & 0x3f;
    }

    pub fn isSvc(self: El0Exit) bool {
        return self.exceptionClass() == ec_svc;
    }

    pub fn isDataAbort(self: El0Exit) bool {
        return self.exceptionClass() == ec_data_abort_lower;
    }

    pub fn isInstructionAbort(self: El0Exit) bool {
        return self.exceptionClass() == ec_insn_abort_lower;
    }
};

extern fn enter_el0_routine(
    entry_va: u64,
    stack_top_va: u64,
    arg0: u64,
    arg1: u64,
    exit_out: *El0Exit,
) callconv(.c) void;

/// Execute a routine in EL0 inside the currently active AddressSpace.
/// Traps (DataAbort, InstructionAbort, SVC) are caught cleanly and returned in `El0Exit`.
pub fn runEl0(entry_va: usize, stack_top_va: usize, arg0: u64, arg1: u64) El0Exit {
    var result: El0Exit = .{};
    enter_el0_routine(entry_va, stack_top_va, arg0, arg1, &result);
    return result;
}

/// Hardware address-translation probe (`AT S1E0R` / `AT S1E0W`).
/// Returns the resolved physical page address if EL0 access is permitted, or null if faulted.
pub fn probeEl0Access(va: usize, comptime write: bool) ?usize {
    var par: u64 = undefined;
    asm volatile ((if (write) "at s1e0w, %[va]" else "at s1e0r, %[va]") ++ "\nisb\nmrs %[par], par_el1"
        : [par] "=r" (par),
        : [va] "r" (@as(u64, va)),
        : .{ .memory = true });
    if (par & 1 != 0) return null;
    return @intCast(par & 0x0000_ffff_ffff_f000);
}
