.section .text.boot, "ax"
.align 7
.global _start
.type _start, %function
_start:
    mrs     x19, mpidr_el1
    and     x19, x19, #0xff
    cbnz    x19, 2f

    // Only the boot CPU clears shared BSS. PSCI starts secondary CPUs later.
    adrp    x0, __bss_start
    add     x0, x0, :lo12:__bss_start
    adrp    x1, __bss_end
    add     x1, x1, :lo12:__bss_end
1:
    cmp     x0, x1
    b.hs    3f
    str     xzr, [x0], #8
    b       1b
3:
    adrp    x0, bss_ready
    add     x0, x0, :lo12:bss_ready
    mov     w1, #1
    stlr    w1, [x0]
    b       setup_cpu

2:  // Secondary CPUs wait until the boot CPU has initialized shared memory.
    adrp    x0, bss_ready
    add     x0, x0, :lo12:bss_ready
4:
    ldar    w1, [x0]
    cbz     w1, 4b
    b       setup_cpu

.global secondary_entry
.type secondary_entry, %function
secondary_entry:
    mrs     x19, mpidr_el1
    and     x19, x19, #0xff
    b       setup_cpu

setup_cpu:
    // CPU 0 has a configurable stack. Secondary stacks start beyond
    // its maximum extent and retain 256 KiB per CPU.
    adrp    x1, __stack_bottom
    add     x1, x1, :lo12:__stack_bottom
    add     x1, x1, x19, lsl #18
    cbnz    x19, 7f
    mov     x2, x1
    add     x3, x2, #4096
    mov     x4, #0x5555555555555555
8:
    str     x4, [x2], #8
    cmp     x2, x3
    b.lo    8b
    adrp    x2, revolution_boot_stack_bytes
    ldr     w2, [x2, :lo12:revolution_boot_stack_bytes]
    add     x1, x1, x2
    b       9f
7:
    add     x1, x1, #1048576
9:

    mrs     x0, CurrentEL
    cmp     x0, #0x8
    b.ne    5f
    msr     sp_el1, x1
    mov     x0, #0x80000000
    msr     hcr_el2, x0
    mov     x0, #3
    msr     cnthctl_el2, x0
    msr     cntvoff_el2, xzr
    mov     x0, #0x3c5
    msr     spsr_el2, x0
    adr     x0, enter_el1
    msr     elr_el2, x0
    isb
    eret
5:
    mov     sp, x1
    b       enter_el1

enter_el1:
    mrs     x0, sctlr_el1
    bic     x0, x0, #2
    msr     sctlr_el1, x0
    isb
    mrs     x0, cpacr_el1
    mov     x1, #0x300000
    orr     x0, x0, x1
    msr     cpacr_el1, x0
    isb
    adrp    x0, vectors
    add     x0, x0, :lo12:vectors
    msr     vbar_el1, x0
    isb
    mrs     x19, mpidr_el1
    and     x0, x19, #0xff
    bl      baremetal_main
6:
    wfi
    b       6b

.macro VECTOR handler
    b       \handler
    .space  124
.endm

.section .text.exceptions, "ax"
.balign 2048
.global vectors
vectors:
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR irq_entry
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR el0_sync_entry
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled

// General-purpose EL0 routine trampoline.
// Signature: void enter_el0_routine(u64 entry_va, u64 stack_top_va, u64 arg0, u64 arg1, El0Exit *exit_out)
// Saves EL1 callee-saved state on SP_EL1, switches to EL0t with isolated SP_EL0,
// and catches SVC or any synchronous EL0 fault in el0_sync_entry.
.global enter_el0_routine
.type enter_el0_routine, %function
enter_el0_routine:
    mrs     x9, daif
    msr     daifset, #0xf
    mrs     x10, sp_el0
    sub     sp, sp, #128
    stp     x19, x20, [sp, #0]
    stp     x21, x22, [sp, #16]
    stp     x23, x24, [sp, #32]
    stp     x25, x26, [sp, #48]
    stp     x27, x28, [sp, #64]
    stp     x29, x30, [sp, #80]
    stp     x9,  x10, [sp, #96]
    stp     x4,  xzr, [sp, #112]

    msr     sp_el0, x1
    mov     x9, #0x3c0
    msr     spsr_el1, x9
    msr     elr_el1, x0

    // Pass only arg0/arg1 to EL0 and scrub all other GPRs to prevent kernel info leaks.
    mov     x0, x2
    mov     x1, x3
    mov     x2, xzr
    mov     x3, xzr
    mov     x4, xzr
    mov     x5, xzr
    mov     x6, xzr
    mov     x7, xzr
    mov     x8, xzr
    mov     x9, xzr
    mov     x10, xzr
    mov     x11, xzr
    mov     x12, xzr
    mov     x13, xzr
    mov     x14, xzr
    mov     x15, xzr
    mov     x16, xzr
    mov     x17, xzr
    mov     x18, xzr
    mov     x19, xzr
    mov     x20, xzr
    mov     x21, xzr
    mov     x22, xzr
    mov     x23, xzr
    mov     x24, xzr
    mov     x25, xzr
    mov     x26, xzr
    mov     x27, xzr
    mov     x28, xzr
    mov     x29, xzr
    mov     x30, xzr
    eret

el0_sync_entry:
    // SP is SP_EL1, untouched while EL0 ran on SP_EL0.
    ldr     x4, [sp, #112]
    mrs     x5, esr_el1
    mrs     x6, far_el1
    mrs     x7, elr_el1
    str     x0, [x4, #0]
    str     x5, [x4, #8]
    str     x6, [x4, #16]
    str     x7, [x4, #24]

    ldp     x9,  x10, [sp, #96]
    ldp     x29, x30, [sp, #80]
    ldp     x27, x28, [sp, #64]
    ldp     x25, x26, [sp, #48]
    ldp     x23, x24, [sp, #32]
    ldp     x21, x22, [sp, #16]
    ldp     x19, x20, [sp, #0]
    add     sp, sp, #128
    msr     sp_el0, x10
    msr     daif, x9
    ret

// Page-aligned EL0 probe payloads mapped RX into isolated user address spaces.
.balign 4096
.global el0_probe_page
el0_probe_page:
.global el0_probe_mem
el0_probe_mem:
    // x0 = value (0 => read byte at 0x80000000; non-zero => write byte x0 to 0x80000000)
    mov     x2, #0x80000000
    cbz     x0, 1f
    strb    w0, [x2]
    svc     #0
1:
    ldrb    w0, [x2]
    svc     #0

.global el0_probe_stack_compute
el0_probe_stack_compute:
    // Uses isolated EL0 stack to compute (x0 * 3 + x1), stores u64 at [0x80000000], returns it in x0.
    sub     sp, sp, #32
    stp     x0, x1, [sp, #0]
    ldp     x2, x3, [sp, #0]
    add     x4, x2, x2
    add     x4, x4, x2
    add     x4, x4, x3
    str     x4, [sp, #16]
    ldr     x0, [sp, #16]
    mov     x5, #0x80000000
    str     x0, [x5]
    add     sp, sp, #32
    svc     #0

.global el0_probe_attack
el0_probe_attack:
    // x0 = 0 => attempt illegal read of kernel RAM (0x40000000)
    // x0 = 1 => attempt illegal execution of writable data page (0x80000000) (W^X check)
    cbnz    x0, 2f
    mov     x2, #0x40000000
    ldr     x0, [x2]
    svc     #0
2:
    mov     x2, #0x80000000
    br      x2
.balign 4096
exception_unhandled:
    b       exception_unhandled

irq_entry:
    sub     sp, sp, #176
    stp     x0, x1, [sp, #0]
    stp     x2, x3, [sp, #16]
    stp     x4, x5, [sp, #32]
    stp     x6, x7, [sp, #48]
    stp     x8, x9, [sp, #64]
    stp     x10, x11, [sp, #80]
    stp     x12, x13, [sp, #96]
    stp     x14, x15, [sp, #112]
    stp     x16, x17, [sp, #128]
    stp     x18, x30, [sp, #144]
    mrs     x0, nzcv
    str     x0, [sp, #160]
    bl      irq_handler_zig
    ldr     x0, [sp, #160]
    msr     nzcv, x0
    ldp     x18, x30, [sp, #144]
    ldp     x16, x17, [sp, #128]
    ldp     x14, x15, [sp, #112]
    ldp     x12, x13, [sp, #96]
    ldp     x10, x11, [sp, #80]
    ldp     x8, x9, [sp, #64]
    ldp     x6, x7, [sp, #48]
    ldp     x4, x5, [sp, #32]
    ldp     x2, x3, [sp, #16]
    ldp     x0, x1, [sp, #0]
    add     sp, sp, #176
    eret

.global psci_cpu_on
.type psci_cpu_on, %function
// i64 psci_cpu_on(u64 target_mpidr, u64 entrypoint)
psci_cpu_on:
    mov     x2, x1
    mov     x1, x0
    movz    x0, #0x8400, lsl #16
    movk    x0, #0x0003
    hvc     #0
    ret

.global psci_system_off
.type psci_system_off, %function
psci_system_off:
    movz    x0, #0x8400, lsl #16
    movk    x0, #0x0008
    hvc     #0
    ret

.global uart_lock
.type uart_lock, %function
uart_lock:
    adrp    x1, uart_lock_word
    add     x1, x1, :lo12:uart_lock_word
7:
    ldaxr   w0, [x1]
    cbnz    w0, 7b
    mov     w0, #1
    stxr    w2, w0, [x1]
    cbnz    w2, 7b
    ret

.global uart_unlock
.type uart_unlock, %function
uart_unlock:
    adrp    x1, uart_lock_word
    add     x1, x1, :lo12:uart_lock_word
    stlr    wzr, [x1]
    ret

.section .bss, "aw", %nobits
.align 3
.global bss_ready
bss_ready:
    .skip 4
.align 3
.global uart_lock_word
uart_lock_word:
    .skip 4
.align 3
.global booted_mask
booted_mask:
    .skip 4
.align 3
.global irq_seen_mask
irq_seen_mask:
    .skip 4
.align 3
.global idle_mask
idle_mask:
    .skip 4
.align 16
__stack_bottom:
    .skip 1835008 // 1 MiB boot stack + three 256 KiB secondary stacks
.global __stack_bottom
