pub const ReplayDetector = @import("replay_detector.zig").ReplayDetector;

const std = @import("std");
const Packet = @import("../../media/rtp.zig");

const AesCm = @import("aes_cm.zig");

const RtpReplayDetector = ReplayDetector(256);
const RtcpReplayDetector = ReplayDetector(64);

/// E flag + SRTCP index.
const rtcp_index_size = 4;

pub const EncryptError = std.mem.Allocator.Error || Packet.ParseError || error{WriteFailed};
pub const DecryptError = std.mem.Allocator.Error || Packet.ParseError || RtpReplayDetector.Error || error{ AuthenticationFailed, WriteFailed };
pub const RtcpEncryptError = error{ MalformedPacket, WriteFailed } || std.mem.Allocator.Error;
pub const RtcpDecryptError = error{
    AuthenticationFailed,
    MalformedPacket,
    WriteFailed,
} || RtcpReplayDetector.Error || std.mem.Allocator.Error;

const RtpSsrcState = struct {
    const SEQ_NUM_MEDIAN: u16 = 0x8000;
    const SEQ_NUM_MODULO: i32 = 1 << 16;

    /// Highest packet index seen (RFC 3711: ROC << 16 | SEQ).
    index: u48 = 0,
    rollover_has_processed: bool = false,
    replay_detector: RtpReplayDetector,

    pub fn getRoc(state: *const RtpSsrcState, sequence_number: u16) struct { u32, i32 } {
        const local_roc: u32 = @intCast(state.index >> 16);
        const local_seq: u16 = @truncate(state.index);

        var guess_roc = local_roc;
        const diff: i32 = if (state.rollover_has_processed) blk: {
            var seq: i32 = @as(i32, sequence_number) - @as(i32, local_seq);
            if (local_seq < SEQ_NUM_MEDIAN) {
                if (seq > SEQ_NUM_MEDIAN) {
                    guess_roc = local_roc -% 1;
                    seq -= SEQ_NUM_MODULO;
                }
            } else if (local_seq - SEQ_NUM_MEDIAN > sequence_number) {
                guess_roc = local_roc +% 1;
                seq += SEQ_NUM_MODULO;
            }

            break :blk seq;
        } else 0;

        return .{ guess_roc, diff };
    }

    pub fn updateRolloverCount(state: *RtpSsrcState, sequence_number: u16, diff: i32) void {
        if (!state.rollover_has_processed) {
            state.index = sequence_number;
            state.rollover_has_processed = true;
        } else if (diff > 0) {
            // Only advance on newer packets, late ones must not move the reference point.
            state.index += @intCast(diff);
        }
    }
};

const RtcpSsrcState = struct {
    index: u31 = 1,
    replay_detector: RtcpReplayDetector,
};

pub const Session = struct {
    cipher: AesCm,
    rtp_ssrc_states: std.AutoHashMapUnmanaged(u32, RtpSsrcState),
    rtcp_ssrc_states: std.AutoHashMapUnmanaged(u32, RtcpSsrcState),

    pub fn init(material: *const [30]u8) Session {
        return .{
            .cipher = AesCm.init(material[0..16], material[16..]),
            .rtp_ssrc_states = .empty,
            .rtcp_ssrc_states = .empty,
        };
    }

    pub fn deinit(session: *Session, allocator: std.mem.Allocator) void {
        session.rtp_ssrc_states.deinit(allocator);
        session.rtcp_ssrc_states.deinit(allocator);
    }

    /// Encrypts an RTP packet using the SRTP session's cipher.
    pub fn encryptRtp(session: *Session, allocator: std.mem.Allocator, rtp_data: []const u8, dst: []u8) EncryptError![]const u8 {
        return try processRtp(session, allocator, rtp_data, dst, true);
    }

    /// Encrypts an RTCP packet using the SRTP session's cipher.
    pub fn encryptRtcp(session: *Session, allocator: std.mem.Allocator, rtcp_data: []const u8, dst: []u8) RtcpEncryptError![]const u8 {
        return try processRtcp(session, allocator, rtcp_data, dst, true);
    }

    /// Decrypts an RTP packet using the SRTP session's cipher.
    pub fn decryptRtp(session: *Session, allocator: std.mem.Allocator, rtp_data: []const u8, dst: []u8) DecryptError![]const u8 {
        return try processRtp(session, allocator, rtp_data, dst, false);
    }

    /// Decrypts an RTCP packet using the SRTP session's cipher.
    pub fn decryptRtcp(session: *Session, allocator: std.mem.Allocator, rtcp_data: []const u8, dst: []u8) RtcpDecryptError![]const u8 {
        return try session.processRtcp(allocator, rtcp_data, dst, false);
    }

    fn processRtp(session: *Session, allocator: std.mem.Allocator, rtp_data: []const u8, dst: []u8, comptime encrypt: bool) ![]const u8 {
        const overhead = AesCm.tag_size;
        // On decrypt, the header must not overlap the auth tag.
        const header_size = try Packet.getHeaderSize(if (encrypt) rtp_data else rtp_data[0..rtp_data.len -| overhead]);
        const out_size = if (encrypt) rtp_data.len + overhead else rtp_data.len - overhead;
        if (dst.len < out_size) {
            @branchHint(.cold);
            return error.WriteFailed;
        }

        const ssrc = std.mem.readInt(u32, rtp_data[8..12], .big);
        const seq_num = std.mem.readInt(u16, rtp_data[2..4], .big);

        const entry = session.rtp_ssrc_states.getPtr(ssrc);

        var new_state: RtpSsrcState = undefined;
        const rtp_ssrc_state = entry orelse blk: {
            try session.rtp_ssrc_states.ensureUnusedCapacity(allocator, 1);
            new_state = .{ .replay_detector = .init() };
            break :blk &new_state;
        };

        const roc, const diff = rtp_ssrc_state.getRoc(seq_num);
        const packet_index = @as(u64, roc) << 16 | seq_num;
        if (!encrypt) try rtp_ssrc_state.replay_detector.check(packet_index);

        const result = if (encrypt)
            session.cipher.encryptRtp(roc, header_size, rtp_data, dst)
        else
            try session.cipher.decryptRtp(roc, header_size, rtp_data, dst);
        rtp_ssrc_state.updateRolloverCount(seq_num, diff);
        if (!encrypt) rtp_ssrc_state.replay_detector.accept(packet_index);

        if (entry == null) {
            @branchHint(.cold);
            session.rtp_ssrc_states.putAssumeCapacity(ssrc, rtp_ssrc_state.*);
        }
        return result;
    }

    fn processRtcp(session: *Session, allocator: std.mem.Allocator, rtcp_data: []const u8, dst: []u8, comptime encrypt: bool) ![]const u8 {
        const tag_size = AesCm.tag_size;
        const overhead = rtcp_index_size + AesCm.tag_size;
        // 8 = header + ssrc
        const min_size: usize = if (encrypt) 8 else 8 + overhead;
        if (rtcp_data.len < min_size) {
            @branchHint(.cold);
            return error.MalformedPacket;
        }

        const out_size = if (encrypt) rtcp_data.len + overhead else rtcp_data.len - overhead;
        if (dst.len < out_size) {
            @branchHint(.cold);
            return error.WriteFailed;
        }

        const ssrc = std.mem.readInt(u32, rtcp_data[4..8], .big);
        const entry = session.rtcp_ssrc_states.getPtr(ssrc);

        var new_state: RtcpSsrcState = undefined;
        const rtcp_ssrc_state = entry orelse blk: {
            try session.rtcp_ssrc_states.ensureUnusedCapacity(allocator, 1);
            new_state = .{ .replay_detector = .init() };
            break :blk &new_state;
        };

        const index, const encrypted = if (encrypt) .{ rtcp_ssrc_state.index, false } else getRtcpIndex(rtcp_data, tag_size);
        if (!encrypt) try rtcp_ssrc_state.replay_detector.check(index);

        const result = if (encrypt)
            session.cipher.encryptRtcp(rtcp_data, dst, index)
        else
            try session.cipher.decryptRtcp(rtcp_data, dst, encrypted, index);

        if (!encrypt) {
            rtcp_ssrc_state.replay_detector.accept(index);
        } else rtcp_ssrc_state.index +%= 1;

        if (entry == null) {
            @branchHint(.cold);
            session.rtcp_ssrc_states.putAssumeCapacity(ssrc, rtcp_ssrc_state.*);
        }

        return result;
    }

    fn getRtcpIndex(rtcp_data: []const u8, tag_size: u8) struct { u32, bool } {
        var index = std.mem.readInt(u32, rtcp_data[rtcp_data.len - tag_size - rtcp_index_size ..][0..rtcp_index_size], .big);
        const encrypted = (index & 0x80000000) != 0;
        index &= 0x7FFFFFFF;

        return .{ index, encrypted };
    }
};
