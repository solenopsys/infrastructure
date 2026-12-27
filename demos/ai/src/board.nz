// QEMU microvm on x86, virt on Arm and RISC-V.
const arch = @import("builtin").cpu.arch;
pub const ram_base: usize = switch (arch) {
    .x86_64 => 0,
    .aarch64 => 0x40000000,
    .riscv64 => 0x80000000,
    else => @compileError("unsupported CASE board"),
};

fn inByte(port: u16) u8 {
    return asm volatile ("inb %dx, %al"
        : [value] "={al}" (-> u8),
        : [port] "{dx}" (port),
    );
}

fn mmio(comptime T: type, address: usize) T {
    const reg: *volatile T = @ptrFromInt(address);
    return reg.*;
}

pub fn receive() ?u8 {
    return switch (arch) {
        .x86_64 => if (inByte(0x3fd) & 1 != 0) inByte(0x3f8) else null,
        // PL011 FR.RXFE is set when the receive FIFO is empty.
        .aarch64 => if (mmio(u32, 0x09000018) & 0x10 == 0) @truncate(mmio(u32, 0x09000000)) else null,
        .riscv64 => if (mmio(u8, 0x10000005) & 1 != 0) mmio(u8, 0x10000000) else null,
        else => unreachable,
    };
}

// The RV64 HAL provides a 64 KiB stack per hart. The Zstandard decoder
// alone needs two 128 KiB buffers. Switch only the boot hart to a dedicated
// 512 KiB stack immediately below scratch, leaving the OS stacks intact.
pub fn enterRv64(entry: *const fn () callconv(.c) noreturn) noreturn {
    asm volatile (
        \\li t0, 0x6000
        \\csrs sstatus, t0
        \\mv sp, %[top]
        \\jr %[entry]
        :
        : [top] "r" (ram_base + (64 << 20)),
          [entry] "r" (entry),
        : .{ .t0 = true, .memory = true });
    unreachable;
}
