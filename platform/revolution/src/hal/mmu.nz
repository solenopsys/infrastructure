//! Privileged guest MMU operations. The VM's stage-2 mappings belong to the hypervisor.
//!
//! All architecture-specific page table formats, TLB invalidation, and ASID/PCID
//! handling are hidden behind `Interface(Backend)` so higher layers (`MemoryIsolation`,
//! `Owner`, `RutineSet`) remain completely independent of CPU architecture and VM/hardware.
const std = @import("std");
const contract = @import("revolution-abi").hal;

pub const Platform = contract.Platform;
pub const AddressSpace = contract.AddressSpace;
pub const Range = contract.Range;
pub const Rights = contract.Rights;

pub const page_size: usize = 4096;

pub const Error = error{
    Unsupported,
    InvalidRange,
    InvalidRights,
    InvalidSpace,
    Busy,
    Unmapped,
    Exhausted,
    AlreadyEnabled,
};

/// Validate that a virtual range is non-empty, page-aligned, and does not overflow.
pub fn validateRange(range: Range) Error!void {
    if (range.length == 0) return error.InvalidRange;
    if (range.address % page_size != 0 or range.length % page_size != 0) return error.InvalidRange;
    _ = std.math.add(usize, range.address, range.length) catch return error.InvalidRange;
}

/// Validate page access rights, enforcing W^X (never writable and executable at once).
pub fn validateRights(rights: Rights) Error!void {
    if (rights.reserved != 0) return error.InvalidRights;
    if (!rights.read) return error.InvalidRights;
    if (rights.write and rights.execute) return error.InvalidRights;
}

pub fn Interface(comptime Backend: type) type {
    return struct {
        pub const platform = Backend.platform;
        pub const supports_address_spaces = Backend.supports_address_spaces;
        pub const page_bytes: usize = page_size;

        pub fn createAddressSpace() Error!AddressSpace {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.createAddressSpace();
        }

        pub fn destroyAddressSpace(space: AddressSpace) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.destroyAddressSpace(space);
        }

        pub fn map(space: AddressSpace, range: Range, physical: usize, rights: Rights) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            try validateRange(range);
            if (physical % page_size != 0) return error.InvalidRange;
            _ = std.math.add(usize, physical, range.length) catch return error.InvalidRange;
            try validateRights(rights);
            return Backend.map(space, range, physical, rights);
        }

        pub fn unmap(space: AddressSpace, range: Range) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            try validateRange(range);
            return Backend.unmap(space, range);
        }

        pub fn protect(space: AddressSpace, range: Range, rights: Rights) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            try validateRange(range);
            try validateRights(rights);
            return Backend.protect(space, range, rights);
        }

        pub fn switchAddressSpace(space: AddressSpace) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.switchAddressSpace(space);
        }

        pub fn tlbFlush(space: AddressSpace, range: Range) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            try validateRange(range);
            return Backend.tlbFlush(space, range);
        }

        pub fn enable(space: AddressSpace) Error!void {
            if (!supports_address_spaces) return error.Unsupported;
            return Backend.enable(space);
        }

        pub fn disable() void {
            if (!supports_address_spaces) return;
            Backend.disable();
        }

        pub fn isEnabled() bool {
            if (!supports_address_spaces) return false;
            return Backend.isEnabled();
        }
    };
}

pub fn WithoutAddressSpaces(comptime kind: Platform) type {
    return Interface(struct {
        pub const platform = kind;
        pub const supports_address_spaces = false;
    });
}

/// Deterministic in-memory mock backend for host unit tests of MMU-based isolation.
/// Models multiple address spaces, per-page mappings, active space switching, and TLB flushes.
pub fn MockBackend(comptime max_spaces: usize, comptime max_pages_per_space: usize) type {
    return struct {
        pub const platform: Platform = .hosted;
        pub const supports_address_spaces: bool = true;

        pub const PageMapping = struct {
            va: usize = 0,
            pa: usize = 0,
            rights: Rights = .{},
            mapped: bool = false,
        };

        const SpaceSlot = struct {
            in_use: bool = false,
            mappings: [max_pages_per_space]PageMapping = @splat(.{}),
        };

        var spaces: [max_spaces]SpaceSlot = @splat(.{});
        pub var active_root: usize = 0;
        pub var enabled: bool = false;
        pub var tlb_flush_count: usize = 0;
        pub var switch_count: usize = 0;

        pub fn reset() void {
            spaces = @splat(.{});
            active_root = 0;
            enabled = false;
            tlb_flush_count = 0;
            switch_count = 0;
        }

        fn findSlot(space: AddressSpace) Error!*SpaceSlot {
            if (space.root == 0 or space.root > max_spaces) return error.InvalidSpace;
            const slot = &spaces[space.root - 1];
            if (!slot.in_use) return error.InvalidSpace;
            return slot;
        }

        pub fn lookup(space: AddressSpace, va: usize) ?PageMapping {
            const slot = findSlot(space) catch return null;
            for (slot.mappings) |m| {
                if (m.mapped and m.va == va) return m;
            }
            return null;
        }

        pub fn mappedCount(space: AddressSpace) usize {
            const slot = findSlot(space) catch return 0;
            var count: usize = 0;
            for (slot.mappings) |m| {
                if (m.mapped) count += 1;
            }
            return count;
        }

        pub fn createAddressSpace() Error!AddressSpace {
            for (&spaces, 0..) |*slot, i| {
                if (!slot.in_use) {
                    slot.* = .{ .in_use = true };
                    return .{ .root = i + 1 };
                }
            }
            return error.Exhausted;
        }

        pub fn destroyAddressSpace(space: AddressSpace) Error!void {
            const slot = try findSlot(space);
            if (active_root == space.root) return error.Busy;
            for (slot.mappings) |m| {
                if (m.mapped) return error.Busy;
            }
            slot.* = .{};
        }

        pub fn map(space: AddressSpace, range: Range, physical: usize, rights: Rights) Error!void {
            const slot = try findSlot(space);
            const count = range.length / page_size;
            // First pass: check no overlap and enough free slots.
            var free_slots: usize = 0;
            for (slot.mappings) |m| {
                if (!m.mapped) {
                    free_slots += 1;
                } else if (m.va >= range.address and m.va < range.address + range.length) {
                    return error.Busy;
                }
            }
            if (free_slots < count) return error.Exhausted;

            // Second pass: commit mappings atomically.
            var page_idx: usize = 0;
            while (page_idx < count) : (page_idx += 1) {
                const va = range.address + page_idx * page_size;
                const pa = physical + page_idx * page_size;
                for (&slot.mappings) |*m| {
                    if (!m.mapped) {
                        m.* = .{ .va = va, .pa = pa, .rights = rights, .mapped = true };
                        break;
                    }
                }
            }
        }

        pub fn unmap(space: AddressSpace, range: Range) Error!void {
            const slot = try findSlot(space);
            const count = range.length / page_size;
            var page_idx: usize = 0;
            while (page_idx < count) : (page_idx += 1) {
                const va = range.address + page_idx * page_size;
                var found = false;
                for (slot.mappings) |m| {
                    if (m.mapped and m.va == va) {
                        found = true;
                        break;
                    }
                }
                if (!found) return error.Unmapped;
            }
            page_idx = 0;
            while (page_idx < count) : (page_idx += 1) {
                const va = range.address + page_idx * page_size;
                for (&slot.mappings) |*m| {
                    if (m.mapped and m.va == va) {
                        m.* = .{};
                        break;
                    }
                }
            }
            tlb_flush_count += 1;
        }

        pub fn protect(space: AddressSpace, range: Range, rights: Rights) Error!void {
            const slot = try findSlot(space);
            const count = range.length / page_size;
            var page_idx: usize = 0;
            while (page_idx < count) : (page_idx += 1) {
                const va = range.address + page_idx * page_size;
                var found = false;
                for (slot.mappings) |m| {
                    if (m.mapped and m.va == va) {
                        found = true;
                        break;
                    }
                }
                if (!found) return error.Unmapped;
            }
            page_idx = 0;
            while (page_idx < count) : (page_idx += 1) {
                const va = range.address + page_idx * page_size;
                for (&slot.mappings) |*m| {
                    if (m.mapped and m.va == va) {
                        m.rights = rights;
                        break;
                    }
                }
            }
            tlb_flush_count += 1;
        }

        pub fn switchAddressSpace(space: AddressSpace) Error!void {
            _ = try findSlot(space);
            active_root = space.root;
            switch_count += 1;
        }

        pub fn tlbFlush(space: AddressSpace, _: Range) Error!void {
            _ = try findSlot(space);
            tlb_flush_count += 1;
        }

        pub fn enable(space: AddressSpace) Error!void {
            if (enabled) return error.AlreadyEnabled;
            _ = try findSlot(space);
            active_root = space.root;
            enabled = true;
        }

        pub fn disable() void {
            enabled = false;
            active_root = 0;
        }

        pub fn isEnabled() bool {
            return enabled;
        }
    };
}

test "WithoutAddressSpaces rejects all privileged MMU operations" {
    const NoMmu = WithoutAddressSpaces(.virtual_machine);
    try std.testing.expect(!NoMmu.supports_address_spaces);
    try std.testing.expect(!NoMmu.isEnabled());
    try std.testing.expectError(error.Unsupported, NoMmu.createAddressSpace());
    try std.testing.expectError(error.Unsupported, NoMmu.map(.{ .root = 1 }, .{ .address = 0x1000, .length = 4096 }, 0x1000, .{}));
    try std.testing.expectError(error.Unsupported, NoMmu.unmap(.{ .root = 1 }, .{ .address = 0x1000, .length = 4096 }));
    try std.testing.expectError(error.Unsupported, NoMmu.protect(.{ .root = 1 }, .{ .address = 0x1000, .length = 4096 }, .{}));
    try std.testing.expectError(error.Unsupported, NoMmu.switchAddressSpace(.{ .root = 1 }));
    try std.testing.expectError(error.Unsupported, NoMmu.tlbFlush(.{ .root = 1 }, .{ .address = 0x1000, .length = 4096 }));
    try std.testing.expectError(error.Unsupported, NoMmu.destroyAddressSpace(.{ .root = 1 }));
}

test "MMU Interface enforces alignment, W^X, multi-page map/protect/unmap and lifecycle" {
    const Backend = MockBackend(4, 16);
    const Mmu = Interface(Backend);
    Backend.reset();

    const s1 = try Mmu.createAddressSpace();
    const s2 = try Mmu.createAddressSpace();
    try std.testing.expect(s1.root != s2.root);

    // Alignment and zero-length validation
    try std.testing.expectError(error.InvalidRange, Mmu.map(s1, .{ .address = 0x8000_0001, .length = 4096 }, 0x4000_0000, .{}));
    try std.testing.expectError(error.InvalidRange, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 0 }, 0x4000_0000, .{}));
    try std.testing.expectError(error.InvalidRange, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 100 }, 0x4000_0000, .{}));
    try std.testing.expectError(error.InvalidRange, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 4096 }, 0x4000_0001, .{}));

    // W^X and rights validation
    try std.testing.expectError(error.InvalidRights, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 4096 }, 0x4000_0000, .{ .write = true, .execute = true }));
    try std.testing.expectError(error.InvalidRights, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 4096 }, 0x4000_0000, .{ .read = false }));
    try std.testing.expectError(error.InvalidRights, Mmu.map(s1, .{ .address = 0x8000_0000, .length = 4096 }, 0x4000_0000, .{ .reserved = 1 }));

    // Multi-page mapping + overlap rejection
    const range: Range = .{ .address = 0x8000_0000, .length = 2 * page_size };
    try Mmu.map(s1, range, 0x4100_0000, .{ .write = true });
    try std.testing.expectEqual(@as(usize, 2), Backend.mappedCount(s1));
    try std.testing.expectError(error.Busy, Mmu.map(s1, .{ .address = 0x8000_1000, .length = page_size }, 0x4200_0000, .{}));

    // Same VA in another space is completely isolated
    try Mmu.map(s2, .{ .address = 0x8000_0000, .length = page_size }, 0x4200_0000, .{ .execute = true });
    try std.testing.expectEqual(@as(usize, 0x4100_0000), Backend.lookup(s1, 0x8000_0000).?.pa);
    try std.testing.expectEqual(@as(usize, 0x4200_0000), Backend.lookup(s2, 0x8000_0000).?.pa);

    // Protect downgrade RW -> RO
    try Mmu.protect(s1, .{ .address = 0x8000_0000, .length = page_size }, .{ .write = false });
    try std.testing.expect(!Backend.lookup(s1, 0x8000_0000).?.rights.write);
    try std.testing.expect(Backend.lookup(s1, 0x8000_1000).?.rights.write);

    // Enable, switch, destroy guards
    try Mmu.enable(s1);
    try std.testing.expect(Mmu.isEnabled());
    try std.testing.expectError(error.AlreadyEnabled, Mmu.enable(s1));
    try std.testing.expectError(error.Busy, Mmu.destroyAddressSpace(s1));

    try Mmu.switchAddressSpace(s2);
    try std.testing.expectEqual(s2.root, Backend.active_root);
    try Mmu.unmap(s1, range);
    try Mmu.destroyAddressSpace(s1);

    Mmu.disable();
    try std.testing.expect(!Mmu.isEnabled());
    try Mmu.unmap(s2, .{ .address = 0x8000_0000, .length = page_size });
    try Mmu.destroyAddressSpace(s2);
}
