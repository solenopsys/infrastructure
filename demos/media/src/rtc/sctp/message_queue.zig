const std = @import("std");
const message = @import("message.zig");
const Helper = @import("helper.zig");

const MessageQueue = @This();
const SackHandler = @import("sack_handler.zig");

const StreamHashMap = Helper.StreamMap(StreamState);
const AllocError = std.mem.Allocator.Error;

const min_fragment_payload = 4;

/// The chunk header and the new cumulative tsn of a FORWARD TSN or I-FORWARD-TSN chunk.
const forward_tsn_header_size = 8;
const forward_tsn_entry_size = 4;
const iforward_tsn_entry_size = 8;

pub const Event = union(enum) {
    buffered_amount_low_threshold: u16,
};

pub const SackResult = struct {
    acked_data: u32,
    duplicate_data: u32,
    has_fast_retransmit: bool,
    cumulative_ack_advanced: bool,
};

pub const CumulativeAck = enum { invalid, unchanged, advanced };

pub const NextChunkResult = packed struct {
    written: u14,
    zero_wnd_probe: bool = false,
    retransmit: bool = false,
};

pub const NextChunkError = error{WriteFailed} || std.mem.Allocator.Error;

pub const ChunkOptions = packed struct(u8) {
    can_fragment: bool = true,
    /// sets the I bit so the peer does not delay its SACK.
    immediate: bool = false,
    _pad: u6 = 0,
};

pub const FastRetransmit = struct {
    tsn: u32,
    size: u32,
};

pub const Message = struct {
    id: u32,
    ptr: [*]const u8,
    len: u32,
    ppid: u32,
    stream_id: u16,
    flags: packed struct(u8) {
        unordered: bool,
        policy: std.meta.Tag(message.Policy),
        /// Abandoned before any of its data was sent.
        abandoned_unsent: bool = false,
        _: u4 = 0,
    },
    policy_value: i64,

    pub fn init(payload: []const u8, config: message.UserMessageConfig) Message {
        return .{
            .id = 0,
            .ptr = payload.ptr,
            .policy_value = switch (config.policy) {
                .reliable => 0,
                .max_retransmit => |count| count,
                .deadline => |deadline| deadline,
            },
            .stream_id = config.stream_id,
            .len = @intCast(payload.len),
            .ppid = config.ppid,
            .flags = .{ .unordered = config.unordered, .policy = config.policy },
        };
    }

    pub fn deinit(msg: *const Message, allocator: std.mem.Allocator) void {
        allocator.free(msg.data());
    }

    pub fn data(msg: *const Message) []const u8 {
        return msg.ptr[0..msg.len];
    }

    pub fn policy(msg: *const Message) message.Policy {
        return switch (msg.flags.policy) {
            .reliable => .reliable,
            .max_retransmit => .{ .max_retransmit = @intCast(msg.policy_value) },
            .deadline => .{ .deadline = msg.policy_value },
        };
    }
};

const StreamState = struct {
    messages: std.Deque(Message),
    front_seq: u32,
    message_id: u32,
    unordered_message_id: u32,
    fsn: u32,
    message_offset: u32,
    curr_message_index: u32,
    buffered_low_thresh: u32,
    buffered: u32,

    const init = StreamState{
        .messages = .empty,
        .front_seq = 0,
        .message_id = 0,
        .unordered_message_id = 0,
        .fsn = 0,
        .curr_message_index = 0,
        .message_offset = 0,
        .buffered_low_thresh = 0,
        .buffered = 0,
    };

    fn deinit(stream_state: *StreamState, allocator: std.mem.Allocator) void {
        while (stream_state.messages.popFront()) |msg| msg.deinit(allocator);
        stream_state.messages.deinit(allocator);
    }

    fn pushMessage(stream_state: *StreamState, allocator: std.mem.Allocator, msg: *const Message) AllocError!void {
        try stream_state.messages.pushBack(allocator, msg.*);
        stream_state.buffered +|= msg.len;
    }

    fn dropMessage(stream_state: *StreamState, allocator: std.mem.Allocator) void {
        const msg = stream_state.messages.popFront().?;
        msg.deinit(allocator);
        stream_state.front_seq +%= 1;
        stream_state.curr_message_index -= 1;

        while (stream_state.curr_message_index > 0 and stream_state.messages.front().?.flags.abandoned_unsent) {
            _ = stream_state.messages.popFront();
            stream_state.front_seq +%= 1;
            stream_state.curr_message_index -= 1;
        }
    }

    fn subBuffered(self: *StreamState, amount: u32) bool {
        const old_value = self.buffered;
        self.buffered -|= amount;
        return old_value > self.buffered_low_thresh and self.buffered <= self.buffered_low_thresh;
    }

    fn nextChunkSize(stream_state: *StreamState, buffer_size: usize, can_fragment: bool, data_type: DataType) !?u32 {
        if (stream_state.curr_message_index >= stream_state.messages.len) return null;
        const msg = stream_state.messages.atPtr(stream_state.curr_message_index);
        const curr_payload = msg.len - stream_state.message_offset;
        if (std.mem.alignForward(usize, @backingInt(data_type) + curr_payload, 4) <= buffer_size) {
            return @intCast(curr_payload);
        }

        // A message is never fragmented to fit a short buffer, and a message that fits in one packet is not fragmented
        // at all, it's sent whole on a later call to nextChunk() with a big enough buffer.
        if (!can_fragment or buffer_size < @backingInt(data_type) + min_fragment_payload or
            (stream_state.message_offset == 0 and msg.len <= @as(u32, message.PMDCS) - @backingInt(data_type)))
            return error.WriteFailed;

        return @intCast(std.mem.alignBackward(usize, buffer_size - @backingInt(data_type), 4));
    }

    fn nextChunk(stream_state: *StreamState, buffer: []u8, tsn: u32, immediate: bool, data_type: DataType) struct { MessageChunk, u32 } {
        const msg = stream_state.messages.atPtr(stream_state.curr_message_index);
        const max_payload = std.mem.alignBackward(usize, buffer.len - @backingInt(data_type), 4);
        const payload_size: u32 = @intCast(@min(msg.len - stream_state.message_offset, max_payload));

        const message_chunk = MessageChunk{
            .message_seq = stream_state.front_seq +% stream_state.curr_message_index,
            .offset = stream_state.message_offset,
            .fsn = stream_state.fsn,
            .length = @intCast(payload_size),
            .stream_id = msg.stream_id,
            .flags = .{
                .end_fragment = stream_state.message_offset + payload_size == msg.len,
                .abandoned = false,
            },
        };

        if (stream_state.message_offset == 0) {
            if (msg.flags.unordered) {
                msg.id = stream_state.unordered_message_id;
                stream_state.unordered_message_id +%= 1;
            } else {
                msg.id = stream_state.message_id;
                stream_state.message_id +%= 1;
            }
        }

        const written = stream_state.writeMessageChunk(
            &message_chunk,
            tsn,
            buffer,
            immediate,
            data_type,
        );

        if (message_chunk.flags.end_fragment) {
            stream_state.curr_message_index += 1;
            stream_state.message_offset = 0;
            stream_state.fsn = 0;
        } else {
            stream_state.message_offset += payload_size;
            stream_state.fsn +%= 1;
        }

        return .{ message_chunk, written };
    }

    fn writeMessageChunk(
        stream_state: *const StreamState,
        msg_chunk: *const MessageChunk,
        tsn: u32,
        buffer: []u8,
        immediate: bool,
        data_type: DataType,
    ) u32 {
        const msg = stream_state.messages.atPtr(msg_chunk.message_seq -% stream_state.front_seq);
        const flags = message.Data.Flags{
            .start_fragment = msg_chunk.offset == 0,
            .end_fragment = msg_chunk.flags.end_fragment,
            .unordered = msg.flags.unordered,
            .immediate = immediate,
        };

        const written = switch (data_type) {
            .idata => (message.IData{
                .flags = flags,
                .tsn = tsn,
                .stream_id = msg.stream_id,
                .mid = msg.id,
                // the first fragment carries the ppid in place of the fsn, its fsn is implicitly 0
                .fsn = if (msg_chunk.offset == 0) msg.ppid else msg_chunk.fsn,
                .user_data = msg.data()[msg_chunk.offset..][0..msg_chunk.length],
            }).write(buffer),
            .data => (message.Data{
                .flags = flags,
                .ppid = msg.ppid,
                .stream_id = msg.stream_id,
                .tsn = tsn,
                .stream_seq = @truncate(msg.id),
                .user_data = msg.data()[msg_chunk.offset..][0..msg_chunk.length],
            }).write(buffer),
        };

        return @intCast(written);
    }

    fn releaseMessage(stream_state: *StreamState, allocator: std.mem.Allocator) bool {
        const msg = stream_state.messages.atPtr(stream_state.curr_message_index);
        const size = msg.len - stream_state.message_offset;
        const sent = stream_state.message_offset != 0;

        msg.deinit(allocator);
        msg.len = 0;

        stream_state.message_offset = 0;
        stream_state.fsn = 0;

        // A partly sent message stays until the ack of its end fragment chunk drops it.
        if (!sent and stream_state.curr_message_index == 0) {
            _ = stream_state.messages.popFront();
            stream_state.front_seq +%= 1;
        } else {
            msg.flags.abandoned_unsent = !sent;
            stream_state.curr_message_index +%= 1;
        }

        return stream_state.subBuffered(size);
    }

    fn reset(stream_state: *StreamState) void {
        stream_state.message_id = 0;
        stream_state.unordered_message_id = 0;
    }
};

const MessageChunk = struct {
    message_seq: u32,
    offset: u32,
    fsn: u32,
    length: u16,
    stream_id: u16,
    flags: packed struct(u8) {
        end_fragment: bool = false,
        abandoned: bool = false,
        _: u6 = 0,
    },
    retransmit: u16 = 0,

    fn getSize(self: *const MessageChunk, data_type: DataType) u32 {
        return std.mem.alignForward(u32, self.length + @backingInt(data_type), 4);
    }
};

/// The tag values are the chunk header sizes.
pub const DataType = enum(u8) {
    data = message.data_chunk_header_size,
    idata = message.idata_chunk_header_size,
};

data_type: DataType,
sack_handler: SackHandler,
stream_scheduler: std.Deque(u16),
streams: StreamHashMap,
chunks: std.Deque(MessageChunk),
events: std.Deque(Event),
earliest_tsn: u32,
curr_tsn: u32,
flight_size: u32,
rwnd: u32,
retransmit_index: ?u32,
/// RFC 3758 - the tsn up to which the peer is told to move its cumulative tsn with a FORWARD TSN chunk.
advanced_peer_ack_point: u32,
pending_forward_tsn: bool,

pub fn init(initial_tsn: u32) MessageQueue {
    return .{
        .data_type = .data,
        .sack_handler = .init(initial_tsn),
        .stream_scheduler = .empty,
        .streams = .empty,
        .chunks = .empty,
        .events = .empty,
        .earliest_tsn = initial_tsn,
        .curr_tsn = initial_tsn,
        .retransmit_index = null,
        .flight_size = 0,
        .rwnd = 0,
        .advanced_peer_ack_point = initial_tsn -% 1,
        .pending_forward_tsn = false,
    };
}

pub fn deinit(self: *MessageQueue, allocator: std.mem.Allocator) void {
    var it = self.streams.valueIterator();
    while (it.next()) |stream_state| stream_state.deinit(allocator);
    self.streams.deinit(allocator);
    self.chunks.deinit(allocator);
    self.events.deinit(allocator);
    self.stream_scheduler.deinit(allocator);
}

pub fn close(self: *MessageQueue, allocator: std.mem.Allocator, initial_tsn: u32) void {
    var it = self.streams.valueIterator();
    while (it.next()) |stream_state| stream_state.deinit(allocator);
    self.streams.clearAndFree(allocator);
    while (self.chunks.popFront()) |_| {}
    while (self.events.popFront()) |_| {}
    self.earliest_tsn = initial_tsn;
    self.curr_tsn = initial_tsn;
    self.retransmit_index = null;
    self.advanced_peer_ack_point = initial_tsn -% 1;
    self.pending_forward_tsn = false;
    self.sack_handler = .init(initial_tsn);
    self.stream_scheduler.deinit(allocator);
    self.stream_scheduler = .empty;
    self.data_type = .data;
}

// FIFO keeps its order across DATA and I-DATA negotiation.
pub fn setDataType(self: *MessageQueue, _: std.mem.Allocator, data_type: DataType) AllocError!void {
    std.debug.assert(self.chunks.len == 0);
    self.data_type = data_type;
}

pub fn pushData(self: *MessageQueue, allocator: std.mem.Allocator, data: []const u8, config: message.UserMessageConfig) !void {
    const data_copy = try allocator.dupe(u8, data);
    errdefer allocator.free(data_copy);

    const msg: Message = .init(data_copy, config);
    return try self.pushUserMessage(allocator, &msg);
}

pub fn pushUserMessage(self: *MessageQueue, allocator: std.mem.Allocator, msg: *const Message) !void {
    try self.streams.ensureUnusedCapacity(allocator, 1);
    try self.stream_scheduler.ensureUnusedCapacity(allocator, 1);

    const result = try self.streams.getOrPut(allocator, msg.stream_id);
    if (!result.found_existing) result.value_ptr.* = .init;
    try result.value_ptr.pushMessage(allocator, msg);
    self.stream_scheduler.pushBackAssumeCapacity(msg.stream_id);
}

pub fn dropMessages(self: *MessageQueue, allocator: std.mem.Allocator, max_streams: u16) AllocError![]u16 {
    std.debug.assert(self.chunks.len == 0);

    var dropped_streams: std.ArrayList(u16) = .empty;
    errdefer dropped_streams.deinit(allocator);

    var it = self.streams.iterator();
    while (it.next()) |entry| {
        if (entry.key_ptr.* >= max_streams and entry.value_ptr.messages.len != 0) {
            try dropped_streams.append(allocator, entry.key_ptr.*);
        }
    }

    const streams = try dropped_streams.toOwnedSlice(allocator);

    // a removal only marks a tombstone, the other entries don't move so the iterator stays valid
    it = self.streams.iterator();
    while (it.next()) |entry| if (entry.key_ptr.* >= max_streams) {
        entry.value_ptr.deinit(allocator);
        self.streams.removeByPtr(entry.key_ptr);
    };
    for (0..self.stream_scheduler.len) |_| {
        const id = self.stream_scheduler.popFront().?;
        if (id < max_streams) self.stream_scheduler.pushBackAssumeCapacity(id);
    }

    return streams;
}

pub fn handleSack(self: *MessageQueue, allocator: std.mem.Allocator, sack: message.Sack, fast_recovery: bool) AllocError!?SackResult {
    self.sack_handler.validateSack(&sack, self.highestTsnSent()) catch return null;

    const prev_cumulative_tsn = self.sack_handler.acked.cumulative_tsn;
    var acked_data: u32 = 0;
    var duplicate_data: u32 = 0;

    const old_gap_size = self.updateGapAckedFlightSize(true);
    const has_fast_retransmit = self.sack_handler.handleSack(&sack, fast_recovery);

    var duplicate_it = sack.iterateDuplicateTsns();
    while (duplicate_it.next()) |tsn| {
        if (Helper.tsnLte(tsn, prev_cumulative_tsn)) continue;
        if (!self.sack_handler.isAcked(tsn)) continue;
        duplicate_data += self.getChunkLengthAt(tsn);
    }

    acked_data += self.dropAcknowledged(allocator);
    acked_data += self.updateGapAckedFlightSize(false);
    acked_data -|= old_gap_size;
    self.rwnd = sack.a_rwnd -| self.flight_size;

    // set pending forward conditionally to avoid calling moveAdvancedPeerAckPoint() in nextForwardTsn()
    const front_abandoned = if (self.chunks.front()) |chunk| chunk.flags.abandoned else false;
    if (front_abandoned or Helper.tsnGt(self.advanced_peer_ack_point, self.sack_handler.acked.cumulative_tsn)) {
        self.pending_forward_tsn = true;
    }

    return .{
        .acked_data = acked_data,
        .duplicate_data = duplicate_data,
        .has_fast_retransmit = has_fast_retransmit,
        .cumulative_ack_advanced = prev_cumulative_tsn != self.sack_handler.acked.cumulative_tsn,
    };
}

pub fn resetStreams(self: *MessageQueue, streams: []const u16) void {
    if (streams.len == 0) {
        var it = self.streams.valueIterator();
        while (it.next()) |stream_state| stream_state.reset();
        return;
    }

    for (streams) |stream| if (self.streams.getPtr(stream)) |stream_state| stream_state.reset();
}

pub fn bufferedAmount(self: *const MessageQueue, stream_id: u16) ?u32 {
    return if (self.streams.getPtr(stream_id)) |stream| stream.buffered else null;
}

pub fn setBufferedAmountLowThreshold(self: *MessageQueue, allocator: std.mem.Allocator, stream_id: u16, threshold: u32) AllocError!void {
    const entry = try self.streams.getOrPut(allocator, stream_id);
    if (!entry.found_existing) entry.value_ptr.* = .init;
    entry.value_ptr.buffered_low_thresh = threshold;
}

pub fn handleShutdownChunk(self: *MessageQueue, allocator: std.mem.Allocator, cumulative_tsn: u32) CumulativeAck {
    if (Helper.tsnGt(cumulative_tsn, self.highestTsnSent())) return .invalid;
    if (!Helper.tsnGt(cumulative_tsn, self.sack_handler.acked.cumulative_tsn)) return .unchanged;
    _ = self.updateGapAckedFlightSize(true);
    self.sack_handler.handleCumulativeTsn(cumulative_tsn);
    _ = self.dropAcknowledged(allocator);
    _ = self.updateGapAckedFlightSize(false);
    return .advanced;
}

pub fn handleTimeout(self: *MessageQueue) void {
    self.rwnd +|= self.flight_size;
    self.retransmit_index = 0;
    self.flight_size = 0;
    self.sack_handler.clearFastRetransmit();
    self.pending_forward_tsn = true;
}

pub fn popEvent(self: *MessageQueue) ?Event {
    return self.events.popFront();
}

pub fn nextChunk(
    self: *MessageQueue,
    allocator: std.mem.Allocator,
    buffer: []u8,
    options: ChunkOptions,
    now: i64,
) NextChunkError!?NextChunkResult {
    const size = try self.nextRetransmit(allocator, buffer, options.immediate, now) orelse {
        try self.dropExpiredMessages(allocator, now);

        var zero_wnd_probe = false;
        const stream_state = self.nextStreamState() orelse return null;
        const next_chunk_size = try stream_state.nextChunkSize(
            buffer.len,
            options.can_fragment,
            self.data_type,
        ) orelse return null;

        if (self.rwnd < next_chunk_size) {
            if (self.chunks.len != 0) return null;
            zero_wnd_probe = true;
        }

        const written = try self.nextNewChunk(allocator, stream_state, buffer, options.immediate);
        return NextChunkResult{
            .written = @intCast(written),
            .zero_wnd_probe = zero_wnd_probe,
        };
    };

    return NextChunkResult{ .written = @intCast(size), .retransmit = true };
}

pub fn nextFastRetransmit(self: *MessageQueue, allocator: std.mem.Allocator, buffer: []u8, options: ChunkOptions, now: i64) NextChunkError!?FastRetransmit {
    while (true) {
        const tsn = self.sack_handler.firstTsnWithThreeMisses(self.lowestOutstandingTsn()) orelse return null;
        try self.events.ensureUnusedCapacity(allocator, 1);
        const chunk = self.chunks.atPtr(tsn -% self.earliest_tsn);
        if (chunk.flags.abandoned) {
            self.sack_handler.markFastRetransmitted(tsn);
            continue;
        }

        const stream_state = self.streams.getPtr(chunk.stream_id).?;
        if (try self.maybeAbandonMessage(allocator, stream_state, tsn -% self.earliest_tsn, now)) continue;
        if (chunk.getSize(self.data_type) > buffer.len) return error.WriteFailed;
        chunk.retransmit +|= 1;
        self.sack_handler.markFastRetransmitted(tsn);

        return .{
            .tsn = tsn,
            .size = stream_state.writeMessageChunk(chunk, tsn, buffer, options.immediate, self.data_type),
        };
    }
}

pub fn nextForwardTsn(self: *MessageQueue, buffer: []u8) error{WriteFailed}!?u32 {
    if (!self.pending_forward_tsn) return null;
    self.pending_forward_tsn = false;
    self.moveAdvancedPeerAckPoint();
    if (self.advanced_peer_ack_point == self.sack_handler.acked.cumulative_tsn) return null;
    const entry_size: u32 = switch (self.data_type) {
        .data => forward_tsn_entry_size,
        .idata => iforward_tsn_entry_size,
    };

    if (buffer.len < forward_tsn_header_size + entry_size) {
        self.pending_forward_tsn = true;
        return error.WriteFailed;
    }

    const offset = switch (self.data_type) {
        .data => self.writeForwardTsn(buffer),
        .idata => self.writeIForwardTsn(buffer),
    };
    std.mem.writeInt(u32, buffer[4..8], self.advanced_peer_ack_point, .big);
    std.mem.writeInt(u16, buffer[2..4], @intCast(offset), .big);
    return offset;
}

fn writeIForwardTsn(self: *MessageQueue, buffer: []u8) u32 {
    buffer[0] = @backingInt(message.ChunkType.iforward_tsn);
    buffer[1] = 0;

    const end_index = self.advanced_peer_ack_point -% self.earliest_tsn;
    var offset: u32 = forward_tsn_header_size;
    for (0..end_index + 1) |index| {
        const chunk = self.chunks.atPtr(index);
        const stream_state = self.streams.getPtr(chunk.stream_id).?;
        const msg = stream_state.messages.atPtr(chunk.message_seq -% stream_state.front_seq);
        var slice = buffer[forward_tsn_header_size..offset];
        if (findIForwardTsnEntry(slice, chunk.stream_id, msg.flags.unordered)) |off| {
            std.mem.writeInt(u32, slice[off..][0..4], msg.id, .big);
        } else {
            if (buffer.len < offset + iforward_tsn_entry_size) {
                self.advanced_peer_ack_point = self.earliest_tsn +% @as(u32, @intCast(index)) -% 1;
                break;
            }

            std.mem.writeInt(u16, buffer[offset..][0..2], msg.stream_id, .big);
            std.mem.writeInt(u16, buffer[offset + 2 ..][0..2], @intFromBool(msg.flags.unordered), .big);
            std.mem.writeInt(u32, buffer[offset + 4 ..][0..4], msg.id, .big);
            offset += iforward_tsn_entry_size;
        }
    }

    return offset;
}

fn writeForwardTsn(self: *MessageQueue, buffer: []u8) u32 {
    buffer[0] = @backingInt(message.ChunkType.forward_tsn);
    buffer[1] = 0;

    const end_index = self.advanced_peer_ack_point -% self.earliest_tsn;
    var offset: u32 = forward_tsn_header_size;
    // The fragments of a DATA message have consecutive tsns, the entry is updated once per message.
    var prev_stream_id: u16 = undefined;
    var prev_message_seq: ?u32 = null;
    for (0..end_index + 1) |index| {
        const chunk = self.chunks.atPtr(index);
        if (prev_message_seq == chunk.message_seq and prev_stream_id == chunk.stream_id) continue;
        prev_stream_id = chunk.stream_id;
        prev_message_seq = chunk.message_seq;

        const stream_state = self.streams.getPtr(chunk.stream_id).?;
        const msg = stream_state.messages.atPtr(chunk.message_seq -% stream_state.front_seq);
        if (msg.flags.unordered) continue;

        var slice = buffer[forward_tsn_header_size..offset];
        if (findForwardTsnEntry(slice, chunk.stream_id)) |off| {
            std.mem.writeInt(u16, slice[off..][0..2], @truncate(msg.id), .big);
        } else {
            if (buffer.len < offset + forward_tsn_entry_size) {
                self.advanced_peer_ack_point = self.earliest_tsn +% @as(u32, @intCast(index)) -% 1;
                break;
            }

            std.mem.writeInt(u16, buffer[offset..][0..2], msg.stream_id, .big);
            std.mem.writeInt(u16, buffer[offset + 2 ..][0..2], @truncate(msg.id), .big);
            offset += forward_tsn_entry_size;
        }
    }

    return offset;
}

pub fn lowestOutstandingTsn(self: *const MessageQueue) u32 {
    return self.sack_handler.acked.cumulative_tsn +% 1;
}

pub fn isAllAcked(self: *const MessageQueue) bool {
    return self.sack_handler.allAcked(self.highestTsnSent());
}

pub fn highestTsnSent(self: *const MessageQueue) u32 {
    return self.curr_tsn -% 1;
}

pub fn isAcked(self: *const MessageQueue, tsn: u32) bool {
    return self.sack_handler.isAcked(tsn);
}

pub fn isCumulativelyAcked(self: *const MessageQueue, tsn: u32) bool {
    return Helper.tsnLte(tsn, self.sack_handler.acked.cumulative_tsn);
}

pub fn isEmpty(self: *const MessageQueue) bool {
    return self.chunks.len == 0 and self.stream_scheduler.front() == null;
}

/// Whether a message of one of `streams` is not fully assigned TSNs yet, `null` checks all the streams.
pub fn hasUnsentMessages(self: *const MessageQueue, streams: ?[]const u16) bool {
    // Messages before `curr_message_index` are fully assigned TSNs, the current one may be partially sent.
    const stream_ids = streams orelse {
        var it = self.streams.valueIterator();
        while (it.next()) |stream_state| if (stream_state.curr_message_index < stream_state.messages.len) return true;
        return false;
    };
    for (stream_ids) |stream_id| {
        const stream_state = self.streams.getPtr(stream_id) orelse continue;
        if (stream_state.curr_message_index < stream_state.messages.len) return true;
    }
    return false;
}

fn dropAcknowledged(self: *MessageQueue, allocator: std.mem.Allocator) u32 {
    if (self.chunks.len == 0) return 0;
    var data_size: u32 = 0;

    const retransmit_index = self.retransmit_index orelse self.chunks.len;
    const dropped = self.sack_handler.acked.cumulative_tsn -% self.earliest_tsn +% 1;
    // Consecutive messages are often from the same stream, the lookup is skipped for them. The pointer stays valid
    // since the streams map isn't modified in the loop.
    var stream_id: ?u16 = null;
    var stream_state: *StreamState = undefined;
    for (0..dropped) |index| {
        const chunk = self.chunks.popFront().?;
        if (!chunk.flags.abandoned) {
            if (index < retransmit_index) self.flight_size -= chunk.length;
            data_size +|= chunk.length;
        }

        if (chunk.flags.end_fragment) {
            if (stream_id != chunk.stream_id) {
                stream_id = chunk.stream_id;
                stream_state = self.streams.getPtr(chunk.stream_id).?;
            }
            stream_state.dropMessage(allocator);
        }
    }

    self.earliest_tsn +%= dropped;
    self.subRetransmitIndex(dropped);
    return data_size;
}

fn subRetransmitIndex(self: *MessageQueue, count: u32) void {
    if (self.retransmit_index) |index| {
        self.retransmit_index = if (index -| count < self.chunks.len) index -| count else null;
    }
}

fn updateFlightSize(self: *MessageQueue, tsn: u32, comptime inc: bool) void {
    const chunk_length = self.getChunkLengthAt(tsn);
    if (inc) self.flight_size += chunk_length else self.flight_size -= chunk_length;
}

fn getChunkLengthAt(self: *const MessageQueue, tsn: u32) u32 {
    return self.chunks.atPtr(tsn -% self.earliest_tsn).length;
}

fn nextRetransmit(self: *MessageQueue, allocator: std.mem.Allocator, buffer: []u8, immediate: bool, now: i64) NextChunkError!?u32 {
    while (true) {
        const start_tsn = self.getCurrentRetransmitTsn() orelse return null;
        try self.events.ensureUnusedCapacity(allocator, 1);
        const highest_received = self.sack_handler.acked.highest_tsn_received;
        const tsn = if (Helper.tsnGt(start_tsn, highest_received))
            start_tsn
        else
            self.sack_handler.acked.firstUnacked(start_tsn, highest_received) orelse highest_received +% 1;
        if (Helper.tsnGt(tsn, self.highestTsnSent())) {
            self.retransmit_index = null;
            return null;
        }

        self.retransmit_index = tsn -% self.earliest_tsn;
        if (self.chunks.atPtr(self.retransmit_index.?).flags.abandoned) {
            self.nextRetransmitIndex();
            continue;
        }

        const chunk = self.chunks.atPtr(self.retransmit_index.?);
        const stream_state = self.streams.getPtr(chunk.stream_id).?;
        if (try self.maybeAbandonMessage(allocator, stream_state, self.retransmit_index.?, now)) continue;
        if (chunk.getSize(self.data_type) > buffer.len) return error.WriteFailed;
        chunk.retransmit +|= 1;
        self.flight_size += chunk.length;
        self.rwnd -|= chunk.length;

        self.nextRetransmitIndex();
        return stream_state.writeMessageChunk(chunk, tsn, buffer, immediate, self.data_type);
    }
}

/// The state of the stream the scheduler picks next, null when no new chunk can be sent.
fn nextStreamState(self: *MessageQueue) ?*StreamState {
    if (self.chunks.len >= SackHandler.bitmap_bits - 1) return null;
    const stream_id = self.stream_scheduler.front() orelse return null;
    return self.streams.getPtr(stream_id).?;
}

/// `stream_state` is the one returned by nextStreamState().
fn nextNewChunk(
    self: *MessageQueue,
    allocator: std.mem.Allocator,
    stream_state: *StreamState,
    buffer: []u8,
    immediate: bool,
) std.mem.Allocator.Error!usize {
    try self.chunks.ensureUnusedCapacity(allocator, 1);
    try self.events.ensureUnusedCapacity(allocator, 1);

    const chunk, const written = stream_state.nextChunk(buffer, self.curr_tsn, immediate, self.data_type);

    self.chunks.pushBackAssumeCapacity(chunk);
    self.curr_tsn +%= 1;

    self.flight_size += chunk.length;
    self.rwnd -|= chunk.length;

    // The buffered amount only counts data not sent yet, like the W3C `bufferedAmount`.
    if (stream_state.subBuffered(chunk.length)) {
        self.events.pushBackAssumeCapacity(.{ .buffered_amount_low_threshold = chunk.stream_id });
    }

    if (chunk.flags.end_fragment) _ = self.stream_scheduler.popFront();
    return written;
}

fn dropExpiredMessages(self: *MessageQueue, allocator: std.mem.Allocator, now: i64) AllocError!void {
    while (true) {
        const stream_id = self.stream_scheduler.front() orelse return;
        const stream_state = self.streams.getPtr(stream_id).?;
        if (stream_state.curr_message_index >= stream_state.messages.len) {
            _ = self.stream_scheduler.popFront();
            continue;
        }
        const msg = stream_state.messages.atPtr(stream_state.curr_message_index);
        if (msg.flags.policy != .deadline or now < msg.policy_value) {
            @branchHint(.likely);
            return;
        }

        try self.events.ensureUnusedCapacity(allocator, 1);
        if (stream_state.message_offset != 0) {
            try self.chunks.ensureUnusedCapacity(allocator, 1);
            self.abandonChunks(stream_id, stream_state.front_seq +% stream_state.curr_message_index, @intCast(self.chunks.len -| 1));
            self.abandonCurrentMessage(allocator, stream_state, stream_id);
            self.pending_forward_tsn = true;
            continue;
        }

        if (stream_state.releaseMessage(allocator)) {
            self.events.pushBackAssumeCapacity(.{ .buffered_amount_low_threshold = stream_id });
        }
        _ = self.stream_scheduler.popFront();
    }
}

fn updateGapAckedFlightSize(self: *MessageQueue, comptime inc: bool) u32 {
    var it = self.sack_handler.iterateGapAcked();
    var acked_data: u32 = 0;
    const max_tsn = if (self.getCurrentRetransmitTsn()) |tsn| tsn -% 1 else self.sack_handler.acked.highest_tsn_received;
    while (it.next()) |tsn| {
        if (self.chunks.atPtr(tsn -% self.earliest_tsn).flags.abandoned) continue;
        if (Helper.tsnLte(tsn, max_tsn)) self.updateFlightSize(tsn, inc);
        acked_data += self.getChunkLengthAt(tsn);
    }

    return acked_data;
}

fn getCurrentRetransmitTsn(self: *const MessageQueue) ?u32 {
    if (self.retransmit_index) |index| return self.earliest_tsn +% index;
    return null;
}

fn nextRetransmitIndex(self: *MessageQueue) void {
    if (self.retransmit_index.? + 1 >= self.chunks.len) {
        self.retransmit_index = null;
    } else {
        self.retransmit_index = self.retransmit_index.? + 1;
    }
}

fn maybeAbandonMessage(self: *MessageQueue, allocator: std.mem.Allocator, stream_state: *StreamState, chunk_id: u32, now: i64) AllocError!bool {
    const chunk = self.chunks.atPtr(chunk_id);
    const stream_id = chunk.stream_id;
    const message_seq = chunk.message_seq;

    const msg_index = message_seq -% stream_state.front_seq;
    const msg = stream_state.messages.atPtr(msg_index);
    switch (msg.flags.policy) {
        .reliable => return false,
        .max_retransmit => if (chunk.retransmit < msg.policy_value) return false,
        .deadline => if (now < msg.policy_value) return false,
    }

    try self.chunks.ensureUnusedCapacity(allocator, 1);
    try self.events.ensureUnusedCapacity(allocator, 1);

    self.abandonChunks(stream_id, message_seq, chunk_id);

    const curr_msg = msg_index == stream_state.curr_message_index;
    if (curr_msg)
        self.abandonCurrentMessage(allocator, stream_state, stream_id)
    else {
        msg.deinit(allocator);
        msg.len = 0;
    }

    self.pending_forward_tsn = true;
    return true;
}

fn abandonChunks(self: *MessageQueue, stream_id: u16, message_seq: u32, start_index: u32) void {
    if (self.chunks.len == 0) return;
    const retransmit_index: u32 = @intCast(self.retransmit_index orelse self.chunks.len);

    // A stream sends its messages one after another, so the scans stop at another message of the same stream, or at
    // the first and last fragments.
    var index = start_index + 1;
    var reached_end = false;
    while (index > 0) {
        index -= 1;
        const chunk = self.chunks.atPtr(index);
        if (chunk.stream_id != stream_id) continue;
        if (chunk.message_seq != message_seq) break;

        if (index == start_index) reached_end = chunk.flags.end_fragment;
        self.abandonChunk(index, retransmit_index);
        if (chunk.offset == 0) break;
    }

    if (reached_end) return;
    index = start_index + 1;
    while (index < self.chunks.len) : (index += 1) {
        const chunk = self.chunks.atPtr(index);
        if (chunk.stream_id != stream_id) continue;
        if (chunk.message_seq != message_seq) break;

        self.abandonChunk(index, retransmit_index);
        if (chunk.flags.end_fragment) break;
    }
}

fn abandonChunk(self: *MessageQueue, index: u32, retransmit_index: u32) void {
    const chunk = self.chunks.atPtr(index);
    chunk.flags.abandoned = true;
    // abandoned chunks are skipped when acked, they leave the flight size now unless already out of it
    if (index < retransmit_index and !self.sack_handler.isAcked(self.earliest_tsn +% index)) {
        self.flight_size -= chunk.length;
    }
}

/// Abandons the message being fragmented, the chunks capacity must be reserved.
fn abandonCurrentMessage(self: *MessageQueue, allocator: std.mem.Allocator, stream_state: *StreamState, stream_id: u16) void {
    // Consume a tsn so the forward tsn moves past the last sent fragment, even when it's already acked by the peer.
    self.chunks.pushBackAssumeCapacity(.{
        .length = 0,
        .offset = stream_state.message_offset,
        .fsn = stream_state.fsn,
        .stream_id = stream_id,
        .message_seq = stream_state.front_seq +% stream_state.curr_message_index,
        .flags = .{ .end_fragment = true, .abandoned = true },
    });
    self.curr_tsn +%= 1;

    if (stream_state.releaseMessage(allocator)) {
        self.events.pushBackAssumeCapacity(.{ .buffered_amount_low_threshold = stream_id });
    }
    // In DATA mode the only partly sent message is the one at the front of the FIFO.
    _ = self.stream_scheduler.popFront();
}

fn moveAdvancedPeerAckPoint(self: *MessageQueue) void {
    const cumulative_tsn = self.sack_handler.acked.cumulative_tsn;
    if (Helper.tsnGt(cumulative_tsn, self.advanced_peer_ack_point)) self.advanced_peer_ack_point = cumulative_tsn;

    var index = self.advanced_peer_ack_point +% 1 -% self.earliest_tsn;
    while (index < self.chunks.len and self.chunks.atPtr(index).flags.abandoned) : (index += 1) {}
    self.advanced_peer_ack_point = self.earliest_tsn +% index -% 1;
}

/// Returns the offset in `entries` of the message id of the I-FORWARD-TSN entry of a stream and ordering.
fn findIForwardTsnEntry(entries: []const u8, stream_id: u16, unordered: bool) ?usize {
    const block_size = 64;
    const has_simd = std.simd.suggestVectorLength(u32) != null;

    var entry_index: usize = 0;
    if (has_simd) {
        // the stream id and the U bit make the first 4 bytes of an entry
        const key = std.mem.nativeToBig(u32, @as(u32, stream_id) << 16 | @intFromBool(unordered));
        const lanes = block_size / 8;
        while (entry_index + block_size <= entries.len) : (entry_index += block_size) {
            // loading the bytes as a byte vector first, a direct array bitcast is lowered byte by byte
            const bytes: @Vector(block_size, u8) = entries[entry_index..][0..block_size].*;
            const words: @Vector(lanes, u64) = @bitCast(bytes);
            const keys: @Vector(lanes, u32) = if (@import("builtin").cpu.arch.endian() == .little)
                @truncate(words)
            else
                @truncate(words >> @splat(32));

            const mask: u8 = @bitCast(keys == @as(@Vector(lanes, u32), @splat(key)));
            if (mask != 0) return entry_index + @as(u32, @ctz(mask)) * 8 + 4;
        }
    }

    while (entry_index < entries.len) : (entry_index += 8) {
        const entry = entries[entry_index..][0..8];
        if (std.mem.readInt(u16, entry[0..2], .big) == stream_id and (entry[3] & 0x01 != 0) == unordered) {
            return entry_index + 4;
        }
    }

    return null;
}

/// Returns the offset in `entries` of the stream sequence number of the FORWARD TSN entry of a stream.
fn findForwardTsnEntry(entries: []const u8, stream_id: u16) ?usize {
    const block_size = 64;
    const has_simd = std.simd.suggestVectorLength(u32) != null;

    var entry_index: usize = 0;
    if (has_simd) {
        // the stream id makes the first 2 bytes of an entry
        const key = std.mem.nativeToBig(u16, stream_id);
        const lanes = block_size / 4;
        while (entry_index + block_size <= entries.len) : (entry_index += block_size) {
            // loading the bytes as a byte vector first, a direct array bitcast is lowered byte by byte
            const bytes: @Vector(block_size, u8) = entries[entry_index..][0..block_size].*;
            const words: @Vector(lanes, u32) = @bitCast(bytes);
            const keys: @Vector(lanes, u16) = if (@import("builtin").cpu.arch.endian() == .little)
                @truncate(words)
            else
                @truncate(words >> @splat(16));

            const mask: u16 = @bitCast(keys == @as(@Vector(lanes, u16), @splat(key)));
            if (mask != 0) return entry_index + @as(u32, @ctz(mask)) * 4 + 2;
        }
    }

    while (entry_index < entries.len) : (entry_index += 4) {
        if (std.mem.readInt(u16, entries[entry_index..][0..2], .big) == stream_id) return entry_index + 2;
    }

    return null;
}
