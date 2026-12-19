const std = @import("std");
const Packet = @import("rtp.zig");
const webm = @import("webm.zig");

// One outbound clock per leg. Preserve DTX intervals, including across wrap.
pub const Stream = struct {
    ssrc: u32,
    seq: u16,
    ts: u32,
    last: ?Packet.Header = null,
    pub fn init(r: std.Random) Stream {
        return .{ .ssrc = r.int(u32), .seq = r.int(u16), .ts = r.int(u32) };
    }
    pub fn map(self: *Stream, p: Packet, pt: u7) ?Packet {
        if (p.header.version != 2 or p.payload.len == 0 or p.payload.len > 1200) return null;
        var delta: u32 = 960;
        var marker = p.header.marker;
        if (self.last) |prev| {
            if (prev.ssrc == p.header.ssrc) {
                const step = p.header.sequence_number -% prev.sequence_number;
                if (step == 0 or step >= 32768) return null;
                delta = p.header.timestamp -% prev.timestamp;
                if (delta == 0 or delta > 48000 * 60) delta = 960;
            } else marker = true;
        } else marker = true;
        self.last = p.header;
        self.seq +%= 1;
        self.ts +%= delta;
        return .{ .header = .{ .sequence_number = self.seq, .timestamp = self.ts, .payload_type = pt, .ssrc = self.ssrc, .marker = marker }, .payload = p.payload };
    }
};

// Preallocate a bounded per-leg spool. On overflow emit a complete WebM segment.
pub const Recorder = struct {
    frames: []webm.OpusFrame,
    storage: []u8,
    used: usize = 0,
    count: usize = 0,
    first: u32 = 0,
    pub fn init(a: std.mem.Allocator, bytes: usize) !Recorder {
        const storage = try a.alloc(u8, bytes);
        errdefer a.free(storage);
        return .{ .storage = storage, .frames = try a.alloc(webm.OpusFrame, bytes / 32) };
    }
    pub fn deinit(self: *Recorder, a: std.mem.Allocator) void {
        a.free(self.frames);
        a.free(self.storage);
    }
    pub fn append(self: *Recorder, p: Packet) bool {
        if (self.count == self.frames.len or self.storage.len - self.used < p.payload.len) return false;
        if (self.count == 0) self.first = p.header.timestamp;
        const bytes = self.storage[self.used..][0..p.payload.len];
        @memcpy(bytes, p.payload);
        self.used += bytes.len;
        self.frames[self.count] = .{ .timestamp_ms = (p.header.timestamp -% self.first) / 48, .data = bytes };
        self.count += 1;
        return true;
    }
    pub fn flush(self: *Recorder, a: std.mem.Allocator) ![]u8 {
        const out = try webm.writeWebM(a, self.frames[0..self.count], 48000, 1);
        self.count = 0;
        self.used = 0;
        return out;
    }
};
