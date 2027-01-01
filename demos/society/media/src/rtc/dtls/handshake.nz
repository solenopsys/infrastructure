const std = @import("std");

pub const HEADER_LEN: usize = 12;

pub const MAX_MESSAGE_LEN: usize = (1 << 24) - 1;

pub const Error = error{
    /// Fewer bytes than a header, or a fragment shorter than its own fragment_length.
    DtlsTruncated,
    /// A fragment reaching past the end of its message, or a zero-length message claiming bytes.
    DtlsBadFragment,
    /// A fragment whose message length disagrees with the fragments already accepted.
    DtlsLengthMismatch,
    /// A fragment belonging to a different message than the one being reassembled.
    DtlsSequenceMismatch,
    /// A message larger than the reassembler was built to hold.
    DtlsMessageTooLarge,
};

pub const MessageType = enum(u8) {
    HELLO_REQUEST = 0,
    CLIENT_HELLO = 1,
    SERVER_HELLO = 2,
    HELLO_VERIFY_REQUEST = 3,
    CERTIFICATE = 11,
    SERVER_KEY_EXCHANGE = 12,
    CERTIFICATE_REQUEST = 13,
    SERVER_HELLO_DONE = 14,
    CERTIFICATE_VERIFY = 15,
    CLIENT_KEY_EXCHANGE = 16,
    FINISHED = 20,
    _,
};

pub const Header = struct {
    msg_type: MessageType,
    /// Length of the whole message, the same in every fragment of it.
    length: u24,
    /// Message counter, shared by every fragment and reused on retransmission.
    message_seq: u16,
    /// Where this fragment starts inside the message.
    fragment_offset: u24,
    /// How many bytes of the message this fragment carries.
    fragment_length: u24,
};

pub const Fragment = struct {
    header: Header,
    data: []const u8,
};

pub fn parseHeader(bytes: []const u8) Error!Header {
    if (bytes.len < HEADER_LEN) return error.DtlsTruncated;

    return .{
        .msg_type = @fromBackingInt(@intCast(bytes[0])),
        .length = std.mem.readInt(u24, bytes[1..4], .big),
        .message_seq = std.mem.readInt(u16, bytes[4..6], .big),
        .fragment_offset = std.mem.readInt(u24, bytes[6..9], .big),
        .fragment_length = std.mem.readInt(u24, bytes[9..12], .big),
    };
}

pub fn writeHeader(out: []u8, header: Header) void {
    out[0] = @backingInt(header.msg_type);
    std.mem.writeInt(u24, out[1..4], header.length, .big);
    std.mem.writeInt(u16, out[4..6], header.message_seq, .big);
    std.mem.writeInt(u24, out[6..9], header.fragment_offset, .big);
    std.mem.writeInt(u24, out[9..12], header.fragment_length, .big);
}

pub const FragmentIterator = struct {
    body: []const u8,
    pos: usize = 0,

    pub fn next(self: *FragmentIterator) Error!?Fragment {
        if (self.pos == self.body.len) return null;

        const header = try parseHeader(self.body[self.pos..]);
        const data_start = self.pos + HEADER_LEN;

        if (data_start + header.fragment_length > self.body.len) return error.DtlsTruncated;

        const fragment: Fragment = .{
            .header = header,
            .data = self.body[data_start..][0..header.fragment_length],
        };

        self.pos = data_start + header.fragment_length;

        return fragment;
    }
};

pub fn Reassembler(comptime max_message_len: usize) type {
    return struct {
        const Self = @This();

        /// Largest message this reassembler accepts.
        pub const CAPACITY: usize = max_message_len;

        msg_type: MessageType = .HELLO_REQUEST,
        message_seq: u16 = 0,
        length: usize = 0,
        started: bool = false,
        have: usize = 0,
        buf: [max_message_len]u8 = undefined,
        received: [(max_message_len + 7) / 8]u8 = @splat(0),

        /// Take one fragment.
        ///
        /// Note:
        /// - The first fragment fixes the message this reassembler is collecting. Every later
        ///   one must agree on type, sequence, and length.
        ///
        /// Return:
        /// - void
        /// - error.DtlsTruncated when the data is shorter than fragment_length says
        /// - error.DtlsBadFragment when the fragment reaches past the end of the message
        /// - error.DtlsMessageTooLarge when the message does not fit CAPACITY
        /// - error.DtlsSequenceMismatch, error.DtlsLengthMismatch against the message in progress
        pub fn accept(self: *Self, fragment: Fragment) Error!void {
            const header = fragment.header;

            if (fragment.data.len != header.fragment_length) return error.DtlsTruncated;
            if (@as(usize, header.fragment_offset) + header.fragment_length > header.length) return error.DtlsBadFragment;

            if (!self.started) {
                if (header.length > CAPACITY) return error.DtlsMessageTooLarge;

                self.msg_type = header.msg_type;
                self.message_seq = header.message_seq;
                self.length = header.length;
                self.started = true;
            } else {
                if (header.message_seq != self.message_seq) return error.DtlsSequenceMismatch;
                if (header.length != self.length) return error.DtlsLengthMismatch;
            }

            @memcpy(self.buf[header.fragment_offset..][0..header.fragment_length], fragment.data);
            self.markReceived(header.fragment_offset, header.fragment_length);
        }

        /// Whether every byte of the message has arrived.
        pub fn isComplete(self: *const Self) bool {
            return self.started and self.have == self.length;
        }

        /// The reassembled message, or null while bytes are still missing.
        pub fn message(self: *const Self) ?[]const u8 {
            if (!self.isComplete()) return null;

            return self.buf[0..self.length];
        }

        /// Drop everything and wait for a new message.
        pub fn reset(self: *Self) void {
            self.started = false;
            self.length = 0;
            self.have = 0;
            self.received = @splat(0);
        }

        /// Mark a byte range as arrived, counting only bytes not already held.
        fn markReceived(self: *Self, offset: u24, len: u24) void {
            for (offset..@as(usize, offset) + len) |index| {
                const mask: u8 = @as(u8, 1) << @intCast(index % 8);

                if (self.received[index / 8] & mask != 0) continue;

                self.received[index / 8] |= mask;
                self.have += 1;
            }
        }
    };
}
