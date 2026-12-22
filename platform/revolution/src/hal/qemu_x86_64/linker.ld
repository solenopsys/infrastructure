ENTRY(_start)
SECTIONS
{
    /* Leave low firmware reservations free for large UEFI guests. */
    . = DEFINED(large_uefi_guest) ? 0x01800000 : 0x00100000;
    .multiboot : ALIGN(8) { KEEP(*(.multiboot)) }
    .text : ALIGN(4096) {
        KEEP(*(.text.boot))
        *(.text .text.*)
    }
    .rodata : ALIGN(4096) { *(.rodata .rodata.*) }
    .data : ALIGN(4096) { *(.data .data.*) }
    .note : ALIGN(4) { KEEP(*(.note.Xen)) }
    .bss (NOLOAD) : ALIGN(4096) {
        __bss_start = .;
        *(.bss .bss.* COMMON)
        __bss_end = .;
    }
    /DISCARD/ : { *(.comment) *(.eh_frame*) *(.note*) }
}
