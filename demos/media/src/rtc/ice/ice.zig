const std = @import("std");
const Io = std.Io;
pub const ConnectionState = enum {
    /// The ICE agent is in the initial state, before any connectivity checks have been performed.
    new,
    /// The ICE agent is in the process of performing connectivity checks to determine the best candidate pair for communication.
    checking,
    /// The ICE agent has successfully established a connection with a remote peer and has selected a candidate pair for communication.
    connected,
    /// The ICE agent has completed the connectivity checks and no more checks are sent or answered.
    completed,
    /// The ICE agent has lost the connection with the remote peer.
    disconnected,
    /// The ICE agent has failed to establish or timeed out after establishing a connection with the remote peer.
    failed,
    /// The ICE agent has closed the connection.
    closed,
};

/// GatheringState represents the state of the ICE candidate gathering process.
pub const GatheringState = enum {
    /// The ICE agent is in the initial state, before any candidate gathering has been performed.
    new,
    /// The ICE agent is in the process of gathering candidates from local interfaces and STUN/TURN servers.
    gathering,
    /// The ICE agent has completed the candidate gathering process and has gathered all available candidates.
    complete,
};

/// Role represents the role of the ICE agent in the ICE negotiation process.
pub const Role = enum {
    /// The ICE agent is in the controlling role, responsible for making the decision about the final candidate pair to use
    /// for sending data.
    controlling,
    /// The ICE agent is in the controlled role.
    controlled,
};

/// CandidateType represents the type of ICE candidate.
pub const CandidateType = enum {
    /// A host candidate is a candidate that represents a local network interface on the host machine.
    host,
    /// A server reflexive candidate is a candidate that represents a public IP address and port as seen in public internet.
    srflx,
    /// A peer reflexive candidate is a candidate that represents a public IP address and port as seen by a remote peer.
    prflx,
    /// A relay candidate is a candidate that represents a public IP address and port as seen by a relay server, such as a TURN server.
    relay,

    pub fn typePreference(self: CandidateType) u8 {
        return switch (self) {
            .host => 126,
            .prflx => 110,
            .srflx => 100,
            .relay => 0,
        };
    }

    pub fn priority(self: CandidateType) u32 {
        return (@as(u32, 1) << 24) * self.typePreference() + (1 << 8) * 65535 + 255;
    }
};

pub const Candidate = struct {
    foundation: u32 = 0,
    component: u8 = 1,
    transport: Transport = .udp,
    base: Io.net.IpAddress,
    address: Io.net.IpAddress,
    candidate_type: CandidateType,
    priority: u32 = 0,

    pub const Transport = enum { udp, tcp };

    pub fn initHost(address: Io.net.IpAddress) Candidate {
        var candidate: Candidate = .{
            .candidate_type = .host,
            .base = address,
            .address = address,
            .priority = CandidateType.host.priority(),
        };
        candidate.calculateFoundation();
        return candidate;
    }

    pub fn initPeerReflexive(base: Io.net.IpAddress, address: Io.net.IpAddress) Candidate {
        var candidate: Candidate = .{
            .candidate_type = .prflx,
            .base = base,
            .address = address,
            .priority = CandidateType.prflx.priority(),
        };
        candidate.calculateFoundation();
        return candidate;
    }

    pub fn initServerReflexive(base: Io.net.IpAddress, address: Io.net.IpAddress) Candidate {
        var candidate: Candidate = .{
            .candidate_type = .srflx,
            .base = base,
            .address = address,
            .priority = CandidateType.srflx.priority(),
        };
        candidate.calculateFoundation();
        return candidate;
    }

    pub fn initRelay(base: Io.net.IpAddress, address: Io.net.IpAddress) Candidate {
        var candidate: Candidate = .{
            .candidate_type = .relay,
            .base = base,
            .address = address,
            .priority = CandidateType.relay.priority(),
        };
        candidate.calculateFoundation();
        return candidate;
    }

    pub fn parse(value: []const u8) !Candidate {
        var it = std.mem.tokenizeScalar(u8, value, ' ');

        const foundation = blk: {
            const token = try nextToken(it.next());
            break :blk std.fmt.parseInt(u32, token, 10) catch std.hash.Crc32.hash(token);
        };
        const component = try std.fmt.parseUnsigned(u8, try nextToken(it.next()), 10);

        const transport_str = try nextToken(it.next());
        const transport = if (std.ascii.eqlIgnoreCase(transport_str, "udp"))
            Transport.udp
        else if (std.ascii.eqlIgnoreCase(transport_str, "tcp"))
            Transport.tcp
        else
            return error.InvalidTransport;

        const priority = try std.fmt.parseUnsigned(u32, try nextToken(it.next()), 10);

        const address = try nextToken(it.next());
        const port = try std.fmt.parseUnsigned(u16, try nextToken(it.next()), 10);
        const addr = try Io.net.IpAddress.parse(address, port);

        if (!std.mem.eql(u8, try nextToken(it.next()), "typ")) return error.ParseError;

        const candidate_type = std.meta.stringToEnum(CandidateType, try nextToken(it.next())) orelse return error.ParseError;

        return .{
            .foundation = foundation,
            .component = component,
            .transport = transport,
            .priority = priority,
            .base = addr,
            .address = addr,
            .candidate_type = candidate_type,
        };
    }

    pub fn format(self: @This(), writer: *std.Io.Writer) !void {
        try writer.print("{d} {} {s} {} ", .{ self.foundation, self.component, @tagName(self.transport), self.priority });
        switch (self.address) {
            .ip4 => |ip| try writer.print("{d}.{d}.{d}.{d} {d} ", .{
                ip.bytes[0],
                ip.bytes[1],
                ip.bytes[2],
                ip.bytes[3],
                ip.port,
            }),
            .ip6 => |addr| {
                const u: Io.net.Ip6Address.Unresolved = .{ .bytes = addr.bytes, .interface_name = null };
                try writer.print("{f} {d} ", .{ u, addr.port });
            },
        }
        try writer.print("typ {s}", .{@tagName(self.candidate_type)});
        switch (self.candidate_type) {
            .host => {},
            else => try writer.writeAll(" raddr 0.0.0.0 rport 0"),
        }
    }

    pub fn eql(a: *const Candidate, b: *const Candidate) bool {
        return a.base.eql(&b.base) and a.address.eql(&b.address);
    }

    fn calculateFoundation(self: *Candidate) void {
        var hasher = std.hash.Crc32.init();
        hasher.update(@tagName(self.candidate_type));
        hasher.update(switch (self.address) {
            .ip4 => |addr| &addr.bytes,
            .ip6 => |addr| &addr.bytes,
        });
        hasher.update("udp");
        self.foundation = hasher.final();
    }

    fn nextToken(maybe_token: ?[]const u8) ![]const u8 {
        return if (maybe_token) |token| token else error.ParseError;
    }
};

pub const Credentials = struct {
    username: []const u8,
    password: []const u8,
};
