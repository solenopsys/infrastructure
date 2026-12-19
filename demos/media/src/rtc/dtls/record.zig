const std = @import("std");

const Aes128Gcm = std.crypto.aead.aes_gcm.Aes128Gcm;

pub const ContentType = enum(u8) { CHANGE_CIPHER_SPEC = 20, ALERT = 21, HANDSHAKE = 22, APPLICATION_DATA = 23, _ };

pub const VERSION_DTLS_1_2: u16 = 0xFEFD;

pub const VERSION_DTLS_1_0: u16 = 0xFEFF;

pub const HEADER_LEN: usize = 13;

pub const SALT_LEN: usize = 4;

pub const EXPLICIT_NONCE_LEN: usize = 8;

pub const TAG_LEN: usize = Aes128Gcm.tag_length;

pub const MAX_PLAINTEXT: usize = 1 << 14;

pub const MAX_RECORD_WIRE: usize = HEADER_LEN + EXPLICIT_NONCE_LEN + MAX_PLAINTEXT + TAG_LEN;

pub const REPLAY_WINDOW_BITS: u48 = 64;

const AAD_LEN: usize = 13;

pub const Error = error{
    /// Fewer bytes than the header, or a length field reaching past the datagram.
    DtlsTruncated,
    /// A body too short to hold an explicit nonce and a tag, or a plaintext over the ceiling.
    DtlsBadRecord,
    /// The AEAD tag did not verify. Discard the record and keep the association.
    DtlsAuthenticationFailed,
};

pub const Header = struct {
    content_type: ContentType,
    version: u16,
    epoch: u16,
    sequence_number: u48,
    /// Length of the fragment that follows, header excluded.
    length: u16,
};

pub const Opened = struct {
    header: Header,
    data: []const u8,
};

pub fn parseHeader(bytes: []const u8) Error!Header {
    if (bytes.len < HEADER_LEN) return error.DtlsTruncated;

    return .{
        .content_type = @fromBackingInt(@intCast(bytes[0])),
        .version = std.mem.readInt(u16, bytes[1..3], .big),
        .epoch = std.mem.readInt(u16, bytes[3..5], .big),
        .sequence_number = readSequenceNumber(bytes[5..11]),
        .length = std.mem.readInt(u16, bytes[11..13], .big),
    };
}

pub fn writeHeader(out: []u8, header: Header) void {
    out[0] = @backingInt(header.content_type);
    std.mem.writeInt(u16, out[1..3], header.version, .big);
    std.mem.writeInt(u16, out[3..5], header.epoch, .big);
    writeSequenceNumber(out[5..11], header.sequence_number);
    std.mem.writeInt(u16, out[11..13], header.length, .big);
}

pub const RecordIterator = struct {
    datagram: []const u8,
    pos: usize = 0,

    pub fn next(self: *RecordIterator) Error!?[]const u8 {
        if (self.pos == self.datagram.len) return null;

        const header = try parseHeader(self.datagram[self.pos..]);
        const total = HEADER_LEN + header.length;

        if (self.pos + total > self.datagram.len) return error.DtlsTruncated;

        const bytes = self.datagram[self.pos..][0..total];
        self.pos += total;

        return bytes;
    }
};

pub fn protect(
    out: []u8,
    plaintext: []const u8,
    content_type: ContentType,
    epoch: u16,
    sequence_number: u48,
    key: [16]u8,
    salt: [SALT_LEN]u8,
) Error![]const u8 {
    if (plaintext.len > MAX_PLAINTEXT) return error.DtlsBadRecord;

    const combined = combinedSequence(epoch, sequence_number);
    const body_len = EXPLICIT_NONCE_LEN + plaintext.len + TAG_LEN;

    writeHeader(out, .{
        .content_type = content_type,
        .version = VERSION_DTLS_1_2,
        .epoch = epoch,
        .sequence_number = sequence_number,
        .length = @intCast(body_len),
    });

    var nonce: [12]u8 = undefined;
    @memcpy(nonce[0..SALT_LEN], &salt);
    std.mem.writeInt(u64, nonce[SALT_LEN..][0..EXPLICIT_NONCE_LEN], combined, .big);
    @memcpy(out[HEADER_LEN..][0..EXPLICIT_NONCE_LEN], nonce[SALT_LEN..]);

    const aad = buildAad(combined, content_type, @intCast(plaintext.len));
    const ciphertext = out[HEADER_LEN + EXPLICIT_NONCE_LEN ..][0..plaintext.len];
    var tag: [TAG_LEN]u8 = undefined;

    Aes128Gcm.encrypt(ciphertext, &tag, plaintext, &aad, nonce, key);
    @memcpy(out[HEADER_LEN + EXPLICIT_NONCE_LEN + plaintext.len ..][0..TAG_LEN], &tag);

    return out[0 .. HEADER_LEN + body_len];
}

pub fn deprotect(out: []u8, bytes: []const u8, key: [16]u8, salt: [SALT_LEN]u8) Error!Opened {
    const header = try parseHeader(bytes);

    if (bytes.len < HEADER_LEN + header.length) return error.DtlsTruncated;

    const body = bytes[HEADER_LEN..][0..header.length];

    if (body.len < EXPLICIT_NONCE_LEN + TAG_LEN) return error.DtlsBadRecord;

    const ciphertext = body[EXPLICIT_NONCE_LEN .. body.len - TAG_LEN];

    if (ciphertext.len > MAX_PLAINTEXT) return error.DtlsBadRecord;

    var nonce: [12]u8 = undefined;
    @memcpy(nonce[0..SALT_LEN], &salt);
    @memcpy(nonce[SALT_LEN..], body[0..EXPLICIT_NONCE_LEN]);

    var tag: [TAG_LEN]u8 = undefined;
    @memcpy(&tag, body[body.len - TAG_LEN ..]);

    const combined = combinedSequence(header.epoch, header.sequence_number);
    const aad = buildAad(combined, header.content_type, @intCast(ciphertext.len));

    Aes128Gcm.decrypt(out[0..ciphertext.len], ciphertext, tag, &aad, nonce, key) catch
        return error.DtlsAuthenticationFailed;

    return .{ .header = header, .data = out[0..ciphertext.len] };
}

pub fn writePlaintext(
    out: []u8,
    content_type: ContentType,
    epoch: u16,
    sequence_number: u48,
    fragment: []const u8,
) Error![]const u8 {
    if (fragment.len > MAX_PLAINTEXT) return error.DtlsBadRecord;

    writeHeader(out, .{
        .content_type = content_type,
        .version = VERSION_DTLS_1_2,
        .epoch = epoch,
        .sequence_number = sequence_number,
        .length = @intCast(fragment.len),
    });
    @memcpy(out[HEADER_LEN..][0..fragment.len], fragment);

    return out[0 .. HEADER_LEN + fragment.len];
}

pub const AntiReplay = struct {
    /// Highest sequence number that has verified so far, the right edge of the window.
    highest: u48 = 0,
    /// Bit i marks (highest - i) as already seen.
    window: u64 = 0,

    /// Whether a sequence number is worth the cost of opening the record.
    ///
    /// Return:
    /// - true when it is ahead of the window, or inside it and not yet seen
    /// - false when it duplicates a record or falls off the left edge
    pub fn isNew(self: *const AntiReplay, sequence_number: u48) bool {
        if (sequence_number > self.highest) return true;

        const behind = self.highest - sequence_number;

        if (behind >= REPLAY_WINDOW_BITS) return false;

        return (self.window >> @intCast(behind)) & 1 == 0;
    }

    /// Record a sequence number as seen. Call only after the AEAD tag verifies.
    pub fn accept(self: *AntiReplay, sequence_number: u48) void {
        if (sequence_number > self.highest) {
            const advance = sequence_number - self.highest;
            self.window = if (advance >= REPLAY_WINDOW_BITS) 0 else self.window << @intCast(advance);
            self.window |= 1;
            self.highest = sequence_number;

            return;
        }

        const behind = self.highest - sequence_number;

        if (behind < REPLAY_WINDOW_BITS) self.window |= @as(u64, 1) << @intCast(behind);
    }
};

pub fn combinedSequence(epoch: u16, sequence_number: u48) u64 {
    return (@as(u64, epoch) << 48) | @as(u64, sequence_number);
}

fn buildAad(combined: u64, content_type: ContentType, plaintext_len: u16) [AAD_LEN]u8 {
    var aad: [AAD_LEN]u8 = undefined;
    std.mem.writeInt(u64, aad[0..8], combined, .big);
    aad[8] = @backingInt(content_type);
    std.mem.writeInt(u16, aad[9..11], VERSION_DTLS_1_2, .big);
    std.mem.writeInt(u16, aad[11..13], plaintext_len, .big);

    return aad;
}

fn readSequenceNumber(bytes: *const [6]u8) u48 {
    var value: u48 = 0;
    for (bytes) |byte| value = (value << 8) | byte;

    return value;
}

fn writeSequenceNumber(out: *[6]u8, sequence_number: u48) void {
    for (out, 0..) |*byte, i| byte.* = @truncate(sequence_number >> @intCast(8 * (5 - i)));
}
