//! Platform-independent hardware memory isolation manager.
//!
//! Bridges the Owner capability tree (`domains.Tree`) with any HAL MMU backend
//! (`hal/mmu.Interface`). Higher layers never touch CPU page tables or VM details;
//! every mapping, protection change, revocation, and DMA authorization is checked
//! against Owner grants before invoking `Mmu`.
const std = @import("std");
const domains = @import("domains.zig");
const mmu = @import("mmu");

pub const RegionKind = enum(u8) {
    code,
    stack,
    private_data,
    shared_ipc,
    dma_buffer,
};

pub const Error = mmu.Error || error{
    UnknownOwner,
    AccessDenied,
    AlreadyMapped,
    NotFound,
};

pub fn Manager(comptime Mmu: type) type {
    return struct {
        const Self = @This();

        pub const max_domains: usize = 16;
        pub const max_mappings: usize = 64;

        pub const DomainSpace = struct {
            active: bool = false,
            domain_id: domains.Id = 0,
            space: mmu.AddressSpace = .{ .root = 0 },
        };

        pub const MappingRecord = struct {
            active: bool = false,
            owner: domains.Id = 0,
            recipient: domains.Id = 0,
            va: usize = 0,
            pa: usize = 0,
            length: usize = 0,
            rights: mmu.Rights = .{},
            kind: RegionKind = .private_data,
        };

        spaces: [max_domains]DomainSpace = @splat(.{}),
        mappings: [max_mappings]MappingRecord = @splat(.{}),

        pub fn init() Self {
            return .{};
        }

        fn findSpace(self: *Self, domain_id: domains.Id) ?*DomainSpace {
            for (&self.spaces) |*entry| {
                if (entry.active and entry.domain_id == domain_id) return entry;
            }
            return null;
        }

        pub fn addressSpace(self: *const Self, domain_id: domains.Id) ?mmu.AddressSpace {
            for (self.spaces) |entry| {
                if (entry.active and entry.domain_id == domain_id) return entry.space;
            }
            return null;
        }

        pub fn activeMappingsCount(self: *const Self) usize {
            var count: usize = 0;
            for (self.mappings) |m| {
                if (m.active) count += 1;
            }
            return count;
        }

        /// Create and bind a dedicated hardware AddressSpace to a domain in `tree`.
        pub fn createDomainSpace(self: *Self, tree: *domains.Tree, domain_id: domains.Id) Error!mmu.AddressSpace {
            if (!tree.exists(domain_id)) return error.UnknownOwner;
            if (self.findSpace(domain_id) != null) return error.Busy;

            for (&self.spaces) |*entry| {
                if (!entry.active) {
                    const space = try Mmu.createAddressSpace();
                    entry.* = .{
                        .active = true,
                        .domain_id = domain_id,
                        .space = space,
                    };
                    return space;
                }
            }
            return error.Exhausted;
        }

        /// Destroy a domain's AddressSpace. Requires `actor` to be an ancestor of `domain_id`
        /// and requires all mappings owned by or targeting `domain_id` to be revoked first.
        pub fn destroyDomainSpace(self: *Self, tree: *domains.Tree, actor: domains.Id, domain_id: domains.Id) Error!void {
            if (!tree.isUnder(domain_id, actor)) return error.AccessDenied;
            const entry = self.findSpace(domain_id) orelse return error.NotFound;

            for (self.mappings) |m| {
                if (m.active and (m.owner == domain_id or m.recipient == domain_id)) return error.Busy;
            }

            try Mmu.destroyAddressSpace(entry.space);
            entry.* = .{};
        }

        /// Map executable code pages (RX, strictly non-writable: W^X) into a domain's space.
        /// Executable code blocks are immutable system/MCB images supplied by the trusted loader.
        pub fn mapCode(self: *Self, domain_id: domains.Id, va: usize, pa: usize, length: usize) Error!void {
            const entry = self.findSpace(domain_id) orelse return error.NotFound;
            const rights: mmu.Rights = .{ .read = true, .write = false, .execute = true, .user = true };
            return self.insertMapping(domain_id, domain_id, entry.space, va, pa, length, rights, .code);
        }

        /// Map a domain's private EL0 stack (RW, non-executable) from pages owned by `domain_id`.
        pub fn mapStack(self: *Self, tree: *domains.Tree, domain_id: domains.Id, va: usize, first_page: u64, page_count: u64) Error!void {
            if (page_count == 0 or !tree.ownsPages(domain_id, first_page, page_count)) return error.AccessDenied;
            const entry = self.findSpace(domain_id) orelse return error.NotFound;
            const rights: mmu.Rights = .{ .read = true, .write = true, .execute = false, .user = true };
            const pa: usize = @intCast(first_page * mmu.page_size);
            const length: usize = @intCast(page_count * mmu.page_size);
            return self.insertMapping(domain_id, domain_id, entry.space, va, pa, length, rights, .stack);
        }

        /// Map private data pages (RW or RO, non-executable) owned by `domain_id`.
        pub fn mapPrivateData(
            self: *Self,
            tree: *domains.Tree,
            domain_id: domains.Id,
            va: usize,
            first_page: u64,
            page_count: u64,
            writable: bool,
        ) Error!void {
            if (page_count == 0 or !tree.ownsPages(domain_id, first_page, page_count)) return error.AccessDenied;
            const entry = self.findSpace(domain_id) orelse return error.NotFound;
            const rights: mmu.Rights = .{ .read = true, .write = writable, .execute = false, .user = true };
            const pa: usize = @intCast(first_page * mmu.page_size);
            const length: usize = @intCast(page_count * mmu.page_size);
            return self.insertMapping(domain_id, domain_id, entry.space, va, pa, length, rights, .private_data);
        }

        /// Share pages owned by `owner` into `recipient`'s AddressSpace (for zero-copy IPC).
        /// Cross-domain sharing requires `Grant.share` on `owner`.
        pub fn sharePages(
            self: *Self,
            tree: *domains.Tree,
            owner: domains.Id,
            recipient: domains.Id,
            va: usize,
            first_page: u64,
            page_count: u64,
            writable: bool,
        ) Error!void {
            if (page_count == 0 or !tree.ownsPages(owner, first_page, page_count)) return error.AccessDenied;
            if (owner != recipient and !tree.hasRight(owner, domains.Grant.share)) return error.AccessDenied;

            const recipient_entry = self.findSpace(recipient) orelse return error.NotFound;
            const rights: mmu.Rights = .{ .read = true, .write = writable, .execute = false, .user = true };
            const pa: usize = @intCast(first_page * mmu.page_size);
            const length: usize = @intCast(page_count * mmu.page_size);
            return self.insertMapping(owner, recipient, recipient_entry.space, va, pa, length, rights, .shared_ipc);
        }

        /// Change writability on an existing non-code mapping. Requires `actor` to be an ancestor of the owner.
        pub fn protectPages(self: *Self, tree: *domains.Tree, actor: domains.Id, recipient: domains.Id, va: usize, writable: bool) Error!void {
            const recipient_entry = self.findSpace(recipient) orelse return error.NotFound;
            for (&self.mappings) |*m| {
                if (!m.active or m.recipient != recipient or m.va != va) continue;
                if (!tree.isUnder(m.owner, actor)) return error.AccessDenied;
                if (m.kind == .code) return error.InvalidRights; // Code pages remain immutable RX (W^X).

                const new_rights: mmu.Rights = .{ .read = true, .write = writable, .execute = false, .user = true };
                const range: mmu.Range = .{ .address = m.va, .length = m.length };
                try Mmu.protect(recipient_entry.space, range, new_rights);
                try Mmu.tlbFlush(recipient_entry.space, range);
                m.rights = new_rights;
                return;
            }
            return error.Unmapped;
        }

        /// Revoke a mapping from `recipient`'s AddressSpace and invalidate TLB synchronously.
        pub fn revokePages(self: *Self, tree: *domains.Tree, actor: domains.Id, recipient: domains.Id, va: usize) Error!void {
            const recipient_entry = self.findSpace(recipient) orelse return error.NotFound;
            for (&self.mappings) |*m| {
                if (!m.active or m.recipient != recipient or m.va != va) continue;
                if (!tree.isUnder(m.owner, actor) and !tree.isUnder(m.recipient, actor)) return error.AccessDenied;

                const range: mmu.Range = .{ .address = m.va, .length = m.length };
                try Mmu.unmap(recipient_entry.space, range);
                try Mmu.tlbFlush(recipient_entry.space, range);
                m.* = .{};
                return;
            }
            return error.Unmapped;
        }

        /// Revoke every active mapping owned by or mapped into `domain_id`.
        pub fn revokeAllForDomain(self: *Self, tree: *domains.Tree, actor: domains.Id, domain_id: domains.Id) Error!usize {
            if (!tree.isUnder(domain_id, actor)) return error.AccessDenied;
            var revoked: usize = 0;
            for (&self.mappings) |*m| {
                if (!m.active) continue;
                if (m.owner != domain_id and m.recipient != domain_id) continue;
                const target_entry = self.findSpace(m.recipient) orelse return error.NotFound;
                const range: mmu.Range = .{ .address = m.va, .length = m.length };
                try Mmu.unmap(target_entry.space, range);
                try Mmu.tlbFlush(target_entry.space, range);
                m.* = .{};
                revoked += 1;
            }
            return revoked;
        }

        /// Switch the CPU's active address space to `domain_id`.
        pub fn activate(self: *Self, domain_id: domains.Id) Error!void {
            const entry = self.findSpace(domain_id) orelse return error.NotFound;
            try Mmu.switchAddressSpace(entry.space);
        }

        /// Enforce the DMA privilege boundary: only driver domains that hold the requested
        /// `device_mask` grant AND own the backing physical pages may register DMA buffers.
        /// Ordinary unprivileged routines (`devices == 0`) are unconditionally denied.
        pub fn authorizeDma(
            self: *const Self,
            tree: *domains.Tree,
            domain_id: domains.Id,
            device_mask: u64,
            first_page: u64,
            page_count: u64,
        ) Error!void {
            _ = self;
            if (device_mask == 0 or page_count == 0) return error.AccessDenied;
            if (!tree.exists(domain_id)) return error.UnknownOwner;
            if ((tree.availableDevices(domain_id) & device_mask) != device_mask) return error.AccessDenied;
            if (!tree.ownsPages(domain_id, first_page, page_count)) return error.AccessDenied;
        }

        fn insertMapping(
            self: *Self,
            owner: domains.Id,
            recipient: domains.Id,
            space: mmu.AddressSpace,
            va: usize,
            pa: usize,
            length: usize,
            rights: mmu.Rights,
            kind: RegionKind,
        ) Error!void {
            for (self.mappings) |m| {
                if (m.active and m.recipient == recipient) {
                    const end_a = va +| length;
                    const end_b = m.va +| m.length;
                    if (va < end_b and m.va < end_a) return error.AlreadyMapped;
                }
            }
            for (&self.mappings) |*m| {
                if (!m.active) {
                    try Mmu.map(space, .{ .address = va, .length = length }, pa, rights);
                    m.* = .{
                        .active = true,
                        .owner = owner,
                        .recipient = recipient,
                        .va = va,
                        .pa = pa,
                        .length = length,
                        .rights = rights,
                        .kind = kind,
                    };
                    return;
                }
            }
            return error.Exhausted;
        }
    };
}

test "MemoryIsolation enforces owner grants, W^X, sharing, protect, revocation and teardown" {
    const Backend = mmu.MockBackend(8, 32);
    const Mmu = mmu.Interface(Backend);
    Backend.reset();

    var tree = try domains.Tree.init(.{
        .cpus = 15,
        .first_page = 0x41000,
        .pages = 16,
        .devices = 0b11,
        .rights = domains.Grant.all,
        .delegate = domains.Grant.all,
    });
    const writer = try tree.create(domains.root, .{
        .cpus = 1,
        .first_page = 0x41000,
        .pages = 4,
        .devices = 0,
        .rights = domains.Grant.share,
    });
    const reader = try tree.create(domains.root, .{
        .cpus = 2,
        .first_page = 0x41004,
        .pages = 4,
        .devices = 0,
    });
    const driver = try tree.create(domains.root, .{
        .cpus = 4,
        .first_page = 0x41008,
        .pages = 4,
        .devices = 0b01,
    });

    var mgr = Manager(Mmu).init();
    const s_writer = try mgr.createDomainSpace(&tree, writer);
    const s_reader = try mgr.createDomainSpace(&tree, reader);
    _ = try mgr.createDomainSpace(&tree, driver);

    // Duplicate space creation rejected
    try std.testing.expectError(error.Busy, mgr.createDomainSpace(&tree, writer));

    // Code (RX), stack (RW), private data (RW)
    try mgr.mapCode(writer, 0x8000_1000, 0x4010_0000, mmu.page_size);
    try mgr.mapStack(&tree, writer, 0x8000_2000, 0x41001, 1);
    try mgr.mapPrivateData(&tree, writer, 0x8000_0000, 0x41000, 1, true);

    // Cannot make immutable code page writable (W^X)
    try std.testing.expectError(error.InvalidRights, mgr.protectPages(&tree, writer, writer, 0x8000_1000, true));

    // Writer shares page 0x41000 RO to reader at the SAME VA 0x8000_0000
    try mgr.sharePages(&tree, writer, reader, 0x8000_0000, 0x41000, 1, false);
    try std.testing.expectEqual(@as(usize, 0x4100_0000), Backend.lookup(s_writer, 0x8000_0000).?.pa);
    try std.testing.expectEqual(@as(usize, 0x4100_0000), Backend.lookup(s_reader, 0x8000_0000).?.pa);
    try std.testing.expect(Backend.lookup(s_writer, 0x8000_0000).?.rights.write);
    try std.testing.expect(!Backend.lookup(s_reader, 0x8000_0000).?.rights.write);

    // Reader lacks Grant.share, so cannot share its own page to writer
    try std.testing.expectError(error.AccessDenied, mgr.sharePages(&tree, reader, writer, 0x8000_3000, 0x41004, 1, false));

    // Writer cannot map reader's page
    try std.testing.expectError(error.AccessDenied, mgr.mapPrivateData(&tree, writer, 0x8000_4000, 0x41004, 1, true));

    // Protect downgrade on writer's own mapping
    try mgr.protectPages(&tree, writer, writer, 0x8000_0000, false);
    try std.testing.expect(!Backend.lookup(s_writer, 0x8000_0000).?.rights.write);

    // DMA authorization: driver with device bit 0b01 succeeds; non-driver writer/reader denied!
    try mgr.authorizeDma(&tree, driver, 0b01, 0x41008, 2);
    try std.testing.expectError(error.AccessDenied, mgr.authorizeDma(&tree, driver, 0b10, 0x41008, 1)); // wrong device
    try std.testing.expectError(error.AccessDenied, mgr.authorizeDma(&tree, driver, 0b01, 0x41000, 1)); // unowned page
    try std.testing.expectError(error.AccessDenied, mgr.authorizeDma(&tree, writer, 0b01, 0x41000, 1)); // non-driver!
    try std.testing.expectError(error.AccessDenied, mgr.authorizeDma(&tree, reader, 0b01, 0x41004, 1)); // non-driver!

    // Switch address spaces cleanly
    try Mmu.enable(s_writer);
    try mgr.activate(reader);
    try std.testing.expectEqual(s_reader.root, Backend.active_root);

    // Destroy blocked while mappings exist
    try std.testing.expectError(error.Busy, mgr.destroyDomainSpace(&tree, domains.root, writer));

    // Revoke all mappings for writer (including its shared page in reader) and destroy cleanly
    Mmu.disable();
    const revoked_writer = try mgr.revokeAllForDomain(&tree, domains.root, writer);
    try std.testing.expectEqual(@as(usize, 4), revoked_writer);
    try std.testing.expectEqual(@as(usize, 0), mgr.activeMappingsCount());

    try mgr.destroyDomainSpace(&tree, domains.root, writer);
    try mgr.destroyDomainSpace(&tree, domains.root, reader);
    try mgr.destroyDomainSpace(&tree, domains.root, driver);
}
