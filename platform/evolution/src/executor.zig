const std = @import("std");
const builtin = @import("builtin");
const compiler = @import("compiler");
const abi = @import("revolution-abi");
const state = @import("state.zig");

pub const EmittedMessage = struct {
    target: u16,
    kind: u16,
    payload: []u8,
};

pub const ExecutionResult = struct {
    handled: bool,
    emitted: std.ArrayList(EmittedMessage),

    pub fn deinit(self: *ExecutionResult, allocator: std.mem.Allocator) void {
        for (self.emitted.items) |m| allocator.free(m.payload);
        self.emitted.deinit(allocator);
    }
};

/// Native Revolution MCB1 routine executor for Fujin smart contracts.
pub const ContractRegistry = struct {
    allocator: std.mem.Allocator,
    contracts: std.AutoHashMapUnmanaged(state.ContractId, compiler.CompileMcbResult) = .empty,

    pub fn init(allocator: std.mem.Allocator) ContractRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ContractRegistry) void {
        var it = self.contracts.valueIterator();
        while (it.next()) |mcb| mcb.deinit(self.allocator);
        self.contracts.deinit(self.allocator);
    }

    pub fn deployMcb(self: *ContractRegistry, id: state.ContractId, mcb: compiler.CompileMcbResult) !void {
        try self.contracts.put(self.allocator, id, mcb);
    }

    pub fn executeX86_64(
        self: *const ContractRegistry,
        allocator: std.mem.Allocator,
        contract_id: state.ContractId,
        sender_ep: u16,
        input_payload: []const u8,
    ) !ExecutionResult {
        if (builtin.cpu.arch != .x86_64 or builtin.os.tag != .linux) {
            return error.UnsupportedHostArch;
        }
        const mcb = self.contracts.get(contract_id) orelse return error.UnknownContract;

        const page_size: usize = 4096;
        const alloc_len = std.mem.alignForward(usize, mcb.header.memory_size, page_size);
        const mem = try std.posix.mmap(
            null,
            alloc_len,
            .{ .READ = true, .WRITE = true, .EXEC = true },
            .{ .TYPE = .PRIVATE, .ANONYMOUS = true },
            -1,
            0,
        );
        defer std.posix.munmap(mem);

        const image = mcb.mcb_bytes[mcb.header.header_size..];
        @memcpy(mem[0..image.len], image);
        if (alloc_len > image.len) @memset(mem[image.len..alloc_len], 0);

        const entry: abi.rutine.LegacyEntry = @ptrFromInt(@intFromPtr(mem.ptr) + mcb.header.entry_offset);

        var ctx = CallbackCtx{
            .allocator = allocator,
            .in_payload = input_payload,
        };
        defer ctx.blocks.deinit(allocator);
        errdefer {
            for (ctx.emitted.items) |m| allocator.free(m.payload);
            ctx.emitted.deinit(allocator);
        }

        const ops = abi.rutine.Operations{
            .send = CallbackCtx.send,
            .lifecycle = CallbackCtx.lifecycle,
            .is_running = CallbackCtx.isRunning,
            .register_block = CallbackCtx.registerBlock,
            .block = CallbackCtx.block,
            .state = CallbackCtx.stateFn,
        };

        var call = abi.rutine.Call{
            .endpoint = contract_id,
            .token = &ctx,
            .operations = &ops,
            .message = .{
                .source = sender_ep,
                .target = contract_id,
                .kind = 0x6000,
                .request_id = 1,
                .block_id = 1,
                .offset = 0,
                .length = @intCast(input_payload.len),
            },
        };

        const ret = entry(@ptrCast(&call), @sizeOf(abi.rutine.Call));
        return .{
            .handled = ret == 1,
            .emitted = ctx.emitted,
        };
    }
};

const CallbackCtx = struct {
    allocator: std.mem.Allocator,
    in_payload: []const u8,
    blocks: std.AutoHashMapUnmanaged(u32, []const u8) = .empty,
    emitted: std.ArrayList(EmittedMessage) = .empty,

    fn block(token: *anyopaque, _: *const abi.ipc.Message) callconv(.c) ?[*]u8 {
        const self: *CallbackCtx = @ptrCast(@alignCast(token));
        return @constCast(self.in_payload.ptr);
    }

    fn registerBlock(token: *anyopaque, id: abi.ipc.BlockId, ptr: [*]u8, len: u32) callconv(.c) abi.Status {
        const self: *CallbackCtx = @ptrCast(@alignCast(token));
        self.blocks.put(self.allocator, id, ptr[0..len]) catch return .invalid_configuration;
        return .ok;
    }

    fn send(token: *anyopaque, msg: *const abi.ipc.Message) callconv(.c) abi.Status {
        const self: *CallbackCtx = @ptrCast(@alignCast(token));
        const blk = self.blocks.get(msg.block_id) orelse return .invalid_configuration;
        const copy = self.allocator.dupe(u8, blk[msg.offset .. msg.offset + msg.length]) catch return .queue_full;
        self.emitted.append(self.allocator, .{
            .target = msg.target,
            .kind = msg.kind,
            .payload = copy,
        }) catch {
            self.allocator.free(copy);
            return .queue_full;
        };
        return .ok;
    }

    fn lifecycle(_: *anyopaque, _: abi.owner.Lifecycle, _: abi.rutine_set.Id) callconv(.c) abi.Status {
        return .unsupported;
    }
    fn isRunning(_: *anyopaque, _: abi.rutine_set.Id) callconv(.c) bool {
        return false;
    }
    fn stateFn(token: *anyopaque) callconv(.c) *anyopaque {
        return token;
    }
};
