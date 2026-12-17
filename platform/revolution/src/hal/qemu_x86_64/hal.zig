pub const mmu = @import("mmu").WithoutAddressSpaces(.virtual_machine);

var ready_mask: u32 = 0;
var serial_lock: u32 = 0;

pub const core_count: u8 = 1;

fn out8(port: u16, value: u8) void {
    asm volatile ("outb %al, %dx"
        :
        : [port] "{dx}" (port), [value] "{al}" (value),
    );
}

fn in8(port: u16) u8 {
    var value: u8 = undefined;
    asm volatile ("inb %dx, %al"
        : [value] "={al}" (value),
        : [port] "{dx}" (port),
    );
    return value;
}

fn cpuid(leaf: u32, subleaf: u32) [4]u32 {
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [eax] "={eax}" (eax), [ebx] "={ebx}" (ebx), [ecx] "={ecx}" (ecx), [edx] "={edx}" (edx),
        : [leaf] "{eax}" (leaf), [subleaf] "{ecx}" (subleaf),
    );
    return .{ eax, ebx, ecx, edx };
}

pub fn readCounter() u64 {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("lfence\nrdtsc"
        : [low] "={eax}" (low), [high] "={edx}" (high),
        :
        : .{ .memory = true });
    return (@as(u64, high) << 32) | low;
}

var cached_tsc_hz: u64 = 0;

pub fn readCounterFrequency() u64 {
    if (cached_tsc_hz != 0) return cached_tsc_hz;
    // KVM paravirtualized CPUID leaf 0x40000010 reports exact TSC frequency in kHz in EAX.
    const kvm_leaf = cpuid(0x4000_0000, 0);
    if (kvm_leaf[0] >= 0x4000_0010) {
        const tsc_khz = cpuid(0x4000_0010, 0)[0];
        if (tsc_khz != 0) {
            cached_tsc_hz = @as(u64, tsc_khz) * 1000;
            return cached_tsc_hz;
        }
    }
    const leaf_15 = cpuid(0x15, 0);
    if (leaf_15[0] != 0 and leaf_15[1] != 0 and leaf_15[2] != 0) {
        cached_tsc_hz = @as(u64, leaf_15[2]) * leaf_15[1] / leaf_15[0];
        return cached_tsc_hz;
    }
    const leaf_16 = cpuid(0x16, 0);
    if (leaf_16[0] != 0) {
        cached_tsc_hz = @as(u64, leaf_16[0]) * 1_000_000;
        return cached_tsc_hz;
    }
    cached_tsc_hz = 3_000_000_000;
    return cached_tsc_hz;
}

pub fn cpuRelax() void {
    asm volatile ("pause");
}

pub fn print(bytes: []const u8) void {
    while (@atomicRmw(u32, &serial_lock, .Xchg, 1, .acquire) != 0) cpuRelax();
    for (bytes) |byte| {
        while ((in8(0x3fd) & 0x20) == 0) cpuRelax();
        out8(0x3f8, byte);
    }
    while ((in8(0x3fd) & 0x40) == 0) cpuRelax();
    @atomicStore(u32, &serial_lock, 0, .release);
}

pub fn startSecondary(_: u8) i64 {
    return -1;
}

pub fn markReady(core_id: u8) void {
    _ = @atomicRmw(u32, &ready_mask, .Or, @as(u32, 1) << @intCast(core_id), .release);
}

pub fn readyMask() u32 {
    return @atomicLoad(u32, &ready_mask, .acquire);
}

pub fn markIdle(_: u8) void {}
pub fn clearIdle(_: u8) void {}
pub fn idleMask() u32 {
    return 0;
}

pub fn initDistributor() void {}
pub fn initCpuInterface(_: u8) void {}
pub fn sendWakeIpi(_: u8) void {}
pub fn wakeMask() u32 {
    return 0;
}

pub fn maskInterrupts() void {}
pub fn unmaskInterrupts() void {}
pub fn enableVirtualTimer() void {}
pub fn checkBootStack() void {}

pub fn waitForTimerMasked(ticks: u64) void {
    const start = readCounter();
    const limit = @min(ticks, 50_000);
    while (readCounter() -% start < limit) cpuRelax();
}

pub fn waitForInterruptMasked() void {
    cpuRelax();
}

pub fn systemOff() noreturn {
    asm volatile ("ud2");
    unreachable;
}

pub fn irqHandler() void {}

pub fn initSerial() void {
    out8(0x3f9, 0x00);
    out8(0x3fb, 0x80);
    out8(0x3f8, 0x01);
    out8(0x3f9, 0x00);
    out8(0x3fb, 0x03);
    out8(0x3fa, 0xc7);
    out8(0x3fc, 0x0b);
}
