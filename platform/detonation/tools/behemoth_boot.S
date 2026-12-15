.section .text.boot, "ax"
.global _start
_start:
    mov x0, #0x46000000
    mov sp, x0
    mov x0, #0x300000
    msr cpacr_el1, x0
    isb
    bl guest
