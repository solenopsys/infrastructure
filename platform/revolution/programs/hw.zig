const greeting = "Hello from native hw!\r\n";

/// Native AArch64 program entry point. The loader supplies a private memory block.
export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    if (capacity < greeting.len) return 0;
    for (greeting, 0..) |byte, index| memory[index] = byte;
    return greeting.len;
}
