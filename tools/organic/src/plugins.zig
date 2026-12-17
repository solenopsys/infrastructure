const std = @import("std");
const abi = @import("plugin_abi");
const buddy = @import("buddy");
const zrun = @import("zrun");
const cli_ui = @import("cli-ui");
const wt = @import("wt").moq.url;
const quic_transport = @import("quic-transport");

pub const NrpcConfig = struct {
    address: []const u8 = "127.0.0.1",
    port: u16 = 4434,
    server_name: []const u8 = "localhost",
    ca_file: []const u8 = "ca.crt",
    alpn: []const u8 = "solenopsys-rpc/1",
    identity: []const u8 = "organic",
    service_target: []const u8 = "services",
    timeout_ms: u32 = 5_000,
    service: []const u8 = "",
};

pub const Context = struct {
    buddy_path: []const u8,
    allocator: std.mem.Allocator,
    nrpc: NrpcConfig = .{},
    loaded: std.ArrayList(LoadedPlugin) = .empty,

    pub fn deinit(self: *Context) void {
        for (self.loaded.items) |plugin| _ = dlclose(plugin.handle);
        self.loaded.deinit(self.allocator);
    }

    pub fn loadPath(self: *Context, path: []const u8) !void {
        const sentinel_path = try std.fmt.allocPrintSentinel(self.allocator, "{s}", .{path}, 0);
        const handle = dlopen(sentinel_path, RTLD_NOW | RTLD_LOCAL) orelse {
            std.debug.print("organic: cannot load plugin {s}: {s}\n", .{ path, dlerror() orelse "unknown loader error" });
            return error.PluginLoadFailed;
        };
        const symbol = dlsym(handle, "organic_plugin_v1") orelse {
            _ = dlclose(handle);
            std.debug.print("organic: plugin {s} does not export organic_plugin_v1\n", .{path});
            return error.InvalidPlugin;
        };
        const get_plugin: abi.GetPlugin = @ptrCast(symbol);
        const descriptor = get_plugin();
        if (descriptor.abi_version != abi.abi_version or descriptor.name[0] == 0) {
            _ = dlclose(handle);
            std.debug.print("organic: plugin {s} has an unsupported ABI or empty name\n", .{path});
            return error.InvalidPlugin;
        }
        const name = std.mem.span(descriptor.name);
        for (self.loaded.items) |loaded| {
            if (std.mem.eql(u8, name, std.mem.span(loaded.descriptor.name))) {
                _ = dlclose(handle);
                std.debug.print("organic: duplicate plugin name {s}\n", .{name});
                return error.DuplicatePlugin;
            }
        }
        try self.loaded.append(self.allocator, .{ .handle = handle, .descriptor = descriptor });
    }

    pub fn loadDirectory(self: *Context, io: std.Io, path: []const u8) !void {
        const dir = std.Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
            error.FileNotFound => return,
            else => return err,
        };
        defer dir.close(io);
        var iterator = dir.iterate();
        while (try iterator.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".so")) continue;
            const full_path = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ path, entry.name });
            try self.loadPath(full_path);
        }
    }
};

const LoadedPlugin = struct { handle: ?*anyopaque, descriptor: *const abi.Plugin };

const RTLD_LOCAL: c_int = 0;
const RTLD_NOW: c_int = 2;
extern "c" fn dlopen(path: [*:0]const u8, mode: c_int) ?*anyopaque;
extern "c" fn dlsym(handle: ?*anyopaque, symbol: [*:0]const u8) ?*anyopaque;
extern "c" fn dlclose(handle: ?*anyopaque) c_int;
extern "c" fn dlerror() ?[*:0]const u8;

pub fn call(raw_context: ?*anyopaque, allocator: std.mem.Allocator, request_json: []const u8) ![]const u8 {
    const context: *Context = @ptrCast(@alignCast(raw_context orelse return error.MissingPluginContext));
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, request_json, .{});
    defer parsed.deinit();
    const request = parsed.value;
    const plugin_name = stringField(request, "plugin") orelse return error.MissingPluginName;
    const method = stringField(request, "method") orelse return error.MissingPluginMethod;
    const payload = objectField(request, "payload") orelse .null;
    if (std.mem.eql(u8, plugin_name, "cli-ui")) {
        if (!std.mem.eql(u8, method, "render")) return error.UnknownCliUiMethod;
        return try allocator.dupe(u8, try cli_ui.call(request_json));
    }
    for (context.loaded.items) |loaded| {
        if (!std.mem.eql(u8, plugin_name, std.mem.span(loaded.descriptor.name))) continue;
        var response_ptr: [*]u8 = undefined;
        var response_len: usize = 0;
        if (loaded.descriptor.call(request_json.ptr, request_json.len, &response_ptr, &response_len) != 0) return error.PluginCallFailed;
        defer loaded.descriptor.free_response(response_ptr, response_len);
        return try allocator.dupe(u8, response_ptr[0..response_len]);
    }

    if (std.mem.eql(u8, plugin_name, "wt")) return wtCall(allocator, method, payload);
    if (std.mem.eql(u8, plugin_name, "buddy")) return buddyCall(allocator, context.buddy_path, method, payload);
    if (std.mem.eql(u8, plugin_name, "nrpc")) return nrpcCall(allocator, context.nrpc, method, payload);
    if (std.mem.eql(u8, plugin_name, "bytecode")) return bytecodeCall(allocator, method, payload);
    if (std.mem.eql(u8, plugin_name, "lz4")) return lz4Call(allocator, method, payload);
    return error.UnknownPlugin;
}

extern "c" fn LZ4_compressBound(inputSize: c_int) c_int;
extern "c" fn LZ4_compress_default(src: [*]const u8, dst: [*]u8, srcSize: c_int, dstCapacity: c_int) c_int;
extern "c" fn LZ4_decompress_safe(src: [*]const u8, dst: [*]u8, compressedSize: c_int, dstCapacity: c_int) c_int;

fn lz4Call(allocator: std.mem.Allocator, method: []const u8, payload: std.json.Value) ![]const u8 {
    if (std.mem.eql(u8, method, "compressBatch")) return lz4CompressBatch(allocator, payload);
    const data_b64 = stringField(payload, "data") orelse return error.MissingLz4Data;
    const decoder = std.base64.standard.Decoder;
    const raw_len = try decoder.calcSizeForSlice(data_b64);
    const raw = try allocator.alloc(u8, raw_len);
    defer allocator.free(raw);
    try decoder.decode(raw, data_b64);

    const encoder = std.base64.standard.Encoder;
    if (std.mem.eql(u8, method, "compress")) {
        const src_len: c_int = @intCast(raw.len);
        const bound = LZ4_compressBound(src_len);
        if (bound <= 0) return error.Lz4CompressFailed;
        const out_buf = try allocator.alloc(u8, @intCast(bound));
        defer allocator.free(out_buf);
        const written = LZ4_compress_default(raw.ptr, out_buf.ptr, src_len, bound);
        if (written <= 0) return error.Lz4CompressFailed;
        const compressed = out_buf[0..@intCast(written)];
        const b64 = try allocator.alloc(u8, encoder.calcSize(compressed.len));
        defer allocator.free(b64);
        _ = encoder.encode(b64, compressed);
        return std.fmt.allocPrint(allocator, "{{\"data\":\"{s}\",\"raw_size\":{d},\"compressed_size\":{d}}}", .{ b64, raw.len, compressed.len });
    } else if (std.mem.eql(u8, method, "decompress")) {
        const kib: i64 = 1024;
        const mib: i64 = 1024 * kib;
        const max_lz4_raw_size: i64 = 64 * mib;
        const expected = intField(payload, "raw_size") orelse return error.MissingLz4RawSize;
        if (expected <= 0 or expected > max_lz4_raw_size) return error.InvalidLz4RawSize;
        const out_buf = try allocator.alloc(u8, @intCast(expected));
        defer allocator.free(out_buf);
        const written = LZ4_decompress_safe(raw.ptr, out_buf.ptr, @intCast(raw.len), @intCast(expected));
        if (written < 0) return error.Lz4DecompressFailed;
        const restored = out_buf[0..@intCast(written)];
        const b64 = try allocator.alloc(u8, encoder.calcSize(restored.len));
        defer allocator.free(b64);
        _ = encoder.encode(b64, restored);
        return std.fmt.allocPrint(allocator, "{{\"data\":\"{s}\",\"raw_size\":{d}}}", .{ b64, restored.len });
    }
    return error.UnknownLz4Method;
}

fn lz4CompressBatch(allocator: std.mem.Allocator, payload: std.json.Value) ![]const u8 {
    const obj = switch (payload) {
        .object => |v| v,
        else => return error.MissingLz4Data,
    };
    const chunks_val = obj.get("chunks") orelse return error.MissingLz4Data;
    const chunks = switch (chunks_val) {
        .array => |a| a.items,
        else => return error.MissingLz4Data,
    };
    const decoder = std.base64.standard.Decoder;
    const encoder = std.base64.standard.Encoder;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.append(allocator, '[');
    for (chunks, 0..) |item, i| {
        if (i != 0) try out.append(allocator, ',');
        const b64_in = switch (item) {
            .string => |s| s,
            else => return error.MissingLz4Data,
        };
        const raw_len = try decoder.calcSizeForSlice(b64_in);
        const raw = try allocator.alloc(u8, raw_len);
        defer allocator.free(raw);
        try decoder.decode(raw, b64_in);

        const src_len: c_int = @intCast(raw.len);
        const bound = LZ4_compressBound(src_len);
        if (bound <= 0) return error.Lz4CompressFailed;
        const comp_buf = try allocator.alloc(u8, @intCast(bound));
        defer allocator.free(comp_buf);
        const written = LZ4_compress_default(raw.ptr, comp_buf.ptr, src_len, bound);
        if (written <= 0) return error.Lz4CompressFailed;
        const compressed = comp_buf[0..@intCast(written)];

        const b64_out = try allocator.alloc(u8, encoder.calcSize(compressed.len));
        defer allocator.free(b64_out);
        _ = encoder.encode(b64_out, compressed);

        const entry = try std.fmt.allocPrint(allocator, "{{\"data\":\"{s}\",\"raw_size\":{d},\"compressed_size\":{d}}}", .{ b64_out, raw.len, compressed.len });
        defer allocator.free(entry);
        try out.appendSlice(allocator, entry);
    }
    try out.append(allocator, ']');
    return out.toOwnedSlice(allocator);
}

fn intField(value: std.json.Value, name: []const u8) ?i64 {
    if (value != .object) return null;
    const field = value.object.get(name) orelse return null;
    return if (field == .integer) field.integer else null;
}

fn bytecodeCall(allocator: std.mem.Allocator, method: []const u8, payload: std.json.Value) ![]const u8 {
    if (!std.mem.eql(u8, method, "compile")) return error.UnknownBytecodeMethod;
    const source = stringField(payload, "source") orelse return error.MissingBytecodeSource;
    var program = try zrun.compiler.compile(allocator, source);
    defer program.deinit(allocator);
    const unit = try zrun.artifact.unitFromProgram(allocator, program);
    const bytes = try zrun.artifact.encode(allocator, unit);
    const encoder = std.base64.standard.Encoder;
    const encoded = try allocator.alloc(u8, encoder.calcSize(bytes.len));
    _ = encoder.encode(encoded, bytes);
    return std.json.Stringify.valueAlloc(allocator, .{
        .format = "zrun-bc01",
        .encoding = "base64",
        .bytecode = encoded,
    }, .{});
}

fn nrpcCall(allocator: std.mem.Allocator, config: NrpcConfig, method: []const u8, payload: std.json.Value) ![]const u8 {
    if (std.mem.eql(u8, method, "callBatch")) return nrpcCallBatch(allocator, config, payload);
    if (!std.mem.eql(u8, method, "call")) return error.UnknownNrpcMethod;
    const request = switch (payload) {
        .object => |value| value,
        else => return error.InvalidNrpcPayload,
    };
    const service = stringField(payload, "service") orelse config.service;
    if (service.len == 0) return error.MissingNrpcService;
    const service_method = stringField(payload, "method") orelse return error.MissingNrpcServiceMethod;
    const args = request.get("args") orelse return error.MissingNrpcArguments;
    const body = try std.json.Stringify.valueAlloc(allocator, args, .{});
    defer allocator.free(body);

    var response = try quic_transport.client.call(allocator, .{
        .address = config.address,
        .port = config.port,
        .server_name = config.server_name,
        .ca_file = config.ca_file,
        .alpn = config.alpn,
        .identity = config.identity,
        .timeout_ms = config.timeout_ms,
    }, .{
        .target = stringField(payload, "target") orelse config.service_target,
        .service = service,
        .method = service_method,
        .scope = stringField(payload, "scope") orelse "",
        .user = stringField(payload, "user") orelse "",
        .auth = stringField(payload, "auth") orelse "",
        .body = body,
        .deadline_ms = jsonU32(request, "deadlineMs") orelse config.timeout_ms,
    });
    defer response.deinit(allocator);
    if (!response.ok()) {
        std.log.err("NRPC {s}.{s} failed code={s} response={s}", .{ service, service_method, response.error_code, response.body });
        return error.NrpcCallFailed;
    }
    return allocator.dupe(u8, response.body);
}

fn nrpcCallBatch(allocator: std.mem.Allocator, config: NrpcConfig, payload: std.json.Value) ![]const u8 {
    const obj = switch (payload) {
        .object => |v| v,
        else => return error.InvalidNrpcPayload,
    };
    const list_val = obj.get("requests") orelse return error.InvalidNrpcPayload;
    const items = switch (list_val) {
        .array => |a| a.items,
        else => return error.InvalidNrpcPayload,
    };

    const reqs = try allocator.alloc(quic_transport.client.Request, items.len);
    defer allocator.free(reqs);
    const bodies = try allocator.alloc([]u8, items.len);
    var built_bodies: usize = 0;
    defer {
        for (bodies[0..built_bodies]) |b| allocator.free(b);
        allocator.free(bodies);
    }

    for (items, 0..) |item, i| {
        const req_obj = switch (item) {
            .object => |v| v,
            else => return error.InvalidNrpcPayload,
        };
        const service = stringField(item, "service") orelse config.service;
        if (service.len == 0) return error.MissingNrpcService;
        const service_method = stringField(item, "method") orelse return error.MissingNrpcServiceMethod;
        const args = req_obj.get("args") orelse return error.MissingNrpcArguments;
        bodies[i] = try std.json.Stringify.valueAlloc(allocator, args, .{});
        built_bodies += 1;

        reqs[i] = .{
            .target = stringField(item, "target") orelse config.service_target,
            .service = service,
            .method = service_method,
            .scope = stringField(item, "scope") orelse "",
            .user = stringField(item, "user") orelse "",
            .auth = stringField(item, "auth") orelse "",
            .body = bodies[i],
            .deadline_ms = jsonU32(req_obj, "deadlineMs") orelse config.timeout_ms,
        };
    }

    const responses = try quic_transport.client.callBatch(allocator, .{
        .address = config.address,
        .port = config.port,
        .server_name = config.server_name,
        .ca_file = config.ca_file,
        .alpn = config.alpn,
        .identity = config.identity,
        .timeout_ms = config.timeout_ms,
    }, reqs);
    defer {
        for (responses) |*r| r.deinit(allocator);
        allocator.free(responses);
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.append(allocator, '[');
    for (responses, 0..) |resp, i| {
        if (i != 0) try out.append(allocator, ',');
        if (!resp.ok()) {
            const err_json = try std.fmt.allocPrint(allocator, "{{\"error\":\"{s}\"}}", .{resp.error_code});
            defer allocator.free(err_json);
            try out.appendSlice(allocator, err_json);
            continue;
        }
        try out.appendSlice(allocator, resp.body);
    }
    try out.append(allocator, ']');
    return out.toOwnedSlice(allocator);
}

fn jsonU32(object: std.json.ObjectMap, key: []const u8) ?u32 {
    return switch (object.get(key) orelse return null) {
        .integer => |value| if (value > 0 and value <= std.math.maxInt(u32)) @intCast(value) else null,
        else => null,
    };
}

fn wtCall(allocator: std.mem.Allocator, method: []const u8, payload: std.json.Value) ![]const u8 {
    if (!std.mem.eql(u8, method, "parseLocator")) return error.UnknownWtMethod;
    const input = stringField(payload, "url") orelse return error.MissingWtUrl;
    const locator = try wt.parse(input);
    var uri_buffer: [4096]u8 = undefined;
    const https_uri = try locator.httpsUri(&uri_buffer);
    const Result = struct {
        scheme: []const u8,
        transport: []const u8,
        host: []const u8,
        port: u16,
        path: []const u8,
        httpsUri: []const u8,
    };
    return std.json.Stringify.valueAlloc(allocator, Result{
        .scheme = if (locator.scheme == .https) "https" else "moqt",
        .transport = if (locator.defaultTransport() == .webtransport) "webtransport" else "quic",
        .host = locator.host,
        .port = locator.port,
        .path = locator.path,
        .httpsUri = https_uri,
    }, .{});
}

fn buddyCall(allocator: std.mem.Allocator, path: []const u8, method: []const u8, payload: std.json.Value) ![]const u8 {
    const sentinel_path = try std.fmt.allocPrintSentinel(allocator, "{s}", .{path}, 0);
    var store = try buddy.Store.openFile(allocator, sentinel_path, 4);
    defer store.deinit();

    if (std.mem.eql(u8, method, "put")) {
        const data = stringField(payload, "data") orelse return error.MissingBuddyBlocksData;
        const digest = try store.put(data);
        try store.flush();
        const hash = std.fmt.bytesToHex(digest, .lower);
        return std.json.Stringify.valueAlloc(allocator, .{ .hash = hash }, .{});
    }
    if (std.mem.eql(u8, method, "get")) {
        const hash = stringField(payload, "hash") orelse return error.MissingBuddyBlocksHash;
        const digest = try parseDigest(hash);
        const data = (try store.get(digest)) orelse return error.BuddyBlocksNotFound;
        defer allocator.free(data);
        return std.json.Stringify.valueAlloc(allocator, .{ .data = data }, .{});
    }
    if (std.mem.eql(u8, method, "delete")) {
        const hash = stringField(payload, "hash") orelse return error.MissingBuddyBlocksHash;
        const digest = try parseDigest(hash);
        const deleted = try store.delete(digest);
        try store.flush();
        return std.json.Stringify.valueAlloc(allocator, .{ .deleted = deleted }, .{});
    }
    if (std.mem.eql(u8, method, "flush")) {
        try store.flush();
        return "{}";
    }
    return error.UnknownBuddyBlocksMethod;
}

fn parseDigest(hex: []const u8) ![32]u8 {
    if (hex.len != 64) return error.InvalidBuddyBlocksHash;
    var digest: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&digest, hex) catch return error.InvalidBuddyBlocksHash;
    return digest;
}

fn objectField(value: std.json.Value, key: []const u8) ?std.json.Value {
    const object = switch (value) {
        .object => |item| item,
        else => return null,
    };
    return object.get(key);
}

fn stringField(value: std.json.Value, key: []const u8) ?[]const u8 {
    const field = objectField(value, key) orelse return null;
    return switch (field) {
        .string => |item| item,
        else => null,
    };
}
