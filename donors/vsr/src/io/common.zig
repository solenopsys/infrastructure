//! Code shared across several IO implementations, because, e.g., it is expressible via POSIX layer.
const builtin = @import("builtin");
const std = @import("std");
const posix = std.posix;
const linux = std.os.linux;

const stdx = @import("stdx");

const Tracer = @import("../trace.zig").Tracer;

const assert = std.debug.assert;
const log = std.log.scoped(.io);

const is_linux = builtin.target.os.tag == .linux;

pub const ShutdownHow = enum { receive, send, both };
pub const AofStat = struct { inode: u64, size: u64 };

pub const TCPOptions = struct {
    rcvbuf: c_int,
    sndbuf: c_int,
    keepalive: ?struct {
        keepidle: c_int,
        keepintvl: c_int,
        keepcnt: c_int,
    },
    user_timeout_ms: c_int,
    nodelay: bool,
};

pub const ListenOptions = struct {
    backlog: u31,
};

pub const NextTickSource = enum { lsm, vsr };

pub fn listen(
    fd: posix.socket_t,
    address: stdx.SocketAddress,
    options: ListenOptions,
) !stdx.SocketAddress {
    const address_os = address.to_os();
    try setsockopt(fd, posix.SOL.SOCKET, posix.SO.REUSEADDR, 1);
    try bind_socket(fd, &address_os.any, address.os_len());

    // Resolve port 0 to an actual port picked by the OS.
    var address_resolved_os: stdx.SocketAddress.OsSockAddr = undefined;
    var addrlen: posix.socklen_t = @sizeOf(stdx.SocketAddress.OsSockAddr);
    try getsockname_socket(fd, &address_resolved_os.any, &addrlen);

    try listen_socket(fd, options.backlog);

    const address_resolved = stdx.SocketAddress.from_os(&address_resolved_os) catch |err|
        switch (err) {
            error.UnsupportedFamily => unreachable,
        };

    assert(address.ip.family() == address_resolved.ip.family());
    assert(std.meta.eql(address.ip, address_resolved.ip));
    if (address.port != address_resolved.port) assert(address.port == 0);

    return address_resolved;
}

fn bind_socket(fd: posix.socket_t, address: *const posix.sockaddr, address_len: posix.socklen_t) !void {
    if (is_linux) {
        switch (linux.errno(linux.bind(fd, @ptrCast(address), address_len))) {
            .SUCCESS => return,
            else => |errno| return stdx.unexpected_errno("bind", errno),
        }
    } else {
        try posix.bind(fd, address, address_len);
    }
}

fn getsockname_socket(fd: posix.socket_t, address: *posix.sockaddr, address_len: *posix.socklen_t) !void {
    if (is_linux) {
        switch (linux.errno(linux.getsockname(fd, address, address_len))) {
            .SUCCESS => return,
            else => |errno| return stdx.unexpected_errno("getsockname", errno),
        }
    } else {
        try posix.getsockname(fd, address, address_len);
    }
}

fn listen_socket(fd: posix.socket_t, backlog: u31) !void {
    if (is_linux) {
        switch (linux.errno(linux.listen(fd, backlog))) {
            .SUCCESS => return,
            else => |errno| return stdx.unexpected_errno("listen", errno),
        }
    } else {
        try posix.listen(fd, backlog);
    }
}

pub fn connect(fd: posix.socket_t, address: stdx.SocketAddress) !void {
    const address_os = address.to_os();
    const result = posix.system.connect(fd, &address_os.any, address.os_len());
    switch (posix.errno(result)) {
        .SUCCESS => {},
        else => |err| return posix.unexpectedErrno(err),
    }
}

/// Sets the socket options.
/// Although some options are generic at the socket level,
/// these settings are intended only for TCP sockets.
pub fn tcp_options(
    fd: posix.socket_t,
    options: TCPOptions,
) !void {
    if (options.rcvbuf > 0) {
        try set_socket_buffer(fd, .receive, options.rcvbuf);
    }

    if (options.sndbuf > 0) {
        try set_socket_buffer(fd, .send, options.sndbuf);
    }

    if (options.keepalive) |keepalive| {
        try setsockopt(fd, posix.SOL.SOCKET, posix.SO.KEEPALIVE, 1);
        if (is_linux) {
            try setsockopt(fd, posix.IPPROTO.TCP, posix.TCP.KEEPIDLE, keepalive.keepidle);
            try setsockopt(fd, posix.IPPROTO.TCP, posix.TCP.KEEPINTVL, keepalive.keepintvl);
            try setsockopt(fd, posix.IPPROTO.TCP, posix.TCP.KEEPCNT, keepalive.keepcnt);
        }
    }

    if (options.user_timeout_ms > 0) {
        if (is_linux) {
            const timeout_ms = options.user_timeout_ms;
            try setsockopt(fd, posix.IPPROTO.TCP, posix.TCP.USER_TIMEOUT, timeout_ms);
        }
    }

    // Set tcp no-delay
    if (options.nodelay) {
        if (is_linux) {
            try setsockopt(fd, posix.IPPROTO.TCP, posix.TCP.NODELAY, 1);
        }
    }
}

pub fn setsockopt(fd: posix.socket_t, level: i32, option: u32, value: c_int) !void {
    try posix.setsockopt(fd, level, option, &std.mem.toBytes(value));
}

const SocketBuffer = enum {
    receive,
    send,

    fn option(buffer: SocketBuffer) u32 {
        return switch (buffer) {
            .receive => posix.SO.RCVBUF,
            .send => posix.SO.SNDBUF,
        };
    }

    fn option_force(buffer: SocketBuffer) u32 {
        assert(is_linux);
        return switch (buffer) {
            .receive => posix.SO.RCVBUFFORCE,
            .send => posix.SO.SNDBUFFORCE,
        };
    }
};

fn set_socket_buffer(fd: posix.socket_t, buffer: SocketBuffer, requested: c_int) !void {
    assert(requested > 0);

    set: {
        if (is_linux) {
            // Requires CAP_NET_ADMIN privilege (settle for SO_RCVBUF/SO_SNDBUF on EPERM):
            if (setsockopt(fd, posix.SOL.SOCKET, buffer.option_force(), requested)) |_| {
                break :set;
            } else |err| switch (err) {
                error.PermissionDenied => {},
                else => |e| return e,
            }
        }
        try setsockopt(fd, posix.SOL.SOCKET, buffer.option(), requested);
    }

    try verify_socket_buffer(fd, buffer, requested);
}

fn verify_socket_buffer(
    fd: posix.socket_t,
    buffer: SocketBuffer,
    requested: c_int,
) !void {
    const effective_raw = try getsockopt(fd, posix.SOL.SOCKET, buffer.option());

    // Linux reports twice the configured buffer size to account for kernel bookkeeping overhead
    // (see https://man7.org/linux/man-pages/man7/socket.7.html).
    const effective = if (is_linux) @divFloor(effective_raw, 2) else effective_raw;

    if (effective < requested) {
        log.warn(
            "TCP {s} buffer is smaller than requested: requested={} effective={}",
            .{ @tagName(buffer), requested, effective },
        );
    }
}

// TODO: Use std.posix.getsockopt when it initializes optlen before calling the system API.
fn getsockopt(
    fd: posix.socket_t,
    level: i32,
    option: u32,
) (error{ AccessDenied, InvalidProtocolOption, SystemResources } || posix.UnexpectedError)!c_int {
    var value: c_int = undefined;

    if (builtin.target.os.tag == .windows) {
        var value_size: i32 = @sizeOf(c_int);
        const rc = std.os.windows.ws2_32.getsockopt(
            fd,
            level,
            @intCast(option),
            std.mem.asBytes(&value),
            &value_size,
        );
        if (rc != 0) {
            switch (std.os.windows.ws2_32.WSAGetLastError()) {
                .WSAEACCES => return error.AccessDenied,
                .WSAENOPROTOOPT => return error.InvalidProtocolOption,
                .WSAENOBUFS => return error.SystemResources,
                .WSANOTINITIALISED => unreachable,
                .WSAEFAULT => unreachable,
                .WSAEINVAL => unreachable,
                .WSAENOTSOCK => unreachable,
                else => |err| return std.os.windows.unexpectedWSAError(err),
            }
        }
        assert(value_size == @sizeOf(c_int));
        return value;
    }

    var value_size: posix.socklen_t = @sizeOf(c_int);
    switch (posix.errno(posix.system.getsockopt(
        fd,
        level,
        option,
        std.mem.asBytes(&value).ptr,
        &value_size,
    ))) {
        .SUCCESS => assert(value_size == @sizeOf(c_int)),
        .BADF => unreachable,
        .NOTSOCK => unreachable,
        .INVAL => unreachable,
        .FAULT => unreachable,
        .NOPROTOOPT => return error.InvalidProtocolOption,
        .NOMEM, .NOBUFS => return error.SystemResources,
        .ACCES => return error.AccessDenied,
        else => |errno| return stdx.unexpected_errno("getsockopt", errno),
    }
    return value;
}

pub fn aof_blocking_write_all(fd: posix.fd_t, buffer: []const u8) anyerror!void {
    if (!is_linux) return error.Unsupported;
    var written: usize = 0;
    while (written < buffer.len) {
        const result = linux.write(fd, buffer[written..].ptr, buffer.len - written);
        switch (linux.errno(result)) {
            .SUCCESS => {
                if (result == 0) return error.InputOutput;
                written += result;
            },
            .INTR => continue,
            else => |errno| return stdx.unexpected_errno("write", errno),
        }
    }
}

pub fn aof_blocking_pread_all(fd: posix.fd_t, buffer: []u8, offset: u64) anyerror!usize {
    if (!is_linux) return error.Unsupported;
    var received: usize = 0;
    while (received < buffer.len) {
        const result = linux.pread(
            fd,
            buffer[received..].ptr,
            buffer.len - received,
            @intCast(offset + received),
        );
        switch (linux.errno(result)) {
            .SUCCESS => {
                if (result == 0) break;
                received += result;
            },
            .INTR => continue,
            else => |errno| return stdx.unexpected_errno("pread", errno),
        }
    }
    return received;
}

pub fn aof_blocking_close(fd: posix.fd_t) void {
    if (is_linux) _ = linux.close(fd);
}

pub fn aof_blocking_stat(path: []const u8) anyerror!AofStat {
    if (!is_linux) return error.Unsupported;
    const path_z = try posix.toPosixPath(path);
    var stat: linux.Statx = undefined;
    switch (linux.errno(linux.statx(posix.AT.FDCWD, &path_z, 0, .{ .INO = true, .SIZE = true }, &stat))) {
        .SUCCESS => return .{ .inode = stat.ino, .size = stat.size },
        .NOENT => return error.FileNotFound,
        else => |errno| return stdx.unexpected_errno("statx", errno),
    }
}

pub fn aof_blocking_fstat(fd: posix.fd_t) anyerror!AofStat {
    if (!is_linux) return error.Unsupported;
    var stat: linux.Statx = undefined;
    switch (linux.errno(linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .INO = true, .SIZE = true }, &stat))) {
        .SUCCESS => return .{ .inode = stat.ino, .size = stat.size },
        else => |errno| return stdx.unexpected_errno("statx(AT_EMPTY_PATH)", errno),
    }
}

pub fn aof_blocking_open(dir_fd: posix.fd_t, path: []const u8) !posix.fd_t {
    assert(!std.fs.path.isAbsolute(path));
    if (!is_linux) return error.Unsupported;
    const fd = try posix.openat(dir_fd, path, .{
        .ACCMODE = .RDWR,
        .CREAT = true,
        .CLOEXEC = true,
        .DSYNC = true,
    }, 0o666);
    errdefer aof_blocking_close(fd);
    switch (linux.errno(linux.flock(fd, posix.LOCK.EX | posix.LOCK.NB))) {
        .SUCCESS => {},
        .AGAIN => return error.FileBusy,
        else => |errno| return stdx.unexpected_errno("flock", errno),
    }
    switch (linux.errno(linux.fsync(fd))) {
        .SUCCESS => {},
        else => |errno| return stdx.unexpected_errno("fsync", errno),
    }
    switch (linux.errno(linux.fsync(dir_fd))) {
        .SUCCESS => {},
        else => |errno| return stdx.unexpected_errno("fsync(directory)", errno),
    }
    switch (linux.errno(linux.lseek(fd, 0, linux.SEEK.END))) {
        .SUCCESS => {},
        else => |errno| return stdx.unexpected_errno("lseek", errno),
    }
    return fd;
}

pub const Stats = struct {
    tracer: ?*Tracer = null,

    total: Timings = .{},
    window: Timings = .{},

    const Timings = struct {
        time_callbacks: stdx.Duration = .ms(0),
        time_run_for_ns: stdx.Duration = .ms(0),
        time_kernel: stdx.Duration = .ms(0),

        pub fn add(total: *Timings, increment: Timings) void {
            total.time_callbacks.ns +|= increment.time_callbacks.ns;
            total.time_run_for_ns.ns +|= increment.time_run_for_ns.ns;
            total.time_kernel.ns +|= increment.time_kernel.ns;
        }
    };

    pub fn trace(stats: *Stats) void {
        if (stats.tracer) |tracer| {
            tracer.timing(.loop_run_for_ns, stats.window.time_run_for_ns);
            tracer.timing(.loop_callbacks, stats.window.time_callbacks);
            tracer.timing(.loop_kernel, stats.window.time_kernel);
        }
        stats.total.add(stats.window);
        stats.window = .{};
    }
};
