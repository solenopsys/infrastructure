export fn microcore_entry(memory: [*]u8, capacity: usize) callconv(.c) usize {
    const message = "[disk-routine] Second Buddy program started\r\n";
    if (capacity < message.len) return 0;
    @memcpy(memory[0..message.len], message);
    return message.len;
}
