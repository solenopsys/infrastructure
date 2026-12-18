.section .multiboot, "a"
.balign 8
multiboot_header_start:
.long 0xe85250d6
.long 0
.long multiboot_header_end - multiboot_header_start
.long -(0xe85250d6 + (multiboot_header_end - multiboot_header_start))
.short 0
.short 0
.long 8
multiboot_header_end:

.section .note.Xen, "a", @note
.balign 4
.long 4
.long 4
.long 18
.asciz "Xen"
.balign 4
.long _start
.balign 4

.section .text.boot, "ax"
.code32
.global _start
.type _start, @function
_start:
    cli
    cld
    movl $stack_top, %esp

    // Multiboot enters with BSS unspecified. Clear it before using page tables.
    movl $__bss_start, %edi
    movl $__bss_end, %ecx
    subl %edi, %ecx
    xorl %eax, %eax
    rep stosb

    // Identity map 0..4 GiB using 2 MiB pages.
    movl $page_directories, %edi
    movl $page_directory_pointers, %eax
    orl $3, %eax
    movl %eax, page_map_l4
    movl $page_directories, %eax
    orl $3, %eax
    movl %eax, page_directory_pointers
    movl $page_directories + 4096, %eax
    orl $3, %eax
    movl %eax, page_directory_pointers + 8
    movl $page_directories + 8192, %eax
    orl $3, %eax
    movl %eax, page_directory_pointers + 16
    movl $page_directories + 12288, %eax
    orl $3, %eax
    movl %eax, page_directory_pointers + 24

    movl $page_directories, %edi
    xorl %ebx, %ebx
    movl $2048, %ecx
1:
    movl %ebx, %eax
    orl $0x83, %eax
    stosl
    xorl %eax, %eax
    stosl
    addl $0x200000, %ebx
    loop 1b

    // A VM may expose neither XSAVE nor AVX.
    movl $1, %eax
    cpuid
    movl %cr4, %eax
    orl $((1 << 5) | (1 << 9) | (1 << 10)), %eax
    andl $((1 << 26) | (1 << 28)), %ecx
    cmpl $((1 << 26) | (1 << 28)), %ecx
    jne 3f
    orl $(1 << 18), %eax
3:
    movl %eax, %cr4
    movl $page_map_l4, %eax
    movl %eax, %cr3

    movl $0xc0000080, %ecx
    rdmsr
    orl $(1 << 8), %eax
    wrmsr

    lgdt gdt_pointer
    movl %cr0, %eax
    andl $~(1 << 2), %eax
    orl $((1 << 31) | (1 << 1) | (1 << 5)), %eax
    movl %eax, %cr0
    ljmp $0x08, $long_mode_start

.code64
long_mode_start:
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movq $stack_top, %rsp
    xorq %rbp, %rbp
    // Enable x87 + SSE + AVX in XCR0 so host-accelerated VSR/AES/SHA instructions work.
    movl $1, %eax
    cpuid
    andl $((1 << 27) | (1 << 28)), %ecx
    cmpl $((1 << 27) | (1 << 28)), %ecx
    jne 4f
    xorl %ecx, %ecx
    xgetbv
    orl $7, %eax
    xsetbv
4:
    xorq %rdi, %rdi
    fninit
    call baremetal_main
2:
    cli
    hlt
    jmp 2b

.global lapic_timer_isr
.type lapic_timer_isr, @function
.balign 16
lapic_timer_isr:
    pushq %rax
    movl $0xfee000b0, %eax
    movl $0, (%rax)
    popq %rax
    iretq

.global lapic_spurious_isr
.type lapic_spurious_isr, @function
.balign 16
lapic_spurious_isr:
    iretq

.balign 8
gdt:
    .quad 0
    .quad 0x00af9a000000ffff
    .quad 0x00cf92000000ffff
gdt_end:
gdt_pointer:
    .word gdt_end - gdt - 1
    .long gdt

.section .bss, "aw", @nobits
.balign 16
stack_bottom:
    .skip 524288
stack_top:
.balign 4096
page_map_l4:
    .skip 4096
page_directory_pointers:
    .skip 4096
page_directories:
    .skip 16384
