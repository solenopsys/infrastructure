//! End-to-end hardware memory isolation verification suite for AArch64 QEMU.
//!
//! Exercises the full stack:
//!   domains.Tree (Owner grants) -> memory_isolation.Manager -> hal.mmu -> AArch64 EL1/EL0 MMU
const hal = @import("hal");
const domains = @import("rutineset").domains;
const isolation = @import("rutineset").memory_isolation;
const mmu = hal.mmu;
const pages = hal.pages;

extern const el0_probe_page: u8;
extern const el0_probe_mem: u8;
extern const el0_probe_stack_compute: u8;
extern const el0_probe_attack: u8;

const page_size = mmu.page_bytes;
const data_va: usize = pages.user_base; // 0x8000_0000
const code_va: usize = pages.user_base + page_size; // 0x8000_1000
const stack_va: usize = pages.user_base + 2 * page_size; // 0x8000_2000
const stack_top_va: usize = stack_va + page_size; // 0x8000_3000

// 4 contiguous 4 KiB-aligned backing pages for the hardware isolation tests:
//   [0] = domain A data / shared IPC page
//   [1] = domain A private EL0 stack
//   [2] = domain B private data page
//   [3] = driver DMA page
var test_pages: [4][page_size]u8 align(page_size) = @splat(@splat(0));

fn probeEntryVa(symbol_addr: usize) usize {
    const base_addr = @intFromPtr(&el0_probe_page);
    return code_va + (symbol_addr - base_addr);
}

pub fn check() !void {
    if (!mmu.supports_address_spaces) return error.Unsupported;

    const first_page: u64 = @intFromPtr(&test_pages[0]) / page_size;
    var tree = try domains.Tree.init(.{
        .cpus = 15,
        .first_page = first_page,
        .pages = 4,
        .devices = 0b01,
        .rights = domains.Grant.all,
        .delegate = domains.Grant.all,
    });

    const domain_a = try tree.create(domains.root, .{
        .cpus = 1,
        .first_page = first_page,
        .pages = 2, // [0]=data, [1]=stack
        .devices = 0,
        .rights = domains.Grant.share,
    });
    const domain_b = try tree.create(domains.root, .{
        .cpus = 2,
        .first_page = first_page + 2,
        .pages = 1, // [2]=private data
        .devices = 0,
    });
    const driver = try tree.create(domains.root, .{
        .cpus = 4,
        .first_page = first_page + 3,
        .pages = 1, // [3]=DMA buffer
        .devices = 0b01,
    });

    var mgr = isolation.Manager(mmu).init();
    const space_a = try mgr.createDomainSpace(&tree, domain_a);
    _ = try mgr.createDomainSpace(&tree, domain_b);
    _ = try mgr.createDomainSpace(&tree, driver);

    // Map immutable RX probe code page into all three spaces.
    const probe_pa = @intFromPtr(&el0_probe_page);
    try mgr.mapCode(domain_a, code_va, probe_pa, page_size);
    try mgr.mapCode(domain_b, code_va, probe_pa, page_size);
    try mgr.mapCode(driver, code_va, probe_pa, page_size);

    // Domain A: private data RW at data_va, private EL0 stack RW at stack_va.
    try mgr.mapPrivateData(&tree, domain_a, data_va, first_page, 1, true);
    try mgr.mapStack(&tree, domain_a, stack_va, first_page + 1, 1);

    // Share Domain A's page [0] read-only into Domain B at data_va.
    try mgr.sharePages(&tree, domain_a, domain_b, data_va, first_page, 1, false);

    // Verify DMA privilege boundary before enabling MMU.
    try mgr.authorizeDma(&tree, driver, 0b01, first_page + 3, 1);
    if (mgr.authorizeDma(&tree, domain_a, 0b01, first_page, 1) != error.AccessDenied) return error.DmaBoundaryFailed;

    const mem_va = probeEntryVa(@intFromPtr(&el0_probe_mem));
    const stack_compute_va = probeEntryVa(@intFromPtr(&el0_probe_stack_compute));
    const attack_va = probeEntryVa(@intFromPtr(&el0_probe_attack));

    // Enable hardware Stage-1 MMU with Domain A active; always restore boot state on exit.
    try mmu.enable(space_a);
    defer mmu.disable();

    // 1. Writer (Domain A) has RW access to shared page [0].
    if (pages.probeEl0Access(data_va, true) != @intFromPtr(&test_pages[0])) return error.NoWriter;
    const write_exit = pages.runEl0(mem_va, stack_top_va, 123, 0);
    if (!write_exit.isSvc() or @as(*volatile u8, &test_pages[0][0]).* != 123) return error.WriteFailed;

    // 2. Real EL0 routine using its isolated private stack (14 * 3 + 5 = 47).
    const stack_exit = pages.runEl0(stack_compute_va, stack_top_va, 14, 5);
    if (!stack_exit.isSvc() or stack_exit.return_value != 47) return error.StackRoutineFailed;
    const stored_u64: *volatile u64 = @ptrCast(@alignCast(&test_pages[0][0]));
    if (stored_u64.* != 47) return error.StackStoreFailed;

    // Restore byte 123 for RO reader check.
    _ = pages.runEl0(mem_va, stack_top_va, 123, 0);

    // 3. Reader (Domain B) has RO access to shared page [0]; write must trap DataAbort.
    try mgr.activate(domain_b);
    if (pages.probeEl0Access(data_va, true) != null) return error.NotReadOnly;
    if (pages.probeEl0Access(data_va, false) != @intFromPtr(&test_pages[0])) return error.ReaderCantRead;

    const ro_read = pages.runEl0(mem_va, 0, 0, 0);
    if (!ro_read.isSvc() or ro_read.return_value != 123) return error.ReadFailed;
    const ro_write = pages.runEl0(mem_va, 0, 124, 0);
    if (!ro_write.isDataAbort() or @as(*volatile u8, &test_pages[0][0]).* != 123) return error.ReadOnlyViolation;

    // 4. Revocation: Domain A revokes Domain B's mapping -> even read traps DataAbort.
    try mgr.revokePages(&tree, domain_a, domain_b, data_va);
    if (pages.probeEl0Access(data_va, false) != null) return error.NotRevoked;
    const post_revoke = pages.runEl0(mem_va, 0, 0, 0);
    if (!post_revoke.isDataAbort()) return error.NotRevoked;

    // 5. Unmapped third space (driver) cannot access data_va.
    try mgr.activate(driver);
    if (pages.probeEl0Access(data_va, false) != null) return error.UnexpectedAccess;
    const stranger_read = pages.runEl0(mem_va, 0, 0, 0);
    if (!stranger_read.isDataAbort()) return error.UnexpectedAccess;

    // 6. Cross-domain VA isolation: Domain B maps its own page [2] at the SAME data_va (0x8000_0000).
    try mgr.mapPrivateData(&tree, domain_b, data_va, first_page + 2, 1, true);
    try mgr.activate(domain_b);
    const write_b = pages.runEl0(mem_va, 0, 0xBB, 0);
    if (!write_b.isSvc() or @as(*volatile u8, &test_pages[2][0]).* != 0xBB) return error.DomainBWriteFailed;

    try mgr.activate(domain_a);
    const write_a = pages.runEl0(mem_va, stack_top_va, 0xAA, 0);
    if (!write_a.isSvc() or @as(*volatile u8, &test_pages[0][0]).* != 0xAA) return error.DomainAWriteFailed;

    // Switch back to B -> must still see 0xBB, not 0xAA (ASID isolation!).
    try mgr.activate(domain_b);
    const read_b = pages.runEl0(mem_va, 0, 0, 0);
    if (!read_b.isSvc() or read_b.return_value != 0xBB) return error.CrossDomainLeak;

    // Switch back to A -> must still see 0xAA.
    try mgr.activate(domain_a);
    const read_a = pages.runEl0(mem_va, stack_top_va, 0, 0);
    if (!read_a.isSvc() or read_a.return_value != 0xAA) return error.CrossDomainLeak;

    // 7. Hardware kernel RAM protection: EL0 attempting to read 0x4000_0000 must DataAbort.
    const kernel_attack = pages.runEl0(attack_va, stack_top_va, 0, 0);
    if (!kernel_attack.isDataAbort() or kernel_attack.far != 0x4000_0000) return error.KernelReadNotBlocked;

    // 8. Hardware W^X protection: EL0 attempting to execute writable data_va must InstructionAbort.
    const wx_attack = pages.runEl0(attack_va, stack_top_va, 1, 0);
    if (!wx_attack.isInstructionAbort()) return error.WxNotEnforced;

    // 9. Hardware protectPages downgrade (RW -> RO) on Domain A's data_va.
    try mgr.protectPages(&tree, domain_a, domain_a, data_va, false);
    const downgraded_read = pages.runEl0(mem_va, stack_top_va, 0, 0);
    if (!downgraded_read.isSvc() or downgraded_read.return_value != 0xAA) return error.ProtectReadFailed;
    const downgraded_write = pages.runEl0(mem_va, stack_top_va, 0xCC, 0);
    if (!downgraded_write.isDataAbort() or @as(*volatile u8, &test_pages[0][0]).* != 0xAA) return error.ProtectWriteNotBlocked;

    // 10. Clean teardown: revoke all mappings, disable MMU, destroy spaces and domains.
    _ = try mgr.revokeAllForDomain(&tree, domains.root, domain_a);
    _ = try mgr.revokeAllForDomain(&tree, domains.root, domain_b);
    _ = try mgr.revokeAllForDomain(&tree, domains.root, driver);
    if (mgr.activeMappingsCount() != 0) return error.LeakedMappings;

    mmu.disable();
    try mgr.destroyDomainSpace(&tree, domains.root, domain_a);
    try mgr.destroyDomainSpace(&tree, domains.root, domain_b);
    try mgr.destroyDomainSpace(&tree, domains.root, driver);
    try tree.destroy(domains.root, domain_a);
    try tree.destroy(domains.root, domain_b);
    try tree.destroy(domains.root, driver);
}
