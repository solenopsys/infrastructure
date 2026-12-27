//! Owner control plane. A single control thread changes topology while
//! Reactors are quiescent. Only pump/send/receive/hasWork run concurrently.
const std = @import("std");
const abi = @import("revolution-abi").owner;
pub const Grant = abi.Grant;
pub const Command = abi.Command;
pub const Id = u32;
pub const root = 1;
const capacity = 16;
const Queue = struct {
    items: [8]Command = undefined,
    head: usize = 0,
    count: usize = 0,
    fn push(q: *Queue, c: Command) bool {
        if (q.count == q.items.len) return false;
        q.items[(q.head + q.count) % q.items.len] = c;
        q.count += 1;
        return true;
    }
    fn pop(q: *Queue) ?Command {
        if (q.count == 0) return null;
        const c = q.items[q.head];
        q.head = (q.head + 1) % q.items.len;
        q.count -= 1;
        return c;
    }
};
const Domain = struct {
    id: Id = 0,
    parent: Id = 0,
    grant: Grant = undefined,
    transit: Queue = .{},
    inbox: Queue = .{},
};
const Mapping = struct {
    owner: Id = 0,
    recipient: Id = 0,
    page: u64 = 0,
    va: usize = 0,
    space: ?*anyopaque = null,
};
const Link = struct { source: Id = 0, target: Id = 0, operation: u16 = 0 };
fn valid(g: Grant) bool {
    return g.cpus != 0 and g.pages != 0 and g.first_page < (1 << 52) and
        g.pages <= (1 << 52) - g.first_page and g.rights & ~Grant.all == 0 and g.delegate & ~g.rights == 0;
}
fn overlaps(a: Grant, b: Grant) bool {
    return a.cpus & b.cpus != 0 or a.devices & b.devices != 0 or
        (a.first_page < b.first_page + b.pages and b.first_page < a.first_page + a.pages);
}
pub const Tree = struct {
    nodes: [capacity]Domain = @splat(.{}),
    links: [64]Link = @splat(.{}),
    mappings: [32]Mapping = @splat(.{}),
    last: Id = root,
    locked: std.atomic.Value(bool) = .init(false),

    fn lock(self: *Tree) void {
        while (self.locked.swap(true, .acquire)) std.atomic.spinLoopHint();
    }
    fn unlock(self: *Tree) void {
        self.locked.store(false, .release);
    }
    pub fn init(g: Grant) !Tree {
        if (!valid(g)) return error.InvalidGrant;
        var tree: Tree = .{};
        tree.nodes[0] = .{ .id = root, .grant = g };
        return tree;
    }
    fn find(self: *Tree, id: Id) ?*Domain {
        if (id != 0) for (&self.nodes) |*n| {
            if (n.id == id) return n;
        };
        return null;
    }
    fn under(self: *Tree, id: Id, parent: Id) bool {
        var cursor = id;
        while (self.find(cursor)) |n| {
            if (n.id == parent) return true;
            cursor = n.parent;
        }
        return false;
    }
    pub fn create(self: *Tree, parent: Id, grant: Grant) !Id {
        const p = (self.find(parent) orelse return error.UnknownOwner).grant;
        if (!valid(grant)) return error.InvalidGrant;
        if (p.rights & Grant.spawn == 0 or grant.rights & ~p.delegate != 0 or
            grant.cpus & ~p.cpus != 0 or grant.devices & ~p.devices != 0 or
            grant.first_page < p.first_page or grant.first_page + grant.pages > p.first_page + p.pages) return error.AccessDenied;
        for (self.mappings) |m| {
            if (m.owner == parent and m.page >= grant.first_page and m.page < grant.first_page + grant.pages) return error.Busy;
        }
        for (&self.nodes) |*n| {
            if (n.id != 0 and n.parent == parent and overlaps(n.grant, grant)) return error.Busy;
        }
        for (&self.nodes) |*n| {
            if (n.id != 0) continue;
            self.last = std.math.add(Id, self.last, 1) catch return error.Exhausted;
            n.* = .{ .id = self.last, .parent = parent, .grant = grant };
            return n.id;
        }
        return error.Exhausted;
    }
    pub fn availableCpus(self: *Tree, id: Id) u64 {
        var cpus = (self.find(id) orelse return 0).grant.cpus;
        for (&self.nodes) |*n| if (n.id != 0 and n.parent == id) {
            cpus &= ~n.grant.cpus;
        };
        return cpus;
    }
    pub fn ownsPages(self: *Tree, id: Id, first: u64, count: u64) bool {
        const g = (self.find(id) orelse return false).grant;
        if (count == 0 or count > g.pages or first < g.first_page or first > g.first_page + g.pages - count) return false;
        for (&self.nodes) |*n| {
            if (n.id != 0 and n.parent == id and first < n.grant.first_page + n.grant.pages and n.grant.first_page < first + count) return false;
        }
        return true;
    }
    pub fn exists(self: *Tree, id: Id) bool {
        return self.find(id) != null;
    }
    pub fn isUnder(self: *Tree, id: Id, parent: Id) bool {
        return self.under(id, parent);
    }
    pub fn hasRight(self: *Tree, id: Id, mask: u32) bool {
        const n = self.find(id) orelse return false;
        return (n.grant.rights & mask) == mask;
    }
    pub fn availableDevices(self: *Tree, id: Id) u64 {
        var devices = (self.find(id) orelse return 0).grant.devices;
        for (&self.nodes) |*n| if (n.id != 0 and n.parent == id) {
            devices &= ~n.grant.devices;
        };
        return devices;
    }
    /// The trusted control thread supplies the recipient's address space.
    /// Pin the physical page until unmap has synchronously invalidated the TLB.
    pub fn mapPage(self: *Tree, owner: Id, recipient: Id, space: anytype, va: usize, page: u64, writable: bool) !void {
        const n = self.find(owner) orelse return error.UnknownOwner;
        if (self.find(recipient) == null or !self.ownsPages(owner, page, 1) or
            (owner != recipient and n.grant.rights & Grant.share == 0)) return error.AccessDenied;
        for (self.mappings) |m| if (m.owner != 0 and m.space == @as(*anyopaque, space) and m.recipient != recipient) return error.AccessDenied;
        for (&self.mappings) |*m| if (m.owner == 0) {
            try space.map(va, @intCast(page * 4096), .{ .write = writable });
            m.* = .{ .owner = owner, .recipient = recipient, .page = page, .va = va, .space = space };
            return;
        };
        return error.Exhausted;
    }
    pub fn revokePage(self: *Tree, actor: Id, space: anytype, va: usize) !void {
        for (&self.mappings) |*m| {
            if (m.owner == 0 or m.space != @as(*anyopaque, space) or m.va != va) continue;
            if (!self.under(m.owner, actor)) return error.AccessDenied;
            try space.unmap(va);
            m.* = .{};
            return;
        }
        return error.Unmapped;
    }
    /// Only a common ancestor may open a directed, operation-specific route.
    pub fn bind(self: *Tree, actor: Id, source: Id, target: Id, op: u16) !void {
        const a = self.find(actor) orelse return error.UnknownOwner;
        if (a.grant.rights & Grant.route == 0 or !self.under(source, actor) or !self.under(target, actor)) return error.AccessDenied;
        for (&self.links) |*l| if (l.source == 0) {
            l.* = .{ .source = source, .target = target, .operation = op };
            return;
        };
        return error.Exhausted;
    }
    pub fn send(self: *Tree, source: Id, cmd: Command) !void {
        self.lock();
        defer self.unlock();
        const n = self.find(source) orelse return error.UnknownOwner;
        if (self.find(cmd.target) == null) return error.UnknownOwner;
        for (self.links) |l| {
            if (l.source == source and l.target == cmd.target and l.operation == cmd.operation) break;
        } else return error.AccessDenied;
        var c = cmd;
        c.source = source;
        if (!n.transit.push(c)) return error.QueueFull;
    }
    fn next(self: *Tree, current: *Domain, target: Id) *Domain {
        var child = self.find(target).?;
        while (child.parent != 0) {
            if (child.parent == current.id) return child;
            child = self.find(child.parent).?;
        }
        return self.find(current.parent).?;
    }
    /// Advance one hop. Preserve order for each destination on backpressure.
    pub fn pump(self: *Tree, id: Id) usize {
        self.lock();
        defer self.unlock();
        const n = self.find(id) orelse return 0;
        var delivered: usize = 0;
        for (0..n.transit.count) |_| {
            const c = n.transit.pop().?;
            const q = if (c.target == id) &n.inbox else &self.next(n, c.target).transit;
            if (q.push(c)) {
                delivered += 1;
            } else if (!n.transit.push(c)) unreachable;
        }
        return delivered;
    }
    pub fn receive(self: *Tree, id: Id) ?Command {
        self.lock();
        defer self.unlock();
        const n = self.find(id) orelse return null;
        return n.inbox.pop();
    }
    pub fn hasWork(self: *Tree, id: Id) bool {
        self.lock();
        defer self.unlock();
        const n = self.find(id) orelse return false;
        return n.transit.count != 0 or n.inbox.count != 0;
    }
    /// Retire a quiescent subtree only after its mappings have been revoked.
    pub fn destroy(self: *Tree, actor: Id, child: Id) !void {
        if (actor == 0 or (self.find(child) orelse return error.UnknownOwner).parent != actor) return error.AccessDenied;
        for (self.mappings) |m| if (self.under(m.owner, child) or self.under(m.recipient, child)) return error.Busy;
        var victims: [capacity]bool = undefined;
        for (&self.nodes, 0..) |*n, i| {
            victims[i] = self.under(n.id, child);
            if (victims[i] and (n.transit.count != 0 or n.inbox.count != 0)) return error.Busy;
            for ([_]*Queue{ &n.transit, &n.inbox }) |q| for (0..q.count) |j| {
                const c = q.items[(q.head + j) % q.items.len];
                if (self.under(c.source, child) or self.under(c.target, child)) return error.Busy;
            };
        }
        for (&self.links) |*l| if (self.under(l.source, child) or self.under(l.target, child)) {
            l.* = .{};
        };
        for (&self.nodes, victims) |*n, kill| if (kill) {
            n.* = .{};
        };
    }
};

test "nested resource delegation, scoped routes, pressure and retirement" {
    const t = std.testing;
    var tree = try Tree.init(.{ .cpus = 15, .first_page = 100, .pages = 64, .rights = Grant.all, .delegate = Grant.all });
    const p = try tree.create(root, .{ .cpus = 7, .first_page = 100, .pages = 32, .rights = Grant.spawn | Grant.route });
    const ga: Grant = .{ .cpus = 1, .first_page = 100, .pages = 8 };
    const a = try tree.create(p, ga);
    try t.expectError(error.Busy, tree.create(p, ga));
    try t.expectError(error.AccessDenied, tree.create(a, ga));
    try t.expectError(error.AccessDenied, tree.create(p, .{ .cpus = 2, .first_page = 108, .pages = 8, .rights = Grant.spawn }));
    const b = try tree.create(p, .{ .cpus = 2, .first_page = 108, .pages = 8 });
    try t.expect(!tree.ownsPages(p, 107, 2) and tree.ownsPages(p, 116, 16));
    try t.expect(tree.availableCpus(p) == 4);
    const msg: Command = .{ .source = root, .target = b, .request = 1, .operation = 7 };
    try t.expectError(error.AccessDenied, tree.send(a, msg));
    try tree.bind(p, a, b, 7);
    try tree.bind(p, b, a, 8);
    for (0..8) |_| try tree.send(a, msg);
    try t.expectError(error.QueueFull, tree.send(a, msg));
    try t.expect(tree.pump(a) == 8 and tree.pump(p) == 8 and !tree.hasWork(root));
    try t.expectError(error.Busy, tree.destroy(root, p));
    try t.expect(tree.pump(b) == 8);
    for (0..8) |_| try t.expect(tree.receive(b).?.source == a);
    try tree.send(b, .{ .target = a, .operation = 8, .request = 1 });
    try t.expect(tree.pump(b) == 1 and tree.pump(p) == 1 and tree.pump(a) == 1 and tree.receive(a).?.source == b);
    try tree.destroy(root, p);
    try t.expect(tree.availableCpus(root) == 15 and tree.ownsPages(root, 100, 64));
    try t.expectError(error.UnknownOwner, tree.send(a, msg));
}

test "backpressure is per destination and never drops the deferred command" {
    const expect = std.testing.expect;
    var tree = try Tree.init(.{ .cpus = 7, .first_page = 0, .pages = 8, .devices = 3, .rights = Grant.all });
    const slow = try tree.create(root, .{ .cpus = 2, .first_page = 0, .pages = 1, .devices = 1 });
    const fast = try tree.create(root, .{ .cpus = 4, .first_page = 1, .pages = 1, .devices = 2 });
    try expect(tree.availableDevices(root) == 0);
    try tree.bind(root, root, slow, 1);
    try tree.bind(root, root, fast, 1);
    for (0..8) |i| try tree.send(root, .{ .target = slow, .operation = 1, .request = @intCast(i) });
    try expect(tree.pump(root) == 8);
    try tree.send(root, .{ .target = slow, .operation = 1, .request = 8 });
    try tree.send(root, .{ .target = fast, .operation = 1, .request = 9 });
    try expect(tree.pump(root) == 1 and tree.pump(fast) == 1);
    try expect(tree.receive(fast).?.request == 9);
    try expect(tree.pump(slow) == 8 and tree.pump(root) == 1 and tree.pump(slow) == 0);
    for (0..8) |i| try expect(tree.receive(slow).?.request == i);
    try expect(tree.pump(slow) == 1 and tree.receive(slow).?.request == 8);
    try tree.destroy(root, slow);
    const replacement = try tree.create(root, .{ .cpus = 2, .first_page = 0, .pages = 1, .devices = 1 });
    try std.testing.expectError(error.UnknownOwner, tree.send(root, .{ .target = slow, .operation = 1, .request = 10 }));
    try std.testing.expectError(error.AccessDenied, tree.send(root, .{ .target = replacement, .operation = 1, .request = 10 }));
}
