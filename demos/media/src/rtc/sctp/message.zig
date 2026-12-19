const std = @import("std");

const Helper = @import("helper.zig");

pub const packet_header_size = 12;
pub const data_chunk_header_size = 16;
pub const idata_chunk_header_size = 20;
pub const reconfig_response_size = 12;
pub const MTU = 1200;
pub const PMDCS = MTU - packet_header_size;

pub const Packet = struct {
    source_port: u16,
    destination_port: u16,
    verification_tag: u32,
    checksum: u32,
    chunks: []const u8,

    pub fn parse(data: []const u8) error{InvalidPacket}!Packet {
        if (data.len < 12) {
            @branchHint(.unlikely);
            return error.InvalidPacket;
        }

        const source_port = std.mem.readInt(u16, data[0..2], .big);
        const destination_port = std.mem.readInt(u16, data[2..4], .big);
        const verification_tag = std.mem.readInt(u32, data[4..8], .big);
        const checksum = std.mem.readInt(u32, data[8..12], .little);

        if (Helper.getCheckSum(data) != checksum) return error.InvalidPacket;

        const chunks = data[12..];

        return Packet{
            .source_port = source_port,
            .destination_port = destination_port,
            .verification_tag = verification_tag,
            .checksum = checksum,
            .chunks = chunks,
        };
    }

    pub fn iterateChunks(packet: *const Packet) ChunkIterator {
        return ChunkIterator.init(packet.chunks);
    }
};

pub const ChunkIterator = struct {
    slice: []const u8,

    pub fn init(slice: []const u8) ChunkIterator {
        return ChunkIterator{ .slice = slice };
    }

    pub fn next(self: *ChunkIterator) !?Chunk {
        while (self.slice.len != 0) {
            if (try self.parseChunk()) |chunk| return chunk;
        }
        return null;
    }

    pub const ParseError = error{
        /// Parsing failed due to insufficient data or invalid length.
        InvalidChunk,
    };

    fn parseChunk(self: *ChunkIterator) ParseError!?Chunk {
        if (self.slice.len < 4) return error.InvalidChunk;

        const chunk_type: ChunkType = @fromBackingInt(@intCast(self.slice[0]));
        const flags = self.slice[1];
        const length = std.mem.readInt(u16, self.slice[2..4], .big);
        const padded_length = std.mem.alignForward(u32, length, 4);

        if (length < 4 or padded_length > self.slice.len) return error.InvalidChunk;

        var chunk: ?Chunk = null;
        switch (chunk_type) {
            .init, .init_ack => {
                const init_chunk = try Init.parse(self.slice[4..length]);
                chunk = if (chunk_type == .init) .{ .init = init_chunk } else .{ .init_ack = init_chunk };
            },
            .sack => chunk = .{ .sack = try Sack.parse(self.slice[4..length]) },
            .cookie_echo => chunk = .{ .cookie_echo = self.slice[4..length] },
            .cookie_ack => {
                if (length != 4) return error.InvalidChunk;
                chunk = .cookie_ack;
            },
            .data => chunk = .{ .data = try Data.parse(flags, self.slice[4..length]) },
            .heartbeat => chunk = .{ .heartbeat = try parseHeartbeat(self.slice[4..length]) },
            .abort => chunk = .{ .abort = Abort.parse(flags, self.slice[4..length]) },
            .shutdown => {
                if (length != 8) return error.InvalidChunk;
                chunk = .{ .shutdown = std.mem.readInt(u32, self.slice[4..8], .big) };
            },
            .shutdown_complete => {
                if (length != 4) return error.InvalidChunk;
                chunk = .{ .shutdown_complete = (flags & 0x01) != 0 };
            },
            .shutdown_ack => {
                if (length != 4) return error.InvalidChunk;
                chunk = .shutdown_ack;
            },
            .idata => chunk = .{ .idata = try IData.parse(flags, self.slice[4..length]) },
            .forward_tsn => chunk = .{ .forward_tsn = try ForwardTsn.parse(self.slice[4..length]) },
            .iforward_tsn => chunk = .{ .iforward_tsn = try IForwardTsn.parse(self.slice[4..length]) },
            .reconfig => chunk = .{ .reconfig = ParameterIterator.init(self.slice[4..length]) },
            .@"error" => chunk = .{ .@"error" = ErrorIterator.init(self.slice[4..length]) },
            .heartbeat_ack, .ecne, .cwr => {},
            _ => chunk = .{ .unrecognized = self.slice[0..length] },
        }

        self.slice = self.slice[padded_length..];
        return chunk;
    }
};

pub const ChunkType = enum(u8) {
    data = 0,
    init,
    init_ack,
    sack,
    heartbeat,
    heartbeat_ack,
    abort,
    shutdown,
    shutdown_ack,
    @"error",
    cookie_echo,
    cookie_ack,
    ecne,
    cwr,
    shutdown_complete,
    idata = 0x40,
    reconfig = 0x82,
    forward_tsn = 0xC0,
    iforward_tsn = 0xC2,
    _,
};

pub const Chunk = union(enum) {
    data: Data,
    init: Init,
    init_ack: Init,
    sack: Sack,
    cookie_echo: []const u8,
    cookie_ack: void,
    heartbeat: []const u8,
    abort: Abort,
    shutdown: u32,
    shutdown_complete: bool, // T bit
    shutdown_ack,
    idata: IData,
    forward_tsn: ForwardTsn,
    iforward_tsn: IForwardTsn,
    reconfig: ParameterIterator,
    @"error": ErrorIterator,
    /// The whole chunk without padding.
    unrecognized: []const u8,
};

pub const Init = struct {
    initiate_tag: u32,
    a_rwnd: u32,
    outbound_streams: u16,
    inbound_streams: u16,
    initial_tsn: u32,
    parameters: []const u8,

    pub fn parse(data: []const u8) !Init {
        if (data.len < 16) {
            @branchHint(.unlikely);
            return error.InvalidChunk;
        }

        return Init{
            .initiate_tag = std.mem.readInt(u32, data[0..4], .big),
            .a_rwnd = std.mem.readInt(u32, data[4..8], .big),
            .outbound_streams = std.mem.readInt(u16, data[8..10], .big),
            .inbound_streams = std.mem.readInt(u16, data[10..12], .big),
            .initial_tsn = std.mem.readInt(u32, data[12..16], .big),
            .parameters = data[16..],
        };
    }

    pub fn iterateParameters(init: *const Init) ParameterIterator {
        return ParameterIterator.init(init.parameters);
    }
};

pub const Data = struct {
    flags: Flags,
    tsn: u32,
    stream_id: u16,
    stream_seq: u16,
    ppid: u32,
    user_data: []const u8,

    pub const Flags = packed struct(u8) {
        end_fragment: bool = false,
        start_fragment: bool = false,
        unordered: bool = false,
        immediate: bool = false,
        _pad: u4 = 0,

        pub const complete = Flags{ .end_fragment = true, .start_fragment = true };
        pub const unordered_complete = Flags{ .end_fragment = true, .start_fragment = true, .unordered = true };
        pub const start_frag = Flags{ .start_fragment = true };
        pub const unordered_start_frag = Flags{ .start_fragment = true, .unordered = true };
        pub const end_frag = Flags{ .end_fragment = true };
        pub const unordered_end_frag = Flags{ .end_fragment = true, .unordered = true };
        pub const middle_frag = Flags{};
        pub const unordered_middle_frag = Flags{ .unordered = true };
    };

    pub fn parse(flags: u8, data: []const u8) error{InvalidChunk}!Data {
        if (data.len < 12) {
            @branchHint(.unlikely);
            return error.InvalidChunk;
        }

        return Data{
            .flags = @bitCast(flags),
            .tsn = std.mem.readInt(u32, data[0..4], .big),
            .stream_id = std.mem.readInt(u16, data[4..6], .big),
            .stream_seq = std.mem.readInt(u16, data[6..8], .big),
            .ppid = std.mem.readInt(u32, data[8..12], .big),
            .user_data = data[12..],
        };
    }

    pub fn write(self: *const Data, buffer: []u8) usize {
        const size = self.getSize();

        buffer[0] = @backingInt(ChunkType.data);
        buffer[1] = @bitCast(self.flags);
        std.mem.writeInt(u16, buffer[2..4], @intCast(self.user_data.len + data_chunk_header_size), .big);
        std.mem.writeInt(u32, buffer[4..8], self.tsn, .big);
        std.mem.writeInt(u16, buffer[8..10], self.stream_id, .big);
        std.mem.writeInt(u16, buffer[10..12], self.stream_seq, .big);
        std.mem.writeInt(u32, buffer[12..16], self.ppid, .big);
        @memcpy(buffer[data_chunk_header_size..][0..self.user_data.len], self.user_data);

        const pad = size - data_chunk_header_size - self.user_data.len;
        @memset(buffer[data_chunk_header_size + self.user_data.len ..][0..pad], 0);
        return size;
    }

    pub fn getSize(self: *const Data) u32 {
        return std.mem.alignForward(u32, @intCast(data_chunk_header_size + self.user_data.len), 4);
    }

    pub fn isComplete(self: *const Data) bool {
        return self.flags.start_fragment and self.flags.end_fragment;
    }

    pub fn toUserMessage(chunk: *const Data) UserMessage {
        return UserMessage{
            .stream_id = chunk.stream_id,
            .stream_seq = chunk.stream_seq,
            .ppid = chunk.ppid,
            .unordered = chunk.flags.unordered,
            .data = chunk.user_data,
        };
    }
};

pub const IData = struct {
    flags: Data.Flags,
    tsn: u32,
    stream_id: u16,
    mid: u32,
    fsn: u32,
    user_data: []const u8,

    pub fn parse(flags: u8, data: []const u8) error{InvalidChunk}!IData {
        if (data.len < 16) {
            @branchHint(.unlikely);
            return error.InvalidChunk;
        }

        return IData{
            .flags = @bitCast(flags),
            .tsn = std.mem.readInt(u32, data[0..4], .big),
            .stream_id = std.mem.readInt(u16, data[4..6], .big),
            .mid = std.mem.readInt(u32, data[8..12], .big),
            .fsn = std.mem.readInt(u32, data[12..16], .big),
            .user_data = data[16..],
        };
    }

    pub fn getSize(self: *const IData) u32 {
        return std.mem.alignForward(u32, @intCast(idata_chunk_header_size + self.user_data.len), 4);
    }

    pub fn write(self: *const IData, buffer: []u8) usize {
        const size = self.getSize();

        buffer[0] = @backingInt(ChunkType.idata);
        buffer[1] = @backingInt(self.flags);
        std.mem.writeInt(u16, buffer[2..4], @intCast(self.user_data.len + idata_chunk_header_size), .big);
        std.mem.writeInt(u32, buffer[4..8], self.tsn, .big);
        std.mem.writeInt(u16, buffer[8..10], self.stream_id, .big);
        std.mem.writeInt(u16, buffer[10..12], 0, .big);
        std.mem.writeInt(u32, buffer[12..16], self.mid, .big);
        std.mem.writeInt(u32, buffer[16..20], self.fsn, .big);
        @memcpy(buffer[idata_chunk_header_size..][0..self.user_data.len], self.user_data);

        const pad = size - idata_chunk_header_size - self.user_data.len;
        @memset(buffer[idata_chunk_header_size + self.user_data.len ..][0..pad], 0);
        return size;
    }

    pub fn isComplete(self: *const IData) bool {
        return self.flags.start_fragment and self.flags.end_fragment;
    }

    pub fn toUserMessage(chunk: *const IData) UserMessage {
        return UserMessage{
            .stream_id = chunk.stream_id,
            .unordered = chunk.flags.unordered,
            .ppid = chunk.fsn,
            .data = chunk.user_data,
            .stream_seq = 0,
        };
    }
};

pub const Sack = struct {
    cumulative_tsn: u32,
    a_rwnd: u32,
    /// Gap ack blocks followed by the duplicate TSNs.
    blocks: []const u8,
    num_gap_ack_blocks: u16,

    pub fn parse(data: []const u8) error{InvalidChunk}!Sack {
        if (data.len < 12) {
            @branchHint(.unlikely);
            return error.InvalidChunk;
        }

        const num_gap_ack_blocks = std.mem.readInt(u16, data[8..10], .big);
        const num_duplicate_tsns = std.mem.readInt(u16, data[10..12], .big);

        const expected_length = (@as(u32, num_gap_ack_blocks) + num_duplicate_tsns) * 4 + 12;
        if (data.len != expected_length) {
            @branchHint(.unlikely);
            return error.InvalidChunk;
        }

        return Sack{
            .cumulative_tsn = std.mem.readInt(u32, data[0..4], .big),
            .a_rwnd = std.mem.readInt(u32, data[4..8], .big),
            .blocks = data[12..expected_length],
            .num_gap_ack_blocks = num_gap_ack_blocks,
        };
    }

    pub fn iterateGapAckBlocks(sack: *const Sack) GapAckBlockIterator {
        return GapAckBlockIterator.init(sack.blocks[0 .. @as(u32, sack.num_gap_ack_blocks) * 4], sack.cumulative_tsn);
    }

    pub fn iterateDuplicateTsns(sack: *const Sack) DuplicateTsnIterator {
        return DuplicateTsnIterator{ .bytes = sack.blocks[@as(u32, sack.num_gap_ack_blocks) * 4 ..] };
    }

    pub const GapAckBlockIterator = struct {
        slice: []const u8,
        tsn: u32,
        offset: u32,
        end: u32,

        pub fn init(slice: []const u8, tsn: u32) GapAckBlockIterator {
            return GapAckBlockIterator{
                .slice = slice,
                .tsn = tsn,
                .offset = 1,
                .end = 0,
            };
        }

        pub const Block = struct { start: u32, end: u32 };

        pub fn nextBlock(self: *GapAckBlockIterator) error{InvalidGapAckBlock}!?Block {
            if (self.slice.len == 0) return null;

            const start = std.mem.readInt(u16, self.slice[0..2], .big);
            const end = std.mem.readInt(u16, self.slice[2..4], .big);
            if (start == 0 or start > end) return error.InvalidGapAckBlock;

            self.slice = self.slice[4..];
            return .{ .start = self.tsn +% start, .end = self.tsn +% end };
        }

        pub fn next(self: *GapAckBlockIterator) error{InvalidGapAckBlock}!?u32 {
            if (self.offset > self.end) {
                const block = try self.nextBlock() orelse return null;
                self.offset = block.start -% self.tsn;
                self.end = block.end -% self.tsn;
            }

            const tsn = self.tsn +% self.offset;
            self.offset += 1;
            return tsn;
        }
    };

    pub const DuplicateTsnIterator = struct {
        bytes: []const u8,

        pub fn next(self: *DuplicateTsnIterator) ?u32 {
            if (self.bytes.len < 4) return null;
            const tsn = std.mem.readInt(u32, self.bytes[0..4], .big);
            self.bytes = self.bytes[4..];
            return tsn;
        }
    };
};

pub const Abort = struct {
    verification_tag_reflected: bool,
    errors: []const u8,

    pub fn parse(flags: u8, data: []const u8) Abort {
        return Abort{
            .verification_tag_reflected = (flags & 0x01) != 0,
            .errors = data,
        };
    }
};

pub const ErrorCode = enum(u16) {
    invalid_stream_id = 1,
    missing_mandatory_param,
    stale_cookie,
    out_of_resource,
    unresolvable_address,
    unrecognized_chunk_type,
    invalid_mandatory_param,
    unrecognized_parameters,
    no_user_data,
    cookie_received_while_shutting_down,
    restart_of_an_association,
    user_initiated_abort,
    protocol_violation,
    _,
};

pub const Error = union(ErrorCode) {
    invalid_stream_id: u16,
    missing_mandatory_param: []const u8,
    stale_cookie: u32,
    out_of_resource: void,
    unresolvable_address: []const u8,
    unrecognized_chunk_type: []const u8, // whole chunk
    invalid_mandatory_param: void,
    unrecognized_parameters: []const u8,
    no_user_data: u32,
    cookie_received_while_shutting_down: void,
    restart_of_an_association: []const u8,
    user_initiated_abort: []const u8,
    protocol_violation: []const u8,

    pub fn writeNoUserDataErrorChunk(buffer: []u8, tsn: u32) error{WriteFailed}!usize {
        var info: [4]u8 = undefined;
        std.mem.writeInt(u32, &info, tsn, .big);
        return writeChunk(buffer, .no_user_data, &info);
    }

    pub fn writeProtocolViolationErrorChunk(buffer: []u8) error{WriteFailed}!usize {
        return writeChunk(buffer, .protocol_violation, &.{});
    }

    pub fn writeInvalidStreamIdErrorChunk(buffer: []u8, stream_id: u16) error{WriteFailed}!usize {
        var info: [4]u8 = .{ 0, 0, 0, 0 }; // stream id + reserved
        std.mem.writeInt(u16, info[0..2], stream_id, .big);
        return writeChunk(buffer, .invalid_stream_id, &info);
    }

    pub fn writeUnrecognizedChunkErrorChunk(buffer: []u8, chunk: []const u8) error{WriteFailed}!usize {
        return writeChunk(buffer, .unrecognized_chunk_type, chunk);
    }

    /// Writes an ERROR chunk holding a single cause and returns its size, padding included.
    fn writeChunk(buffer: []u8, code: ErrorCode, info: []const u8) error{WriteFailed}!usize {
        const length = 8 + info.len;
        const size = std.mem.alignForward(usize, length, 4);
        if (buffer.len < size) return error.WriteFailed;

        buffer[0] = @backingInt(ChunkType.@"error");
        buffer[1] = 0; // flags
        std.mem.writeInt(u16, buffer[2..4], @intCast(length), .big);
        std.mem.writeInt(u16, buffer[4..6], @backingInt(code), .big);
        std.mem.writeInt(u16, buffer[6..8], @intCast(4 + info.len), .big);
        @memcpy(buffer[8..length], info);
        @memset(buffer[length..size], 0);
        return size;
    }
};

pub const ErrorIterator = struct {
    slice: []const u8,

    pub fn init(slice: []const u8) ErrorIterator {
        return ErrorIterator{ .slice = slice };
    }

    pub fn next(self: *ErrorIterator) error{InvalidParameter}!?Error {
        while (true) {
            if (self.slice.len < 4) return null;

            const error_code = std.mem.readInt(u16, self.slice[0..2], .big);
            const length = std.mem.readInt(u16, self.slice[2..4], .big);
            const padded_length = std.mem.alignForward(u32, length, 4);
            if (length < 4 or length > self.slice.len) return error.InvalidParameter;
            const err: ErrorCode = @fromBackingInt(@intCast(error_code));

            defer self.slice = if (self.slice.len >= padded_length) self.slice[padded_length..] else self.slice[length..];
            return switch (err) {
                .invalid_stream_id => blk: {
                    if (length != 8) return error.InvalidParameter;
                    const stream_id = std.mem.readInt(u16, self.slice[4..6], .big);
                    break :blk Error{ .invalid_stream_id = stream_id };
                },
                .missing_mandatory_param => .{ .missing_mandatory_param = self.slice[4..length] },
                .stale_cookie => blk: {
                    if (length != 8) return error.InvalidParameter;
                    break :blk Error{ .stale_cookie = std.mem.readInt(u32, self.slice[4..8], .big) };
                },
                .out_of_resource => .{ .out_of_resource = {} },
                .unresolvable_address => .{ .unresolvable_address = self.slice[4..length] },
                .unrecognized_chunk_type => .{ .unrecognized_chunk_type = self.slice[4..length] },
                .invalid_mandatory_param => .{ .invalid_mandatory_param = {} },
                .unrecognized_parameters => .{ .unrecognized_parameters = self.slice[4..length] },
                .no_user_data => blk: {
                    if (length != 8) return error.InvalidParameter;
                    const tsn = std.mem.readInt(u32, self.slice[4..8], .big);
                    break :blk Error{ .no_user_data = tsn };
                },
                .cookie_received_while_shutting_down => .{ .cookie_received_while_shutting_down = {} },
                .restart_of_an_association => .{ .restart_of_an_association = self.slice[4..length] },
                .user_initiated_abort => .{ .user_initiated_abort = self.slice[4..length] },
                .protocol_violation => .{ .protocol_violation = self.slice[4..length] },
                else => continue, // Ignore unknown error codes
            };
        }
    }
};

pub const ForwardTsn = struct {
    new_cumulative_tsn: u32,
    streams: []const u8,

    pub const StreamIterator = struct {
        slice: []const u8,

        pub fn init(slice: []const u8) StreamIterator {
            return StreamIterator{ .slice = slice };
        }

        pub fn next(self: *StreamIterator) ?struct { u16, u16 } {
            if (self.slice.len < 4) return null;
            const stream_id = std.mem.readInt(u16, self.slice[0..2], .big);
            const stream_seq = std.mem.readInt(u16, self.slice[2..4], .big);
            self.slice = self.slice[4..];
            return .{ stream_id, stream_seq };
        }
    };

    pub fn parse(data: []const u8) error{InvalidChunk}!ForwardTsn {
        if (data.len < 4 or data.len % 4 != 0) return error.InvalidChunk;

        return ForwardTsn{
            .new_cumulative_tsn = std.mem.readInt(u32, data[0..4], .big),
            .streams = data[4..],
        };
    }

    pub fn iterateStreams(self: *const ForwardTsn) StreamIterator {
        return StreamIterator.init(self.streams);
    }
};

pub const IForwardTsn = struct {
    new_cumulative_tsn: u32,
    streams: []const u8,

    pub const StreamIterator = struct {
        slice: []const u8,

        pub fn init(slice: []const u8) StreamIterator {
            return StreamIterator{ .slice = slice };
        }

        pub const Stream = struct {
            stream_id: u16,
            unordered: bool,
            mid: u32,
        };

        pub fn next(self: *StreamIterator) ?Stream {
            if (self.slice.len < 8) return null;
            defer self.slice = self.slice[8..];

            return .{
                .stream_id = std.mem.readInt(u16, self.slice[0..2], .big),
                .unordered = (self.slice[3] & 0x01) != 0,
                .mid = std.mem.readInt(u32, self.slice[4..8], .big),
            };
        }
    };

    pub fn parse(data: []const u8) error{InvalidChunk}!IForwardTsn {
        if (data.len < 4 or @rem(data.len - 4, 8) != 0) return error.InvalidChunk;

        return .{
            .new_cumulative_tsn = std.mem.readInt(u32, data[0..4], .big),
            .streams = data[4..],
        };
    }

    pub fn iterateStreams(self: *const IForwardTsn) StreamIterator {
        return StreamIterator.init(self.streams);
    }
};

pub const ParameterType = enum(u16) {
    heartbeat_info = 0x0001,
    state_cookie = 0x0007,
    outgoing_ssn_reset_req = 0x000D,
    incoming_ssn_reset_req = 0x000E,
    reconfig_response = 0x0010,
    supported_extensions = 0x8008,
    forward_tsn_supported = 0xC000,
    _,
};

pub const OutgoingSsnResetRequest = struct {
    req_seq_num: u32,
    resp_seq_num: u32,
    last_assigned_tsn: u32,
    streams: []const u8,

    pub fn parse(data: []const u8) error{InvalidParameter}!OutgoingSsnResetRequest {
        if (data.len < 12 or data.len % 2 != 0) return error.InvalidParameter;

        return OutgoingSsnResetRequest{
            .req_seq_num = std.mem.readInt(u32, data[0..4], .big),
            .resp_seq_num = std.mem.readInt(u32, data[4..8], .big),
            .last_assigned_tsn = std.mem.readInt(u32, data[8..12], .big),
            .streams = data[12..],
        };
    }

    pub fn countStreams(self: *const OutgoingSsnResetRequest) u16 {
        return @intCast(self.streams.len / 2);
    }

    pub fn getStreamAt(self: *const OutgoingSsnResetRequest, index: u16) u16 {
        std.debug.assert(index < self.countStreams());
        return std.mem.readInt(u16, self.streams[index * 2 ..][0..2], .big);
    }
};

pub const IncomingSsnResetRequest = struct {
    req_seq_num: u32,
    streams: []const u8,

    pub fn parse(data: []const u8) error{InvalidParameter}!IncomingSsnResetRequest {
        if (data.len < 4 or data.len % 2 != 0) return error.InvalidParameter;

        return IncomingSsnResetRequest{
            .req_seq_num = std.mem.readInt(u32, data[0..4], .big),
            .streams = data[4..],
        };
    }

    pub fn countStreams(self: *const IncomingSsnResetRequest) u16 {
        return @intCast(self.streams.len / 2);
    }

    pub fn getStreamAt(self: *const IncomingSsnResetRequest, index: u16) u16 {
        std.debug.assert(index < self.countStreams());
        return std.mem.readInt(u16, self.streams[index * 2 ..][0..2], .big);
    }
};

pub const ReConfigResponse = struct {
    resp_seq_num: u32,
    result: Result,
    sender_next_tsn: ?u32,
    receiver_next_tsn: ?u32,

    pub const Result = enum(u32) {
        success_nothing_to_do = 0,
        success_performed,
        denied,
        wrong_tsn,
        request_in_progress,
        bad_sequence_number,
        in_progress,
    };

    pub fn parse(data: []const u8) error{InvalidParameter}!ReConfigResponse {
        if (data.len != 8 and data.len != 16) return error.InvalidParameter;

        const result = std.mem.readInt(u32, data[4..8], .big);
        if (result > @backingInt(Result.in_progress)) return error.InvalidParameter;

        return ReConfigResponse{
            .resp_seq_num = std.mem.readInt(u32, data[0..4], .big),
            .result = @fromBackingInt(@intCast(result)),
            .sender_next_tsn = if (data.len == 16) std.mem.readInt(u32, data[8..12], .big) else null,
            .receiver_next_tsn = if (data.len == 16) std.mem.readInt(u32, data[12..16], .big) else null,
        };
    }
};

pub const Parameter = union(enum) {
    heartbeat_info: []const u8,
    state_cookie: []const u8,
    outgoing_ssn_reset_req: OutgoingSsnResetRequest,
    incoming_ssn_reset_req: IncomingSsnResetRequest,
    reconfig_response: ReConfigResponse,
    forward_tsn_supported: void,
    supported_extensions: []const ChunkType,
    unknown: struct { param_type: u16, value: []const u8 },

    pub fn writeBuffer(self: Parameter, buffer: []u8) error{WriteFailed}!usize {
        return try switch (self) {
            .heartbeat_info => |value| writeTLV(ParameterType.heartbeat_info, value, buffer),
            .state_cookie => |value| writeTLV(ParameterType.state_cookie, value, buffer),
            .supported_extensions => |value| writeTLV(ParameterType.supported_extensions, std.mem.sliceAsBytes(value), buffer),
            .reconfig_response => |resp| blk: {
                std.debug.assert((resp.sender_next_tsn == null) == (resp.receiver_next_tsn == null));
                const size: usize = if (resp.sender_next_tsn != null) 16 else 8;
                if (size + 4 > buffer.len) return error.WriteFailed;

                std.mem.writeInt(u16, buffer[0..2], @backingInt(ParameterType.reconfig_response), .big);
                std.mem.writeInt(u16, buffer[2..4], @intCast(size + 4), .big);
                std.mem.writeInt(u32, buffer[4..8], resp.resp_seq_num, .big);
                std.mem.writeInt(u32, buffer[8..12], @backingInt(resp.result), .big);
                if (resp.sender_next_tsn) |_| {
                    std.mem.writeInt(u32, buffer[12..16], resp.sender_next_tsn.?, .big);
                    std.mem.writeInt(u32, buffer[16..20], resp.receiver_next_tsn.?, .big);
                }

                break :blk size + 4;
            },
            .forward_tsn_supported => writeTLV(ParameterType.forward_tsn_supported, &.{}, buffer),
            .unknown => |param| writeTLV(@fromBackingInt(@intCast(param.param_type)), param.value, buffer),
            else => unreachable,
        };
    }

    fn writeTLV(typ: ParameterType, data: []const u8, buffer: []u8) !usize {
        const total_size = std.mem.alignForward(usize, data.len + 4, 4);
        if (buffer.len < total_size) return error.WriteFailed;

        std.mem.writeInt(u16, buffer[0..2], @backingInt(typ), .big);
        std.mem.writeInt(u16, buffer[2..4], @intCast(data.len + 4), .big);
        @memcpy(buffer[4..][0..data.len], data);
        @memset(buffer[4 + data.len .. total_size], 0);
        return total_size;
    }
};

pub const ParameterIterator = struct {
    slice: []const u8,

    pub fn init(slice: []const u8) ParameterIterator {
        return ParameterIterator{ .slice = slice };
    }

    pub fn next(self: *ParameterIterator) error{InvalidParameter}!?Parameter {
        if (self.slice.len == 0) return null;
        if (self.slice.len < 4) return error.InvalidParameter;

        const param_type: ParameterType = @fromBackingInt(@intCast(std.mem.readInt(u16, self.slice[0..2], .big)));
        const length = std.mem.readInt(u16, self.slice[2..4], .big);
        const padded_length = (length + 3) & ~@as(u16, 3); // Align to 4 bytes

        if (length < 4 or length > self.slice.len) return error.InvalidParameter;

        const value = self.slice[4..length];
        self.slice = if (self.slice.len >= padded_length) self.slice[padded_length..] else self.slice[length..];

        return switch (param_type) {
            .heartbeat_info => .{ .heartbeat_info = value },
            .state_cookie => .{ .state_cookie = value },
            .outgoing_ssn_reset_req => .{ .outgoing_ssn_reset_req = try OutgoingSsnResetRequest.parse(value) },
            .incoming_ssn_reset_req => .{ .incoming_ssn_reset_req = try IncomingSsnResetRequest.parse(value) },
            .reconfig_response => .{ .reconfig_response = try ReConfigResponse.parse(value) },
            .forward_tsn_supported => blk: {
                if (length != 4) return error.InvalidParameter;
                break :blk .forward_tsn_supported;
            },
            .supported_extensions => .{ .supported_extensions = std.mem.bytesAsSlice(ChunkType, value) },
            else => .{ .unknown = .{ .param_type = @backingInt(param_type), .value = value } },
        };
    }
};

pub const Policy = union(enum(u2)) {
    reliable,
    max_retransmit: u15,
    deadline: i64,
};

pub const UserMessageConfig = struct {
    stream_id: u16,
    ppid: u32,
    unordered: bool = false,
    policy: Policy = .reliable,
};

pub const UserMessage = struct {
    stream_id: u16,
    stream_seq: u16,
    ppid: u32,
    unordered: bool,
    data: []const u8,

    pub fn deinit(self: UserMessage, allocator: std.mem.Allocator) void {
        allocator.free(self.data);
    }
};

fn parseHeartbeat(data: []const u8) error{InvalidChunk}![]const u8 {
    var it = ParameterIterator.init(data);
    const param = (it.next() catch return error.InvalidChunk) orelse return error.InvalidChunk;
    if (param != .heartbeat_info) return error.InvalidChunk;
    return param.heartbeat_info;
}
