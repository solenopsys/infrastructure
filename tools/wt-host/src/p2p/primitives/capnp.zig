//! Small pure-Zig Cap'n Proto flat-message reader/writer used by WT's schemas.
//! The schema-specific bindings live beside the protocol codecs.

const std = @import("std");

pub const Error = error{
    Truncated,
    MultiSegmentUnsupported,
    InvalidSegment,
    InvalidPointer,
    OutOfBounds,
    WrongPointerKind,
    WrongListKind,
    InvalidText,
    BufferTooSmall,
    MessageTooLarge,
};

pub const Struct = struct {
    start: usize,
    data_words: u16,
    pointer_words: u16,
};

pub const Builder = struct {
    allocator: std.mem.Allocator,
    words: std.ArrayList([8]u8) = .empty,

    pub fn init(allocator: std.mem.Allocator, root_data_words: u16, root_pointer_words: u16) !Builder {
        var b: Builder = .{ .allocator = allocator };
        errdefer b.deinit();
        try b.appendZeroWords(2 + root_data_words + root_pointer_words);
        // One segment, with its word count filled by finish().
        b.putWord(1, structPointer(0, root_data_words, root_pointer_words));
        return b;
    }

    pub fn deinit(self: *Builder) void {
        self.words.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn root(self: *const Builder) Struct {
        return .{ .start = 2, .data_words = @truncate(self.readWord(1) >> 32), .pointer_words = @truncate(self.readWord(1) >> 48) };
    }

    pub fn setU8(self: *Builder, object: Struct, byte_offset: usize, value: u8) void {
        self.setBits(object, byte_offset * 8, 8, value);
    }

    pub fn setU16(self: *Builder, object: Struct, byte_offset: usize, value: u16) void {
        self.setBits(object, byte_offset * 8, 16, value);
    }

    pub fn setU32(self: *Builder, object: Struct, byte_offset: usize, value: u32) void {
        self.setBits(object, byte_offset * 8, 32, value);
    }

    pub fn setU64(self: *Builder, object: Struct, byte_offset: usize, value: u64) void {
        self.setBits(object, byte_offset * 8, 64, value);
    }

    pub fn setBool(self: *Builder, object: Struct, bit_offset: usize, value: bool) void {
        self.setBits(object, bit_offset, 1, @intFromBool(value));
    }

    pub fn setBits(self: *Builder, object: Struct, bit_offset: usize, width: u7, value: u64) void {
        const data_bits = @as(usize, object.data_words) * 64;
        std.debug.assert(bit_offset + width <= data_bits);
        var raw = self.readWord(object.start + bit_offset / 64);
        const shift: u6 = @intCast(bit_offset % 64);
        const mask: u64 = @as(u64, std.math.maxInt(u64)) >> @as(u6, @intCast(64 - width));
        raw = (raw & ~(mask << shift)) | ((value & mask) << shift);
        self.putWord(object.start + bit_offset / 64, raw);
    }

    pub fn setData(self: *Builder, object: Struct, pointer_index: u16, bytes: []const u8) !void {
        try self.setByteList(object.start + object.data_words + pointer_index, bytes, false);
    }

    pub fn setText(self: *Builder, object: Struct, pointer_index: u16, bytes: []const u8) !void {
        try self.setByteList(object.start + object.data_words + pointer_index, bytes, true);
    }

    pub fn setDataList(self: *Builder, object: Struct, pointer_index: u16, values: []const []const u8) !void {
        try self.setBytePointerList(object, pointer_index, values, false);
    }

    pub fn setTextList(self: *Builder, object: Struct, pointer_index: u16, values: []const []const u8) !void {
        try self.setBytePointerList(object, pointer_index, values, true);
    }

    fn setBytePointerList(self: *Builder, object: Struct, pointer_index: u16, values: []const []const u8, text: bool) !void {
        const ptr_word = object.start + object.data_words + pointer_index;
        const list_start = self.words.items.len;
        try self.appendZeroWords(values.len);
        self.putWord(ptr_word, listPointer(list_start - (ptr_word + 1), 6, values.len));
        for (values, 0..) |value, i| try self.setByteList(list_start + i, value, text);
    }

    pub fn finish(self: *Builder) ![]u8 {
        if (self.words.items.len > std.math.maxInt(u32)) return error.MessageTooLarge;
        self.putWord(0, @as(u64, @intCast(self.words.items.len - 1)) << 32);
        const out = try self.allocator.alloc(u8, self.words.items.len * 8);
        errdefer self.allocator.free(out);
        for (self.words.items, 0..) |word, i| @memcpy(out[i * 8 ..][0..8], &word);
        return out;
    }

    fn setByteList(self: *Builder, pointer_word: usize, bytes: []const u8, nul_terminate: bool) !void {
        const count = bytes.len + @intFromBool(nul_terminate);
        const words_needed = (count + 7) / 8;
        const start = self.words.items.len;
        try self.appendZeroWords(words_needed);
        self.putWord(pointer_word, listPointer(start - (pointer_word + 1), 2, count));
        for (bytes, 0..) |byte, i| {
            const wi = start + i / 8;
            const shift: u6 = @intCast((i % 8) * 8);
            self.putWord(wi, self.readWord(wi) | (@as(u64, byte) << shift));
        }
    }

    fn appendZeroWords(self: *Builder, count: usize) !void {
        try self.words.appendNTimes(self.allocator, @splat(0), count);
    }

    fn putWord(self: *Builder, index: usize, value: u64) void {
        std.mem.writeInt(u64, &self.words.items[index], value, .little);
    }

    fn readWord(self: *const Builder, index: usize) u64 {
        return std.mem.readInt(u64, &self.words.items[index], .little);
    }
};

pub const Reader = struct {
    segment: []const u8,
    word_count: usize,

    pub fn init(bytes: []const u8) Error!Reader {
        if (bytes.len < 16 or bytes.len % 8 != 0) return error.Truncated;
        if (std.mem.readInt(u32, bytes[0..4], .little) != 0) return error.MultiSegmentUnsupported;
        const count: usize = std.mem.readInt(u32, bytes[4..8], .little);
        if (count == 0 or count * 8 != bytes.len - 8) return error.InvalidSegment;
        return .{ .segment = bytes[8..], .word_count = count };
    }

    pub fn root(self: *const Reader) Error!Struct {
        return try self.readStructPointer(0) orelse error.InvalidPointer;
    }

    pub fn getU8(self: *const Reader, object: Struct, byte_offset: usize) Error!u8 {
        return @truncate(try self.getBits(object, byte_offset * 8, 8));
    }

    pub fn getU16(self: *const Reader, object: Struct, byte_offset: usize) Error!u16 {
        return @truncate(try self.getBits(object, byte_offset * 8, 16));
    }

    pub fn getU32(self: *const Reader, object: Struct, byte_offset: usize) Error!u32 {
        return @truncate(try self.getBits(object, byte_offset * 8, 32));
    }

    pub fn getU64(self: *const Reader, object: Struct, byte_offset: usize) Error!u64 {
        return try self.getBits(object, byte_offset * 8, 64);
    }

    pub fn getBool(self: *const Reader, object: Struct, bit_offset: usize) Error!bool {
        return (try self.getBits(object, bit_offset, 1)) != 0;
    }

    pub fn getBits(self: *const Reader, object: Struct, bit_offset: usize, width: u7) Error!u64 {
        if (bit_offset + width > @as(usize, object.data_words) * 64) return error.OutOfBounds;
        const raw = try self.word(object.start + bit_offset / 64);
        const shift: u6 = @intCast(bit_offset % 64);
        const mask: u64 = @as(u64, std.math.maxInt(u64)) >> @as(u6, @intCast(64 - width));
        return (raw >> shift) & mask;
    }

    pub fn getData(self: *const Reader, object: Struct, pointer_index: u16) Error!?[]const u8 {
        return try self.readByteList(object.start + object.data_words + pointer_index, false);
    }

    pub fn getText(self: *const Reader, object: Struct, pointer_index: u16) Error!?[]const u8 {
        return try self.readByteList(object.start + object.data_words + pointer_index, true);
    }

    pub fn getDataListAlloc(self: *const Reader, allocator: std.mem.Allocator, object: Struct, pointer_index: u16) (Error || std.mem.Allocator.Error)![][]u8 {
        return self.getBytePointerListAlloc(allocator, object, pointer_index, false);
    }

    pub fn getTextListAlloc(self: *const Reader, allocator: std.mem.Allocator, object: Struct, pointer_index: u16) (Error || std.mem.Allocator.Error)![][]u8 {
        return self.getBytePointerListAlloc(allocator, object, pointer_index, true);
    }

    fn getBytePointerListAlloc(self: *const Reader, allocator: std.mem.Allocator, object: Struct, pointer_index: u16, text: bool) (Error || std.mem.Allocator.Error)![][]u8 {
        const ptr_word = object.start + object.data_words + pointer_index;
        const list = try self.readPointerList(ptr_word) orelse return try allocator.alloc([]u8, 0);
        const values = try allocator.alloc([]u8, list.count);
        errdefer allocator.free(values);
        var initialized: usize = 0;
        errdefer for (values[0..initialized]) |value| allocator.free(value);
        for (0..list.count) |i| {
            const value = (try self.readByteList(list.start + i, text)) orelse return error.InvalidPointer;
            values[i] = try allocator.dupe(u8, value);
            initialized += 1;
        }
        return values;
    }

    pub fn freeDataList(allocator: std.mem.Allocator, values: [][]u8) void {
        for (values) |value| allocator.free(value);
        allocator.free(values);
    }

    fn readByteList(self: *const Reader, pointer_word: usize, text: bool) Error!?[]const u8 {
        const raw = try self.word(pointer_word);
        if (raw == 0) return null;
        if (raw & 3 != 2) return error.WrongPointerKind;
        const elem_size = (raw >> 32) & 7;
        if (elem_size != 2) return error.WrongListKind;
        const count: usize = @intCast(raw >> 35);
        const start = try self.listStart(pointer_word, raw);
        const byte_start = start * 8;
        if (byte_start + count > self.word_count * 8) return error.OutOfBounds;
        if (!text) return self.segment[byte_start .. byte_start + count];
        if (count == 0 or self.segment[byte_start + count - 1] != 0) return error.InvalidText;
        return self.segment[byte_start .. byte_start + count - 1];
    }

    const PointerList = struct { start: usize, count: usize };

    fn readPointerList(self: *const Reader, pointer_word: usize) Error!?PointerList {
        const raw = try self.word(pointer_word);
        if (raw == 0) return null;
        if (raw & 3 != 2 or ((raw >> 32) & 7) != 6) return error.WrongListKind;
        const count: usize = @intCast(raw >> 35);
        const start = try self.listStart(pointer_word, raw);
        if (start + count > self.word_count) return error.OutOfBounds;
        return .{ .start = start, .count = count };
    }

    fn readStructPointer(self: *const Reader, pointer_word: usize) Error!?Struct {
        const raw = try self.word(pointer_word);
        if (raw == 0) return null;
        if (raw & 3 != 0) return error.WrongPointerKind;
        const offset = @as(i32, @bitCast(@as(u32, @truncate(raw)))) >> 2;
        if (offset < 0) return error.OutOfBounds;
        const start = pointer_word + 1 + @as(usize, @intCast(offset));
        const data_words: u16 = @truncate(raw >> 32);
        const pointer_words: u16 = @truncate(raw >> 48);
        if (start + data_words + pointer_words > self.word_count) return error.OutOfBounds;
        return .{ .start = start, .data_words = data_words, .pointer_words = pointer_words };
    }

    fn listStart(self: *const Reader, pointer_word: usize, raw: u64) Error!usize {
        _ = self;
        const offset = @as(i32, @bitCast(@as(u32, @truncate(raw)))) >> 2;
        if (offset < 0) return error.OutOfBounds;
        return pointer_word + 1 + @as(usize, @intCast(offset));
    }

    fn word(self: *const Reader, index: usize) Error!u64 {
        if (index >= self.word_count) return error.OutOfBounds;
        return std.mem.readInt(u64, self.segment[index * 8 ..][0..8], .little);
    }
};

fn structPointer(offset_words: usize, data_words: u16, pointer_words: u16) u64 {
    return (@as(u64, @intCast(offset_words)) << 2) |
        (@as(u64, data_words) << 32) |
        (@as(u64, pointer_words) << 48);
}

fn listPointer(offset_words: usize, element_size: u3, count: usize) u64 {
    return (@as(u64, @intCast(offset_words)) << 2) | 2 |
        (@as(u64, element_size) << 32) |
        (@as(u64, @intCast(count)) << 35);
}
