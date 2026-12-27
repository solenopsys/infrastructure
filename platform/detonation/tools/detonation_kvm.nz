//! Native Zig x86_64 KVM launcher for Detonation nodes.
//! Boots 1 or 3 Detonation VMs on QEMU microvm + KVM with BuddyBlocks storage,
//! VSR, Behemoth, Mosaic, zRun, and native WT (NRPC + HTTP/3) ingress.
const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;

const handoff_addr: u64 = 0x0400_0000;
const owner_addr: u64 = 0x0410_0000;
const hw_addr: u64 = 0x0420_0000;
const blk_addr: u64 = 0x0430_0000;
const net_addr: u64 = 0x0440_0000;
const heap_addr: u64 = 0x0800_0000;
const heap_mib: u32 = 80;
const max_images: usize = 16;
const max_nodes: usize = 3;

const ImageDesc = extern struct {
    addr: u64 = 0,
    size: u64 = 0,
    endpoint: u16 = 0,
    flags: u16 = 0,
    set_id: u16 = 0,
    pad: u16 = 0,
};

const Handoff = extern struct {
    magic: [8]u8 = "RVBUDDY1".*,
    count: u64 = 2,
    images: [max_images]ImageDesc = @splat(.{}),
    disk_driver: ImageDesc = .{},
    scratch_lba: u32 = 8,
    acpi_rsdp: u64 = 0,
    options: u32 = heap_mib << 8,
    network_driver: ImageDesc = .{},
    application_config: [48]u8 = @splat(0),
    application_heap: ImageDesc = .{},
};

fn fileSize(io: std.Io, path: []const u8) !u64 {
    const f = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer f.close(io);
    const st = try f.stat(io);
    return st.size;
}

fn extractCaPem(allocator: std.mem.Allocator, io: std.Io, tls_fixtures: []const u8) ![]u8 {
    const text = try std.Io.Dir.cwd().readFileAlloc(io, tls_fixtures, allocator, .limited(2 * 1024 * 1024));
    defer allocator.free(text);
    const begin_marker = "-----BEGIN CERTIFICATE-----";
    const end_marker = "-----END CERTIFICATE-----";
    const start = std.mem.indexOf(u8, text, begin_marker) orelse return error.MissingCaCert;
    const end_idx = std.mem.indexOfPos(u8, text, start, end_marker) orelse return error.MissingCaCert;
    const block = text[start .. end_idx + end_marker.len];

    var out: std.ArrayList(u8) = .empty;
    var lines = std.mem.splitScalar(u8, block, '\n');
    while (lines.next()) |raw| {
        var line = std.mem.trim(u8, raw, " \t\r");
        if (std.mem.startsWith(u8, line, "\\\\")) {
            line = std.mem.trim(u8, line[2..], " \t");
        }
        try out.appendSlice(allocator, line);
        try out.append(allocator, '\n');
    }
    return out.toOwnedSlice(allocator);
}

fn ensureDisk(io: std.Io, path: []const u8, size_bytes: u64) !void {
    const f = std.Io.Dir.cwd().openFile(io, path, .{ .mode = .read_write }) catch |err| switch (err) {
        error.FileNotFound => try std.Io.Dir.cwd().createFile(io, path, .{ .read = true }),
        else => return err,
    };
    defer f.close(io);
    const st = try f.stat(io);
    if (st.size < size_bytes) {
        try f.setLength(io, size_bytes);
    }
}

fn loadOrCreateSeed(io: std.Io, path: []const u8) ![32]u8 {
    var seed: [32]u8 = undefined;
    if (std.Io.Dir.cwd().openFile(io, path, .{})) |f| {
        defer f.close(io);
        const n = f.readPositionalAll(io, &seed, 0) catch 0;
        if (n == 32) return seed;
    } else |_| {}
    io.random(&seed);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = &seed });
    return seed;
}

fn envInt(env: *const std.process.Environ.Map, key: []const u8, default: u64) u64 {
    const val = env.get(key) orelse return default;
    return std.fmt.parseInt(u64, val, 10) catch default;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(allocator);
    defer allocator.free(args);

    if (args.len < 9 or args.len > 10) {
        std.log.err("usage: detonation-kvm KERNEL OWNER_MCB BLK_MCB NET_MCB HW_MCB TLS_FIXTURES ETH_BRIDGE NODE_DIR [BASE_PORT]", .{});
        return error.InvalidArguments;
    }

    const kernel = args[1];
    const owner_mcb = args[2];
    const blk_mcb = args[3];
    const net_mcb = args[4];
    const hw_mcb = args[5];
    const tls_fixtures = args[6];
    const eth_bridge = args[7];
    const node_dir = args[8];
    const cli_port: u16 = if (args.len == 10) std.fmt.parseInt(u16, args[9], 10) catch 0 else 0;

    const ram_mib = envInt(init.environ_map, "DETONATION_QEMU_RAM_MIB", 384);
    const disk_mib = envInt(init.environ_map, "DETONATION_QEMU_DISK_MIB", 2048);
    const raw_nodes = envInt(init.environ_map, "DETONATION_KVM_NODES", 1);
    const num_nodes: usize = if (raw_nodes >= 3) 3 else 1;
    const base_port: u16 = if (cli_port != 0) cli_port else @intCast(envInt(init.environ_map, "DETONATION_WT_PORT", 4434));
    const mode: [8]u8 = if (num_nodes == 3) "MGMT0001".* else "NODE0001".*;
    const use_slirp = num_nodes == 1;
    const packet_size: u16 = if (use_slirp) 1200 else 8192;

    try std.Io.Dir.cwd().createDirPath(io, node_dir);

    const ca_path = try std.fmt.allocPrint(allocator, "{s}/test-ca.pem", .{node_dir});
    defer allocator.free(ca_path);
    const ca_pem = try extractCaPem(allocator, io, tls_fixtures);
    defer allocator.free(ca_pem);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ca_path, .data = ca_pem });

    const ca_abs = try std.Io.Dir.cwd().realPathFileAlloc(io, ca_path, allocator);
    defer allocator.free(ca_abs);

    var bridge: ?std.process.Child = null;
    defer if (bridge) |*b| b.kill(io);

    var actual_sock_buf: [256]u8 = undefined;
    var actual_sock: []const u8 = "";
    var fwd_ports: [max_nodes]u16 = @splat(0);

    if (use_slirp) {
        fwd_ports[0] = if (base_port != 0) base_port else 4434;
    } else {
        const sock_path = try std.fmt.allocPrint(allocator, "{s}/eth.sock", .{node_dir});
        defer allocator.free(sock_path);
        const nodes_str = try std.fmt.allocPrint(allocator, "{d}", .{num_nodes});
        defer allocator.free(nodes_str);
        const port_str = try std.fmt.allocPrint(allocator, "{d}", .{base_port});
        defer allocator.free(port_str);

        bridge = try std.process.spawn(io, .{
            .argv = &.{ eth_bridge, sock_path, nodes_str, port_str },
            .stdout = .pipe,
        });

        var ready_buf: [512]u8 = undefined;
        var ready_len: usize = 0;
        const stdout_file = bridge.?.stdout.?;
        while (ready_len < ready_buf.len) {
            var one: [1]u8 = undefined;
            const n = stdout_file.readStreaming(io, &.{&one}) catch break;
            if (n == 0) break;
            if (one[0] == '\n') break;
            ready_buf[ready_len] = one[0];
            ready_len += 1;
        }
        const ready_line = std.mem.trim(u8, ready_buf[0..ready_len], " \r\n");
        if (!std.mem.startsWith(u8, ready_line, "READY ")) {
            std.log.err("eth-bridge failed to start: '{s}'", .{ready_line});
            return error.BridgeFailed;
        }
        var tok = std.mem.tokenizeScalar(u8, ready_line, ' ');
        _ = tok.next(); // "READY"
        const parsed_sock = tok.next() orelse return error.BridgeFailed;
        @memcpy(actual_sock_buf[0..parsed_sock.len], parsed_sock);
        actual_sock = actual_sock_buf[0..parsed_sock.len];
        for (0..num_nodes) |i| {
            const p_str = tok.next() orelse return error.BridgeFailed;
            fwd_ports[i] = try std.fmt.parseInt(u16, p_str, 10);
        }
    }

    const owner_sz = try fileSize(io, owner_mcb);
    const hw_sz = try fileSize(io, hw_mcb);
    const blk_sz = try fileSize(io, blk_mcb);
    const net_sz = try fileSize(io, net_mcb);

    const epoch_ns: u64 = @intCast(std.Io.Clock.real.now(io).nanoseconds);

    var auths: [max_nodes][64]u8 = undefined;
    var children: [max_nodes]?std.process.Child = @splat(null);
    defer for (&children) |*c| {
        if (c.*) |*child| child.kill(io);
    };

    for (0..num_nodes) |i| {
        const disk_path = try std.fmt.allocPrint(allocator, "{s}/node-{d}.raw", .{ node_dir, i });
        defer allocator.free(disk_path);
        try ensureDisk(io, disk_path, disk_mib * 1024 * 1024);

        const seed_path = try std.fmt.allocPrint(allocator, "{s}/node-{d}.seed", .{ node_dir, i });
        defer allocator.free(seed_path);
        const seed = try loadOrCreateSeed(io, seed_path);

        var hash: [32]u8 = undefined;
        var sha = std.crypto.hash.sha2.Sha256.init(.{});
        sha.update("detonation-gates/v1");
        sha.update(&seed);
        sha.final(&hash);
        auths[i] = std.fmt.bytesToHex(hash, .lower);

        var handoff: Handoff = .{};
        handoff.images[0] = .{ .addr = owner_addr, .size = owner_sz };
        handoff.images[1] = .{ .addr = hw_addr, .size = hw_sz, .endpoint = 40, .flags = 4, .set_id = 40 };
        handoff.disk_driver = .{ .addr = blk_addr, .size = blk_sz };
        handoff.network_driver = .{ .addr = net_addr, .size = net_sz };
        handoff.application_config[0..8].* = mode;
        handoff.application_config[8..40].* = seed;
        std.mem.writeInt(u64, handoff.application_config[40..48], epoch_ns, .little);
        handoff.application_heap = .{ .addr = heap_addr, .size = @as(u64, heap_mib) * 1024 * 1024 };

        const handoff_path = try std.fmt.allocPrint(allocator, "{s}/handoff-{d}.bin", .{ node_dir, i });
        defer allocator.free(handoff_path);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = handoff_path, .data = std.mem.asBytes(&handoff) });

        const ram_arg = try std.fmt.allocPrint(allocator, "{d}M", .{ram_mib});
        defer allocator.free(ram_arg);
        const drive_arg = try std.fmt.allocPrint(allocator, "if=none,id=disk0,file={s},format=raw,cache=unsafe", .{disk_path});
        defer allocator.free(drive_arg);
        const netdev_arg = if (use_slirp)
            try std.fmt.allocPrint(allocator, "user,id=net0,hostfwd=tcp:127.0.0.1:{d}-:80,hostfwd=udp:127.0.0.1:{d}-:4434", .{ fwd_ports[0], fwd_ports[0] })
        else
            try std.fmt.allocPrint(allocator, "stream,id=net0,server=off,addr.type=unix,addr.path={s}", .{actual_sock});
        defer allocator.free(netdev_arg);
        const nic_arg = if (use_slirp)
            try std.fmt.allocPrint(allocator, "virtio-net-device,netdev=net0,mac=52:54:00:44:54:{x:0>2}", .{i + 1})
        else
            try std.fmt.allocPrint(allocator, "virtio-net-device,netdev=net0,mac=52:54:00:44:54:{x:0>2},host_mtu=9000", .{i + 1});
        defer allocator.free(nic_arg);
        const l_handoff = try std.fmt.allocPrint(allocator, "loader,file={s},addr=0x{x:0>8},force-raw=on", .{ handoff_path, handoff_addr });
        defer allocator.free(l_handoff);
        const l_owner = try std.fmt.allocPrint(allocator, "loader,file={s},addr=0x{x:0>8},force-raw=on", .{ owner_mcb, owner_addr });
        defer allocator.free(l_owner);
        const l_hw = try std.fmt.allocPrint(allocator, "loader,file={s},addr=0x{x:0>8},force-raw=on", .{ hw_mcb, hw_addr });
        defer allocator.free(l_hw);
        const l_blk = try std.fmt.allocPrint(allocator, "loader,file={s},addr=0x{x:0>8},force-raw=on", .{ blk_mcb, blk_addr });
        defer allocator.free(l_blk);
        const l_net = try std.fmt.allocPrint(allocator, "loader,file={s},addr=0x{x:0>8},force-raw=on", .{ net_mcb, net_addr });
        defer allocator.free(l_net);

        children[i] = try std.process.spawn(io, .{
            .argv = &.{
                "qemu-system-x86_64",
                "-machine", "microvm",
                "-accel", "kvm",
                "-cpu", "host",
                "-smp", "1",
                "-m", ram_arg,
                "-nographic", "-monitor", "none", "-serial", "stdio", "-no-reboot",
                "-global", "virtio-mmio.force-legacy=off",
                "-drive", drive_arg,
                "-device", "virtio-blk-device,drive=disk0",
                "-netdev", netdev_arg,
                "-device", nic_arg,
                "-device", l_handoff,
                "-device", l_owner,
                "-device", l_hw,
                "-device", l_blk,
                "-device", l_net,
                "-kernel", kernel,
            },
        });
    }

    // Write management.json profile.
    var prof_buf: [4096]u8 = undefined;
    var pw = std.Io.Writer.fixed(&prof_buf);
    try pw.writeAll("{\n");
    try pw.print("  \"address\": \"127.0.0.1\",\n  \"port\": {d},\n  \"packet_size\": {d},\n  \"ca_file\": \"{s}\",\n  \"auth\": \"{s}\",\n  \"nodes\": [\n", .{
        fwd_ports[0], packet_size, ca_abs, auths[0][0..],
    });
    for (0..num_nodes) |i| {
        const comma: []const u8 = if (i + 1 < num_nodes) "," else "";
        try pw.print("    {{\"node\": {d}, \"address\": \"127.0.0.1\", \"port\": {d}, \"packet_size\": {d}, \"ca_file\": \"{s}\", \"auth\": \"{s}\"}}{s}\n", .{
            i + 1, fwd_ports[i], packet_size, ca_abs, auths[i][0..], comma,
        });
    }
    try pw.writeAll("  ]\n}\n");

    const prof_path = try std.fmt.allocPrint(allocator, "{s}/management.json", .{node_dir});
    defer allocator.free(prof_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = prof_path, .data = pw.buffered() });

    var msg_buf: [512]u8 = undefined;
    var mw = std.Io.Writer.fixed(&msg_buf);
    try mw.print("Detonation VM live: HTTP http://127.0.0.1:{d}/ | WT+HTTP/3 https://127.0.0.1:{d}/ (nodes={d}), profile {s}\n", .{
        fwd_ports[0], fwd_ports[0], num_nodes, prof_path,
    });
    _ = linux.write(1, mw.buffered().ptr, mw.buffered().len);

    for (&children) |*c| {
        if (c.*) |*child| {
            _ = child.wait(io) catch {};
            c.* = null;
        }
    }
}
