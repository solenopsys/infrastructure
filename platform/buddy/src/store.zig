const std = @import("std");
const fmt = @import("format.zig");
const alloc_mod = @import("allocator.zig");
const has_file_io = @import("builtin").os.tag == .linux;
const IoUring = if (has_file_io) std.os.linux.IoUring else void;

pub const WriteOp = struct {
    offset: u64,
    bytes: []const u8,
};

pub const BlockDevice = struct {
    context: *anyopaque,
    read: *const fn (*anyopaque, u64, []u8) anyerror!void,
    write: *const fn (*anyopaque, u64, []const u8) anyerror!void,
    flush: *const fn (*anyopaque) anyerror!void,
    write_batch: ?*const fn (*anyopaque, []const WriteOp) anyerror!void = null,
};

extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;
extern "c" fn close(fd: c_int) c_int;
extern "c" fn pread(fd: c_int, buf: [*]u8, count: usize, offset: i64) isize;
extern "c" fn pwrite(fd: c_int, buf: [*]const u8, count: usize, offset: i64) isize;
extern "c" fn ftruncate(fd: c_int, length: i64) c_int;
extern "c" fn fsync(fd: c_int) c_int;
extern "c" fn lseek(fd: c_int, offset: i64, whence: c_int) i64;
extern "c" fn mkstemp(template: [*:0]u8) c_int;
extern "c" fn unlink(path: [*:0]const u8) c_int;
extern "c" fn clock_gettime(clock_id: c_int, ts: *Timespec) c_int;
const Timespec = extern struct { sec: i64, nsec: i64 };

const O_RDWR: c_int = 2;
const O_CREAT: c_int = 64;
const O_CLOEXEC: c_int = 0x80000;

pub const ProfileStats = extern struct {
    allocator_ns: u64 = 0,
    allocator_ops: u64 = 0,
    hash_ns: u64 = 0,
    hash_ops: u64 = 0,
    tree_read_ns: u64 = 0,
    tree_read_ops: u64 = 0,
    payload_read_ns: u64 = 0,
    payload_read_ops: u64 = 0,
    tree_write_ns: u64 = 0,
    tree_write_ops: u64 = 0,
    payload_write_ns: u64 = 0,
    payload_write_ops: u64 = 0,
    header_write_ns: u64 = 0,
    header_write_ops: u64 = 0,
};

pub const ProfileDetails = struct {
    payload_buffer_ns: u64 = 0,
    payload_buffer_ops: u64 = 0,
    leaf_page_prepare_ns: u64 = 0,
    leaf_page_prepare_ops: u64 = 0,
    branch_page_prepare_ns: u64 = 0,
    branch_page_prepare_ops: u64 = 0,
    tree_insert_ns: u64 = 0,
    tree_insert_ops: u64 = 0,
    index_update_ns: u64 = 0,
    index_update_ops: u64 = 0,
    branch_cache_copy_ns: u64 = 0,
    branch_cache_copy_ops: u64 = 0,
    get_buffer_alloc_ns: u64 = 0,
    get_buffer_alloc_ops: u64 = 0,
    write_batch_ns: u64 = 0,
    write_batch_ops: u64 = 0,
    read_batch_ns: u64 = 0,
    read_batch_ops: u64 = 0,
    startup_branch_page_reads: u64 = 0,
    startup_leaf_page_reads: u64 = 0,
    startup_route_ns: u64 = 0,
    startup_route_ops: u64 = 0,
    startup_index_insert_ns: u64 = 0,
    startup_index_insert_ops: u64 = 0,
    startup_payload_read_batches: u64 = 0,
};

const PendingPayloadWrite = struct { offset: u64, bytes: []const u8 };
const PendingPageWrite = struct { offset: u64, bytes: [fmt.page_size]u8 };
const StartupEntry = struct { leaf_ref: fmt.NodeRef, data_ref: fmt.DataRef, len: usize };
const MetadataPageLoad = struct { offset: u64, kind: fmt.PageKind };

pub const Store = struct {
    allocator: std.mem.Allocator,
    fd: c_int,
    ring: IoUring = undefined,
    device: ?BlockDevice = null,
    buddy: alloc_mod.BuddyBlocks,
    header: fmt.ContainerHeader,
    index: std.AutoHashMap([32]u8, fmt.DataRef),
    branch_cache: std.AutoHashMap(u64, fmt.BranchPage),
    leaf_cache: std.AutoHashMap(u64, fmt.LeafPage),
    leaf_hashes: std.AutoHashMap(u64, [32]u8),
    reserved_metadata_pages: std.AutoHashMap(u64, u16),
    root_slot: u1 = 0,
    needs_reopen: bool = false,
    group: ?*Group = null,
    active_leaf_page: u64 = 0,
    active_branch_page: u64 = 0,
    profiling: bool = false,
    profile: ProfileStats = .{},
    profile_details: ProfileDetails = .{},
    batch_mode: bool = false,
    pending_header: bool = false,
    pending_payloads: std.ArrayListUnmanaged(PendingPayloadWrite) = .empty,
    pending_pages: std.ArrayListUnmanaged(PendingPageWrite) = .empty,
    pending_page_slots: std.AutoHashMap(u64, usize),

    pub fn enableProfiling(self: *Store, enabled: bool) void {
        self.profiling = enabled;
    }

    pub fn resetProfile(self: *Store) void {
        self.profile = .{};
        self.profile_details = .{};
    }

    pub fn openFile(allocator: std.mem.Allocator, path: [*:0]const u8, initial_megabytes: u64) !Store {
        return openFileInternal(allocator, path, initial_megabytes, false);
    }

    /// Opens a file and retains timing counters for the startup index rebuild.
    /// Profiling is disabled again before this function returns.
    pub fn openFileProfiled(allocator: std.mem.Allocator, path: [*:0]const u8, initial_megabytes: u64) !Store {
        return openFileInternal(allocator, path, initial_megabytes, true);
    }

    fn openFileInternal(allocator: std.mem.Allocator, path: [*:0]const u8, initial_megabytes: u64, profile_startup: bool) !Store {
        if (initial_megabytes == 0) return error.InvalidManagedSize;
        const initial = std.math.mul(u64, initial_megabytes, 1024 * 1024) catch return error.SizeOverflow;
        var ring = try IoUring.init(512, 0);
        errdefer ring.deinit();
        const fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, @as(c_int, 0o644));
        if (fd < 0) return error.OpenFailed;
        errdefer _ = close(fd);
        const end = try fileSize(fd);
        if (end == 0) {
            if (ftruncate(fd, @intCast(initial)) != 0) return error.ResizeFailed;
            return openStorage(allocator, fd, ring, null, initial, null, profile_startup);
        }
        var header: fmt.ContainerHeader = undefined;
        try ringReadExact(&ring, fd, std.mem.asBytes(&header), 0);
        return openStorage(allocator, fd, ring, null, end, header, profile_startup);
    }

    /// Opens a dedicated extent. The device must support sector reads and writes,
    /// isolate writes to the addressed sectors, and honor flush ordering.
    pub fn openDevice(allocator: std.mem.Allocator, device: BlockDevice, size: u64) !Store {
        const managed_bytes = size - size % fmt.macro_size;
        if (managed_bytes == 0) return error.InvalidManagedSize;
        var page: [fmt.page_size]u8 = undefined;
        try device.read(device.context, 0, &page);
        const root = try fmt.deviceRoot(&page, managed_bytes);
        var store = try openStorage(allocator, -1, undefined, device, managed_bytes, if (root) |r| r.header else null, false);
        errdefer store.deinit();
        store.root_slot = if (root) |r| r.slot else 0;
        if (store.header.managed_bytes < managed_bytes) {
            try store.buddy.grow(managed_bytes - store.header.managed_bytes);
            store.header.managed_bytes = managed_bytes;
        }
        return store;
    }

    fn openStorage(allocator: std.mem.Allocator, fd: c_int, ring: IoUring, device: ?BlockDevice, size: u64, previous: ?fmt.ContainerHeader, profile_startup: bool) !Store {
        const header = previous orelse fmt.ContainerHeader{
            .magic_bytes = fmt.magic.*,
            .version = fmt.format_version,
            .header_bytes = @sizeOf(fmt.ContainerHeader),
            .flags = 0,
            .root_ref = 0,
            .managed_bytes = size,
            .generation = if (device == null) 1 else 0,
            .checksum = 0,
            .reserved = @splat(0),
        };
        if (!std.mem.eql(u8, &header.magic_bytes, fmt.magic) or (device == null and header.version != fmt.format_version) or
            header.managed_bytes % fmt.macro_size != 0 or header.managed_bytes > size) return error.InvalidFormat;
        var buddy = try alloc_mod.BuddyBlocks.init(allocator, header.managed_bytes);
        buddy.reserve(0, 0) catch |err| {
            buddy.deinit();
            return err;
        };
        var store = Store{
            .allocator = allocator,
            .fd = fd,
            .ring = ring,
            .device = device,
            .buddy = buddy,
            .header = header,
            .index = .init(allocator),
            .branch_cache = .init(allocator),
            .leaf_cache = .init(allocator),
            .leaf_hashes = .init(allocator),
            .reserved_metadata_pages = .init(allocator),
            .pending_page_slots = .init(allocator),
        };
        errdefer store.deinitMemory();
        store.profiling = profile_startup;
        if (previous != null) {
            try store.rebuildIndex();
        } else if (device == null) {
            try store.writeHeader();
        }
        store.profiling = false;
        return store;
    }

    pub fn deinit(self: *Store) void {
        self.deinitMemory();
        if (has_file_io and self.device == null) {
            self.ring.deinit();
            _ = close(self.fd);
        }
    }

    fn deinitMemory(self: *Store) void {
        if (self.group) |group| self.allocator.destroy(group);
        self.index.deinit();
        self.branch_cache.deinit();
        self.leaf_cache.deinit();
        self.leaf_hashes.deinit();
        self.reserved_metadata_pages.deinit();
        self.pending_payloads.deinit(self.allocator);
        self.pending_pages.deinit(self.allocator);
        self.pending_page_slots.deinit();
        self.buddy.deinit();
    }

    pub fn flush(self: *Store) !void {
        if (self.needs_reopen) return error.NeedsReopen;
        if (self.device) |device| return device.flush(device.context);
        try self.writeHeader();
        if (!has_file_io) return error.Unsupported;
        _ = try self.ring.fsync(0, self.fd, 0);
        const submitted = try self.ring.submit_and_wait(1);
        if (submitted != 1) return error.RingSubmitFailed;
        const cqe = try self.ring.copy_cqe();
        if (cqe.res != 0) return error.SyncFailed;
    }

    pub fn grow(self: *Store, megabytes: u64) !void {
        if (megabytes == 0) return error.InvalidGrowth;
        const added = std.math.mul(u64, megabytes, 1024 * 1024) catch return error.SizeOverflow;
        const target = std.math.add(u64, self.header.managed_bytes, added) catch return error.SizeOverflow;
        if (!has_file_io or self.device != null) return error.Unsupported;
        if (ftruncate(self.fd, @intCast(target)) != 0) return error.ResizeFailed;
        try self.growBytes(target);
    }

    fn growBytes(self: *Store, target: u64) !void {
        try self.buddy.grow(target - self.header.managed_bytes);
        self.header.managed_bytes = target;
        self.header.generation +%= 1;
        try self.writeHeader();
    }

    pub fn put(self: *Store, payload: []const u8) ![32]u8 {
        if (self.needs_reopen) return error.NeedsReopen;
        const class = try fmt.classForLength(payload.len);
        const hash_started = self.profileStart();
        const digest = fmt.hash(payload);
        self.profileHash(hash_started);
        if (self.device != null) {
            try self.putVerifiedGroup(&.{payload}, &.{digest});
            return digest;
        }
        if (self.index.get(digest)) |existing| {
            const block_size = try fmt.classSize(existing.size_class);
            const bytes = try self.readPayload(existing, @intCast(block_size));
            defer self.allocator.free(bytes);
            if (!std.mem.eql(u8, &fmt.hash(bytes), &digest)) return error.IntegrityError;
            return digest;
        }
        const offset = try self.allocateBlock(class);
        errdefer self.buddy.release(offset, class) catch {};
        const size = try fmt.classSize(class);
        // classForLength only accepts exact power-of-two block sizes, so the
        // caller's bytes already fill the selected class; no padded copy is needed.
        try self.writePayload(payload, offset);
        const data_ref = try fmt.DataRef.init(offset, class);
        const leaf_ref = try self.allocNode(.leaf);
        errdefer self.freeNode(leaf_ref) catch {};
        const leaf_started = self.profileStart();
        var leaf = try self.readLeaf(leaf_ref);
        if (leaf.data[leaf_ref.slot] != 0) return error.CorruptTree;
        leaf.header.entry_count += 1;
        leaf.data[leaf_ref.slot] = data_ref.raw();
        leaf.payload_len[leaf_ref.slot] = @intCast(size);
        self.profileDetail(&self.profile_details.leaf_page_prepare_ns, &self.profile_details.leaf_page_prepare_ops, leaf_started);
        try self.writePage(leaf_ref, std.mem.asBytes(&leaf));
        const insert_started = self.profileStart();
        try self.insertLeaf(leaf_ref, digest);
        self.profileDetail(&self.profile_details.tree_insert_ns, &self.profile_details.tree_insert_ops, insert_started);
        errdefer self.removeLeafFromTree(leaf_ref, digest) catch {};
        const index_started = self.profileStart();
        try self.index.put(digest, data_ref);
        errdefer _ = self.index.remove(digest);
        try self.leaf_hashes.put(leaf_ref.raw(), digest);
        errdefer _ = self.leaf_hashes.remove(leaf_ref.raw());
        self.profileDetail(&self.profile_details.index_update_ns, &self.profile_details.index_update_ops, index_started);
        self.header.generation +%= 1;
        try self.writeHeader();
        return digest;
    }

    /// Inserts a group of blocks. Input slices remain borrowed until this call returns;
    /// payload bytes are submitted directly from those slices, without staging copies.
    /// Sector devices publish groups of up to group_limit independently. On failure
    /// earlier groups can already be durable. File-backed writes use their own queue.
    pub fn putMany(self: *Store, payloads: []const []const u8, digests: [][32]u8) !void {
        if (payloads.len != digests.len) return error.LengthMismatch;
        if (!has_file_io or self.device != null) {
            var pos: usize = 0;
            while (pos < payloads.len) : (pos += group_limit) {
                const end = @min(pos + group_limit, payloads.len);
                for (payloads[pos..end], digests[pos..end]) |payload, *digest| digest.* = fmt.hash(payload);
                try self.putVerifiedGroup(payloads[pos..end], digests[pos..end]);
            }
            return;
        }
        var first: usize = 0;
        while (first < payloads.len) {
            const end = @min(first + 250, payloads.len);
            self.batch_mode = true;
            for (payloads[first..end], digests[first..end]) |payload, *digest| {
                digest.* = self.put(payload) catch |err| {
                    self.batch_mode = false;
                    self.submitPendingWrites() catch {};
                    return err;
                };
            }
            self.batch_mode = false;
            try self.submitPendingWrites();
            first = end;
        }
    }

    pub fn get(self: *Store, digest: [32]u8) !?[]u8 {
        if (self.needs_reopen) return error.NeedsReopen;
        const ref = self.index.get(digest) orelse return null;
        const size = try fmt.classSize(ref.size_class);
        const bytes = try self.readPayload(ref, @intCast(size));
        const hash_started = self.profileStart();
        const actual_hash = fmt.hash(bytes);
        self.profileHash(hash_started);
        if (!std.mem.eql(u8, &actual_hash, &digest)) {
            self.allocator.free(bytes);
            return if (self.index.contains(digest)) error.IntegrityError else null;
        }
        return bytes;
    }

    /// Reads into caller-owned memory, without allocating or copying a result buffer.
    pub fn getInto(self: *Store, digest: [32]u8, out: []u8) !bool {
        if (self.needs_reopen) return error.NeedsReopen;
        const ref = self.index.get(digest) orelse return false;
        const size = try fmt.classSize(ref.size_class);
        if (out.len != size) return error.InvalidOutputLength;
        try self.readExact(out, ref.offset());
        const hash_started = self.profileStart();
        const actual_hash = fmt.hash(out);
        self.profileHash(hash_started);
        if (!std.mem.eql(u8, &actual_hash, &digest)) return error.IntegrityError;
        return true;
    }

    pub fn outputLength(self: *const Store, digest: [32]u8) ?usize {
        const ref = self.index.get(digest) orelse return null;
        return fmt.classSize(ref.size_class) catch null;
    }

    /// Reads and verifies blocks directly into caller-owned output slices in ring batches.
    pub fn getMany(self: *Store, digests: []const [32]u8, outputs: []const []u8) !void {
        if (digests.len != outputs.len) return error.LengthMismatch;
        if (!has_file_io or self.device != null) {
            for (digests, outputs) |digest, out| {
                if (!try self.getInto(digest, out)) return error.NotFound;
            }
            return;
        }
        var first: usize = 0;
        while (first < digests.len) {
            const end = @min(first + 128, digests.len);
            const count = end - first;
            const io_started = self.profileStart();
            for (digests[first..end], outputs[first..end]) |digest, out| {
                const ref = self.index.get(digest) orelse return error.NotFound;
                const size = try fmt.classSize(ref.size_class);
                if (out.len != size) return error.InvalidOutputLength;
                const sqe = try self.ring.read(0, self.fd, .{ .buffer = out }, ref.offset());
                sqe.user_data = out.len;
            }
            const submitted = try self.ring.submit_and_wait(@intCast(count));
            if (submitted != count) return error.RingSubmitFailed;
            for (0..count) |_| {
                const cqe = try self.ring.copy_cqe();
                if (cqe.res < 0 or cqe.res == 0 or @as(usize, @intCast(cqe.res)) != cqe.user_data)
                    return error.ReadFailed;
            }
            self.profileDetail(&self.profile_details.read_batch_ns, &self.profile_details.read_batch_ops, io_started);
            for (digests[first..end], outputs[first..end]) |digest, out| {
                const hash_started = self.profileStart();
                const actual = fmt.hash(out);
                self.profileHash(hash_started);
                if (!std.mem.eql(u8, &actual, &digest)) return error.IntegrityError;
            }
            first = end;
        }
    }

    pub fn has(self: *Store, digest: [32]u8) bool {
        return self.index.contains(digest);
    }

    pub fn delete(self: *Store, digest: [32]u8) !bool {
        if (self.needs_reopen) return error.NeedsReopen;
        const ref = self.index.get(digest) orelse return false;
        if (self.header.root_ref == 0) return false;
        const found = self.findLeaf(digest) catch return false;
        const len: usize = @intCast(try fmt.classSize(ref.size_class));
        const payload = try self.readPayload(ref, len);
        defer self.allocator.free(payload);
        if (!std.mem.eql(u8, &fmt.hash(payload), &digest)) return error.IntegrityError;
        if (self.device != null) {
            try self.deleteDevice(&found, ref, digest);
            return true;
        }
        try self.removeLeafFromTree(found.leaf, digest);
        _ = self.index.remove(digest);
        _ = self.leaf_hashes.remove(found.leaf.raw());
        try self.buddy.release(ref.offset(), ref.size_class);
        try self.freeNode(found.leaf);
        if (found.parent) |p| try self.freeNode(p);
        self.header.generation +%= 1;
        try self.writeHeader();
        return true;
    }

    const PathEntry = struct { ref: fmt.NodeRef, next_raw: u64, bit_index: u8, side: u1 };
    const Found = struct {
        leaf: fmt.NodeRef,
        parent: ?fmt.NodeRef = null,
        grand: ?fmt.NodeRef = null,
        side: u1 = 0,
        parent_side: u1 = 0,
        path: [256]PathEntry = undefined,
        path_len: usize = 0,
    };

    fn findLeaf(self: *Store, digest: [32]u8) !Found {
        return self.findFrom(self.header.root_ref, digest, null);
    }

    fn findFrom(self: *Store, root: u64, digest: [32]u8, group: ?*Group) !Found {
        if (root == 0) return error.NotFound;
        var current = fmt.NodeRef.fromRaw(root);
        var parent: ?fmt.NodeRef = null;
        var grand: ?fmt.NodeRef = null;
        var side: u1 = 0;
        var parent_side: u1 = 0;
        var path: [256]PathEntry = undefined;
        var path_len: usize = 0;
        while (current.pageKind() == .branch) {
            if (path_len == path.len) return error.CorruptTree;
            const branch: *const fmt.BranchPage = (if (group) |g| g.staged(current) else null) orelse try self.readBranchPtr(current);
            const bit = branch.bit_index[current.slot];
            const child_side = fmt.bitAt(digest, bit);
            const next_raw = if (child_side == 0) branch.child0[current.slot] else branch.child1[current.slot];
            path[path_len] = .{ .ref = current, .next_raw = next_raw, .bit_index = bit, .side = child_side };
            path_len += 1;
            grand = parent;
            parent = current;
            parent_side = side;
            side = child_side;
            current = fmt.NodeRef.fromRaw(next_raw);
            if (current.raw() == 0) return error.CorruptTree;
        }
        return .{ .leaf = current, .parent = parent, .grand = grand, .side = side, .parent_side = parent_side, .path = path, .path_len = path_len };
    }

    fn insertLeaf(self: *Store, leaf: fmt.NodeRef, digest: [32]u8) !void {
        if (self.header.root_ref == 0) {
            self.header.root_ref = leaf.raw();
            return;
        }
        const candidate = try self.findLeaf(digest);
        const candidate_hash = try self.hashAtLeaf(candidate.leaf);
        if (std.mem.eql(u8, &candidate_hash, &digest)) return error.DuplicateHash;
        var differing: u8 = 0;
        while (differing < 255 and fmt.bitAt(candidate_hash, differing) == fmt.bitAt(digest, differing)) : (differing += 1) {}
        if (differing >= 256) return error.DuplicateHash;
        var parent_ref: ?fmt.NodeRef = null;
        var parent_side: u1 = 0;
        var current = fmt.NodeRef.fromRaw(self.header.root_ref);
        for (candidate.path[0..candidate.path_len]) |entry| {
            if (entry.bit_index >= differing) break;
            parent_ref = entry.ref;
            parent_side = entry.side;
            current = fmt.NodeRef.fromRaw(entry.next_raw);
        }
        const branch_ref = try self.allocNode(.branch);
        const branch_started = self.profileStart();
        var branch = try self.readBranch(branch_ref);
        if (branch.child0[branch_ref.slot] != 0 or branch.child1[branch_ref.slot] != 0)
            return error.CorruptTree;
        branch.header.entry_count += 1;
        branch.bit_index[branch_ref.slot] = differing;
        if (fmt.bitAt(digest, differing) == 0) {
            branch.child0[branch_ref.slot] = leaf.raw();
            branch.child1[branch_ref.slot] = current.raw();
        } else {
            branch.child0[branch_ref.slot] = current.raw();
            branch.child1[branch_ref.slot] = leaf.raw();
        }
        self.profileDetail(&self.profile_details.branch_page_prepare_ns, &self.profile_details.branch_page_prepare_ops, branch_started);
        try self.writePage(branch_ref, std.mem.asBytes(&branch));
        if (parent_ref) |p| {
            var parent_page = try self.readBranch(p);
            if (parent_side == 0) parent_page.child0[p.slot] = branch_ref.raw() else parent_page.child1[p.slot] = branch_ref.raw();
            try self.writePage(p, std.mem.asBytes(&parent_page));
        } else self.header.root_ref = branch_ref.raw();
    }

    fn removeLeafFromTree(self: *Store, leaf: fmt.NodeRef, digest: [32]u8) !void {
        const found = try self.findLeaf(digest);
        if (found.leaf.raw() != leaf.raw()) return error.CorruptTree;
        if (found.parent) |parent| {
            const p = try self.readBranch(parent);
            const sibling_raw = if (found.side == 0) p.child1[parent.slot] else p.child0[parent.slot];
            if (found.grand) |grand| {
                var g = try self.readBranch(grand);
                if (found.parent_side == 0) g.child0[grand.slot] = sibling_raw else g.child1[grand.slot] = sibling_raw;
                try self.writePage(grand, std.mem.asBytes(&g));
            } else self.header.root_ref = sibling_raw;
        } else self.header.root_ref = 0;
    }

    const DeviceMutation = struct {
        const Page = struct { offset: u64, nodes: u16 };
        pages: [1 + branch_pages]Page = undefined,
        page_count: usize = 0,
        payloads: [group_limit]fmt.DataRef = undefined,
        payload_count: usize = 0,

        fn allocatePage(self: *DeviceMutation, store: *Store, kind: fmt.PageKind) !fmt.NodeRef {
            if (self.page_count == self.pages.len) return error.CorruptTree;
            const offset = try store.allocateBlock(0);
            self.pages[self.page_count] = .{ .offset = offset, .nodes = 0 };
            self.page_count += 1;
            return fmt.NodeRef.init(offset / fmt.page_size, 0, kind);
        }

        fn countNodes(self: *DeviceMutation, nodes: u16) void {
            self.pages[self.page_count - 1].nodes = nodes;
        }

        fn discard(self: *const DeviceMutation, store: *Store) void {
            if (store.needs_reopen) return;
            for (self.pages[0..self.page_count]) |page| {
                store.buddy.release(page.offset, 0) catch {
                    store.needs_reopen = true;
                };
            }
            for (self.payloads[0..self.payload_count]) |ref| store.buddy.release(ref.offset(), ref.size_class) catch {
                store.needs_reopen = true;
            };
        }
    };

    pub const group_limit = 8;
    const branch_pages = (256 * group_limit + 239) / 240;

    // Reused working space, never part of either committed tree. New ancestors
    // are edited in place when several inserts share the same prefix.
    const Group = struct {
        leaf: fmt.LeafPage,
        branches: [branch_pages]fmt.BranchPage,
        retired: [256 * group_limit]fmt.NodeRef,
        retired_count: usize,
        mutation: DeviceMutation,

        fn staged(self: *Group, ref: fmt.NodeRef) ?*fmt.BranchPage {
            for (self.mutation.pages[1..self.mutation.page_count], 0..) |page, i| {
                if (page.offset == ref.pageOffset()) return &self.branches[i];
            }
            return null;
        }

        fn addBranch(self: *Group, store: *Store, branch: Branch) !u64 {
            const m = &self.mutation;
            if (m.page_count == 1 or m.pages[m.page_count - 1].nodes == 240) {
                _ = try m.allocatePage(store, .branch);
                self.branches[m.page_count - 2] = std.mem.zeroes(fmt.BranchPage);
            }
            const page = &self.branches[m.page_count - 2];
            const slot = page.header.entry_count;
            page.child0[slot] = branch.children[0];
            page.child1[slot] = branch.children[1];
            page.bit_index[slot] = branch.bit;
            page.header.entry_count += 1;
            m.countNodes(page.header.entry_count);
            return (try fmt.NodeRef.init(m.pages[m.page_count - 1].offset / fmt.page_size, slot, .branch)).raw();
        }

        fn insert(self: *Group, store: *Store, root: u64, leaf: fmt.NodeRef, hashes: []const [32]u8) !u64 {
            if (root == 0) return leaf.raw();
            const digest = hashes[leaf.slot];
            const found = try store.findFrom(root, digest, self);
            const old_hash = if (found.leaf.page == leaf.page) hashes[found.leaf.slot] else try store.hashAtLeaf(found.leaf);
            var differing: usize = 0;
            while (differing < 256 and fmt.bitAt(old_hash, @intCast(differing)) == fmt.bitAt(digest, @intCast(differing))) : (differing += 1) {}
            if (differing == 256) return error.DuplicateHash;
            var subtree = root;
            var depth: usize = 0;
            for (found.path[0..found.path_len]) |entry| {
                if (entry.bit_index >= differing) break;
                subtree = entry.next_raw;
                depth += 1;
            }
            const bit: u8 = @intCast(differing);
            const pair = if (fmt.bitAt(digest, bit) == 0) [2]u64{ leaf.raw(), subtree } else [2]u64{ subtree, leaf.raw() };
            var child = try self.addBranch(store, .{ .children = pair, .bit = bit });
            while (depth > 0) {
                depth -= 1;
                const entry = found.path[depth];
                const slot = entry.ref.slot;
                if (self.staged(entry.ref)) |page| {
                    if (entry.side == 0) page.child0[slot] = child else page.child1[slot] = child;
                    return root;
                }
                const old = try store.readBranchPtr(entry.ref);
                const children = if (entry.side == 0) [2]u64{ child, old.child1[slot] } else [2]u64{ old.child0[slot], child };
                child = try self.addBranch(store, .{ .children = children, .bit = entry.bit_index });
                self.retired[self.retired_count] = entry.ref;
                self.retired_count += 1;
            }
            return child;
        }
    };

    /// Owner-only fast path. The caller must already have verified SHA-256
    /// over the immutable payloads. One root publication per nonempty group.
    pub fn putVerifiedGroup(self: *Store, payloads: []const []const u8, digests: []const [32]u8) !void {
        if (self.needs_reopen) return error.NeedsReopen;
        const device = self.device orelse return error.Unsupported;
        if (payloads.len != digests.len or payloads.len > group_limit) return error.LengthMismatch;
        var hashes: [group_limit][32]u8 = undefined;
        var pending: [group_limit][]const u8 = undefined;
        var count: usize = 0;
        outer: for (payloads, digests) |payload, digest| {
            const class = try fmt.classForLength(payload.len);
            if (self.index.get(digest)) |existing| {
                if (existing.size_class != class) return error.IntegrityError;
                continue;
            }
            for (hashes[0..count]) |prior| if (std.mem.eql(u8, &prior, &digest)) continue :outer;
            hashes[count] = digest;
            pending[count] = payload;
            count += 1;
        }
        if (count == 0) return;
        if (self.group == null) self.group = try self.allocator.create(Group);
        const g = self.group.?;
        g.retired_count = 0;
        g.leaf = std.mem.zeroes(fmt.LeafPage);
        g.leaf.header.kind = @backingInt(fmt.PageKind.leaf);
        g.leaf.header.entry_count = @intCast(count);
        g.mutation = .{};
        const m = &g.mutation;
        errdefer m.discard(self);
        try self.index.ensureUnusedCapacity(@intCast(count));
        try self.leaf_hashes.ensureUnusedCapacity(@intCast(count));
        var ops: [group_limit + 1 + branch_pages]WriteOp = undefined;
        var refs: [group_limit]fmt.NodeRef = undefined;
        var root = self.header.root_ref;
        for (pending[0..count], 0..) |payload, i| {
            const class = try fmt.classForLength(payload.len);
            const offset = try self.allocateBlock(class);
            const data = fmt.DataRef.init(offset, class) catch |err| {
                try self.buddy.release(offset, class);
                return err;
            };
            m.payloads[i] = data;
            m.payload_count += 1;
            g.leaf.data[i] = data.raw();
            g.leaf.payload_len[i] = @intCast(payload.len);
            ops[i] = .{ .offset = offset, .bytes = payload };
        }
        const first = try m.allocatePage(self, .leaf);
        m.countNodes(@intCast(count));
        ops[count] = .{ .offset = first.pageOffset(), .bytes = std.mem.asBytes(&g.leaf) };
        for (0..count) |i| {
            refs[i] = try fmt.NodeRef.init(first.page, @intCast(i), .leaf);
            root = try g.insert(self, root, refs[i], hashes[0..count]);
        }
        for (m.pages[1..m.page_count], 0..) |page, i| {
            ops[count + 1 + i] = .{ .offset = page.offset, .bytes = std.mem.asBytes(&g.branches[i]) };
        }
        const writes = ops[0 .. count + m.page_count];
        if (device.write_batch) |batch| {
            try batch(device.context, writes);
        } else {
            for (writes) |op| try self.writeExact(op.bytes, op.offset);
        }
        try self.publishDeviceRoot(m, root);
        for (0..count) |i| {
            self.index.putAssumeCapacity(hashes[i], m.payloads[i]);
            self.leaf_hashes.putAssumeCapacity(refs[i].raw(), hashes[i]);
        }
        for (g.retired[0..g.retired_count]) |ref| try self.retireDeviceNode(ref);
        self.needs_reopen = false;
    }

    fn deleteDevice(self: *Store, found: *const Found, data: fmt.DataRef, digest: [32]u8) !void {
        var mutation: DeviceMutation = .{};
        errdefer mutation.discard(self);
        const path = found.path[0..found.path_len];
        const root = if (found.parent) |parent| blk: {
            const page = try self.readBranchPtr(parent);
            const sibling = if (found.side == 0) page.child1[parent.slot] else page.child0[parent.slot];
            break :blk try self.copyDevicePath(&mutation, path[0 .. path.len - 1], sibling);
        } else 0;
        try self.publishDeviceRoot(&mutation, root);
        _ = self.index.remove(digest);
        _ = self.leaf_hashes.remove(found.leaf.raw());
        try self.retireDeviceNode(found.leaf);
        for (path) |entry| try self.retireDeviceNode(entry.ref);
        try self.buddy.release(data.offset(), data.size_class);
        self.needs_reopen = false;
    }

    const Branch = struct { children: [2]u64, bit: u8 };

    // Copy only the ancestors whose child changes. Pack the new nodes into
    // fresh pages so a torn write cannot damage a previously reachable node.
    fn copyDevicePath(self: *Store, mutation: *DeviceMutation, path: []const PathEntry, child: u64) !u64 {
        var root = child;
        var remaining = path.len;
        while (remaining != 0) {
            const ref = try mutation.allocatePage(self, .branch);
            var page = std.mem.zeroes(fmt.BranchPage);
            while (page.header.entry_count < page.child0.len) {
                const branch = blk: {
                    if (remaining == 0) break;
                    remaining -= 1;
                    const entry = path[remaining];
                    const old = try self.readBranchPtr(entry.ref);
                    const children = if (entry.side == 0)
                        [2]u64{ root, old.child1[entry.ref.slot] }
                    else
                        [2]u64{ old.child0[entry.ref.slot], root };
                    break :blk Branch{ .children = children, .bit = entry.bit_index };
                };
                const slot = page.header.entry_count;
                page.child0[slot] = branch.children[0];
                page.child1[slot] = branch.children[1];
                page.bit_index[slot] = branch.bit;
                page.header.entry_count += 1;
                root = (try fmt.NodeRef.init(ref.page, slot, .branch)).raw();
            }
            try self.writeExact(std.mem.asBytes(&page), ref.pageOffset());
            mutation.countNodes(page.header.entry_count);
        }
        return root;
    }

    fn publishDeviceRoot(self: *Store, mutation: *const DeviceMutation, root: u64) !void {
        try self.reserved_metadata_pages.ensureUnusedCapacity(@intCast(mutation.page_count));
        var header = self.header;
        header.version = fmt.device_version;
        header.root_ref = root;
        header.generation = try std.math.add(u64, header.generation, 1);
        header.seal();
        const device = self.device.?;
        try device.flush(device.context);
        const slot = self.root_slot ^ 1;
        var sector: [fmt.root_slot_size]u8 = @splat(0);
        @memcpy(sector[0..@sizeOf(fmt.ContainerHeader)], std.mem.asBytes(&header));
        // A failed write or flush can leave either root committed. Reopen
        // before reusing any allocations once publication has been attempted.
        self.needs_reopen = true;
        try device.write(device.context, @as(u64, slot) * fmt.root_slot_size, &sector);
        try device.flush(device.context);
        self.header = header;
        self.root_slot = slot;
        for (mutation.pages[0..mutation.page_count]) |page| {
            self.reserved_metadata_pages.putAssumeCapacityNoClobber(page.offset, page.nodes);
        }
    }

    fn retireDeviceNode(self: *Store, ref: fmt.NodeRef) !void {
        const offset = ref.pageOffset();
        const live = self.reserved_metadata_pages.getPtr(offset) orelse return error.CorruptTree;
        live.* -= 1;
        if (live.* != 0) return;
        _ = self.reserved_metadata_pages.remove(offset);
        _ = self.branch_cache.remove(offset);
        _ = self.leaf_cache.remove(offset);
        try self.buddy.release(offset, 0);
    }

    fn readBranch(self: *Store, ref: fmt.NodeRef) !fmt.BranchPage {
        return (try self.readBranchPtr(ref)).*;
    }

    fn readBranchPtr(self: *Store, ref: fmt.NodeRef) !*const fmt.BranchPage {
        if (ref.slot >= 240 or !self.validNode(ref)) return error.CorruptTree;
        if (self.branch_cache.getPtr(ref.pageOffset())) |page| {
            if (page.header.kind != @backingInt(fmt.PageKind.branch)) return error.CorruptTree;
            return page;
        }
        var page = std.mem.zeroes(fmt.BranchPage);
        const started = self.profileStart();
        try self.readExact(std.mem.asBytes(&page), ref.pageOffset());
        self.profileTreeRead(started);
        if (self.profiling) self.profile_details.startup_branch_page_reads += 1;
        if (page.header.kind != @backingInt(fmt.PageKind.branch)) return error.CorruptTree;
        if (self.device != null and self.branch_cache.count() >= 64) self.branch_cache.clearRetainingCapacity();
        try self.cacheBranch(ref, page);
        return self.branch_cache.getPtr(ref.pageOffset()).?;
    }

    fn readLeaf(self: *Store, ref: fmt.NodeRef) !fmt.LeafPage {
        return (try self.readLeafPtr(ref)).*;
    }

    fn readLeafPtr(self: *Store, ref: fmt.NodeRef) !*const fmt.LeafPage {
        if (ref.slot >= 340 or !self.validNode(ref)) return error.CorruptTree;
        if (self.leaf_cache.getPtr(ref.pageOffset())) |page| {
            if (page.header.kind != @backingInt(fmt.PageKind.leaf)) return error.CorruptTree;
            return page;
        }
        var page = std.mem.zeroes(fmt.LeafPage);
        const started = self.profileStart();
        try self.readExact(std.mem.asBytes(&page), ref.pageOffset());
        self.profileTreeRead(started);
        if (self.profiling) self.profile_details.startup_leaf_page_reads += 1;
        if (page.header.kind != @backingInt(fmt.PageKind.leaf)) return error.CorruptTree;
        if (self.device != null and self.leaf_cache.count() >= 32) self.leaf_cache.clearRetainingCapacity();
        try self.leaf_cache.put(ref.pageOffset(), page);
        return self.leaf_cache.getPtr(ref.pageOffset()).?;
    }

    fn hashAtLeaf(self: *Store, ref: fmt.NodeRef) ![32]u8 {
        if (self.leaf_hashes.get(ref.raw())) |digest| return digest;
        const page = try self.readLeafPtr(ref);
        const data_ref = fmt.DataRef.fromRaw(page.data[ref.slot]);
        const size = try fmt.classSize(data_ref.size_class);
        if (page.payload_len[ref.slot] != size) return error.CorruptTree;
        const bytes = try self.readPayload(data_ref, @intCast(size));
        defer self.allocator.free(bytes);
        const started = self.profileStart();
        const digest = fmt.hash(bytes);
        self.profileHash(started);
        try self.leaf_hashes.put(ref.raw(), digest);
        return digest;
    }

    fn payloadLengthFor(self: *Store, digest: [32]u8) ?usize {
        const found = self.findLeaf(digest) catch return null;
        const page = self.readLeafPtr(found.leaf) catch return null;
        return page.payload_len[found.leaf.slot];
    }

    fn rebuildIndex(self: *Store) !void {
        if (self.header.root_ref == 0) return;
        if (self.device != null) return self.rebuildDeviceIndex();
        var stack = std.ArrayList(fmt.NodeRef).empty;
        defer stack.deinit(self.allocator);
        var entries = std.ArrayList(StartupEntry).empty;
        defer entries.deinit(self.allocator);
        try stack.append(self.allocator, fmt.NodeRef.fromRaw(self.header.root_ref));
        while (stack.items.len != 0) {
            var refs: [128]fmt.NodeRef = undefined;
            var ref_count: usize = 0;
            while (ref_count < refs.len) {
                const ref = stack.pop() orelse break;
                refs[ref_count] = ref;
                ref_count += 1;
            }
            try self.prefetchMetadataPages(refs[0..ref_count]);
            for (refs[0..ref_count]) |ref| {
                if (ref.pageKind() == .branch) {
                    const b = try self.readBranchPtr(ref);
                    const a = fmt.NodeRef.fromRaw(b.child0[ref.slot]);
                    const c = fmt.NodeRef.fromRaw(b.child1[ref.slot]);
                    try stack.append(self.allocator, a);
                    try stack.append(self.allocator, c);
                    try self.reserveMetadataPage(ref.pageOffset());
                    if (b.header.entry_count < b.child0.len) self.active_branch_page = ref.pageOffset();
                } else {
                    const leaf = try self.readLeafPtr(ref);
                    const data = fmt.DataRef.fromRaw(leaf.data[ref.slot]);
                    const len: usize = @intCast(try fmt.classSize(data.size_class));
                    if (leaf.payload_len[ref.slot] != len) return error.CorruptTree;
                    try self.reserveMetadataPage(ref.pageOffset());
                    if (leaf.header.entry_count < leaf.data.len) self.active_leaf_page = ref.pageOffset();
                    try self.buddy.reserve(data.offset(), data.size_class);
                    try entries.append(self.allocator, .{ .leaf_ref = ref, .data_ref = data, .len = len });
                }
            }
        }

        // Gather all leaf references first, then read payloads in bounded batches.
        // The tree walk discovers independent offsets, so one io_uring submission
        // can overlap many payload reads instead of paying one submit/wait per leaf.
        var first: usize = 0;
        while (first < entries.items.len) {
            var end = first;
            var batch_bytes: usize = 0;
            while (end < entries.items.len and end - first < 128) {
                const next_size = entries.items[end].len;
                if (end != first and batch_bytes + next_size > 4 * 1024 * 1024) break;
                batch_bytes += next_size;
                end += 1;
            }
            const batch_count = end - first;
            const bytes = try self.allocator.alloc(u8, batch_bytes);
            defer self.allocator.free(bytes);
            var cursor: usize = 0;
            const read_started = self.profileStart();
            if (!has_file_io or self.device != null) {
                for (entries.items[first..end]) |entry| {
                    try self.readExact(bytes[cursor .. cursor + entry.len], entry.data_ref.offset());
                    cursor += entry.len;
                }
            } else {
                for (entries.items[first..end]) |entry| {
                    const payload = bytes[cursor .. cursor + entry.len];
                    const sqe = try self.ring.read(0, self.fd, .{ .buffer = payload }, entry.data_ref.offset());
                    sqe.user_data = entry.len;
                    cursor += entry.len;
                }
                const submitted = try self.ring.submit_and_wait(@intCast(batch_count));
                if (submitted != batch_count) return error.RingSubmitFailed;
                for (0..batch_count) |_| {
                    const cqe = try self.ring.copy_cqe();
                    if (cqe.res < 0 or cqe.res == 0 or @as(usize, @intCast(cqe.res)) != cqe.user_data)
                        return error.ReadFailed;
                }
            }
            if (self.profiling) {
                self.profile.payload_read_ns += self.profileElapsed(read_started);
                self.profile.payload_read_ops += batch_count;
                self.profile_details.startup_payload_read_batches += 1;
            }

            cursor = 0;
            for (entries.items[first..end]) |entry| {
                const payload = bytes[cursor .. cursor + entry.len];
                const hash_started = self.profileStart();
                const digest = fmt.hash(payload);
                self.profileHash(hash_started);
                const route_started = self.profileStart();
                const routed = try self.findLeaf(digest);
                self.profileDetail(&self.profile_details.startup_route_ns, &self.profile_details.startup_route_ops, route_started);
                if (routed.leaf.raw() != entry.leaf_ref.raw()) return error.IntegrityError;
                const insert_started = self.profileStart();
                try self.index.put(digest, entry.data_ref);
                self.profileDetail(&self.profile_details.startup_index_insert_ns, &self.profile_details.startup_index_insert_ops, insert_started);
                try self.leaf_hashes.put(entry.leaf_ref.raw(), digest);
                cursor += entry.len;
            }
            first = end;
        }
    }

    fn rebuildDeviceIndex(self: *Store) !void {
        const Pending = struct { ref: fmt.NodeRef, min_bit: u16 };
        var stack: [257]Pending = undefined;
        stack[0] = .{ .ref = fmt.NodeRef.fromRaw(self.header.root_ref), .min_bit = 0 };
        var len: usize = 1;
        while (len != 0) {
            len -= 1;
            const entry = stack[len];
            const ref = entry.ref;
            if (!self.validNode(ref)) return error.CorruptTree;
            try self.reserveMetadataPage(ref.pageOffset());
            if (ref.pageKind() == .branch) {
                const page = try self.readBranchPtr(ref);
                const bit = page.bit_index[ref.slot];
                if (bit < entry.min_bit or len + 2 > stack.len) return error.CorruptTree;
                stack[len] = .{ .ref = fmt.NodeRef.fromRaw(page.child0[ref.slot]), .min_bit = @as(u16, bit) + 1 };
                stack[len + 1] = .{ .ref = fmt.NodeRef.fromRaw(page.child1[ref.slot]), .min_bit = @as(u16, bit) + 1 };
                len += 2;
            } else {
                const page = try self.readLeafPtr(ref);
                const data = fmt.DataRef.fromRaw(page.data[ref.slot]);
                const size = try fmt.classSize(data.size_class);
                if (data.page == 0 or data.flags != 0 or page.payload_len[ref.slot] != size) return error.CorruptTree;
                try self.buddy.reserve(data.offset(), data.size_class);
                const digest = blk: {
                    const payload = try self.readPayload(data, @intCast(size));
                    defer self.allocator.free(payload);
                    break :blk fmt.hash(payload);
                };
                if ((try self.findLeaf(digest)).leaf.raw() != ref.raw()) return error.IntegrityError;
                try self.index.put(digest, data);
                try self.leaf_hashes.put(ref.raw(), digest);
            }
        }
    }

    fn prefetchMetadataPages(self: *Store, refs: []const fmt.NodeRef) !void {
        var loads: [128]MetadataPageLoad = undefined;
        var load_count: usize = 0;
        for (refs) |ref| {
            const already_cached = if (ref.pageKind() == .branch)
                self.branch_cache.contains(ref.pageOffset())
            else
                self.leaf_cache.contains(ref.pageOffset());
            if (already_cached) continue;
            var duplicate = false;
            for (loads[0..load_count]) |load| {
                if (load.offset == ref.pageOffset()) {
                    duplicate = true;
                    break;
                }
            }
            if (!duplicate) {
                loads[load_count] = .{ .offset = ref.pageOffset(), .kind = ref.pageKind() };
                load_count += 1;
            }
        }
        if (load_count == 0) return;

        const buffer = try self.allocator.alloc(u8, load_count * fmt.page_size);
        defer self.allocator.free(buffer);
        const started = self.profileStart();
        if (!has_file_io or self.device != null) {
            for (loads[0..load_count], 0..) |load, i| {
                try self.readExact(buffer[i * fmt.page_size ..][0..fmt.page_size], load.offset);
            }
        } else {
            for (loads[0..load_count], 0..) |load, i| {
                const page_bytes = buffer[i * fmt.page_size ..][0..fmt.page_size];
                const sqe = try self.ring.read(0, self.fd, .{ .buffer = page_bytes }, load.offset);
                sqe.user_data = fmt.page_size;
            }
            const submitted = try self.ring.submit_and_wait(@intCast(load_count));
            if (submitted != load_count) return error.RingSubmitFailed;
            for (0..load_count) |_| {
                const cqe = try self.ring.copy_cqe();
                if (cqe.res < 0 or cqe.res != fmt.page_size) return error.ReadFailed;
            }
        }
        if (self.profiling) {
            self.profile.tree_read_ns += self.profileElapsed(started);
            self.profile.tree_read_ops += load_count;
        }

        for (loads[0..load_count], 0..) |load, i| {
            const page_bytes = buffer[i * fmt.page_size ..][0..fmt.page_size];
            switch (load.kind) {
                .branch => {
                    var page: fmt.BranchPage = undefined;
                    @memcpy(std.mem.asBytes(&page), page_bytes);
                    if (self.profiling) self.profile_details.startup_branch_page_reads += 1;
                    try self.branch_cache.put(load.offset, page);
                },
                .leaf => {
                    var page: fmt.LeafPage = undefined;
                    @memcpy(std.mem.asBytes(&page), page_bytes);
                    if (self.profiling) self.profile_details.startup_leaf_page_reads += 1;
                    try self.leaf_cache.put(load.offset, page);
                },
            }
        }
    }

    fn reserveMetadataPage(self: *Store, offset: u64) !void {
        const result = try self.reserved_metadata_pages.getOrPut(offset);
        if (!result.found_existing) {
            try self.buddy.reserve(offset, 0);
            result.value_ptr.* = 0;
        }
        if (result.value_ptr.* == 340) return error.CorruptTree;
        result.value_ptr.* += 1;
    }

    fn validNode(self: *const Store, ref: fmt.NodeRef) bool {
        return ref.page != 0 and ref.reserved == 0 and ref.pageOffset() < self.header.managed_bytes;
    }

    fn allocNode(self: *Store, kind: fmt.PageKind) !fmt.NodeRef {
        switch (kind) {
            .leaf => {
                if (self.active_leaf_page != 0) {
                    if (self.leaf_cache.getPtr(self.active_leaf_page)) |page| {
                        for (page.data, 0..) |value, slot| {
                            if (value == 0) return fmt.NodeRef.init(self.active_leaf_page >> 12, @intCast(slot), kind);
                        }
                    }
                }
                const offset = try self.allocateBlock(0);
                var page = std.mem.zeroes(fmt.LeafPage);
                page.header.kind = @backingInt(kind);
                try self.leaf_cache.put(offset, page);
                self.active_leaf_page = offset;
                return fmt.NodeRef.init(offset >> 12, 0, kind);
            },
            .branch => {
                if (self.active_branch_page != 0) {
                    if (self.branch_cache.getPtr(self.active_branch_page)) |page| {
                        for (page.child0, 0..) |child0, slot| {
                            if (child0 == 0 and page.child1[slot] == 0)
                                return fmt.NodeRef.init(self.active_branch_page >> 12, @intCast(slot), kind);
                        }
                    }
                }
                const offset = try self.allocateBlock(0);
                var page = std.mem.zeroes(fmt.BranchPage);
                page.header.kind = @backingInt(kind);
                try self.branch_cache.put(offset, page);
                self.active_branch_page = offset;
                return fmt.NodeRef.init(offset >> 12, 0, kind);
            },
        }
    }
    fn freeNode(self: *Store, ref: fmt.NodeRef) !void {
        const page_offset = ref.pageOffset();
        switch (ref.pageKind()) {
            .branch => {
                const page = self.branch_cache.getPtr(page_offset) orelse return error.CorruptTree;
                if (page.child0[ref.slot] == 0 and page.child1[ref.slot] == 0) return error.CorruptTree;
                page.child0[ref.slot] = 0;
                page.child1[ref.slot] = 0;
                page.bit_index[ref.slot] = 0;
                page.header.entry_count -= 1;
                if (page.header.entry_count == 0) {
                    _ = self.branch_cache.remove(page_offset);
                    if (self.active_branch_page == page_offset) self.active_branch_page = 0;
                    _ = self.reserved_metadata_pages.remove(page_offset);
                    try self.buddy.release(page_offset, 0);
                } else {
                    try self.writePage(ref, std.mem.asBytes(page));
                }
            },
            .leaf => {
                const page = self.leaf_cache.getPtr(page_offset) orelse return error.CorruptTree;
                if (page.data[ref.slot] == 0) return error.CorruptTree;
                page.data[ref.slot] = 0;
                page.payload_len[ref.slot] = 0;
                page.header.entry_count -= 1;
                _ = self.leaf_hashes.remove(ref.raw());
                if (page.header.entry_count == 0) {
                    _ = self.leaf_cache.remove(page_offset);
                    if (self.active_leaf_page == page_offset) self.active_leaf_page = 0;
                    _ = self.reserved_metadata_pages.remove(page_offset);
                    try self.buddy.release(page_offset, 0);
                } else {
                    try self.writePage(ref, std.mem.asBytes(page));
                }
            },
        }
    }
    fn readPayload(self: *Store, ref: fmt.DataRef, len: usize) ![]u8 {
        const size = try fmt.classSize(ref.size_class);
        if (len > size) return error.CorruptTree;
        const allocation_started = self.profileStart();
        const out = try self.allocator.alloc(u8, len);
        self.profileDetail(&self.profile_details.get_buffer_alloc_ns, &self.profile_details.get_buffer_alloc_ops, allocation_started);
        errdefer self.allocator.free(out);
        const started = self.profileStart();
        try self.readExact(out, ref.offset());
        self.profilePayloadRead(started);
        return out;
    }
    fn writePage(self: *Store, ref: fmt.NodeRef, bytes: []const u8) !void {
        const started = self.profileStart();
        if (self.batch_mode) {
            try self.queuePageWrite(ref.pageOffset(), bytes);
        } else {
            try self.writeExact(bytes, ref.pageOffset());
        }
        self.profileTreeWrite(started);
        if (ref.pageKind() == .branch and bytes.len == fmt.page_size) {
            var page: fmt.BranchPage = undefined;
            const copy_started = self.profileStart();
            @memcpy(std.mem.asBytes(&page), bytes);
            self.profileDetail(&self.profile_details.branch_cache_copy_ns, &self.profile_details.branch_cache_copy_ops, copy_started);
            try self.cacheBranch(ref, page);
        } else if (ref.pageKind() == .leaf and bytes.len == fmt.page_size) {
            var page: fmt.LeafPage = undefined;
            @memcpy(std.mem.asBytes(&page), bytes);
            try self.leaf_cache.put(ref.pageOffset(), page);
        }
    }

    fn cacheBranch(self: *Store, ref: fmt.NodeRef, page: fmt.BranchPage) !void {
        try self.branch_cache.put(ref.pageOffset(), page);
    }
    fn writePayload(self: *Store, bytes: []const u8, offset: u64) !void {
        const started = self.profileStart();
        if (self.batch_mode) {
            try self.pending_payloads.append(self.allocator, .{ .offset = offset, .bytes = bytes });
        } else {
            try self.writeExact(bytes, offset);
        }
        self.profilePayloadWrite(started);
    }
    fn writeHeader(self: *Store) !void {
        const started = self.profileStart();
        std.debug.assert(self.device == null);
        if (self.batch_mode) {
            self.pending_header = true;
        } else {
            try self.writeExact(std.mem.asBytes(&self.header), 0);
        }
        self.profileHeaderWrite(started);
    }

    fn queuePageWrite(self: *Store, offset: u64, bytes: []const u8) !void {
        if (bytes.len != fmt.page_size) return error.InvalidPageWriteLength;
        const result = try self.pending_page_slots.getOrPut(offset);
        if (result.found_existing) {
            @memcpy(&self.pending_pages.items[result.value_ptr.*].bytes, bytes);
            return;
        }
        const slot = self.pending_pages.items.len;
        try self.pending_pages.append(self.allocator, .{ .offset = offset, .bytes = undefined });
        result.value_ptr.* = slot;
        @memcpy(&self.pending_pages.items[slot].bytes, bytes);
    }

    fn submitPendingWrites(self: *Store) !void {
        const batch_started = self.profileStart();
        var queued: usize = 0;
        for (self.pending_payloads.items) |write| {
            const sqe = try self.ring.write(0, self.fd, write.bytes, write.offset);
            sqe.user_data = write.bytes.len;
            queued += 1;
        }
        for (self.pending_pages.items) |*write| {
            const sqe = try self.ring.write(0, self.fd, &write.bytes, write.offset);
            sqe.user_data = fmt.page_size;
            queued += 1;
        }
        if (self.pending_header) {
            const header_bytes = std.mem.asBytes(&self.header);
            const sqe = try self.ring.write(0, self.fd, header_bytes, 0);
            sqe.user_data = header_bytes.len;
            sqe.flags |= std.os.linux.IOSQE_IO_DRAIN;
            queued += 1;
        }
        if (queued != 0) {
            const submitted = try self.ring.submit_and_wait(@intCast(queued));
            if (submitted != queued) return error.RingSubmitFailed;
            for (0..queued) |_| {
                const cqe = try self.ring.copy_cqe();
                if (cqe.res < 0) return error.WriteFailed;
                if (cqe.res == 0 or @as(usize, @intCast(cqe.res)) != cqe.user_data)
                    return error.WriteFailed;
            }
        }
        self.pending_payloads.clearRetainingCapacity();
        self.pending_pages.clearRetainingCapacity();
        self.pending_page_slots.clearRetainingCapacity();
        self.pending_header = false;
        self.profileDetail(&self.profile_details.write_batch_ns, &self.profile_details.write_batch_ops, batch_started);
    }

    fn allocateBlock(self: *Store, class: u4) !u64 {
        const started = self.profileStart();
        const offset = try self.buddy.allocate(class);
        if (self.profiling) {
            self.profile.allocator_ns += self.profileElapsed(started);
            self.profile.allocator_ops += 1;
        }
        return offset;
    }

    fn profileStart(self: *const Store) i64 {
        return if (has_file_io and self.profiling) nowNs() else 0;
    }

    fn readExact(self: *Store, out: []u8, offset: u64) !void {
        if (self.device) |device| return device.read(device.context, offset, out);
        if (!has_file_io) return error.Unsupported;
        try ringReadExact(&self.ring, self.fd, out, offset);
    }

    fn writeExact(self: *Store, bytes: []const u8, offset: u64) !void {
        if (self.device) |device| return device.write(device.context, offset, bytes);
        if (!has_file_io) return error.Unsupported;
        try ringWriteExact(&self.ring, self.fd, bytes, offset);
    }

    fn profileElapsed(self: *const Store, started: i64) u64 {
        return if (has_file_io and self.profiling) @intCast(nowNs() - started) else 0;
    }

    fn profileHash(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.hash_ns += self.profileElapsed(started);
        self.profile.hash_ops += 1;
    }

    fn profileTreeRead(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.tree_read_ns += self.profileElapsed(started);
        self.profile.tree_read_ops += 1;
    }

    fn profilePayloadRead(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.payload_read_ns += self.profileElapsed(started);
        self.profile.payload_read_ops += 1;
    }

    fn profileTreeWrite(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.tree_write_ns += self.profileElapsed(started);
        self.profile.tree_write_ops += 1;
    }

    fn profilePayloadWrite(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.payload_write_ns += self.profileElapsed(started);
        self.profile.payload_write_ops += 1;
    }

    fn profileHeaderWrite(self: *Store, started: i64) void {
        if (!self.profiling) return;
        self.profile.header_write_ns += self.profileElapsed(started);
        self.profile.header_write_ops += 1;
    }

    fn profileDetail(self: *Store, ns: *u64, ops: *u64, started: i64) void {
        if (!self.profiling) return;
        ns.* += self.profileElapsed(started);
        ops.* += 1;
    }
};

fn fileSize(fd: c_int) !u64 {
    const size = lseek(fd, 0, 2);
    if (size < 0) return error.SeekFailed;
    return @intCast(size);
}

fn ringReadExact(ring: *IoUring, fd: c_int, out: []u8, offset: u64) !void {
    var done: usize = 0;
    while (done < out.len) {
        _ = try ring.read(0, fd, .{ .buffer = out[done..] }, offset + done);
        _ = try ring.submit_and_wait(1);
        const cqe = try ring.copy_cqe();
        if (cqe.res <= 0) return error.ReadFailed;
        done += @intCast(cqe.res);
    }
}

fn ringWriteExact(ring: *IoUring, fd: c_int, bytes: []const u8, offset: u64) !void {
    var done: usize = 0;
    while (done < bytes.len) {
        _ = try ring.write(0, fd, bytes[done..], offset + done);
        _ = try ring.submit_and_wait(1);
        const cqe = try ring.copy_cqe();
        if (cqe.res <= 0) return error.WriteFailed;
        done += @intCast(cqe.res);
    }
}

fn readExact(fd: c_int, out: []u8, offset: u64) !void {
    var done: usize = 0;
    while (done < out.len) {
        const n = pread(fd, out.ptr + done, out.len - done, @intCast(offset + done));
        if (n <= 0) return error.ReadFailed;
        done += @intCast(n);
    }
}
fn writeExact(fd: c_int, bytes: []const u8, offset: u64) !void {
    var done: usize = 0;
    while (done < bytes.len) {
        const n = pwrite(fd, bytes.ptr + done, bytes.len - done, @intCast(offset + done));
        if (n <= 0) return error.WriteFailed;
        done += @intCast(n);
    }
}

const CrashDevice = struct {
    const Cut = struct {
        step: usize,
        persisted: union(enum) {
            write: struct { offset: usize = 0, len: usize },
            flush: bool,
        },
    };

    durable: []u8,
    buffered: []u8,
    step: usize = 0,
    cut: ?Cut = null,

    fn interface(self: *CrashDevice) BlockDevice {
        return .{ .context = self, .read = read, .write = write, .flush = flush };
    }

    fn read(ctx: *anyopaque, offset: u64, out: []u8) !void {
        const self: *CrashDevice = @ptrCast(@alignCast(ctx));
        @memcpy(out, self.buffered[@intCast(offset)..][0..out.len]);
    }

    fn write(ctx: *anyopaque, offset: u64, bytes: []const u8) !void {
        const self: *CrashDevice = @ptrCast(@alignCast(ctx));
        const start: usize = @intCast(offset);
        self.step += 1;
        if (self.cut) |cut| if (self.step == cut.step) {
            const fragment = switch (cut.persisted) {
                .write => |fragment| fragment,
                .flush => return error.ExpectedFlush,
            };
            @memcpy(self.durable[start + fragment.offset ..][0..fragment.len], bytes[fragment.offset..][0..fragment.len]);
            return error.PowerCut;
        };
        @memcpy(self.buffered[start..][0..bytes.len], bytes);
    }

    fn flush(ctx: *anyopaque) !void {
        const self: *CrashDevice = @ptrCast(@alignCast(ctx));
        self.step += 1;
        if (self.cut) |cut| if (self.step == cut.step) {
            const completed = switch (cut.persisted) {
                .flush => |completed| completed,
                .write => return error.ExpectedWrite,
            };
            if (completed) @memcpy(self.durable, self.buffered);
            return error.PowerCut;
        };
        @memcpy(self.durable, self.buffered);
    }

    fn restart(self: *CrashDevice, cut: ?Cut) !Store {
        @memcpy(self.buffered, self.durable);
        self.step = 0;
        self.cut = cut;
        return Store.openDevice(std.testing.allocator, self.interface(), self.durable.len);
    }

    fn expectBlock(store: *Store, digest: [32]u8, expected: []const u8) !void {
        const block = (try store.get(digest)) orelse return error.MissingBlock;
        defer std.testing.allocator.free(block);
        try std.testing.expectEqualSlices(u8, expected, block);
    }
};

test "device publish recovers cuts during data, path and root writes" {
    const allocator = std.testing.allocator;
    const durable = try allocator.alloc(u8, fmt.macro_size);
    defer allocator.free(durable);
    const buffered = try allocator.alloc(u8, durable.len);
    defer allocator.free(buffered);
    const baseline = try allocator.alloc(u8, durable.len);
    defer allocator.free(baseline);
    @memset(durable, 0);
    var disk: CrashDevice = .{ .durable = durable, .buffered = buffered };
    const a: [fmt.page_size]u8 = @splat(0);
    const hash_a = fmt.hash(&a);
    var b: [fmt.page_size]u8 = @splat(1);
    while (fmt.bitAt(fmt.hash(&b), 0) == fmt.bitAt(hash_a, 0)) @memset(&b, b[0] + 1);
    const hash_b = fmt.hash(&b);
    var c: [4 * fmt.page_size]u8 = @splat(b[0] + 1);
    while (fmt.bitAt(fmt.hash(&c), 0) != fmt.bitAt(hash_a, 0)) @memset(&c, c[0] + 1);
    const hash_c = fmt.hash(&c);
    var free_before: [fmt.class_count]usize = undefined;

    // Interrupted first publication leaves an empty extent that can be retried.
    {
        var store = try disk.restart(.{ .step = 4, .persisted = .{ .write = .{ .len = 28 } } });
        defer store.deinit();
        try std.testing.expectError(error.PowerCut, store.put(&a));
    }
    {
        var store = try disk.restart(null);
        defer store.deinit();
        try std.testing.expect(!store.has(hash_a));
        _ = try store.put(&a);
        _ = try store.put(&b);
        for (&free_before, 0..) |*count, class| count.* = store.buddy.freeCount(@intCast(class));
    }
    @memcpy(baseline, durable);
    var committed_slot_offset: usize = undefined;
    var committed_header: [@sizeOf(fmt.ContainerHeader)]u8 = undefined;
    {
        var store = try disk.restart(null);
        defer store.deinit();
        _ = try store.put(&c);
        committed_slot_offset = @as(usize, store.root_slot) * fmt.root_slot_size;
        committed_header = std.mem.asBytes(&store.header).*;
    }

    // Payload, leaf, copied branch page, first flush, alternate root, final flush.
    const cuts = [_]CrashDevice.Cut{
        .{ .step = 1, .persisted = .{ .write = .{ .len = 0 } } },
        .{ .step = 1, .persisted = .{ .write = .{ .len = 1 } } },
        .{ .step = 1, .persisted = .{ .write = .{ .len = 512 } } },
        .{ .step = 1, .persisted = .{ .write = .{ .offset = 4096, .len = 4096 } } },
        .{ .step = 1, .persisted = .{ .write = .{ .len = c.len - 1 } } },
        .{ .step = 1, .persisted = .{ .write = .{ .len = c.len } } },
        .{ .step = 2, .persisted = .{ .write = .{ .len = 16 } } },
        .{ .step = 2, .persisted = .{ .write = .{ .offset = 512, .len = 512 } } },
        .{ .step = 2, .persisted = .{ .write = .{ .len = fmt.page_size - 1 } } },
        .{ .step = 3, .persisted = .{ .write = .{ .len = 24 } } },
        .{ .step = 3, .persisted = .{ .write = .{ .offset = 512, .len = fmt.page_size - 512 } } },
        .{ .step = 3, .persisted = .{ .write = .{ .len = fmt.page_size - 1 } } },
        .{ .step = 4, .persisted = .{ .flush = false } },
        .{ .step = 4, .persisted = .{ .flush = true } },
        .{ .step = 5, .persisted = .{ .write = .{ .offset = 16, .len = 8 } } },
        .{ .step = 5, .persisted = .{ .write = .{ .offset = 40, .len = fmt.root_slot_size - 40 } } },
        .{ .step = 5, .persisted = .{ .write = .{ .len = fmt.root_slot_size } } },
        .{ .step = 6, .persisted = .{ .flush = false } },
        .{ .step = 6, .persisted = .{ .flush = true } },
    };
    for (0..cuts.len + committed_header.len + 1) |i| {
        // Besides the representative cases above, tear at each byte boundary
        // in the header, including the middle of the root, generation and CRC.
        const cut: CrashDevice.Cut = if (i < cuts.len) cuts[i] else .{ .step = 5, .persisted = .{ .write = .{ .len = i - cuts.len } } };
        @memcpy(durable, baseline);
        {
            var store = try disk.restart(cut);
            defer store.deinit();
            try std.testing.expectError(error.PowerCut, store.put(&c));
            if (cut.step >= 5) try std.testing.expectError(error.NeedsReopen, store.put(&a));
        }
        // A write may report failure after all significant header bytes made it
        // to disk. Those bytes must resolve to the complete new tree.
        const persisted_header = durable[committed_slot_offset..][0..committed_header.len];
        const committed = std.mem.eql(u8, persisted_header, &committed_header);
        var store = try disk.restart(null);
        defer store.deinit();
        try std.testing.expectEqual(committed, store.has(hash_c));
        try CrashDevice.expectBlock(&store, hash_a, &a);
        try CrashDevice.expectBlock(&store, hash_b, &b);
        if (committed) {
            try CrashDevice.expectBlock(&store, hash_c, &c);
        } else {
            for (free_before, 0..) |count, class| {
                try std.testing.expectEqual(count, store.buddy.freeCount(@intCast(class)));
            }
        }
        _ = try store.put(&c);
        try std.testing.expect(try store.delete(hash_a));
    }
    var reopened = try disk.restart(null);
    defer reopened.deinit();
    try std.testing.expect(!reopened.has(hash_a));
    try CrashDevice.expectBlock(&reopened, hash_b, &b);
    try CrashDevice.expectBlock(&reopened, hash_c, &c);
}

test "device publish upgrades a v1 root after an interrupted first commit" {
    const allocator = std.testing.allocator;
    const durable = try allocator.alloc(u8, fmt.macro_size);
    defer allocator.free(durable);
    const buffered = try allocator.alloc(u8, durable.len);
    defer allocator.free(buffered);
    @memset(durable, 0);
    var disk: CrashDevice = .{ .durable = durable, .buffered = buffered };
    const a: [fmt.page_size]u8 = @splat(10);
    const b: [fmt.page_size]u8 = @splat(20);
    const hash_a = fmt.hash(&a);
    const hash_b = fmt.hash(&b);

    var header = std.mem.zeroes(fmt.ContainerHeader);
    header.magic_bytes = fmt.magic.*;
    header.version = fmt.format_version;
    header.header_bytes = @sizeOf(fmt.ContainerHeader);
    header.managed_bytes = durable.len;
    header.generation = 37;
    header.root_ref = (try fmt.NodeRef.init(1, 0, .leaf)).raw();
    @memcpy(durable[0..@sizeOf(fmt.ContainerHeader)], std.mem.asBytes(&header));

    var leaf = std.mem.zeroes(fmt.LeafPage);
    leaf.header.kind = @backingInt(fmt.PageKind.leaf);
    leaf.header.entry_count = 1;
    leaf.data[0] = (try fmt.DataRef.init(2 * fmt.page_size, 0)).raw();
    leaf.payload_len[0] = a.len;
    @memcpy(durable[fmt.page_size..][0..fmt.page_size], std.mem.asBytes(&leaf));
    @memcpy(durable[2 * fmt.page_size ..][0..fmt.page_size], &a);

    {
        var store = try disk.restart(.{ .step = 5, .persisted = .{ .write = .{ .len = 28 } } });
        defer store.deinit();
        try std.testing.expect(store.has(hash_a));
        try std.testing.expectError(error.PowerCut, store.put(&b));
    }
    {
        var store = try disk.restart(null);
        defer store.deinit();
        try std.testing.expectEqual(fmt.format_version, store.header.version);
        try std.testing.expect(store.has(hash_a));
        try std.testing.expect(!store.has(hash_b));
        _ = try store.put(&b);
    }
    var store = try disk.restart(null);
    defer store.deinit();
    try std.testing.expectEqual(fmt.device_version, store.header.version);
    try std.testing.expectEqual(@as(u64, 38), store.header.generation);
    try std.testing.expect(store.has(hash_a));
    try std.testing.expect(store.has(hash_b));
}

test "device publish only frees a deleted block after the root is committed" {
    const allocator = std.testing.allocator;
    const durable = try allocator.alloc(u8, fmt.macro_size);
    defer allocator.free(durable);
    const buffered = try allocator.alloc(u8, durable.len);
    defer allocator.free(buffered);
    const baseline = try allocator.alloc(u8, durable.len);
    defer allocator.free(baseline);
    @memset(durable, 0);
    var disk: CrashDevice = .{ .durable = durable, .buffered = buffered };
    const payload: [fmt.page_size]u8 = @splat(123);
    const hash = fmt.hash(&payload);
    {
        var store = try disk.restart(null);
        defer store.deinit();
        _ = try store.put(&payload);
    }
    @memcpy(baseline, durable);
    const cases = [_]struct { cut: CrashDevice.Cut, committed: bool }{
        .{ .cut = .{ .step = 1, .persisted = .{ .flush = false } }, .committed = false },
        .{ .cut = .{ .step = 2, .persisted = .{ .write = .{ .len = 28 } } }, .committed = false },
        .{ .cut = .{ .step = 2, .persisted = .{ .write = .{ .len = fmt.root_slot_size } } }, .committed = true },
        .{ .cut = .{ .step = 3, .persisted = .{ .flush = false } }, .committed = false },
        .{ .cut = .{ .step = 3, .persisted = .{ .flush = true } }, .committed = true },
    };
    for (cases) |case| {
        @memcpy(durable, baseline);
        {
            var store = try disk.restart(case.cut);
            defer store.deinit();
            try std.testing.expectError(error.PowerCut, store.delete(hash));
        }
        var store = try disk.restart(null);
        defer store.deinit();
        if (!case.committed) {
            try CrashDevice.expectBlock(&store, hash, &payload);
            try std.testing.expect(try store.delete(hash));
        }
        try std.testing.expectEqual(@as(?usize, null), store.outputLength(hash));
        // In a one-MiB extent, only the header page should remain allocated.
        for (0..8) |class| try std.testing.expectEqual(@as(usize, 1), store.buddy.freeCount(@intCast(class)));
        try std.testing.expectEqual(@as(usize, 0), store.buddy.freeCount(8));
    }
}

test "put get delete and reopen" {
    var name = "/tmp/buddy-mvp-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);
    {
        var store = try Store.openFile(std.testing.allocator, &name, 2);
        defer store.deinit();
        const block = try randomBlock(std.testing.allocator, 4096, 1);
        defer std.testing.allocator.free(block);
        const digest = try store.put(block);
        try std.testing.expect(store.has(digest));
        const got = (try store.get(digest)).?;
        defer std.testing.allocator.free(got);
        try std.testing.expectEqualSlices(u8, block, got);
        try store.flush();
    }
    {
        var store = try Store.openFile(std.testing.allocator, &name, 2);
        defer store.deinit();
        const block = try randomBlock(std.testing.allocator, 4096, 1);
        defer std.testing.allocator.free(block);
        const digest = fmt.hash(block);
        const got = (try store.get(digest)).?;
        defer std.testing.allocator.free(got);
        try std.testing.expectEqualSlices(u8, block, got);
        try std.testing.expect(try store.delete(digest));
        try std.testing.expect(!(try store.delete(digest)));
        try store.flush();
    }
}

test "batched blocks survive close and reopen" {
    var name = "/tmp/buddy-roundtrip-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);

    const count = 64;
    const block_size = 4096;
    const payloads = try std.testing.allocator.alloc([]const u8, count);
    defer std.testing.allocator.free(payloads);
    const outputs = try std.testing.allocator.alloc([]u8, count);
    defer std.testing.allocator.free(outputs);
    const digests = try std.testing.allocator.alloc([32]u8, count);
    defer std.testing.allocator.free(digests);
    const data = try std.testing.allocator.alloc(u8, count * block_size);
    defer std.testing.allocator.free(data);
    const readback = try std.testing.allocator.alloc(u8, count * block_size);
    defer std.testing.allocator.free(readback);

    for (0..count) |i| {
        const start = i * block_size;
        const block = data[start .. start + block_size];
        const generated = try randomBlock(std.testing.allocator, block_size, i + 1);
        defer std.testing.allocator.free(generated);
        @memcpy(block, generated);
        payloads[i] = block;
        outputs[i] = readback[start .. start + block_size];
        digests[i] = fmt.hash(block);
    }

    {
        var store = try Store.openFile(std.testing.allocator, &name, 8);
        try store.putMany(payloads, digests);
        try store.flush();
        store.deinit();
    }

    {
        var store = try Store.openFile(std.testing.allocator, &name, 8);
        defer store.deinit();
        try store.getMany(digests, outputs);
        try std.testing.expectEqualSlices(u8, data, readback);
    }
}

test "packed Patricia pages, full 4 KiB blocks, deletion, reopen and growth" {
    var name = "/tmp/buddy-mvp-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);
    var store = try Store.openFile(std.testing.allocator, &name, 8);
    const digests = try std.testing.allocator.alloc([32]u8, 700);
    defer std.testing.allocator.free(digests);
    for (digests, 0..) |*digest, i| {
        const data = try randomBlock(std.testing.allocator, 4096, i + 2);
        defer std.testing.allocator.free(data);
        digest.* = try store.put(data);
    }
    for (digests, 0..) |digest, i| {
        const data = (try store.get(digest)).?;
        defer std.testing.allocator.free(data);
        const expected = try randomBlock(std.testing.allocator, 4096, i + 2);
        defer std.testing.allocator.free(expected);
        try std.testing.expectEqualSlices(u8, expected, data);
    }
    for (digests, 0..) |digest, i| if (i % 2 == 0) {
        try std.testing.expect(try store.delete(digest));
    };
    const replacement = try randomBlock(std.testing.allocator, 4096, 1000);
    defer std.testing.allocator.free(replacement);
    _ = try store.put(replacement);
    try store.grow(1);
    try store.flush();
    store.deinit();
    store = try Store.openFile(std.testing.allocator, &name, 8);
    defer store.deinit();
    for (digests, 0..) |digest, i| try std.testing.expectEqual(i % 2 == 1, store.has(digest));
}

test "generated data workload benchmark" {
    var name = "/tmp/buddy-bench-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);
    var store = try Store.openFile(std.testing.allocator, &name, 8);
    defer store.deinit();
    const count = 129;
    const digests = try std.testing.allocator.alloc([32]u8, count);
    defer std.testing.allocator.free(digests);
    const class_counts = [_]usize{ 64, 32, 16, 8, 4, 2, 1, 1, 1 };
    var t0 = nowNs();
    var item: usize = 0;
    for (class_counts, 0..) |amount, class| {
        const size: usize = @intCast(try fmt.classSize(@intCast(class)));
        for (0..amount) |ordinal| {
            const payload = try randomBlock(std.testing.allocator, size, item + ordinal * 1000 + 1);
            defer std.testing.allocator.free(payload);
            digests[item] = try store.put(payload);
            item += 1;
        }
    }
    const put_ns = nowNs() - t0;
    t0 = nowNs();
    for (digests) |digest| {
        const got = (try store.get(digest)).?;
        defer std.testing.allocator.free(got);
    }
    const get_ns = nowNs() - t0;
    t0 = nowNs();
    for (digests) |digest| try std.testing.expect(try store.delete(digest));
    const delete_ns = nowNs() - t0;
    try store.flush();
    t0 = nowNs();
    store.deinit();
    store = try Store.openFile(std.testing.allocator, &name, 4);
    const reopen_ns = nowNs() - t0;
    // Keep timings live for optimization/debug builds without writing into the
    // build runner's test protocol stream.
    std.mem.doNotOptimizeAway(put_ns);
    std.mem.doNotOptimizeAway(get_ns);
    std.mem.doNotOptimizeAway(delete_ns);
    std.mem.doNotOptimizeAway(reopen_ns);
}

test "hash mismatch blocks reads and deletion" {
    var name = "/tmp/buddy-corrupt-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);
    var store = try Store.openFile(std.testing.allocator, &name, 1);
    defer store.deinit();
    const payload = try randomBlock(std.testing.allocator, 4096, 71);
    defer std.testing.allocator.free(payload);
    const digest = try store.put(payload);
    const data_ref = store.index.get(digest).?;
    const changed: [1]u8 = .{'X'};
    try writeExact(store.fd, &changed, data_ref.offset());
    try std.testing.expectError(error.IntegrityError, store.get(digest));
    try std.testing.expectError(error.IntegrityError, store.delete(digest));
    try std.testing.expect(store.has(digest));
}

test "only complete allocator-sized blocks are accepted" {
    var name = "/tmp/buddy-size-XXXXXX".* ++ [_:0]u8{0};
    const tmp_fd = mkstemp(&name);
    try std.testing.expect(tmp_fd >= 0);
    _ = close(tmp_fd);
    defer _ = unlink(&name);
    var store = try Store.openFile(std.testing.allocator, &name, 1);
    defer store.deinit();
    const bad = try std.testing.allocator.alloc(u8, 4095);
    defer std.testing.allocator.free(bad);
    try std.testing.expectError(error.InvalidBlockSize, store.put(bad));
}

fn nowNs() i64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(1, &ts); // CLOCK_MONOTONIC
    return ts.sec * 1_000_000_000 + ts.nsec;
}

fn randomBlock(allocator: std.mem.Allocator, size: usize, seed: usize) ![]u8 {
    const block = try allocator.alloc(u8, size);
    var state: u64 = @intCast(seed +% 0x9e3779b9);
    for (block) |*byte| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        byte.* = @truncate(state >> 24);
    }
    return block;
}

test "device group packs leaves, shares prefixes and deduplicates across groups" {
    const a = std.testing.allocator;
    const durable = try a.alloc(u8, fmt.macro_size);
    defer a.free(durable);
    const buffered = try a.alloc(u8, durable.len);
    defer a.free(buffered);
    @memset(durable, 0);
    var disk: CrashDevice = .{ .durable = durable, .buffered = buffered };
    var blocks: [8][4096]u8 = undefined;
    var payloads: [8][]const u8 = undefined;
    var hashes: [8][32]u8 = undefined;
    {
        var store = try disk.restart(null);
        defer store.deinit();
        for (0..12) |batch| {
            for (&blocks, 0..) |*block, i| {
                @memset(block, @intCast(batch * 8 + i));
                payloads[i] = block;
            }
            const before = store.header.generation;
            try store.putMany(&payloads, &hashes);
            try std.testing.expectEqual(before + 1, store.header.generation);
            const steps = disk.step;
            try store.putMany(&payloads, &hashes);
            try std.testing.expectEqual(steps, disk.step);
        }
        try std.testing.expect(try store.delete(hashes[0]));
    }
    var reopened = try disk.restart(null);
    defer reopened.deinit();
    try std.testing.expectEqual(95, reopened.index.count());
    for (0..96) |i| {
        @memset(&blocks[0], @intCast(i));
        const hash = fmt.hash(&blocks[0]);
        if (i == 88) {
            try std.testing.expect(!reopened.index.contains(hash));
        } else try CrashDevice.expectBlock(&reopened, hash, &blocks[0]);
    }
}

test "device group cannot expose a partial set after power loss" {
    const a = std.testing.allocator;
    const durable = try a.alloc(u8, fmt.macro_size);
    defer a.free(durable);
    const buffered = try a.alloc(u8, durable.len);
    defer a.free(buffered);
    var disk: CrashDevice = .{ .durable = durable, .buffered = buffered };
    const old: [4096]u8 = @splat(4);
    const x: [4096]u8 = @splat(5);
    const y: [8192]u8 = @splat(6);
    const payloads = [_][]const u8{ &x, &y, &x, &old };
    var hashes: [4][32]u8 = undefined;
    // Payloads x/y, shared leaf, branch, barrier, root, barrier.
    for (1..8) |step| {
        @memset(durable, 0);
        {
            var store = try disk.restart(null);
            defer store.deinit();
            _ = try store.put(&old);
        }
        {
            var store = try disk.restart(.{ .step = step, .persisted = if (step == 5 or step == 7) .{ .flush = step == 7 } else .{ .write = .{ .len = 16 } } });
            defer store.deinit();
            try std.testing.expectError(error.PowerCut, store.putMany(&payloads, &hashes));
            if (step < 6) {
                try std.testing.expectEqual(1, store.index.count());
                try std.testing.expect(!store.needs_reopen);
            } else try std.testing.expect(store.needs_reopen);
        }
        var store = try disk.restart(null);
        defer store.deinit();
        try CrashDevice.expectBlock(&store, fmt.hash(&old), &old);
        try std.testing.expectEqual(step == 7, store.index.contains(fmt.hash(&x)));
        try std.testing.expectEqual(step == 7, store.index.contains(fmt.hash(&y)));
    }
}
