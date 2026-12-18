.section .text.boot, "ax"
.balign 16
.global _start
.type _start, @function
_start:
    // OpenSBI may select any boot hart. It must run the logical CPU 0
    // initialization (including crypto self-tests) before secondary entry.
    li s0, 0
    la t0, __bss_start
    la t1, __bss_end
1:
    bgeu t0, t1, 2f
    sd zero, 0(t0)
    addi t0, t0, 8
    j 1b
2:
    la t0, boot_hart
    sd a0, 0(t0)
    fence rw, rw
    la t0, bss_ready
    li t1, 1
    sw t1, 0(t0)
    j setup_hart

.global secondary_entry
.type secondary_entry, @function
secondary_entry:
    mv s0, a1                    // SBI opaque argument carries the hart ID.
3:
    la t0, bss_ready
    lw t1, 0(t0)
    beqz t1, 3b
    fence r, rw
    j setup_hart

setup_hart:
    la sp, __stack_bottom
    slli t0, s0, 16
    add sp, sp, t0
    li t0, 65536
    add sp, sp, t0
    csrw sscratch, s0
    mv a0, s0
    call baremetal_main
4:
    wfi
    j 4b

.section .text.exceptions, "ax"
.balign 16
.global supervisor_trap_vector
.type supervisor_trap_vector, @function
supervisor_trap_vector:
    addi sp, sp, -256
    sd ra,   8(sp)
    sd gp,  24(sp)
    sd tp,  32(sp)
    sd t0,  40(sp)
    sd t1,  48(sp)
    sd t2,  56(sp)
    sd s0,  64(sp)
    sd s1,  72(sp)
    sd a0,  80(sp)
    sd a1,  88(sp)
    sd a2,  96(sp)
    sd a3, 104(sp)
    sd a4, 112(sp)
    sd a5, 120(sp)
    sd a6, 128(sp)
    sd a7, 136(sp)
    sd s2, 144(sp)
    sd s3, 152(sp)
    sd s4, 160(sp)
    sd s5, 168(sp)
    sd s6, 176(sp)
    sd s7, 184(sp)
    sd s8, 192(sp)
    sd s9, 200(sp)
    sd s10, 208(sp)
    sd s11, 216(sp)
    sd t3, 224(sp)
    sd t4, 232(sp)
    sd t5, 240(sp)
    sd t6, 248(sp)
    call irq_handler_zig
    ld ra,   8(sp)
    ld gp,  24(sp)
    ld tp,  32(sp)
    ld t0,  40(sp)
    ld t1,  48(sp)
    ld t2,  56(sp)
    ld s0,  64(sp)
    ld s1,  72(sp)
    ld a0,  80(sp)
    ld a1,  88(sp)
    ld a2,  96(sp)
    ld a3, 104(sp)
    ld a4, 112(sp)
    ld a5, 120(sp)
    ld a6, 128(sp)
    ld a7, 136(sp)
    ld s2, 144(sp)
    ld s3, 152(sp)
    ld s4, 160(sp)
    ld s5, 168(sp)
    ld s6, 176(sp)
    ld s7, 184(sp)
    ld s8, 192(sp)
    ld s9, 200(sp)
    ld s10, 208(sp)
    ld s11, 216(sp)
    ld t3, 224(sp)
    ld t4, 232(sp)
    ld t5, 240(sp)
    ld t6, 248(sp)
    addi sp, sp, 256
    sret

.section .bss, "aw", @nobits
.balign 8
.global boot_hart
boot_hart:
    .skip 8
.global bss_ready
bss_ready:
    .skip 8
.balign 16
.global __stack_bottom
__stack_bottom:
    .skip 262144
