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
    add     x1, x1, #524288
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
    VECTOR user_probe_return
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled
    VECTOR exception_unhandled

// The only EL0 entry here is a fixed, stackless load/store probe.
// Keep the privileged return PC and interrupt state on the EL1 stack.
.global user_probe
user_probe:
    mrs x9, daif
    msr daifset, #0xf
    stp x30, x9, [sp, #-16]!
    mov x9, #0x3c0
    msr spsr_el1, x9
    mov x9, #0x80000000
    add x9, x9, #4096
    msr elr_el1, x9
    eret
user_probe_return:
    mrs x0, esr_el1
    lsr x0, x0, #26
    mov x9, #0x3c5
    msr spsr_el1, x9
    adr x9, 1f
    msr elr_el1, x9
    eret
1:
    ldp x30, x9, [sp], #16
    msr daif, x9
    ret

.balign 4096
.global user_probe_code
user_probe_code:
    mov x1, #0x80000000
    cbz x0, 1f
    strb w0, [x1]
    svc #0
1:  ldrb w0, [x1]
    svc #0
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
    .skip 1310720
.global __stack_bottom
