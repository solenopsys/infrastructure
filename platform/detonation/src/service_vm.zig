const std = @import("std");
const z = @import("zrun");
const blocks = @import("block-store");
const BlockStore = @import("revolution-abi").storage.BlockStore;
pub const Descriptor = struct { hash: []const u8, length: usize };
pub const Vm = struct {
    program: z.vm.FunctionBytecode = undefined,
    memory: [1024 * 1024]u8 align(16) = undefined,
    scratch: [2048 * 1024]u8 align(16) = undefined,
    block: [128 * 1024]u8 = undefined,

    cached: ?blocks.Hash = null,
    length: usize = 0,
    remaining: usize = 0,

    pub fn select(self: *Vm, store: BlockStore, desc: Descriptor) !void {
        self.remaining = 250_000;
        if (desc.length < 8 or desc.length > self.block.len or desc.hash.len != 64) return error.InvalidArtifact;
        var hash: blocks.Hash = undefined;
        _ = try std.fmt.hexToBytes(&hash, desc.hash);
        if (self.cached) |old| if (std.mem.eql(u8, &hash, &old) and self.length == desc.length) return;
        self.cached = null;
        // Artifact publication rounds up to the smallest Buddy allocation class.
        const size = std.math.ceilPowerOfTwoAssert(usize, @max(4096, desc.length));
        const bytes = self.block[0..size];
        if (size == 4096) {
            try store.get(store.context, hash, self.block[0..4096]);
        } else {
            const get = store.get_var orelse return error.InvalidArtifact;
            try get(store.context, hash, bytes);
        }
        var digest: blocks.Hash = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        if (!std.mem.eql(u8, &hash, &digest)) return error.BadHash;
        var fixed = std.heap.FixedBufferAllocator.init(&self.memory);
        self.program = try z.artifact.load(fixed.allocator(), self.block[0..desc.length]);
        self.cached = hash;
        self.length = desc.length;
    }

    pub fn run(self: *Vm, input: []const u8, output: []u8) ![]const u8 {
        if (self.cached == null) return error.NoProgram;
        var fixed = std.heap.FixedBufferAllocator.init(&self.scratch);
        var writer = std.Io.Writer.fixed(output);
        var buf: [128]u8 = undefined;
        var errors = std.Io.Writer.Discarding.init(&buf);
        if (try z.execution.executeWithOptions(fixed.allocator(), self.program, &writer, &errors.writer, .{ .host_json = input, .instruction_budget = &self.remaining })) return error.ScriptFailed;
        return std.mem.trim(u8, writer.buffered(), " \r\n");
    }
};

test "an invalid descriptor cannot start the VM" {
    const vm = try std.testing.allocator.create(Vm);
    defer std.testing.allocator.destroy(vm);
    vm.* = .{};
    try std.testing.expectError(error.InvalidArtifact, vm.select(undefined, .{ .hash = "bad", .length = 1 }));
    try std.testing.expectError(error.NoProgram, vm.run("", &.{}));
}
