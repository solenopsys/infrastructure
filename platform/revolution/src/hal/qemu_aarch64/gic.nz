const distributor: usize = 0x0800_0000;
const cpu_interface: usize = 0x0801_0000;
const gicd_ctlr: *volatile u32 = @ptrFromInt(distributor);
const gicd_isenabler0: *volatile u32 = @ptrFromInt(distributor + 0x100);
const gicd_sgir: *volatile u32 = @ptrFromInt(distributor + 0xf00);
const gicc_ctlr: *volatile u32 = @ptrFromInt(cpu_interface);
const gicc_pmr: *volatile u32 = @ptrFromInt(cpu_interface + 0x04);
const gicc_iar: *volatile u32 = @ptrFromInt(cpu_interface + 0x0c);
const gicc_eoir: *volatile u32 = @ptrFromInt(cpu_interface + 0x10);

extern const vectors: u8;
extern var irq_seen_mask: u32;

fn cpuId() u8 {
    var mpidr: u64 = undefined;
    asm volatile ("mrs %[mpidr], mpidr_el1"
        : [mpidr] "=r" (mpidr),
    );
    return @truncate(mpidr & 0xff);
}

pub fn initDistributor() void {
    gicd_ctlr.* = 0;
    gicd_isenabler0.* = 1 << 1; // SGI 1 is the microcore wake event.
    gicd_ctlr.* = 1;
}

pub fn initCpuInterface() void {
    gicc_pmr.* = 0xff;
    gicc_ctlr.* = 1;
    asm volatile (
        \\msr VBAR_EL1, %[vectors]
        \\isb
        \\msr DAIFClr, #2
        :
        : [vectors] "r" (@intFromPtr(&vectors)),
        : .{ .memory = true });
}

pub fn enableVirtualTimer() void {
    gicd_isenabler0.* = 1 << 27; // QEMU virt's EL1 virtual timer PPI.
    asm volatile ("dsb sy" ::: .{ .memory = true });
}

pub fn sendWakeIpi(target_core: u8) void {
    // Call only after publishing the queue slot; DSB orders the SGI after it.
    const bit: u5 = @intCast(16 + @as(u16, target_core));
    gicd_sgir.* = (@as(u32, 1) << bit) | 1;
    asm volatile ("dsb sy" ::: .{ .memory = true });
}

pub fn wakeMask() u32 {
    return @atomicLoad(u32, &irq_seen_mask, .acquire);
}

pub fn irqHandler() void {
    const acknowledge = gicc_iar.*;
    const interrupt_id = acknowledge & 0x3ff;
    if (interrupt_id == 1) {
        _ = @atomicRmw(u32, &irq_seen_mask, .Or, @as(u32, 1) << @intCast(cpuId()), .release);
    }
    gicc_eoir.* = acknowledge;
}
