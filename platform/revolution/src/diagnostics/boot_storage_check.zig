//! Optional cold-boot check of the block device's persistent scratch area.
const std = @import("std");
const SectorDevice = @import("revolution-abi").storage.SectorDevice;
const block_size = @import("storage_abi").block_size;
const marker = "REVOLUTION-DISK-RESTART-1";
const legacy_marker = "DETONATION-DISK-RESTART-1";

pub fn check(device: SectorDevice) ![]const u8 {
    var bytes: [block_size]u8 align(64) = undefined;
    try device.read(device.context, 0, &bytes);
    if (std.mem.startsWith(u8, &bytes, marker) or std.mem.startsWith(u8, &bytes, legacy_marker))
        return "[revolution] BOOT DISK RESTART PASS\r\n";
    if (!std.mem.allEqual(u8, &bytes, 0)) return error.UnexpectedDiskData;

    @memcpy(bytes[0..marker.len], marker);
    try device.write(device.context, 0, &bytes);
    try device.flush(device.context);
    var readback: [block_size]u8 align(64) = undefined;
    try device.read(device.context, 0, &readback);
    if (!std.mem.eql(u8, &bytes, &readback)) return error.StorageReadbackMismatch;
    return "[revolution] BOOT DISK WRITE+FLUSH PASS\r\n";
}
