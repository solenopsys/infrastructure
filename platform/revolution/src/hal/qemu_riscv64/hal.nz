pub const mmu = @import("mmu").WithoutAddressSpaces(.virtual_machine);

var ready_mask: u32 = 0;
var idle_mask: u32 = 0;
var wake_mask: u32 = 0;
var serial_lock: u32 = 0;
extern const boot_hart: usize;

const uart_base: usize = 0x1000_0000;
const sbi_hsm: usize = 0x4853_4d;
const sbi_ipi: usize = 0x7350_49;
const sbi_system_reset: usize = 0x5352_5354;
const supervisor_software_interrupt: usize = 1 << 1;
extern const secondary_entry: u8;
extern const supervisor_trap_vector: u8;

pub const core_count: u8 = 4;

const SbiResult = struct { error_code: isize, value: isize };

fn sbiCall(extension: usize, function: usize, arg0: usize, arg1: usize, arg2: usize) SbiResult {
    var error_code: isize = undefined;
    var value: isize = undefined;
    asm volatile ("ecall"
        : [error_code] "={a0}" (error_code),
          [value] "={a1}" (value),
        : [arg0] "{a0}" (arg0),
          [arg1] "{a1}" (arg1),
          [arg2] "{a2}" (arg2),
          [function] "{a6}" (function),
          [extension] "{a7}" (extension),
        : .{ .memory = true });
    return .{ .error_code = error_code, .value = value };
}

fn cpuId() u8 {
    const logical = asm volatile ("csrr %[id], sscratch"
        : [id] "=r" (-> usize),
    );
    return @truncate(logical);
}

// Swap the boot hart with physical hart 0 for SBI calls. Secondary entry
// receives the logical ID through the SBI opaque argument.
fn physicalHart(logical: u8) usize {
    if (logical == 0) return boot_hart;
    return if (logical == boot_hart) 0 else logical;
}

fn out8(address: usize, value: u8) void {
    const port: *volatile u8 = @ptrFromInt(address);
    port.* = value;
}

fn in8(address: usize) u8 {
    const port: *volatile u8 = @ptrFromInt(address);
    return port.*;
}

pub fn initSerial() void {}

pub fn readCounter() u64 {
    var counter: u64 = undefined;
    asm volatile ("rdtime %[counter]"
        : [counter] "=r" (counter),
    );
    return counter;
}

pub fn readCounterFrequency() u64 {
    // QEMU virt exposes a 10 MHz timebase to OpenSBI and the guest DTB.
    return 10_000_000;
}

pub fn cpuRelax() void {
    asm volatile ("nop");
}

pub fn print(bytes: []const u8) void {
    while (@atomicRmw(u32, &serial_lock, .Xchg, 1, .acquire) != 0) cpuRelax();
    for (bytes) |byte| {
        while (in8(uart_base + 5) & 0x20 == 0) cpuRelax();
        out8(uart_base, byte);
    }
    @atomicStore(u32, &serial_lock, 0, .release);
}

pub fn startSecondary(core_id: u8) i64 {
    if (core_id >= core_count) return -1;
    const result = sbiCall(sbi_hsm, 0, physicalHart(core_id), @intFromPtr(&secondary_entry), core_id);
    return result.error_code;
}

pub fn markReady(core_id: u8) void {
    _ = @atomicRmw(u32, &ready_mask, .Or, @as(u32, 1) << @intCast(core_id), .release);
}

pub fn readyMask() u32 {
    return @atomicLoad(u32, &ready_mask, .acquire);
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

pub fn initDistributor() void {}

pub fn initCpuInterface(_: u8) void {
    const trap_vector = @intFromPtr(&supervisor_trap_vector);
    asm volatile ("csrw stvec, %[trap_vector]"
        :
        : [trap_vector] "r" (trap_vector),
        : .{ .memory = true });
    const interrupt_enable = supervisor_software_interrupt;
    asm volatile ("csrs sie, %[interrupt_enable]\ncsrs sstatus, %[interrupt_enable]"
        :
        : [interrupt_enable] "r" (interrupt_enable),
        : .{ .memory = true });
}

pub fn sendWakeIpi(core_id: u8) void {
    if (core_id >= core_count) return;
    const mask: usize = @as(usize, 1) << @intCast(physicalHart(core_id));
    _ = sbiCall(sbi_ipi, 0, mask, 0, 0);
}

pub fn wakeMask() u32 {
    return @atomicLoad(u32, &wake_mask, .acquire);
}

pub fn maskInterrupts() void {
    const sie: usize = 1 << 1;
    asm volatile ("csrc sstatus, %[sie]"
        :
        : [sie] "r" (sie),
        : .{ .memory = true });
}

pub fn unmaskInterrupts() void {
    const sie: usize = 1 << 1;
    asm volatile ("csrs sstatus, %[sie]"
        :
        : [sie] "r" (sie),
        : .{ .memory = true });
}

pub fn waitForInterruptMasked() void {
    asm volatile ("wfi" ::: .{ .memory = true });
}

pub fn systemOff() noreturn {
    _ = sbiCall(sbi_system_reset, 0, 0, 0, 0);
    while (true) waitForInterruptMasked();
}

pub fn irqHandler() void {
    var cause: usize = undefined;
    asm volatile ("csrr %[cause], scause"
        : [cause] "=r" (cause),
    );
    if (cause & (@as(usize, 1) << (@bitSizeOf(usize) - 1)) == 0 or cause & 0xfff != 1) {
        while (true) waitForInterruptMasked();
    }
    const ssip = supervisor_software_interrupt;
    asm volatile ("csrc sip, %[ssip]"
        :
        : [ssip] "r" (ssip),
        : .{ .memory = true });
    _ = @atomicRmw(u32, &wake_mask, .Or, @as(u32, 1) << @intCast(cpuId()), .release);
}
