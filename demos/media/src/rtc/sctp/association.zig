const std = @import("std");
const message = @import("message.zig");
const MessageAssembler = @import("message_assembler.zig");
const MessageQueue = @import("message_queue.zig");
const Helper = @import("helper.zig");
const StreamReset = @import("stream_reset.zig");

const Association = @This();
const Io = std.Io;

const max_init_retransmits = 8;
const assoc_max_retransmits = 10;
const max_rto = 60; // in seconds
const max_heartbeat_info = 200;
const initial_rto = std.time.ms_per_s;
/// The minimum buffer size that can be passed to `pollTransmit`.
const min_buffer_size = 128;

pub const Error = error{InvalidState} || std.mem.Allocator.Error;

pub const Extensions = packed struct(u8) {
    /// If `true`, the association will negotiate stream reset reconfiguration (RFC6525).
    stream_reconfiguration: bool = false,
    /// If `true`, the association will negotiate partial reliability (RFC3758).
    partial_reliability: bool = false,
    /// If `true`, the association will negotiate message interleaving (RFC8260), I-DATA chunks then replace DATA chunks.
    message_interleaving: bool = false,
    _pad: u5 = 0,

    fn intersect(a: Extensions, b: Extensions) Extensions {
        return @bitCast(@as(u8, @bitCast(a)) & @as(u8, @bitCast(b)));
    }

    fn write(extensions: Extensions, buffer: []u8) usize {
        var chunks: [4]message.ChunkType = undefined;
        var count: usize = 0;
        if (extensions.stream_reconfiguration) {
            chunks[count] = .reconfig;
            count += 1;
        }
        if (extensions.partial_reliability) {
            chunks[count] = .forward_tsn;
            count += 1;
        }
        if (extensions.message_interleaving) {
            chunks[count] = .idata;
            count += 1;
            // RFC8260 - 2.3.1. I-FORWARD-TSN is listed when partial reliability is supported too
            if (extensions.partial_reliability) {
                chunks[count] = .iforward_tsn;
                count += 1;
            }
        }

        var written: usize = 0;
        if (count != 0) {
            written += message.Parameter.writeBuffer(
                .{ .supported_extensions = chunks[0..count] },
                buffer,
            ) catch unreachable;
        }

        if (extensions.partial_reliability) {
            written += message.Parameter.writeBuffer(.forward_tsn_supported, buffer[written..]) catch unreachable;
        }

        return written;
    }
};

/// The extensions listed in the peer's INIT or INIT ACK.
const PeerExtensions = struct {
    extensions: Extensions = .{},
    iforward_tsn: bool = false,

    fn handleParameter(peer: *PeerExtensions, param: message.Parameter) void {
        switch (param) {
            .supported_extensions => |chunks| for (chunks) |c| switch (c) {
                .reconfig => peer.extensions.stream_reconfiguration = true,
                // some stacks (e.g. dcsctp) list FORWARD TSN here, which means the same as the Forward-TSN-Supported parameter
                .forward_tsn => peer.extensions.partial_reliability = true,
                .idata => peer.extensions.message_interleaving = true,
                .iforward_tsn => peer.iforward_tsn = true,
                else => {},
            },
            .forward_tsn_supported => peer.extensions.partial_reliability = true,
            else => {},
        }
    }

    fn negotiate(peer: PeerExtensions, local: Extensions) Extensions {
        var negotiated = peer.extensions.intersect(local);
        // RFC8260 - 2.3.1. partial reliability over I-DATA needs I-FORWARD-TSN, FORWARD TSN can't be used
        if (negotiated.message_interleaving and !peer.iforward_tsn) negotiated.partial_reliability = false;
        return negotiated;
    }
};

pub const Config = struct {
    /// The source port of the association. The peer association will only accept packets from this port.
    source_port: u16,
    /// The destination port of the peer. The association will only accept packets from this port.
    dest_port: u16,
    random: std.Random,
    /// The maximum number of outbound streams that the association will use to send data to the peer.
    outbound_streams: u16 = std.math.maxInt(u16),
    /// The maximum number of inbound streams that the association will accept from the peer.
    inbound_streams: u16 = std.math.maxInt(u16),
    /// The size of the buffer used to hold received data until it is read by the application.
    ///
    /// Once the buffer is full, the association will stop accepting new data from the peer until the application reads some data.
    receive_buffer_size: u32 = 1024 * 1024, // 1 MiB
    /// Enable/disable supported extensions. The peer may not support the same extensions,
    /// so the negotiated extensions may be a subset of the supported extensions.
    supported_extensions: Extensions = .{},
    /// RFC9260 - 6.1. (D) Max.Burst, the flight size may grow by at most `max_burst` packets during one
    /// `pollTransmit` drain (successive calls until it returns `null`). `0` disables the limit.
    max_burst: u8 = 4,
    /// Lower bound of the retransmission timeout in milliseconds. RFC9260 recommends 1 second.
    /// WebRTC stacks use a lower value.
    min_rto: u16 = 400,
};

pub const Event = union(enum) {
    comm_up: void,
    comm_down: void,
    buffered_amount_low_threshold: u16,
    /// The reset stream, `null` means all the streams.
    outgoing_stream_reset: ?u16,
    /// The stream whose reset failed, `null` means all the streams.
    outgoing_stream_reset_failed: ?u16,
    /// The reset stream, `null` means all the streams.
    incoming_stream_reset: ?u16,
    /// Send failed for the stream.
    ///
    /// e.g. a message sent before the peer lowered the max inbound streams.
    send_failed: u16,
};

pub const MessageIterator = struct {
    assoc: *Association,

    /// The message's data is valid until the next call to `next` or `handleRead`.
    pub fn next(it: *MessageIterator) ?message.UserMessage {
        return it.assoc.message_assembler.drainReady(it.assoc.allocator);
    }
};

const InnerState = enum {
    closed,
    established,
    cookie_wait,
    cookie_echoed,
    shutdown_pending,
    shutdown_sent,
    shutdown_received,
    shutdown_ack_sent,
};

const Transmit = union(enum) {
    init,
    init_ack: u32,
    sack,
    cookie_ack,
    abort: u32,
    protocol_violation_abort,
    user_abort,
    ootb_abort: u32,
    cookie_echo: []const u8,
    heartbeat_ack: []const u8,
    shutdown: u32,
    shutdown_ack,
    shutdown_complete: ?u32,
    invalid_stream_error: u16,
    unknown_chunk_error: []const u8,
};

const RetransmissionTimer = struct {
    srtt: u32,
    rttvar: u32,
    rto: u16,
    deadline: i64,
    idle_deadline: i64,

    rtt_tsn: ?u32,
    rtt_start: i64,
    first_sample: bool,

    // consecutive expirations, reset when the peer acknowledges new data
    error_count: u8,

    const init = RetransmissionTimer{
        .srtt = 0,
        .rttvar = 0,
        .rto = initial_rto,
        .deadline = std.math.maxInt(i64),
        .idle_deadline = std.math.maxInt(i64),
        .rtt_tsn = null,
        .rtt_start = 0,
        .first_sample = true,
        .error_count = 0,
    };

    fn calculateRto(timer: *RetransmissionTimer, now: i64, min_rto: u16) void {
        const rtt: u32 = @intCast(now - timer.rtt_start);
        if (timer.first_sample) {
            timer.first_sample = false;
            timer.srtt = rtt;
            timer.rttvar = rtt / 2;
        } else {
            // alpha = 1/8, beta = 1/4
            const abs = @abs(@as(i64, timer.srtt) - rtt);
            timer.rttvar = @intCast((3 * timer.rttvar +| abs) / 4);
            timer.srtt = (7 * timer.srtt +| rtt) / 8;
        }

        timer.rto = @min(max_rto * std.time.ms_per_s, timer.srtt +| 4 *| timer.rttvar);
        timer.rto = @max(timer.rto, min_rto);
        timer.rtt_tsn = null;
        timer.rtt_start = 0;
    }

    fn clearCurrentSample(timer: *RetransmissionTimer) void {
        timer.rtt_tsn = null;
        timer.rtt_start = 0;
    }

    fn setDeadline(timer: *RetransmissionTimer, now: i64) void {
        if (timer.deadline == std.math.maxInt(i64)) timer.deadline = now + timer.rto;
    }

    fn setSample(timer: *RetransmissionTimer, tsn: u32, now: i64) void {
        if (timer.rtt_tsn != null) return;
        timer.rtt_tsn = tsn;
        timer.rtt_start = now;
    }

    fn restart(timer: *RetransmissionTimer, now: i64) void {
        timer.deadline = now + timer.rto;
    }

    fn stop(timer: *RetransmissionTimer) void {
        timer.deadline = std.math.maxInt(i64);
    }

    fn startIdle(timer: *RetransmissionTimer, now: i64) void {
        timer.idle_deadline = now + timer.rto;
    }

    fn stopIdle(timer: *RetransmissionTimer) void {
        timer.idle_deadline = std.math.maxInt(i64);
    }

    fn backoffAndRestart(timer: *RetransmissionTimer, now: i64) void {
        timer.rto = @min(max_rto * std.time.ms_per_s, timer.rto *| 2);
        timer.restart(now);
    }

    pub fn format(self: @This(), writer: *std.Io.Writer) std.Io.Writer.Error!void {
        try writer.print(
            "srtt: {}, rttvar: {}, rto: {}, t3_deadline: {}, rtt_tsn: {?}, rtt_start: {}",
            .{
                self.srtt,
                self.rttvar,
                self.rto,
                self.deadline,
                self.rtt_tsn,
                self.rtt_start,
            },
        );
    }
};

allocator: std.mem.Allocator,
state: InnerState,
source_port: u16,
dest_port: u16,
outbound_streams: u16,
inbound_streams: u16,
initial_tsn: u32,
verification_tag: u32,
peer_verification_tag: u32,
cookie: [32]u8,
peer_cookie: []const u8,

supported_extensions: Extensions,
negotiated_extensions: Extensions,

// Congestion control state
cwnd: u32,
ssthresh: u32,
partial_bytes_acked: u32,

fast_recovery: bool,
fast_retransmit: bool,
fast_recovery_exit_tsn: u32,

max_burst: u8,
min_rto: u16,
/// Flight size up to which new data is sent during the current `pollTransmit` drain, `null` between drains.
burst_window: ?u32,

init_deadline: i64,
init_rto: u8,
init_attempts: u8,

message_queue: MessageQueue,
message_assembler: MessageAssembler,
stream_reset: StreamReset,
transmits: std.Deque(Transmit),
events: std.Deque(Event),

t3_timer: RetransmissionTimer,
/// If `true`, the in-flight chunk is a window probe: it was sent while the window was smaller than its size.
zero_wnd_probe: bool,
/// If `true`, a SACK is queued in `transmits` and not yet sent.
pending_sack: bool,

pub fn init(allocator: std.mem.Allocator, config: Config) Association {
    const initial_tsn: u32 = config.random.int(u32);
    var verification_tag: u32 = 0;
    while (verification_tag == 0) verification_tag = config.random.int(u32);

    return Association{
        .allocator = allocator,
        .state = .closed,
        .source_port = config.source_port,
        .dest_port = config.dest_port,
        .outbound_streams = config.outbound_streams,
        .inbound_streams = config.inbound_streams,
        .initial_tsn = initial_tsn,
        .verification_tag = verification_tag,
        .peer_verification_tag = 0,
        .cookie = config.random.array(u8, 32),
        .peer_cookie = &.{},
        .supported_extensions = config.supported_extensions,
        .negotiated_extensions = .{},
        .cwnd = @min(4 * message.PMDCS, @max(2 * message.PMDCS, 4404)),
        .ssthresh = std.math.maxInt(u32),
        .partial_bytes_acked = 0,
        .fast_recovery = false,
        .fast_retransmit = false,
        .fast_recovery_exit_tsn = 0,
        .max_burst = config.max_burst,
        .min_rto = config.min_rto,
        .burst_window = null,
        .transmits = .empty,
        .events = .empty,
        .message_queue = .init(initial_tsn),
        .message_assembler = .init(config.receive_buffer_size),
        .stream_reset = .init(initial_tsn),
        .init_attempts = 0,
        .init_rto = 1,
        .init_deadline = std.math.maxInt(i64),
        .t3_timer = .init,
        .zero_wnd_probe = false,
        .pending_sack = false,
    };
}

pub fn deinit(self: *Association) void {
    while (self.transmits.popBack()) |transmit| switch (transmit) {
        .unknown_chunk_error => |data| self.allocator.free(data),
        else => {},
    };
    self.transmits.deinit(self.allocator);
    self.events.deinit(self.allocator);
    self.message_assembler.deinit(self.allocator);
    self.message_queue.deinit(self.allocator);
    self.stream_reset.deinit(self.allocator);
    self.allocator.free(self.peer_cookie);
}

pub fn connect(self: *Association) Error!void {
    // Verification tag must be non-zero to avoid re-using association.
    if (self.state != .closed or self.verification_tag == 0) return error.InvalidState;
    try self.transmits.pushBack(self.allocator, .init);
    self.peer_verification_tag = 0;
    self.state = .cookie_wait;
}

pub fn shutdown(self: *Association) Error!void {
    if (self.state != .established) return error.InvalidState;
    self.state = .shutdown_pending;
    try self.maybeSendShutdown();
}

/// Closes the association immediately, queued data is dropped and a single ABORT chunk is sent to the peer.
pub fn abort(self: *Association) void {
    if (self.state == .closed) return;
    while (self.transmits.popFront()) |transmit| switch (transmit) {
        .unknown_chunk_error => |data| self.allocator.free(data),
        else => {},
    };
    self.pending_sack = false;
    if (self.peer_verification_tag != 0) self.transmits.pushBack(self.allocator, .user_abort) catch {};
    self.resetToClosed();
}

pub fn bufferedAmount(self: *const Association, stream: u16) ?u32 {
    return self.message_queue.bufferedAmount(stream);
}

pub fn setBufferedAmountLowThreshold(assoc: *Association, stream: u16, threshold: u32) std.mem.Allocator.Error!void {
    return assoc.message_queue.setBufferedAmountLowThreshold(assoc.allocator, stream, threshold);
}

pub const StreamResetError = error{UnsupportedExtension} || StreamReset.ResetError;

pub fn resetStreams(self: *Association, streams: []const u16, direction: StreamReset.Direction) StreamResetError!void {
    if (!self.negotiated_extensions.stream_reconfiguration) return error.UnsupportedExtension;
    try self.stream_reset.resetStreams(self.allocator, streams, direction);
    self.stream_reset.maybeStartTransmitting(&self.message_queue);
}

pub const HandleWriteError = error{ UnsupportedExtension, InvalidState, InvalidStream } || std.mem.Allocator.Error;

/// Write a message to the association.
///
/// The `data` is copied internally.
pub fn handleWrite(self: *Association, data: []const u8, options: message.UserMessageConfig) HandleWriteError!void {
    std.debug.assert(data.len > 0);
    if (options.policy != .reliable and !self.negotiated_extensions.partial_reliability) return error.UnsupportedExtension;
    switch (self.state) {
        .established, .cookie_wait, .cookie_echoed => {},
        else => return error.InvalidState,
    }

    if (options.stream_id >= self.outbound_streams) return error.InvalidStream;

    if (!try self.stream_reset.bufferMessage(self.allocator, data, options)) {
        @branchHint(.likely);
        try self.message_queue.pushData(self.allocator, data, options);
    }
}

/// Handle an incoming sctp packet.
///
/// The return value is an iterator over the messages that have been fully reassembled and are ready to be read.
///
/// Back-pressure can be implemented by not reading from the iterator. Reading messages will open the receive window and the
/// association can accept more messages from the sender.
pub fn handleRead(self: *Association, data: []const u8, now: i64) error{ InvalidPacket, OutOfMemory }!?MessageIterator {
    const packet = try message.Packet.parse(data);

    if (packet.source_port != self.dest_port or packet.destination_port != self.source_port) {
        @branchHint(.unlikely);
        return null;
    }

    if (!self.isValidVerificationTag(&packet)) {
        @branchHint(.unlikely);
        return null;
    }

    var chunk_it = packet.iterateChunks();
    var received_data = false;
    var immediate_sack = false;
    var reported_chunk = false;
    while (true) {
        const chunk = chunk_it.next() catch break orelse break;

        // RFC9260 - 8.5.1. (A)
        if (packet.verification_tag == 0 and chunk != .init) break;

        // RFC9260 - 8.4. (8)
        if (self.state == .closed) {
            @branchHint(.unlikely);
            switch (chunk) {
                .data, .idata, .init_ack, .sack, .heartbeat, .shutdown => {
                    try self.transmits.pushBack(self.allocator, .{ .ootb_abort = packet.verification_tag });
                    return null;
                },
                .unrecognized => |raw| if (raw[0] & 0x80 == 0) {
                    try self.transmits.pushBack(self.allocator, .{ .ootb_abort = packet.verification_tag });
                    return null;
                },
                else => {},
            }
        }

        switch (chunk) {
            // the tag is only checked against the first chunk of the packet
            .init => |c| if (packet.verification_tag == 0) {
                self.handleInitChunk(c) catch |err| switch (err) {
                    error.InvalidParameter => continue,
                    else => |e| return e,
                };
            } else break,
            .init_ack => |c| switch (self.state) {
                .cookie_wait => self.handleInitAckChunk(c) catch |err| switch (err) {
                    error.MissingCookie => continue,
                    error.InvalidParameter => continue,
                    else => |e| return e,
                },
                else => {},
            },
            .cookie_echo => |cookie| {
                try self.transmits.ensureUnusedCapacity(self.allocator, 2);
                if (packet.verification_tag != self.verification_tag or !std.mem.eql(u8, cookie, &self.cookie)) break;

                self.transmits.pushBackAssumeCapacity(.cookie_ack);
                if (self.beforePeerInit()) try self.setStateToEstablished();
            },
            .cookie_ack => if (self.state == .cookie_echoed) try self.setStateToEstablished(),
            inline .data, .idata => |d, chunk_type| {
                if (!self.acceptData()) {
                    @branchHint(.unlikely);
                    continue;
                }

                // RFC8260 - 2.2.1. only the negotiated one of DATA and I-DATA chunks may be received
                if ((self.message_assembler.inner == .idata) != (chunk_type == .idata)) {
                    @branchHint(.cold);
                    try self.abortWithProtocolViolation();
                    return self.messageIterator();
                }

                if (d.stream_id >= self.inbound_streams) {
                    @branchHint(.cold);
                    try self.transmits.pushBack(self.allocator, .{ .invalid_stream_error = d.stream_id });
                    immediate_sack |= self.message_assembler.acknowledge(d);
                    received_data = true;
                    continue;
                }

                immediate_sack |= self.message_assembler.receiveData(self.allocator, d) catch |err| switch (err) {
                    error.NoUserData => {
                        try self.transmits.pushBack(self.allocator, .{ .abort = d.tsn });
                        try self.setStateToClosed();
                        return self.messageIterator();
                    },
                    error.ProtocolViolation => {
                        try self.abortWithProtocolViolation();
                        return self.messageIterator();
                    },
                    error.OutOfMemory => |e| return e,
                };
                received_data = true;
            },
            .sack => |sack| switch (self.state) {
                .established, .shutdown_pending, .shutdown_received, .cookie_echoed => try self.handleSack(sack, now),
                else => {},
            },
            .heartbeat => |hb| if (self.state == .established and hb.len <= max_heartbeat_info) {
                try self.transmits.pushBack(self.allocator, .{ .heartbeat_ack = hb });
            },
            .abort => {
                if (self.state != .closed) try self.setStateToClosed();
                return null;
            },
            .shutdown => |cumulative_tsn| try self.handleShutdownChunk(cumulative_tsn, now),
            .shutdown_ack => try self.handleShutdownAck(packet.verification_tag),
            .shutdown_complete => if (self.state == .shutdown_ack_sent) {
                try self.setStateToClosed();
                return null;
            },
            inline .forward_tsn, .iforward_tsn => |fwd_tsn, chunk_type| {
                if (!self.negotiated_extensions.partial_reliability) {
                    if (chunk_type == .forward_tsn) try self.pushForwardTsnError(&fwd_tsn, &reported_chunk);
                    continue;
                }
                if (!self.acceptData()) continue;

                // RFC8260 - 2.3.1. I-FORWARD-TSN replaces FORWARD TSN once I-DATA is negotiated
                if ((self.message_assembler.inner == .idata) != (chunk_type == .iforward_tsn)) {
                    @branchHint(.cold);
                    try self.abortWithProtocolViolation();
                    return self.messageIterator();
                }

                self.message_assembler.handleForwardTsn(self.allocator, fwd_tsn) catch |err| switch (err) {
                    error.ProtocolViolation => {
                        try self.abortWithProtocolViolation();
                        return self.messageIterator();
                    },
                    else => |e| return e,
                };
                received_data = true;
            },
            .reconfig => |params| {
                if (!self.negotiated_extensions.stream_reconfiguration) continue; // send error chunk
                var it = params;
                while (it.next() catch break) |param| switch (param) {
                    .reconfig_response => |*resp| try self.handleReconfigResponse(resp),
                    .outgoing_ssn_reset_req => |*req| {
                        const cumulative_tsn = self.message_assembler.getCumulativeTsn();
                        const streams = try self.stream_reset.handleOutgoingResetRequest(self.allocator, req, cumulative_tsn);
                        // The request may answer our Incoming SSN Reset Request and complete the front request
                        self.stream_reset.maybeStartTransmitting(&self.message_queue);
                        if (streams) |s| try self.resetIncomingStreams(s);
                    },
                    .incoming_ssn_reset_req => |*req| {
                        try self.stream_reset.handleIncomingResetRequest(self.allocator, req);
                        self.stream_reset.maybeStartTransmitting(&self.message_queue);
                    },
                    else => {},
                };
            },
            .@"error" => {},
            // RFC9260 - 3.2. the two upper bits of the type tell whether to report the chunk and whether to stop
            .unrecognized => |raw| {
                if (raw[0] & 0x40 != 0) {
                    if (try self.reserveUnrecognizedChunkError(raw.len, &reported_chunk)) |copy| @memcpy(copy, raw);
                }
                if (raw[0] & 0x80 == 0) break;
            },
        }
    }

    // The deferred reset may wait for data received in this packet
    if (self.stream_reset.handleCumulativeTsn(self.message_assembler.getCumulativeTsn())) |streams| {
        try self.resetIncomingStreams(streams);
    }

    if (received_data and self.state == .shutdown_sent) {
        try self.transmits.pushBack(self.allocator, .{ .shutdown = self.message_assembler.getCumulativeTsn() });
        // RFC9260 - 9.2. a SACK must also be sent when the SHUTDOWN can't acknowledge everything (gaps) or duplicate TSNs were received.
        if (self.message_assembler.needsImmediateSack()) try self.pushSack();
        return self.messageIterator();
    }

    if (!received_data or (self.state != .established and self.state != .shutdown_pending)) return null;

    if (self.message_assembler.scheduleSack(immediate_sack, now)) try self.pushSack();

    return self.messageIterator();
}

pub fn handleTimeout(self: *Association, now: i64) std.mem.Allocator.Error!void {
    if (now >= self.init_deadline) {
        if (self.init_attempts > max_init_retransmits) {
            try self.setStateToClosed();
            return;
        }

        switch (self.state) {
            .cookie_wait => try self.transmits.pushBack(self.allocator, .init),
            .cookie_echoed => try self.transmits.pushBack(self.allocator, .{ .cookie_echo = self.peer_cookie }),
            else => {},
        }
    }

    if (now >= self.message_assembler.sackDeadline()) try self.pushSack();

    // T3-rtx and T2-shutdown share the deadline, no data is in flight once shutdown starts
    if (now >= self.t3_timer.deadline) {
        self.t3_timer.error_count += 1;
        if (self.t3_timer.error_count > assoc_max_retransmits) {
            try self.setStateToClosed();
            return;
        }

        switch (self.state) {
            .shutdown_sent => try self.transmits.pushBack(self.allocator, .{ .shutdown = self.message_assembler.getCumulativeTsn() }),
            .shutdown_ack_sent => try self.transmits.pushBack(self.allocator, .shutdown_ack),
            else => {
                self.ssthresh = @max(self.cwnd / 2, 4 * message.PMDCS);
                self.partial_bytes_acked = 0;
                self.cwnd = message.PMDCS;
                self.message_queue.handleTimeout();
                self.fast_retransmit = false;
            },
        }
        self.t3_timer.backoffAndRestart(now);
        self.t3_timer.clearCurrentSample();
    }

    if (now >= self.t3_timer.idle_deadline) {
        // RFC9260 - 7.2.1. cwnd decays per RTO while no data is transmitted, the idle timer stops once cwnd no longer decays.
        const curr_cwnd = self.cwnd;
        self.cwnd = @min(self.cwnd, @max(self.cwnd / 2, 4 * message.PMDCS));
        if (curr_cwnd != self.cwnd) self.t3_timer.startIdle(now) else self.t3_timer.stopIdle();
    }

    self.stream_reset.handleTimeout(now);
}

pub fn pollEvent(self: *Association) ?Event {
    return self.events.popFront() orelse {
        if (self.message_queue.popEvent()) |event| return switch (event) {
            .buffered_amount_low_threshold => |value| .{ .buffered_amount_low_threshold = value },
        };

        return null;
    };
}

pub const TransmitError = error{ WriteFailed, OutOfMemory };

/// Poll the association for data to transmit.
///
/// Chunks are bundled into packets of at most `message.MTU` bytes.
/// `error.WriteFailed` is returned if the buffer is too small to hold a packet.
pub fn pollTransmit(self: *Association, buffer: []u8, now: i64) TransmitError!?[]const u8 {
    if (buffer.len < message.packet_header_size) return error.WriteFailed;
    var written: usize = message.packet_header_size;
    var slice = buffer[written..@min(buffer.len, message.MTU)];
    const chunk_options: MessageQueue.ChunkOptions = .{
        .can_fragment = buffer.len >= message.MTU,
        // RFC9260 - 6.1. the SHUTDOWN waits for the peer to acknowledge all outstanding data, a delayed SACK would hold it back
        .immediate = self.state == .shutdown_pending,
    };
    self.writeCommonHeader(buffer);

    if (self.burst_window == null and self.max_burst != 0) {
        self.burst_window = self.message_queue.flight_size +| @as(u32, self.max_burst) * message.PMDCS;
    }

    while (true) {
        const next = self.nextChunk(slice, now, written == message.packet_header_size, chunk_options) catch |err| {
            if (written == message.packet_header_size) return err;
            break;
        };

        const maybe_control_chunk, const w = next orelse if (written == message.packet_header_size) {
            if (try self.message_queue.nextForwardTsn(slice)) |forward_tsn_size| {
                written += forward_tsn_size;
                self.t3_timer.setDeadline(now);
                break;
            }

            // The drain is over, the next call starts a new burst.
            self.burst_window = null;
            return null;
        } else break;

        written += w;
        slice = slice[w..];

        if (maybe_control_chunk) |chunk_type| {
            switch (chunk_type) {
                .init_ack => |tag| std.mem.writeInt(u32, buffer[4..8], tag, .big),
                .shutdown_complete => |reflected_tag| if (reflected_tag) |tag| std.mem.writeInt(u32, buffer[4..8], tag, .big),
                .ootb_abort => |tag| std.mem.writeInt(u32, buffer[4..8], tag, .big),
                .sack => self.pending_sack = false,
                else => {},
            }

            // Check for chunks' that must go alone in a packet.
            switch (chunk_type) {
                .init, .init_ack, .shutdown_complete, .ootb_abort => break,
                else => {},
            }
        }
    }

    Helper.checkSum(buffer[0..written]);

    self.stream_reset.maybeStartTransmitting(&self.message_queue);
    return buffer[0..written];
}

pub fn pollTimeout(self: *Association) ?i64 {
    var deadline: i64 = std.math.maxInt(i64);
    for (&[_]i64{
        self.message_assembler.sackDeadline(),
        self.init_deadline,
        self.t3_timer.deadline,
        self.t3_timer.idle_deadline,
        self.stream_reset.pollTimeout(),
    }) |d| {
        if (d < deadline) deadline = d;
    }

    return if (deadline == std.math.maxInt(i64)) null else deadline;
}

fn acceptData(self: *const Association) bool {
    return switch (self.state) {
        .established, .shutdown_pending, .shutdown_sent => true,
        else => false,
    };
}

fn beforeEstablished(self: *const Association) bool {
    return switch (self.state) {
        .closed, .cookie_wait, .cookie_echoed => true,
        else => false,
    };
}

/// No INIT or INIT ACK received from the peer yet.
fn beforePeerInit(self: *const Association) bool {
    return self.state == .closed or self.state == .cookie_wait;
}

fn pushForwardTsnError(self: *Association, fwd_tsn: *const message.ForwardTsn, reported_chunk: *bool) !void {
    const length = 8 + fwd_tsn.streams.len;
    const chunk = try self.reserveUnrecognizedChunkError(length, reported_chunk) orelse return;
    chunk[0] = @backingInt(message.ChunkType.forward_tsn);
    chunk[1] = 0;
    std.mem.writeInt(u16, chunk[2..4], @intCast(length), .big);
    std.mem.writeInt(u32, chunk[4..8], fwd_tsn.new_cumulative_tsn, .big);
    @memcpy(chunk[8..], fwd_tsn.streams);
}

fn reserveUnrecognizedChunkError(self: *Association, length: usize, reported_chunk: *bool) error{OutOfMemory}!?[]u8 {
    if (reported_chunk.* or self.state == .closed or self.peer_verification_tag == 0) return null;
    // ERROR chunk header + cause header + reported chunk
    if (std.mem.alignForward(usize, 8 + length, 4) > message.PMDCS) return null;

    try self.transmits.ensureUnusedCapacity(self.allocator, 1);
    const chunk = try self.allocator.alloc(u8, length);
    self.transmits.pushBackAssumeCapacity(.{ .unknown_chunk_error = chunk });
    reported_chunk.* = true;
    return chunk;
}

fn nextChunk(
    self: *Association,
    buffer: []u8,
    now: i64,
    first_chunk: bool,
    options: MessageQueue.ChunkOptions,
) TransmitError!?struct { ?Transmit, usize } {
    if (self.fast_retransmit) {
        @branchHint(.unlikely);
        if (self.nextFastRetransmit(buffer, options, now) catch |err| {
            if (first_chunk) return err;
            self.fast_retransmit = false;
            return null;
        }) |size| return .{ null, size };
        self.fast_retransmit = false;
    }

    const chunk_type = self.transmits.front() orelse {
        if (try self.stream_reset.pollTransmit(buffer, now, self.t3_timer.rto)) |written| {
            @branchHint(.cold);
            return .{ null, written };
        }

        switch (self.state) {
            .established, .shutdown_received, .shutdown_pending => {},
            else => return null,
        }

        if (self.message_queue.flight_size >= self.cwnd) return null;

        if (self.fast_recovery) {
            @branchHint(.unlikely);
            if (try self.nextFastRetransmit(buffer, options, now)) |size| return .{ null, size };
        }
        if (self.burst_window) |window| if (self.message_queue.flight_size >= window) return null;
        const result = try self.message_queue.nextChunk(self.allocator, buffer, options, now) orelse return null;
        self.zero_wnd_probe |= result.zero_wnd_probe;

        self.t3_timer.setDeadline(now);
        self.t3_timer.stopIdle();
        if (!result.retransmit) self.t3_timer.setSample(self.message_queue.highestTsnSent(), now);
        return .{ null, result.written };
    };

    if (!first_chunk) switch (chunk_type) {
        .init, .init_ack, .shutdown_complete, .ootb_abort => return null,
        else => {},
    };

    // Check buffer size after we're sure we have a chunk to write.
    if (buffer.len < min_buffer_size) return error.WriteFailed;

    const written = switch (chunk_type) {
        .init => self.writeInit(buffer),
        .init_ack => self.writeInitAck(buffer),
        .cookie_echo => |cookie| try writeCookieEcho(cookie, buffer),
        .cookie_ack => self.writeCookieAck(buffer),
        .abort => |tsn| writeNoUserDataAbort(buffer, tsn),
        .protocol_violation_abort => writeProtocolViolationAbort(buffer),
        .user_abort => writeAbort(buffer),
        .ootb_abort => writeReflectedAbort(buffer),
        .sack => self.message_assembler.writeSack(buffer),
        .heartbeat_ack => |data| try writeHeartbeatAck(data, buffer),
        .shutdown => |tsn| writeShutdown(buffer, tsn),
        .shutdown_ack => writeShutdownAck(buffer),
        .shutdown_complete => |reflected_tag| writeShutdownComplete(buffer, reflected_tag != null),
        .invalid_stream_error => |stream_id| message.Error.writeInvalidStreamIdErrorChunk(buffer, stream_id) catch unreachable,
        .unknown_chunk_error => |chunk| blk: {
            const written = try message.Error.writeUnrecognizedChunkErrorChunk(buffer, chunk);
            self.allocator.free(chunk);
            break :blk written;
        },
    };

    switch (chunk_type) {
        .init, .cookie_echo => self.setInitTimer(now),
        .shutdown, .shutdown_ack => self.t3_timer.restart(now),
        else => {},
    }

    _ = self.transmits.popFront();
    return .{ chunk_type, written };
}

fn nextFastRetransmit(self: *Association, buffer: []u8, options: MessageQueue.ChunkOptions, now: i64) error{ WriteFailed, OutOfMemory }!?u32 {
    const retransmit = try self.message_queue.nextFastRetransmit(self.allocator, buffer, options, now) orelse return null;
    // RFC9260 - 7.2.4. restarting T3-rtx for any other tsn would keep delaying the timeout of the lowest outstanding one.
    if (retransmit.tsn == self.message_queue.lowestOutstandingTsn()) self.t3_timer.restart(now);
    // RFC9260 - 6.3.1. C5 (Karn's algorithm), a retransmitted tsn gives an ambiguous rtt measurement.
    if (self.t3_timer.rtt_tsn == retransmit.tsn) self.t3_timer.clearCurrentSample();
    return retransmit.size;
}

fn messageIterator(self: *Association) ?MessageIterator {
    return if (self.message_assembler.hasReady()) .{ .assoc = self } else null;
}

fn setStateToClosed(self: *Association) !void {
    try self.events.pushBack(self.allocator, .comm_down);
    self.resetToClosed();
}

fn resetToClosed(self: *Association) void {
    self.state = .closed;
    self.verification_tag = 0;
    self.resetInitTimer();
    self.message_queue.close(self.allocator, self.initial_tsn);
    self.message_assembler.reset(self.allocator);
    self.message_assembler.setInterleaving(self.allocator, false);
    self.t3_timer = .init;
    self.zero_wnd_probe = false;
    self.fast_retransmit = false;
    self.fast_recovery = false;
    self.stream_reset.deinit(self.allocator);
    self.stream_reset = .init(self.initial_tsn);
}

fn setStateToEstablished(self: *Association) !void {
    if (self.state == .established) return;
    try self.events.ensureUnusedCapacity(self.allocator, 1);
    self.state = .established;
    self.resetInitTimer();
    self.events.pushBackAssumeCapacity(.comm_up);
}

fn updateT3Timer(self: *Association, cumulative_tsn_advanced: bool, now: i64) void {
    if (cumulative_tsn_advanced or self.zero_wnd_probe) self.t3_timer.error_count = 0;
    if (cumulative_tsn_advanced) self.zero_wnd_probe = false;

    if (self.message_queue.isAllAcked()) {
        // SACKs received while idle must not postpone the decay
        if (self.t3_timer.idle_deadline == std.math.maxInt(i64)) self.t3_timer.startIdle(now);
        self.t3_timer.stop();
        self.partial_bytes_acked = 0;
    } else if (cumulative_tsn_advanced or self.t3_timer.deadline == std.math.maxInt(i64)) {
        // a stopped timer with unacked data means the peer reneged on gap acked tsns
        self.t3_timer.restart(now);
    }
}

fn handleInitChunk(self: *Association, chunk: message.Init) !void {
    const peer_extensions = try getPeerExtensions(chunk);
    try self.transmits.pushBack(self.allocator, .{ .init_ack = chunk.initiate_tag });

    if (self.beforePeerInit()) {
        self.negotiated_extensions = peer_extensions.negotiate(self.supported_extensions);
        try self.useNegotiatedDataChunks();
        self.inbound_streams = @min(self.inbound_streams, chunk.outbound_streams);
        self.outbound_streams = @min(self.outbound_streams, chunk.inbound_streams);
        self.message_assembler.setInitTsn(chunk.initial_tsn);
        self.stream_reset.setPeerInitTsn(chunk.initial_tsn);
        self.peer_verification_tag = chunk.initiate_tag;
        self.message_queue.rwnd = chunk.a_rwnd;
        try self.checkQueuedMessages();
    }
}

fn handleInitAckChunk(self: *Association, chunk: message.Init) !void {
    try self.transmits.ensureUnusedCapacity(self.allocator, 1);

    var peer_extensions: PeerExtensions = .{};
    var cookie_param: ?[]const u8 = null;
    var it = chunk.iterateParameters();
    while (try it.next()) |param| switch (param) {
        .state_cookie => |value| cookie_param = value,
        else => peer_extensions.handleParameter(param),
    };
    const cookie = cookie_param orelse return error.MissingCookie;

    if (self.peer_cookie.len != 0) {
        self.allocator.free(self.peer_cookie);
        self.peer_cookie = &.{};
    }
    self.peer_cookie = try self.allocator.dupe(u8, cookie);

    self.negotiated_extensions = peer_extensions.negotiate(self.supported_extensions);
    try self.useNegotiatedDataChunks();
    self.inbound_streams = @min(self.inbound_streams, chunk.outbound_streams);
    self.outbound_streams = @min(self.outbound_streams, chunk.inbound_streams);
    self.message_assembler.setInitTsn(chunk.initial_tsn);
    self.stream_reset.setPeerInitTsn(chunk.initial_tsn);
    self.peer_verification_tag = chunk.initiate_tag;
    self.message_queue.rwnd = chunk.a_rwnd;
    self.state = .cookie_echoed;
    self.resetInitTimer();
    self.transmits.pushBackAssumeCapacity(.{ .cookie_echo = self.peer_cookie });
    try self.checkQueuedMessages();
}

fn useNegotiatedDataChunks(self: *Association) !void {
    if (!self.negotiated_extensions.message_interleaving) return;
    self.message_assembler.setInterleaving(self.allocator, true);
    try self.message_queue.setDataType(self.allocator, .idata);
}

fn checkQueuedMessages(self: *Association) !void {
    const streams = try self.message_queue.dropMessages(self.allocator, self.outbound_streams);
    defer self.allocator.free(streams);
    try self.events.ensureUnusedCapacity(self.allocator, streams.len);
    for (streams) |stream_id| self.events.pushBackAssumeCapacity(.{ .send_failed = stream_id });
}

fn getPeerExtensions(chunk: message.Init) !PeerExtensions {
    var peer_extensions: PeerExtensions = .{};
    var it = chunk.iterateParameters();
    while (try it.next()) |param| peer_extensions.handleParameter(param);
    return peer_extensions;
}

fn handleSack(self: *Association, sack: message.Sack, now: i64) !void {
    const prev_flight_size = self.message_queue.flight_size;
    const result = try self.message_queue.handleSack(self.allocator, sack, self.fast_recovery) orelse return;

    if (self.cwnd <= self.ssthresh) {
        // Slow start
        if (prev_flight_size >= self.cwnd and !self.fast_recovery) self.cwnd += @min(message.PMDCS, result.acked_data);
    } else {
        // Congestion avoidance
        self.partial_bytes_acked +|= result.acked_data +| result.duplicate_data;
        if (self.partial_bytes_acked >= self.cwnd) {
            if (prev_flight_size < self.cwnd)
                self.partial_bytes_acked = self.cwnd
            else {
                self.partial_bytes_acked -= self.cwnd;
                self.cwnd +|= message.PMDCS;
            }
        }
    }

    if (self.fast_recovery) {
        if (self.message_queue.isCumulativelyAcked(self.fast_recovery_exit_tsn)) {
            self.fast_recovery = false;
            self.fast_recovery_exit_tsn = 0;
        }
    } else if (result.has_fast_retransmit) {
        @branchHint(.unlikely);
        self.fast_recovery = true;
        self.fast_retransmit = true;
        self.fast_recovery_exit_tsn = self.message_queue.highestTsnSent();

        self.ssthresh = @max(self.cwnd / 2, 4 * message.PMDCS);
        self.cwnd = self.ssthresh;
        self.partial_bytes_acked = 0;
    }

    if (self.t3_timer.rtt_tsn) |tsn| if (self.message_queue.isAcked(tsn)) self.t3_timer.calculateRto(now, self.min_rto);
    self.updateT3Timer(result.cumulative_ack_advanced, now);
    try self.maybeSendShutdown();
}

fn handleShutdownChunk(self: *Association, cumulative_tsn: u32, now: i64) !void {
    switch (self.state) {
        .established, .shutdown_pending, .shutdown_received, .shutdown_sent => {},
        else => return,
    }
    const cumulative_ack_advanced = switch (self.message_queue.handleShutdownChunk(self.allocator, cumulative_tsn)) {
        .invalid => return,
        .unchanged => false,
        .advanced => true,
    };
    self.updateT3Timer(cumulative_ack_advanced, now);

    if (self.state == .shutdown_sent) {
        self.state = .shutdown_ack_sent;
        try self.transmits.pushBack(self.allocator, .shutdown_ack);
    } else {
        self.state = .shutdown_received;
        try self.maybeSendShutdown();
    }
}

fn handleShutdownAck(self: *Association, verification_tag: u32) !void {
    switch (self.state) {
        .shutdown_sent, .shutdown_ack_sent => {
            try self.transmits.pushBack(self.allocator, .{ .shutdown_complete = null });
            try self.setStateToClosed();
        },
        // RFC9260 - 8.5.1. (E) a shutdown ack received before the association is established is out of the blue
        else => if (self.beforeEstablished()) {
            try self.transmits.pushBack(self.allocator, .{ .shutdown_complete = verification_tag });
        },
    }
}

fn maybeSendShutdown(self: *Association) !void {
    if (!self.message_queue.isEmpty()) return;
    switch (self.state) {
        .shutdown_received => {
            try self.transmits.pushBack(self.allocator, .shutdown_ack);
            self.state = .shutdown_ack_sent;
        },
        .shutdown_pending => {
            try self.transmits.pushBack(self.allocator, .{ .shutdown = self.message_assembler.getCumulativeTsn() });
            self.state = .shutdown_sent;
        },
        else => {},
    }
}

/// Takes ownership of `streams`.
fn resetIncomingStreams(self: *Association, streams: []u16) !void {
    defer self.allocator.free(streams);
    self.message_assembler.resetStreams(self.allocator, streams);
    if (streams.len == 0) return try self.events.pushBack(self.allocator, .{ .incoming_stream_reset = null });

    try self.events.ensureUnusedCapacity(self.allocator, streams.len);
    for (streams) |stream_id| self.events.pushBackAssumeCapacity(.{ .incoming_stream_reset = stream_id });
}

fn handleReconfigResponse(self: *Association, resp: *const message.ReConfigResponse) !void {
    var streams: [StreamReset.max_streams]u16 = undefined;
    const result = self.stream_reset.handleResponse(resp, &streams) orelse return;
    if (result.part == .incoming) return;
    if (result.succeeded) self.message_queue.resetStreams(result.streams);

    while (self.stream_reset.popMessage()) |msg| {
        try self.message_queue.pushUserMessage(self.allocator, &msg);
    }

    if (result.streams.len == 0) {
        return self.events.pushBack(
            self.allocator,
            if (result.succeeded) .{ .outgoing_stream_reset = null } else .{ .outgoing_stream_reset_failed = null },
        );
    }

    try self.events.ensureUnusedCapacity(self.allocator, result.streams.len);
    for (result.streams) |stream_id| {
        if (result.succeeded)
            self.events.pushBackAssumeCapacity(.{ .outgoing_stream_reset = stream_id })
        else
            self.events.pushBackAssumeCapacity(.{ .outgoing_stream_reset_failed = stream_id });
    }
}

fn isValidVerificationTag(self: *const Association, packet: *const message.Packet) bool {
    if (packet.chunks.len < 2) return packet.verification_tag == self.verification_tag;
    const reflected = packet.chunks[1] & 0x01 != 0;
    return switch (@as(message.ChunkType, @fromBackingInt(@intCast(packet.chunks[0])))) {
        .init => packet.verification_tag == 0,
        .abort, .shutdown_complete => packet.verification_tag == if (reflected) self.peer_verification_tag else self.verification_tag,
        .shutdown_ack => self.beforeEstablished() or packet.verification_tag == self.verification_tag,
        // RFC9260 - 8.4. out of the blue packets have no association to check the tag against
        else => self.state == .closed or packet.verification_tag == self.verification_tag,
    };
}

fn abortWithProtocolViolation(self: *Association) !void {
    try self.transmits.pushBack(self.allocator, .protocol_violation_abort);
    try self.setStateToClosed();
}

fn pushSack(self: *Association) !void {
    self.message_assembler.clearDelayedSack();
    if (self.pending_sack) return;
    try self.transmits.pushBack(self.allocator, .sack);
    self.pending_sack = true;
}

fn resetInitTimer(self: *Association) void {
    self.init_attempts = 0;
    self.init_rto = 1;
    self.init_deadline = std.math.maxInt(i64);
}

fn setInitTimer(self: *Association, now: i64) void {
    self.init_deadline = now + @as(i64, self.init_rto) * std.time.ms_per_s;
    self.init_rto = @min(self.init_rto * 2, max_rto);
    self.init_attempts += 1;
}

fn writeInit(self: *Association, buffer: []u8) usize {
    buffer[0] = @backingInt(message.ChunkType.init);
    buffer[1] = 0; // flags
    std.mem.writeInt(u32, buffer[4..8], self.verification_tag, .big);
    std.mem.writeInt(u32, buffer[8..12], self.message_assembler.getCapacity(), .big);
    std.mem.writeInt(u16, buffer[12..14], self.outbound_streams, .big);
    std.mem.writeInt(u16, buffer[14..16], self.inbound_streams, .big);
    std.mem.writeInt(u32, buffer[16..20], self.initial_tsn, .big);

    const written = 20 + self.supported_extensions.write(buffer[20..]);
    std.mem.writeInt(u16, buffer[2..4], @intCast(written), .big);
    return written;
}

fn writeInitAck(self: *Association, buffer: []u8) usize {
    buffer[0] = @backingInt(message.ChunkType.init_ack);
    buffer[1] = 0; // flags

    std.mem.writeInt(u32, buffer[4..8], self.verification_tag, .big);
    std.mem.writeInt(u32, buffer[8..12], self.message_assembler.getCapacity(), .big);
    std.mem.writeInt(u16, buffer[12..14], self.outbound_streams, .big);
    std.mem.writeInt(u16, buffer[14..16], self.inbound_streams, .big);
    std.mem.writeInt(u32, buffer[16..20], self.initial_tsn, .big);

    // Cookie is 32 bytes and the smallest buffer we can write to is 128 bytes, so this should never fail.
    var written = message.Parameter.writeBuffer(
        .{ .state_cookie = &self.cookie },
        buffer[20..],
    ) catch unreachable;

    written += self.negotiated_extensions.write(buffer[20 + written ..]);

    std.mem.writeInt(u16, buffer[2..4], @intCast(20 + written), .big);
    return 20 + written;
}

fn writeCookieEcho(cookie: []const u8, buffer: []u8) error{WriteFailed}!usize {
    const size = std.mem.alignForward(usize, cookie.len + 4, 4);
    if (buffer.len < size) return error.WriteFailed;
    buffer[0] = @backingInt(message.ChunkType.cookie_echo);
    buffer[1] = 0; // flags
    std.mem.writeInt(u16, buffer[2..4], @intCast(4 + cookie.len), .big);
    @memcpy(buffer[4..][0..cookie.len], cookie);
    @memset(buffer[4 + cookie.len .. size], 0);

    return size;
}

fn writeCookieAck(self: *Association, buffer: []u8) usize {
    _ = self;
    buffer[0] = @backingInt(message.ChunkType.cookie_ack);
    buffer[1] = 0; // flags
    std.mem.writeInt(u16, buffer[2..4], 4, .big);

    return 4;
}

// An ABORT with a single cause has the layout of an ERROR chunk, only the type differs.
fn writeNoUserDataAbort(buffer: []u8, tsn: u32) usize {
    const written = message.Error.writeNoUserDataErrorChunk(buffer, tsn) catch unreachable;
    buffer[0] = @backingInt(message.ChunkType.abort);
    return written;
}

fn writeProtocolViolationAbort(buffer: []u8) usize {
    const written = message.Error.writeProtocolViolationErrorChunk(buffer) catch unreachable;
    buffer[0] = @backingInt(message.ChunkType.abort);
    return written;
}

fn writeHeartbeatAck(data: []const u8, buffer: []u8) !usize {
    buffer[0] = @backingInt(message.ChunkType.heartbeat_ack);
    buffer[1] = 0; // flags
    const written = try message.Parameter.writeBuffer(.{ .heartbeat_info = data }, buffer[4..]);
    std.mem.writeInt(u16, buffer[2..4], @intCast(written + 4), .big);
    return written + 4;
}

fn writeShutdown(buffer: []u8, tsn: u32) usize {
    buffer[0] = @backingInt(message.ChunkType.shutdown);
    buffer[1] = 0; // flags
    std.mem.writeInt(u16, buffer[2..4], 8, .big);
    std.mem.writeInt(u32, buffer[4..8], tsn, .big);
    return 8;
}

fn writeShutdownAck(buffer: []u8) usize {
    buffer[0] = @backingInt(message.ChunkType.shutdown_ack);
    buffer[1] = 0; // flags
    std.mem.writeInt(u16, buffer[2..4], 4, .big);
    return 4;
}

fn writeAbort(buffer: []u8) usize {
    buffer[0] = @backingInt(message.ChunkType.abort);
    buffer[1] = 0; // flags
    std.mem.writeInt(u16, buffer[2..4], 4, .big);
    return 4;
}

fn writeReflectedAbort(buffer: []u8) usize {
    buffer[0] = @backingInt(message.ChunkType.abort);
    buffer[1] = 0x01; // T bit
    std.mem.writeInt(u16, buffer[2..4], 4, .big);
    return 4;
}

fn writeShutdownComplete(buffer: []u8, reflected: bool) usize {
    buffer[0] = @backingInt(message.ChunkType.shutdown_complete);
    buffer[1] = @intFromBool(reflected);
    std.mem.writeInt(u16, buffer[2..4], 4, .big);
    return 4;
}

fn writeCommonHeader(self: *const Association, buffer: []u8) void {
    std.mem.writeInt(u16, buffer[0..2], self.source_port, .big);
    std.mem.writeInt(u16, buffer[2..4], self.dest_port, .big);
    std.mem.writeInt(u32, buffer[4..8], self.peer_verification_tag, .big);
    std.mem.writeInt(u32, buffer[8..12], 0, .big); // checksum
}

var test_prng = std.Random.DefaultPrng.init(0);
