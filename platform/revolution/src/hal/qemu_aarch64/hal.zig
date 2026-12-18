pub const pages = @import("pages.zig");
pub const mmu = @import("mmu").Interface(pages.Backend);

const uart_base: usize = 0x0900_0000;
const uart_data: *volatile u32 = @ptrFromInt(uart_base);
const uart_flags: *volatile u32 = @ptrFromInt(uart_base + 0x18);

extern fn uart_lock() callconv(.{ .aarch64_aapcs = .{} }) void;
extern fn uart_unlock() callconv(.{ .aarch64_aapcs = .{} }) void;
extern var uart_lock_word: u32;
extern var __stack_bottom: [512]u64;
export const revolution_boot_stack_bytes: u32 = @import("boot_stack_options").bytes;
extern fn psci_cpu_on(target_mpidr: u64, entrypoint: u64) callconv(.{ .aarch64_aapcs = .{} }) i64;
extern fn psci_system_off() callconv(.{ .aarch64_aapcs = .{} }) void;
extern const secondary_entry: u8;
extern var booted_mask: u32;
extern var idle_mask: u32;
const gic = @import("gic.zig");

pub const core_count: u8 = 4;

pub fn initSerial() void {}

pub fn readCounter() u64 {
    var counter: u64 = undefined;
    asm volatile ("mrs %[counter], cntvct_el0"
        : [counter] "=r" (counter),
    );
    return counter;
}

pub fn readCounterFrequency() u64 {
    var frequency: u64 = undefined;
    asm volatile ("mrs %[frequency], cntfrq_el0"
        : [frequency] "=r" (frequency),
    );
    return frequency;
}

pub fn cpuRelax() void {
    asm volatile ("yield");
}

fn writeSerial(bytes: []const u8) void {
    for (bytes) |byte| {
        while ((uart_flags.* & (1 << 5)) != 0) {}
        uart_data.* = byte;
    }
}

pub fn checkBootStack() void {
    var cpu: u64 = undefined;
    asm volatile ("mrs %[cpu], mpidr_el1"
        : [cpu] "=r" (cpu),
    );
    if (cpu & 0xff != 0) return;
    const guard: *volatile [512]u64 = &__stack_bottom;
    var word: usize = 0;
    while (word < guard.len) : (word += 1) {
        if (guard[word] != 0x5555555555555555) {
            writeSerial("[microcore] panic: boot CPU stack guard corrupted\r\n");
            systemOff();
        }
    }
}

pub fn print(bytes: []const u8) void {
    checkBootStack();
    if (@atomicLoad(u32, &uart_lock_word, .monotonic) > 1) {
        writeSerial("[microcore] panic: corrupt UART lock\r\n");
        systemOff();
    }
    uart_lock();
    writeSerial(bytes);
    uart_unlock();
}

pub fn startSecondary(core_id: u8) i64 {
    return psci_cpu_on(core_id, @intFromPtr(&secondary_entry));
}

pub fn markReady(core_id: u8) void {
    _ = @atomicRmw(u32, &booted_mask, .Or, @as(u32, 1) << @intCast(core_id), .release);
}

pub fn readyMask() u32 {
    return @atomicLoad(u32, &booted_mask, .acquire);
}

pub fn markIdle(core_id: u8) void {
    _ = @atomicRmw(u32, &idle_mask, .Or, @as(u32, 1) << @intCast(core_id), .release);
}

pub fn clearIdle(core_id: u8) void {
    _ = @atomicRmw(u32, &idle_mask, .And, ~(@as(u32, 1) << @intCast(core_id)), .release);
}

pub fn idleMask() u32 {
    return @atomicLoad(u32, &idle_mask, .acquire);
}

pub fn initDistributor() void {
    gic.initDistributor();
}

pub fn initCpuInterface(_: u8) void {
    gic.initCpuInterface();
}

pub fn sendWakeIpi(core_id: u8) void {
    gic.sendWakeIpi(core_id);
}

pub fn wakeMask() u32 {
    return gic.wakeMask();
}

pub fn maskInterrupts() void {
    // Keep the GIC interrupt pending while the caller rechecks its work queue.
    asm volatile ("msr DAIFSet, #2\ndsb sy" ::: .{ .memory = true });
}

pub fn unmaskInterrupts() void {
    asm volatile ("msr DAIFClr, #2" ::: .{ .memory = true });
}

pub fn waitForInterruptMasked() void {
    asm volatile ("wfi" ::: .{ .memory = true });
}

pub const enableVirtualTimer = gic.enableVirtualTimer;

pub fn waitForTimerMasked(ticks: u64) void {
    asm volatile (
        \\msr cntv_tval_el0, %[ticks]
        \\msr cntv_ctl_el0, %[enable]
        \\isb
        \\wfi
        \\msr cntv_ctl_el0, xzr
        \\isb
        :
        : [ticks] "r" (ticks),
          [enable] "r" (@as(u64, 1)),
        : .{ .memory = true });
}

pub fn waitForTimer(ticks: u64) void {
    // Keep the timer pending across WFI even if it expires before WFI executes.
    maskInterrupts();
    waitForTimerMasked(ticks);
    unmaskInterrupts();
}

pub fn systemOff() noreturn {
    psci_system_off();
    while (true) asm volatile ("wfi");
}

pub fn irqHandler() void {
    gic.irqHandler();
}

pub fn cryptoFeatures(comptime Features: type) Features {
    const isar = asm volatile ("mrs %[value], id_aa64isar0_el1"
        : [value] "=r" (-> u64),
    );
    // The accelerated POLYVAL implementation needs PMULL as well as AES.
    const aes = (isar >> 4) & 15;
    const sha2 = (isar >> 12) & 15;
    return .{ .aes = aes == 2, .sha256 = sha2 == 1 or sha2 == 2 };
}
