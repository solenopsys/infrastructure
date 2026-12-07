const Entry = *const fn ([*]u8, usize) callconv(.c) usize;

fn writeProbe(memory: [*]u8, capacity: usize) callconv(.c) usize {
    const text = "MCB2 RELOC PASS";
    if (capacity < text.len) return 1;
    @memcpy(memory[0..text.len], text);
    return text.len;
}

// Keeping an absolute function pointer in writable image data forces an
// AArch64 R_RELATIVE relocation in the ET_DYN test image.
export var target: Entry = writeProbe;

export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    return target(memory, capacity);
}
