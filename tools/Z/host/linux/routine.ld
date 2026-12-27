ENTRY(microcore_entry)
EXTERN(microcore_entry)

PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
    link PT_LOAD FLAGS(4);
}

SECTIONS {
    . = 0;
    .text : { *(.text .text.*) } :code
    .rodata : { *(.rodata .rodata.*) } :code
    . = ALIGN(4096);
    .data : { *(.data .data.*) *(.got .got.*) } :data
    .bss : { *(.bss .bss.* COMMON) } :data
    /* Linker tables are consumed by the packer and excluded from the image. */
    . = ALIGN(4096);
    .dynsym : { *(.dynsym) } :link
    .dynstr : { *(.dynstr) } :link
    .hash : { *(.hash) } :link
    .gnu.hash : { *(.gnu.hash) } :link
    .rela.dyn : { *(.rela.*) } :link
    .dynamic : { *(.dynamic) } :link
    /DISCARD/ : { *(.comment) *(.eh_frame*) *(.note*) }
}
