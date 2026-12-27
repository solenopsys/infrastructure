//! Cooperative process tree owned by one reactor. This is the first supervisor
//! slice: it provides lifecycle, delegated management rights, weighted service
//! selection, and memory/CPU accounting. Address-space isolation and preemption
//! still belong to the platform process runtime.

pub const max_processes = 32;
pub const root_id: ProcessId = 1;

const contract = @import("revolution-abi").owner;
pub const ProcessId = contract.ProcessId;
pub const Rights = contract.Rights;
pub const Stats = contract.Stats;

const Process = struct {
    id: ProcessId = 0,
    parent: ProcessId = 0,
    rights: Rights = .{},
    weight: u8 = 1,
    credit: i32 = 0,
    memory_bytes: u64 = 0,
    cpu_ticks: u64 = 0,
    active: bool = false,
};

pub const Supervisor = struct {
    processes: [max_processes]Process = @splat(.{}),
    next_id: ProcessId = root_id,

    pub fn init() Supervisor {
        var self = Supervisor{};
        self.processes[0] = .{
            .id = root_id,
            .rights = .{ .spawn = true, .manage_children = true, .inspect = true, .set_weight = true },
            .active = true,
        };
        return self;
    }

    pub fn spawn(self: *Supervisor, parent_id: ProcessId, delegated: Rights, weight: u8) !ProcessId {
        const parent = self.find(parent_id) orelse return error.NoSuchProcess;
        if (!parent.rights.spawn) return error.AccessDenied;
        if ((delegated.spawn and !parent.rights.spawn) or
            (delegated.manage_children and !parent.rights.manage_children) or
            (delegated.inspect and !parent.rights.inspect) or
            (delegated.set_weight and !parent.rights.set_weight)) return error.AccessDenied;
        if (weight == 0) return error.InvalidWeight;
        for (&self.processes) |*slot| {
            if (slot.active) continue;
            self.next_id +%= 1;
            if (self.next_id == 0) self.next_id = root_id + 1;
            slot.* = .{ .id = self.next_id, .parent = parent_id, .rights = delegated, .weight = weight, .active = true };
            return slot.id;
        }
        return error.ProcessTableFull;
    }

    pub fn setWeight(self: *Supervisor, actor: ProcessId, target: ProcessId, weight: u8) !void {
        if (weight == 0) return error.InvalidWeight;
        const owner = self.find(actor) orelse return error.NoSuchProcess;
        var process = self.find(target) orelse return error.NoSuchProcess;
        if (!owner.rights.set_weight or !self.isDescendant(target, actor)) return error.AccessDenied;
        process.weight = weight;
    }

    pub fn killSubtree(self: *Supervisor, actor: ProcessId, target: ProcessId) !u32 {
        const owner = self.find(actor) orelse return error.NoSuchProcess;
        if (!owner.rights.manage_children or target == root_id or !self.isDescendant(target, actor)) return error.AccessDenied;
        var victims: [max_processes]bool = @splat(false);
        for (self.processes, 0..) |process, index| {
            victims[index] = process.active and self.isDescendant(process.id, target);
        }
        var killed: u32 = 0;
        for (&self.processes, victims) |*process, victim| {
            if (victim) {
                process.* = .{};
                killed += 1;
            }
        }
        return killed;
    }

    pub fn recordWork(self: *Supervisor, id: ProcessId, memory_bytes: u64, ticks: u64) void {
        const process = self.find(id) orelse return;
        process.memory_bytes = memory_bytes;
        process.cpu_ticks +%= ticks;
    }

    pub fn stats(self: *const Supervisor, actor: ProcessId, target: ProcessId) !Stats {
        const owner = self.findConst(actor) orelse return error.NoSuchProcess;
        if (!owner.rights.inspect or !self.isDescendantConst(target, actor)) return error.AccessDenied;
        if (self.findConst(target) == null) return error.NoSuchProcess;
        var result = Stats{};
        for (self.processes) |process| {
            if (!process.active or !self.isDescendantConst(process.id, target)) continue;
            result.processes += 1;
            result.memory_bytes +%= process.memory_bytes;
            result.cpu_ticks +%= process.cpu_ticks;
        }
        return result;
    }

    /// Weighted round robin at process granularity; one successful call grants
    /// one bounded cooperative quantum to the returned active child.
    pub fn nextChild(self: *Supervisor, parent: ProcessId, runnable: []const ProcessId) ?ProcessId {
        var total_weight: i32 = 0;
        var selected: ?*Process = null;
        for (&self.processes) |*process| {
            if (!process.active or process.parent != parent or !contains(runnable, process.id)) continue;
            process.credit += process.weight;
            total_weight += process.weight;
            if (selected == null or process.credit > selected.?.credit) selected = process;
        }
        const chosen = selected orelse return null;
        chosen.credit -= total_weight;
        return chosen.id;
    }

    fn contains(values: []const ProcessId, needle: ProcessId) bool {
        for (values) |value| if (value == needle) return true;
        return false;
    }

    pub fn isActive(self: *const Supervisor, id: ProcessId) bool {
        return self.findConst(id) != null;
    }

    fn isDescendant(self: *Supervisor, candidate: ProcessId, ancestor: ProcessId) bool {
        return self.isDescendantConst(candidate, ancestor);
    }

    fn isDescendantConst(self: *const Supervisor, candidate: ProcessId, ancestor: ProcessId) bool {
        var cursor = self.findConst(candidate) orelse return false;
        while (true) {
            if (cursor.id == ancestor) return true;
            if (cursor.parent == 0) return false;
            cursor = self.findConst(cursor.parent) orelse return false;
        }
    }

    fn find(self: *Supervisor, id: ProcessId) ?*Process {
        for (&self.processes) |*process| if (process.active and process.id == id) return process;
        return null;
    }

    fn findConst(self: *const Supervisor, id: ProcessId) ?*const Process {
        for (&self.processes) |*process| if (process.active and process.id == id) return process;
        return null;
    }
};
