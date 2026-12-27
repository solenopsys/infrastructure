const std = @import("std");
const za = @import("zarchive");

const Role = enum(u8) {
    guest = 0,
    member = 1,
    admin = 2,
};

const Contact = union(enum) {
    none: void,
    email: []const u8,
    phone: u64,
};

const Tag = struct {
    key: []const u8,
    value: []const u8,
};

const User = struct {
    id: u64,
    active: bool,
    score: f64,
    role: Role,
    name: []const u8,
    scores: []const u32,
    tags: []const Tag,
    nickname: ?[]const u8,
    contact: Contact,
    fixed: [3]u16,

    pub const schema = .{
        .version = 1,
        .fields = .{
            .id = .{ .ordinal = 0 },
            .name = .{ .ordinal = 1 },
            .active = .{ .ordinal = 2 },
            .score = .{ .ordinal = 3 },
            .role = .{ .ordinal = 4 },
            .scores = .{ .ordinal = 5 },
            .tags = .{ .ordinal = 6 },
            .nickname = .{ .ordinal = 7 },
            .contact = .{ .ordinal = 8 },
            .fixed = .{ .ordinal = 9 },
        },
    };
};

test "primitives and strings zero-copy" {
    const allocator = std.testing.allocator;

    const scores = [_]u32{ 10, 20, 30, 40 };
    const tags = [_]Tag{
        .{ .key = "env", .value = "prod" },
        .{ .key = "team", .value = "core" },
    };

    const user = User{
        .id = 0x1234_5678_9abc_def0,
        .active = true,
        .score = 98.75,
        .role = .admin,
        .name = "Alice",
        .scores = &scores,
        .tags = &tags,
        .nickname = "ali",
        .contact = .{ .email = "alice@example.com" },
        .fixed = .{ 7, 14, 21 },
    };

    var buf = try za.serialize(User, allocator, user);
    defer buf.deinit();

    // Validate and zero-copy access
    const archived = try za.access(User, buf.bytes());

    try std.testing.expectEqual(@as(u64, 0x1234_5678_9abc_def0), archived.id.get());
    try std.testing.expectEqual(true, archived.active.get());
    try std.testing.expectApproxEqAbs(@as(f64, 98.75), archived.score.get(), 1e-12);
    try std.testing.expectEqual(Role.admin, try archived.role.get());
    try std.testing.expectEqualStrings("Alice", archived.name.str());

    const arch_scores = archived.scores.slice();
    try std.testing.expectEqual(@as(usize, 4), arch_scores.len);
    try std.testing.expectEqual(@as(u32, 10), arch_scores[0].get());
    try std.testing.expectEqual(@as(u32, 40), arch_scores[3].get());

    const arch_tags = archived.tags.slice();
    try std.testing.expectEqual(@as(usize, 2), arch_tags.len);
    try std.testing.expectEqualStrings("env", arch_tags[0].key.str());
    try std.testing.expectEqualStrings("prod", arch_tags[0].value.str());
    try std.testing.expectEqualStrings("team", arch_tags[1].key.str());
    try std.testing.expectEqualStrings("core", arch_tags[1].value.str());

    const nick = archived.nickname.get().?;
    try std.testing.expectEqualStrings("ali", nick.str());

    try std.testing.expectEqual(std.meta.Tag(Contact).email, archived.contact.activeTag());
    try std.testing.expectEqualStrings("alice@example.com", archived.contact.as(.email).?.str());
    try std.testing.expect(archived.contact.as(.phone) == null);

    try std.testing.expectEqual(@as(u16, 7), archived.fixed[0].get());
    try std.testing.expectEqual(@as(u16, 14), archived.fixed[1].get());
    try std.testing.expectEqual(@as(u16, 21), archived.fixed[2].get());
}

test "buffer relocation preserves all relative pointers" {
    const allocator = std.testing.allocator;

    const tags = [_]Tag{.{ .key = "k", .value = "v" }};
    const user = User{
        .id = 42,
        .active = false,
        .score = -1.5,
        .role = .member,
        .name = "Relocatable Bob",
        .scores = &.{ 1, 2, 3 },
        .tags = &tags,
        .nickname = null,
        .contact = .{ .phone = 555_1234 },
        .fixed = .{ 1, 2, 3 },
    };

    var buf1 = try za.serialize(User, allocator, user);
    defer buf1.deinit();

    // Copy raw bytes into a completely separate 16-byte aligned allocation
    const raw_copy = try allocator.alignedAlloc(u8, .@"16", buf1.bytes().len);
    defer allocator.free(raw_copy);
    @memcpy(raw_copy, buf1.bytes());

    // Zero out original buffer to prove no pointers dangle back into buf1
    @memset(buf1.bytesMut(), 0xAA);

    const archived = try za.access(User, raw_copy);
    try std.testing.expectEqual(@as(u64, 42), archived.id.get());
    try std.testing.expectEqualStrings("Relocatable Bob", archived.name.str());
    try std.testing.expect(archived.nickname.get() == null);
    try std.testing.expectEqual(@as(u64, 555_1234), archived.contact.as(.phone).?.get());
    try std.testing.expectEqualStrings("v", archived.tags.at(0).value.str());
}

test "box pointer and recursive-like nested structures" {
    const allocator = std.testing.allocator;

    const Leaf = struct {
        label: []const u8,
        weight: i32,
    };
    const Wrapper = struct {
        primary: *const Leaf,
        secondary: ?*const Leaf,
    };

    const leaf1 = Leaf{ .label = "root-leaf", .weight = -99 };
    const leaf2 = Leaf{ .label = "aux-leaf", .weight = 123 };
    const w = Wrapper{
        .primary = &leaf1,
        .secondary = &leaf2,
    };

    var buf = try za.serialize(Wrapper, allocator, w);
    defer buf.deinit();

    const arch_w = try za.access(Wrapper, buf.bytes());
    try std.testing.expectEqualStrings("root-leaf", arch_w.primary.get().label.str());
    try std.testing.expectEqual(@as(i32, -99), arch_w.primary.get().weight.get());
    try std.testing.expectEqualStrings("aux-leaf", arch_w.secondary.get().?.get().label.str());
    try std.testing.expectEqual(@as(i32, 123), arch_w.secondary.get().?.get().weight.get());
}

test "round-trip full deserialization" {
    const allocator = std.testing.allocator;

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const tags = [_]Tag{.{ .key = "lang", .value = "zig" }};
    const orig = User{
        .id = 777,
        .active = true,
        .score = 3.14,
        .role = .guest,
        .name = "Charlie",
        .scores = &.{ 100, 200 },
        .tags = &tags,
        .nickname = "chuck",
        .contact = .none,
        .fixed = .{ 10, 20, 30 },
    };

    var buf = try za.serialize(User, allocator, orig);
    defer buf.deinit();

    const archived = try za.access(User, buf.bytes());
    const decoded = try za.deserialize(User, arena.allocator(), archived);

    try std.testing.expectEqual(orig.id, decoded.id);
    try std.testing.expectEqual(orig.active, decoded.active);
    try std.testing.expectApproxEqAbs(orig.score, decoded.score, 1e-12);
    try std.testing.expectEqual(orig.role, decoded.role);
    try std.testing.expectEqualStrings(orig.name, decoded.name);
    try std.testing.expectEqualSlices(u32, orig.scores, decoded.scores);
    try std.testing.expectEqualStrings("zig", decoded.tags[0].value);
    try std.testing.expectEqualStrings("chuck", decoded.nickname.?);
    try std.testing.expectEqual(std.meta.Tag(Contact).none, std.meta.activeTag(decoded.contact));
    try std.testing.expectEqual(orig.fixed, decoded.fixed);
}

test "schema ordinal ordering produces identical layout regardless of declaration order" {
    const StructA = struct {
        name: []const u8,
        id: u64,

        pub const schema = .{
            .version = 1,
            .fields = .{
                .id = .{ .ordinal = 0 },
                .name = .{ .ordinal = 1 },
            },
        };
    };

    const StructB = struct {
        id: u64,
        name: []const u8,

        pub const schema = .{
            .version = 1,
            .fields = .{
                .id = .{ .ordinal = 0 },
                .name = .{ .ordinal = 1 },
            },
        };
    };

    try std.testing.expectEqual(za.schemaHash(StructA), za.schemaHash(StructB));
    try std.testing.expectEqual(@offsetOf(za.Archived(StructA), "id"), @offsetOf(za.Archived(StructB), "id"));
    try std.testing.expectEqual(@offsetOf(za.Archived(StructA), "name"), @offsetOf(za.Archived(StructB), "name"));

    const allocator = std.testing.allocator;
    var buf = try za.serializeWithHeader(StructA, allocator, .{ .id = 99, .name = "SchemaMatch" });
    defer buf.deinit();

    // Read bytes written as StructA using StructB!
    const arch_b = try za.accessWithHeader(StructB, buf.bytes());
    try std.testing.expectEqual(@as(u64, 99), arch_b.id.get());
    try std.testing.expectEqualStrings("SchemaMatch", arch_b.name.str());
}

test "header rejects mismatched schema or corrupted magic" {
    const allocator = std.testing.allocator;

    const V1 = struct {
        id: u64,
        pub const schema = .{ .version = 1 };
    };
    const V2 = struct {
        id: u64,
        pub const schema = .{ .version = 2 };
    };

    var buf = try za.serializeWithHeader(V1, allocator, .{ .id = 1 });
    defer buf.deinit();

    try std.testing.expectError(error.SchemaMismatch, za.accessWithHeader(V2, buf.bytes()));

    buf.bytesMut()[0] = 'X';
    try std.testing.expectError(error.InvalidHeader, za.accessWithHeader(V1, buf.bytes()));
}

test "validator catches corrupted bool, enum, option, and out-of-bounds RelPtr" {
    const allocator = std.testing.allocator;

    // 1. Corrupted bool
    {
        var buf = try za.serialize(bool, allocator, true);
        defer buf.deinit();
        buf.bytesMut()[0] = 2;
        try std.testing.expectError(error.InvalidBool, za.access(bool, buf.bytes()));
    }

    // 2. Corrupted enum
    {
        var buf = try za.serialize(Role, allocator, .admin);
        defer buf.deinit();
        buf.bytesMut()[0] = 99;
        try std.testing.expectError(error.InvalidEnumTag, za.access(Role, buf.bytes()));
    }

    // 3. Corrupted RelPtr offset pointing out of bounds
    {
        const Doc = struct { text: []const u8 };
        var buf = try za.serialize(Doc, allocator, .{ .text = "hello" });
        defer buf.deinit();

        const root_pos = buf.bytes().len - @sizeOf(za.Archived(Doc));
        const bad_off = za.Le(i32).from(999999);
        @memcpy(buf.bytesMut()[root_pos .. root_pos + 4], std.mem.asBytes(&bad_off));

        try std.testing.expectError(error.OutOfBounds, za.access(Doc, buf.bytes()));
    }

    // 4. Truncated buffer
    {
        const tiny = [_]u8{ 0, 1 };
        try std.testing.expectError(error.BufferTooSmall, za.access(u64, &tiny));
    }
}

test "empty slices, nested slices of strings, and auto-sized enum" {
    const allocator = std.testing.allocator;

    const Color = enum { red, green, blue };
    const Matrix = struct {
        color: Color,
        empty_str: []const u8,
        empty_nums: []const u32,
        lines: []const []const u8,
    };

    const lines = [_][]const u8{ "first", "", "third" };
    var buf = try za.serialize(Matrix, allocator, .{
        .color = .green,
        .empty_str = "",
        .empty_nums = &.{},
        .lines = &lines,
    });
    defer buf.deinit();

    const m = try za.access(Matrix, buf.bytes());
    try std.testing.expectEqual(Color.green, try m.color.get());
    try std.testing.expectEqualStrings("", m.empty_str.str());
    try std.testing.expect(m.empty_nums.isEmpty());
    try std.testing.expectEqual(@as(usize, 3), m.lines.lenNative());
    try std.testing.expectEqualStrings("first", m.lines.at(0).str());
    try std.testing.expectEqualStrings("", m.lines.at(1).str());
    try std.testing.expectEqualStrings("third", m.lines.at(2).str());

    // Verify accessUnchecked matches access
    const unchecked = za.accessUnchecked(Matrix, buf.bytes());
    try std.testing.expectEqualStrings("third", unchecked.lines.at(2).str());
}

test "ArchivedString SSO inline vs out-of-line and UTF-8 validation" {
    const allocator = std.testing.allocator;

    const Strings = struct {
        empty: za.String,
        short7: za.String,
        long8: za.String,
        utf8_ru: za.String,
    };

    var buf = try za.serialize(Strings, allocator, .{
        .empty = za.String.from(""),
        .short7 = za.String.from("1234567"),
        .long8 = za.String.from("12345678_long_string"),
        .utf8_ru = za.String.from("Привет, мир!"),
    });
    defer buf.deinit();

    const s = try za.access(Strings, buf.bytes());
    try std.testing.expect(s.empty.isInline());
    try std.testing.expectEqualStrings("", s.empty.str());

    try std.testing.expect(s.short7.isInline());
    try std.testing.expectEqualStrings("1234567", s.short7.str());
    try std.testing.expectEqual(@as(usize, 7), s.short7.len());

    try std.testing.expect(!s.long8.isInline());
    try std.testing.expectEqualStrings("12345678_long_string", s.long8.str());

    try std.testing.expect(!s.utf8_ru.isInline());
    try std.testing.expectEqualStrings("Привет, мир!", s.utf8_ru.str());

    // Invalid UTF-8 rejected during serialization
    const bad_bytes = [_]u8{ 0xFF, 0xFE, 0xFD };
    try std.testing.expectError(error.InvalidUtf8, za.serialize(za.String, allocator, za.String.from(&bad_bytes)));

    // Corrupted UTF-8 in archived buffer rejected during validation
    {
        var sbuf = try za.serialize(za.String, allocator, za.String.from("abc"));
        defer sbuf.deinit();
        sbuf.bytesMut()[0] = 0xFF;
        try std.testing.expectError(error.InvalidUtf8, za.access(za.String, sbuf.bytes()));
    }
}

test "ArchivedHashMap O(1) lookup, deduplication, iteration, and relocation" {
    const allocator = std.testing.allocator;

    const ScoreMap = za.HashMap(za.String, u64);
    const entries = [_]ScoreMap.KV{
        .{ .key = za.String.from("alice"), .value = 100 },
        .{ .key = za.String.from("bob"), .value = 200 },
        .{ .key = za.String.from("charlie_long_name"), .value = 300 },
        .{ .key = za.String.from("bob"), .value = 250 }, // overwrite duplicate
    };

    var buf = try za.serialize(ScoreMap, allocator, ScoreMap.fromSlice(&entries));
    defer buf.deinit();

    // Relocate buffer to verify all internal RelPtrs stay valid
    const relocated = try allocator.alignedAlloc(u8, .@"16", buf.bytes().len);
    defer allocator.free(relocated);
    @memcpy(relocated, buf.bytes());
    @memset(buf.bytesMut(), 0xCC);

    const map = try za.access(ScoreMap, relocated);
    try std.testing.expectEqual(@as(usize, 3), map.count());
    try std.testing.expectEqual(@as(u64, 100), map.get("alice").?.get());
    try std.testing.expectEqual(@as(u64, 250), map.get("bob").?.get());
    try std.testing.expectEqual(@as(u64, 300), map.get(za.String.from("charlie_long_name")).?.get());
    try std.testing.expect(map.get("missing") == null);
    try std.testing.expect(map.contains("alice"));
    try std.testing.expect(!map.contains("ghost"));

    var sum: u64 = 0;
    var visited: usize = 0;
    var it = map.iterator();
    while (it.next()) |e| {
        sum += e.value.get();
        visited += 1;
    }
    try std.testing.expectEqual(@as(usize, 3), visited);
    try std.testing.expectEqual(@as(u64, 650), sum);
}

test "ArchivedOrderedMap (BTreeMap) sorted lookup, range queries, and nested maps" {
    const allocator = std.testing.allocator;

    const InnerMap = za.OrderedMap(u32, za.String);
    const OuterMap = za.HashMap(za.String, InnerMap);

    const inner_a = [_]InnerMap.KV{
        .{ .key = 30, .value = za.String.from("thirty") },
        .{ .key = 10, .value = za.String.from("ten") },
        .{ .key = 20, .value = za.String.from("twenty_long") },
        .{ .key = 40, .value = za.String.from("forty") },
    };
    const inner_b = [_]InnerMap.KV{};

    const outer = [_]OuterMap.KV{
        .{ .key = za.String.from("group_a"), .value = InnerMap.fromSlice(&inner_a) },
        .{ .key = za.String.from("empty"), .value = InnerMap.fromSlice(&inner_b) },
    };

    var buf = try za.serialize(OuterMap, allocator, OuterMap.fromSlice(&outer));
    defer buf.deinit();

    const arch_outer = try za.access(OuterMap, buf.bytes());
    const grp = arch_outer.get("group_a").?;
    try std.testing.expectEqual(@as(usize, 4), grp.count());
    try std.testing.expectEqual(@as(u32, 10), grp.min().?.key.get());
    try std.testing.expectEqual(@as(u32, 40), grp.max().?.key.get());
    try std.testing.expectEqualStrings("twenty_long", grp.get(@as(u32, 20)).?.str());
    try std.testing.expect(grp.get(@as(u32, 25)) == null);

    // Zero-copy inclusive range [15, 35] -> {20, 30}
    const r = grp.range(@as(u32, 15), @as(u32, 35));
    try std.testing.expectEqual(@as(usize, 2), r.len);
    try std.testing.expectEqual(@as(u32, 20), r[0].key.get());
    try std.testing.expectEqual(@as(u32, 30), r[1].key.get());
    try std.testing.expectEqualStrings("thirty", r[1].value.str());

    const empty_grp = arch_outer.get("empty").?;
    try std.testing.expect(empty_grp.isEmpty());
    try std.testing.expect(empty_grp.min() == null);

    // Full round-trip deserialization of nested maps + SSO strings
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const decoded = try za.deserialize(OuterMap, arena.allocator(), arch_outer);
    try std.testing.expectEqual(@as(usize, 2), decoded.entries.len);
}
