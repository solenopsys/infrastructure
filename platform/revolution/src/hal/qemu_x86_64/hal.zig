pub const mmu = @import("mmu").WithoutAddressSpaces(.virtual_machine);

var ready_mask: u32 = 0;
var serial_lock: u32 = 0;

pub const core_count: u8 = 1;

fn out8(port: u16, value: u8) void {
    asm volatile ("outb %al, %dx"
        :
        : [port] "{dx}" (port),
          [value] "{al}" (value),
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
        : [eax] "={eax}" (eax),
          [ebx] "={ebx}" (ebx),
          [ecx] "={ecx}" (ecx),
          [edx] "={edx}" (edx),
        : [leaf] "{eax}" (leaf),
          [subleaf] "{ecx}" (subleaf),
    );
    return .{ eax, ebx, ecx, edx };
}

pub fn readCounter() u64 {
    var low: u32 = undefined;
    var high: u32 = undefined;
    asm volatile ("lfence\nrdtsc"
        : [low] "={eax}" (low),
          [high] "={edx}" (high),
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

const lapic_base: usize = 0xfee0_0000;
const lapic_svr_offset: usize = 0x0f0;
const lapic_lvt_timer_offset: usize = 0x320;
const lapic_timer_init_offset: usize = 0x380;
const lapic_timer_div_offset: usize = 0x3e0;
const lapic_timer_vector: u8 = 0x40;
const lapic_spurious_vector: u8 = 0xff;
const lapic_divide_by_16: u32 = 0x03;

const IdtGate = packed struct(u128) {
    offset_low: u16,
    selector: u16,
    ist: u3 = 0,
    zero0: u5 = 0,
    gate_type: u4 = 0xE,
    zero1: u1 = 0,
    dpl: u2 = 0,
    present: u1 = 1,
    offset_mid: u16,
    offset_high: u32,
    reserved: u32 = 0,

    fn interrupt(addr: u64, selector: u16) IdtGate {
        return .{
            .offset_low = @truncate(addr),
            .selector = selector,
            .offset_mid = @truncate(addr >> 16),
            .offset_high = @truncate(addr >> 32),
        };
    }
};

const Idtr = packed struct(u80) {
    limit: u16,
    base: u64,
};

extern const lapic_timer_isr: u8;
extern const lapic_spurious_isr: u8;

var idt: [256]IdtGate align(16) = @splat(@bitCast(@as(u128, 0)));
var idtr_bytes: [10]u8 align(8) = @splat(0);
var lapic_ready: bool = false;
var lapic_timer_hz: u64 = 0;

fn lapicWrite(offset: usize, value: u32) void {
    const reg: *volatile u32 = @ptrFromInt(lapic_base + offset);
    reg.* = value;
}

// Keep IF=0 during normal kernel execution (avoids asynchronous x86_64 red-zone
// clobbering); interrupts are enabled exclusively around the atomic `sti; hlt; cli`
// inside `waitForTimerMasked` / `waitForInterruptMasked`.
pub fn maskInterrupts() void {
    asm volatile ("cli" ::: .{ .memory = true });
}

pub fn unmaskInterrupts() void {}

fn codeSelector() u16 {
    return asm volatile ("mov %cs, %[selector]"
        : [selector] "=r" (-> u16),
    );
}

pub fn enableVirtualTimer() void {
    if (lapic_ready) return;
    // Mask legacy 8259 PIC IRQs (SeaBIOS leaves PIC mapped to vectors 0x08..0x0F).
    out8(0xa1, 0xff);
    out8(0x21, 0xff);
    const selector = codeSelector();
    // Populate all external IRQ vectors (0x20..0xFF) so VirtIO / APIC interrupts
    // cleanly wake HLT and EOI the LAPIC without ever triple-faulting.
    for (0x20..256) |vec| {
        idt[vec] = IdtGate.interrupt(@intFromPtr(&lapic_timer_isr), selector);
    }
    idt[lapic_spurious_vector] = IdtGate.interrupt(@intFromPtr(&lapic_spurious_isr), selector);
    const std = @import("std");
    std.mem.writeInt(u16, idtr_bytes[0..2], @sizeOf(@TypeOf(idt)) - 1, .little);
    std.mem.writeInt(u64, idtr_bytes[2..10], @intFromPtr(&idt), .little);
    asm volatile ("lidt (%[ptr])"
        :
        : [ptr] "r" (&idtr_bytes),
        : .{ .memory = true });

    // Enable Local APIC and configure one-shot timer on vector 0x40 (divide by 16).
    lapicWrite(lapic_svr_offset, 0x100 | @as(u32, lapic_spurious_vector));
    lapicWrite(lapic_timer_div_offset, lapic_divide_by_16);
    lapicWrite(lapic_lvt_timer_offset, lapic_timer_vector);
    lapicWrite(lapic_timer_init_offset, 0);

    // KVM paravirtualized CPUID leaf 0x40000010 EBX reports LAPIC bus frequency in kHz.
    var bus_hz: u64 = 1_000_000_000;
    const kvm_leaf = cpuid(0x4000_0000, 0);
    if (kvm_leaf[0] >= 0x4000_0010) {
        const bus_khz = cpuid(0x4000_0010, 0)[1];
        if (bus_khz != 0) bus_hz = @as(u64, bus_khz) * 1000;
    }
    lapic_timer_hz = @max(bus_hz / 16, 1);
    lapic_ready = true;
}

pub fn checkBootStack() void {}

pub fn waitForTimerMasked(ticks: u64) void {
    if (!lapic_ready or ticks == 0) {
        cpuRelax();
        return;
    }
    const tsc_hz = readCounterFrequency();
    const lapic_ticks: u128 = (@as(u128, ticks) * lapic_timer_hz) / tsc_hz;
    const clamped: u32 = @intCast(@max(@as(u128, 1), @min(lapic_ticks, @as(u128, 0xffff_ffff))));
    lapicWrite(lapic_timer_init_offset, clamped);
    // On x86, STI enables interrupts after the immediately following HLT instruction,
    // preventing lost wakeups between arming the timer and halting the vCPU.
    asm volatile ("sti\nhlt\ncli" ::: .{ .memory = true });
    lapicWrite(lapic_timer_init_offset, 0);
}

pub fn waitForInterruptMasked() void {
    if (!lapic_ready) {
        cpuRelax();
        return;
    }
    asm volatile ("sti\nhlt\ncli" ::: .{ .memory = true });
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

test "IdtGate encodes 64-bit interrupt gate fields cleanly" {
    const std = @import("std");
    const gate = IdtGate.interrupt(0x0000_0000_0123_4567, 0x08);
    try std.testing.expectEqual(@as(u16, 0x4567), gate.offset_low);
    try std.testing.expectEqual(@as(u16, 0x0123), gate.offset_mid);
    try std.testing.expectEqual(@as(u32, 0x0000_0000), gate.offset_high);
    try std.testing.expectEqual(@as(u16, 0x08), gate.selector);
    try std.testing.expectEqual(@as(u4, 0xE), gate.gate_type);
    try std.testing.expectEqual(@as(u1, 1), gate.present);
}

/// Check guest-visible features and enabled XMM/YMM state independently.
pub fn cryptoFeatures(comptime Features: type) Features {
    const max = cpuid(0, 0)[0];
    if (max < 1) return .{};
    const ecx = cpuid(1, 0)[2];
    const avx = (1 << 26) | (1 << 27) | (1 << 28);
    if (ecx & avx != avx) return .{};
    const xcr0 = asm volatile ("xgetbv"
        : [lo] "={eax}" (-> u32),
        : [index] "{ecx}" (@as(u32, 0)),
        : .{ .edx = true });
    if (xcr0 & 6 != 6) return .{};
    const ebx = if (max >= 7) cpuid(7, 0)[1] else 0;
    const aes = (1 << 25) | (1 << 1);
    const sha = (1 << 29) | (1 << 5);
    return .{ .aes = ecx & aes == aes, .sha256 = ebx & sha == sha };
}
