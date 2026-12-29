const std = @import("std");
const ipc = @import("block_ipc");

pub const min_block_bytes: usize = 4 * 1024;
pub const max_block_bytes: usize = 1024 * 1024;
const max_http_response: usize = max_block_bytes + 128;
pub const default_local_socket = "/run/ptah/blocks.sock";

pub const Block = struct {
    hash: [32]u8,
    /// Meaningful payload bytes before zero padding.
    bytes: usize,
};

pub const Store = struct {
    allocator: std.mem.Allocator,
    backend: Backend,

    const Backend = union(enum) {
        http: Http,
        local: Local,
    };

    /// Opens a Mosaic HTTP store for http(s) locations and a local Ptah block
    /// socket for any other location. An empty location uses the default
    /// local socket, matching SCB.
    pub fn open(allocator: std.mem.Allocator, io: std.Io, location: []const u8, key: []const u8) !Store {
        if (isHttpLocation(location)) {
            return .{ .allocator = allocator, .backend = .{ .http = try Http.open(allocator, io, location, key) } };
        }
        const socket_path = if (location.len == 0)
            default_local_socket
        else if (std.mem.startsWith(u8, location, "unix:"))
            location[5..]
        else
            location;
        return .{ .allocator = allocator, .backend = .{ .local = try Local.open(allocator, socket_path) } };
    }

    pub fn deinit(self: *Store) void {
        switch (self.backend) {
            .http => |*http| http.deinit(),
            .local => |*local| local.deinit(),
        }
        self.* = undefined;
    }

    pub fn put(self: *Store, payload: []const u8) !Block {
        return switch (self.backend) {
            .http => |*http| http.put(payload),
            .local => |*local| local.put(payload),
        };
    }

    pub fn setReference(self: *Store, object_type: []const u8, hash_text: []const u8, full_size: u64) !void {
        return switch (self.backend) {
            .http => {},
            .local => |*local| local.setReference(object_type, hash_text, full_size),
        };
    }

    pub fn get(self: *Store, hash: [32]u8, bytes: usize) ![]u8 {
        if (bytes > max_block_bytes) return error.InvalidPayloadLength;
        const padded = try self.getPadded(hash);
        defer self.allocator.free(padded);
        if (padded.len != blockClass(bytes)) return error.InvalidBlockClass;
        for (padded[bytes..]) |byte| if (byte != 0) return error.InvalidPadding;
        return try self.allocator.dupe(u8, padded[0..bytes]);
    }

    pub fn getJson(self: *Store, hash: [32]u8) ![]u8 {
        const padded = try self.getPadded(hash);
        defer self.allocator.free(padded);
        var end = padded.len;
        while (end > 0 and padded[end - 1] == 0) end -= 1;
        if (end == 0) return error.InvalidJsonBlock;
        return try self.allocator.dupe(u8, padded[0..end]);
    }

    fn getPadded(self: *Store, hash: [32]u8) ![]u8 {
        return switch (self.backend) {
            .http => |*http| http.getPadded(hash),
            .local => |*local| local.getPadded(hash),
        };
    }
};

fn isHttpLocation(location: []const u8) bool {
    return std.mem.startsWith(u8, location, "http://") or std.mem.startsWith(u8, location, "https://");
}

const Http = struct {
    allocator: std.mem.Allocator,
    client: std.http.Client,
    blocks_url: []u8,
    key: []u8,

    fn open(allocator: std.mem.Allocator, io: std.Io, blocks_url: []const u8, key: []const u8) !Http {
        const owned_url = try allocator.dupe(u8, std.mem.trimEnd(u8, blocks_url, "/"));
        errdefer allocator.free(owned_url);
        return .{
            .allocator = allocator,
            .client = .{ .allocator = allocator, .io = io },
            .blocks_url = owned_url,
            .key = try allocator.dupe(u8, key),
        };
    }

    fn deinit(self: *Http) void {
        self.client.deinit();
        self.allocator.free(self.blocks_url);
        self.allocator.free(self.key);
        self.* = undefined;
    }

    fn put(self: *Http, payload: []const u8) !Block {
        if (payload.len > max_block_bytes) return error.BlockTooLarge;
        if (self.key.len < 16) return error.MosaicKeyRequired;
        const block = try paddedBlock(self.allocator, payload);
        defer self.allocator.free(block);

        var expected_hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(block, &expected_hash, .{});
        const response = try self.request(.PUT, self.blocks_url, block);
        defer self.allocator.free(response.body);
        if (response.status != .created) return error.MosaicPutFailed;
        const expected_text = try hashText(self.allocator, expected_hash);
        defer self.allocator.free(expected_text);
        if (!std.mem.eql(u8, response.body, expected_text[7..])) return error.MosaicHashMismatch;
        return .{ .hash = expected_hash, .bytes = payload.len };
    }

    fn getPadded(self: *Http, hash: [32]u8) ![]u8 {
        const hash_text = try hashText(self.allocator, hash);
        defer self.allocator.free(hash_text);
        const url = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.blocks_url, hash_text[7..] });
        defer self.allocator.free(url);
        const response = try self.request(.GET, url, null);
        if (response.status == .not_found) {
            self.allocator.free(response.body);
            return error.BlockNotFound;
        }
        if (response.status != .ok) {
            self.allocator.free(response.body);
            return error.MosaicGetFailed;
        }
        var actual_hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(response.body, &actual_hash, .{});
        if (!std.mem.eql(u8, &actual_hash, &hash)) {
            self.allocator.free(response.body);
            return error.BlockHashMismatch;
        }
        return response.body;
    }

    const Response = struct {
        status: std.http.Status,
        body: []u8,
    };

    fn request(self: *Http, method: std.http.Method, url: []const u8, payload: ?[]const u8) !Response {
        const uri = try std.Uri.parse(url);
        const headers = [_]std.http.Header{.{ .name = "x-mosaic-key", .value = self.key }};
        var req = try self.client.request(method, uri, .{
            .extra_headers = if (self.key.len == 0) &.{} else &headers,
        });
        defer req.deinit();
        if (payload) |bytes| {
            try req.sendBodyComplete(@constCast(bytes));
        } else {
            try req.sendBodiless();
        }
        var redirect_buffer: [8192]u8 = undefined;
        var response = try req.receiveHead(&redirect_buffer);
        var transfer_buffer: [64 * 1024]u8 = undefined;
        const reader = response.reader(&transfer_buffer);
        const body = try reader.allocRemaining(self.allocator, .limited(max_http_response));
        return .{ .status = response.head.status, .body = body };
    }
};

const Local = struct {
    allocator: std.mem.Allocator,
    socket_path: []u8,

    fn open(allocator: std.mem.Allocator, socket_path: []const u8) !Local {
        return .{ .allocator = allocator, .socket_path = try allocator.dupe(u8, socket_path) };
    }

    fn deinit(self: *Local) void {
        self.allocator.free(self.socket_path);
        self.* = undefined;
    }

    fn put(self: *Local, payload: []const u8) !Block {
        if (payload.len > max_block_bytes) return error.BlockTooLarge;
        const block = try paddedBlock(self.allocator, payload);
        defer self.allocator.free(block);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(block, &digest, .{});
        const reply = try ipc.request(self.allocator, self.socket_path, .put, block);
        defer self.allocator.free(reply.body);
        if (reply.status != .ok) return error.PtahBlockWriteFailed;
        if (reply.body.len != 32) return error.InvalidPtahBlockHash;
        const stored: [32]u8 = reply.body[0..32].*;
        if (!std.mem.eql(u8, &stored, &digest)) return error.PtahBlockHashMismatch;
        return .{ .hash = digest, .bytes = payload.len };
    }

    fn setReference(self: *Local, object_type: []const u8, hash_text: []const u8, full_size: u64) !void {
        const hash = if (std.mem.startsWith(u8, hash_text, "sha256:")) hash_text[7..] else hash_text;
        const payload = try std.json.Stringify.valueAlloc(self.allocator, .{
            .objectType = object_type,
            .hash = hash,
            .metadata = .{ .fullSize = full_size },
        }, .{});
        defer self.allocator.free(payload);
        const reply = try ipc.request(self.allocator, self.socket_path, .set_reference, payload);
        defer self.allocator.free(reply.body);
        if (reply.status != .ok) return error.PtahReferenceWriteFailed;
    }

    fn getPadded(self: *Local, hash: [32]u8) ![]u8 {
        const reply = try ipc.request(self.allocator, self.socket_path, .get, &hash);
        if (reply.status == .missing) {
            self.allocator.free(reply.body);
            return error.BlockNotFound;
        }
        if (reply.status != .ok) {
            self.allocator.free(reply.body);
            return error.PtahBlockReadFailed;
        }
        var actual_hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(reply.body, &actual_hash, .{});
        if (!std.mem.eql(u8, &actual_hash, &hash)) {
            self.allocator.free(reply.body);
            return error.BlockHashMismatch;
        }
        return reply.body;
    }
};

fn paddedBlock(allocator: std.mem.Allocator, payload: []const u8) ![]u8 {
    const class_size = blockClass(payload.len);
    const block = try allocator.alloc(u8, class_size);
    @memset(block, 0);
    @memcpy(block[0..payload.len], payload);
    return block;
}

pub fn blockClass(payload_len: usize) usize {
    var size = min_block_bytes;
    while (size < payload_len and size < max_block_bytes) size *= 2;
    return size;
}

pub fn parseHash(text: []const u8) ![32]u8 {
    var value = text;
    if (std.mem.startsWith(u8, value, "sha256:")) value = value[7..];
    if (value.len != 64) return error.InvalidHash;
    var digest: [32]u8 = undefined;
    for (0..digest.len) |i| {
        digest[i] = (try std.fmt.charToDigit(value[i * 2], 16)) << 4 |
            try std.fmt.charToDigit(value[i * 2 + 1], 16);
    }
    return digest;
}

pub fn hashText(allocator: std.mem.Allocator, digest: [32]u8) ![]u8 {
    const output = try allocator.alloc(u8, 7 + 64);
    @memcpy(output[0..7], "sha256:");
    const alphabet = "0123456789abcdef";
    for (digest, 0..) |byte, i| {
        output[7 + i * 2] = alphabet[byte >> 4];
        output[8 + i * 2] = alphabet[byte & 0x0f];
    }
    return output;
}
