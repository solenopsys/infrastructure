const std = @import("std");
pub const z = @import("z/root.zig");
const Parser = @import("js_parser/parser.zig").Parser;
const js_printer = @import("js_printer/js_printer.zig");
pub const renamer = @import("js_printer/renamer.zig");

/// Parse one source buffer and print the resulting JavaScript AST.
/// This deliberately has no module resolver, runtime, or bundling phase.
pub fn transpile(source_text: []const u8, loader: options.Loader, allocator: std.mem.Allocator) ![]u8 {
    var ast_allocator: ast.ASTMemoryAllocator = undefined;
    var ast_scope = ast_allocator.enter(allocator);
    defer ast_scope.exit();
    const source = logger.Source{ .contents = source_text, .path = fs.Path.init("input") };
    var log = logger.Log{};
    var define = defines.Define{ .identifiers = std.StringHashMap(defines.IdentifierDefine).init(allocator), .dots = std.StringHashMap([]defines.DotDefine).init(allocator), .drop_debugger = false, .allocator = allocator };
    var parser_options = Parser.Options.init(.{}, loader);
    parser_options.features.top_level_await = true;
    var parser = try Parser.init(parser_options, &log, &source, &define, allocator);
    const result = try parser.parse();

    const buffer_writer = js_printer.BufferWriter.init(allocator);
    var writer = js_printer.BufferPrinter.init(buffer_writer);
    const source_symbols = try allocator.alloc(js_parser.Symbol.List, 1);
    source_symbols[0] = result.ast.symbols;
    _ = try js_printer.printAst(
        *js_printer.BufferPrinter,
        &writer,
        result.ast,
        js_parser.Symbol.Map.initList(BabyList(js_parser.Symbol.List).fromOwnedSlice(source_symbols)),
        &source,
        false,
        .{ .allocator = allocator, .transform_only = true },
        false,
    );
    return try allocator.dupe(u8, writer.ctx.getWritten());
}

pub fn main(init: std.process.Init) !void {
    var args = std.process.Args.Iterator.init(init.minimal.args);
    defer args.deinit();
    _ = args.next() orelse return;
    const code = args.next() orelse {
        _ = try transpile("", options.Loader.ts, std.heap.page_allocator);
        return;
    };
    const loader_name = args.next() orelse "sz";
    const output = if (std.mem.eql(u8, loader_name, "sz"))
        try z.transpile(std.heap.page_allocator, code, .sz, .{})
    else if (std.mem.eql(u8, loader_name, "xz"))
        try z.transpile(std.heap.page_allocator, code, .xz, .{})
    else blk: {
        const loader: options.Loader = if (std.mem.eql(u8, loader_name, "tsx")) .tsx else if (std.mem.eql(u8, loader_name, "jsx")) .jsx else if (std.mem.eql(u8, loader_name, "js")) .js else .ts;
        break :blk try transpile(code, loader, std.heap.page_allocator);
    };
    var offset: usize = 0;
    while (offset < output.len) {
        offset += std.os.linux.write(1, output[offset..].ptr, output.len - offset);
    }
}

// Temporary compiler API/type shims.

// Temporary extraction boundary. Only compiler-owned API shims belong here.
pub const default_allocator = std.heap.page_allocator;
pub const options = @import("bundler/options.zig");
pub const defines = @import("bundler/defines.zig");
pub const js_lexer = @import("js_parser/lexer.zig");
pub const js_parser = @import("js_parser/parser.zig");
pub const allow_assert = false;
pub const FeatureFlags = struct {
    pub const tracing = false;
    pub const enable_logs = false;
    pub const allow_json_single_quotes = false;
    pub const is_macro_enabled = false;
    pub const runtime_transpiler_cache = false;
    pub const export_star_redirect = false;
    pub const support_jsxs_in_jsx_transform = false;
    pub const inline_properties_in_transpiler = false;
    pub const same_target_becomes_destructuring = false;
};
pub const Environment = struct { pub const isWasm = false; pub const isWindows = false; pub const isNative = true; pub const allow_assert = false; pub const isDebug = false; pub const enable_asan = false; pub const codegen_embed = false; pub const enableSIMD = false; };
pub const FD = i32;
pub const invalid_fd: FD = -1;
pub const CodePoint = i32;
pub const StringSet = struct { map: std.StringHashMapUnmanaged(void) = .{}, pub fn initComptime() StringSet { return .{}; } };
pub fn StringArrayHashMap(comptime T: type) type { return std.StringHashMap(T); }
pub fn StringArrayHashMapUnmanaged(comptime T: type) type { return std.StringArrayHashMapUnmanaged(T); }
pub fn StringHashMapUnmanaged(comptime T: type) type { return std.StringHashMapUnmanaged(T); }
pub fn StringHashMap(comptime T: type) type { return std.StringHashMap(T); }
pub const StringHashMapContext = struct {
    pub const Prehashed = struct {
        value: u64,
        input: []const u8,
        pub fn hash(key: @This(), _: []const u8) u64 { return key.value; }
        pub fn eql(key: @This(), _: []const u8, other: []const u8) bool { return std.mem.eql(u8, key.input, other); }
    };
    pub fn pre(name: []const u8) Prehashed { return .{ .value = std.hash.Wyhash.hash(0, name), .input = name }; }
    pub fn hash(_: @This(), key: anytype) u64 {
        if (@TypeOf(key) == Prehashed) return key.value;
        return std.hash.Wyhash.hash(0, key);
    }
    pub fn eql(_: @This(), a: anytype, b: anytype) bool {
        const left = if (@TypeOf(a) == Prehashed) a.input else a;
        const right = if (@TypeOf(b) == Prehashed) b.input else b;
        return std.mem.eql(u8, left, right);
    }
};
pub fn ComptimeStringMap(comptime T: type, comptime entries: anytype) type {
    return struct {
        const key_list = blk: {
            var result: [entries.len][]const u8 = undefined;
            for (entries, 0..) |entry, i| result[i] = entry[0];
            break :blk result;
        };
        pub fn keys() []const []const u8 { return &key_list; }
        pub fn get(key: []const u8) ?T {
            inline for (entries) |entry| if (std.mem.eql(u8, key, entry[0])) {
                if (T == void) return {};
                return entry[1];
            };
            return null;
        }
        pub fn has(key: []const u8) bool { return get(key) != null; }
        pub fn getWithEql(key: []const u8, eql: anytype) ?T {
            inline for (entries) |entry| if (eql(key, entry[0])) return entry[1];
            return null;
        }
    };
}
pub fn ComptimeEnumMap(comptime T: type, comptime entries: anytype) type {
    return struct {
        pub fn get(name: []const u8) ?T {
            if (@TypeOf(entries) == @TypeOf(null)) {
                return null;
            } else {
                inline for (entries) |entry| if (std.mem.eql(u8, name, entry[0])) return entry[1];
            }
            return null;
        }
    };
}
pub fn BabyList(comptime T: type) type {
    return struct {
        items: []T = &.{},
        len: usize = 0,
        ptr: [*]T = undefined,
        capacity: usize = 0,
        pointer_stability: std.debug.SafetyLock = .{},
        pub const empty: @This() = .{};
        pub fn slice(list: @This()) []T { return list.items; }
        pub fn at(list: @This(), index: usize) *T { return &list.items[index]; }
        pub fn mut(list: *@This(), index: usize) *T { return &list.items[index]; }
        pub fn last(list: @This()) ?*T { return if (list.items.len == 0) null else &list.items[list.items.len - 1]; }
        pub fn appendAssumeCapacity(list: *@This(), item: T) void { list.items[list.items.len] = item; list.items = list.items.ptr[0 .. list.items.len + 1]; list.len = list.items.len; }
        pub fn shrinkRetainingCapacity(list: *@This(), n: usize) void { list.items = list.items.ptr[0..n]; list.len = n; }
        pub fn expandToCapacity(list: *@This()) void { list.items = list.ptr[0..list.capacity]; list.len = list.items.len; }
        pub fn initCapacity(allocator: std.mem.Allocator, n: usize) !@This() {
            const storage = try allocator.alloc(T, n);
            return .{ .items = storage[0..0], .len = 0, .ptr = storage.ptr, .capacity = n };
        }
        pub fn initOne(allocator: std.mem.Allocator, item: T) !@This() {
            var list = try initCapacity(allocator, 1);
            try list.append(allocator, item);
            return list;
        }
        pub fn fromBorrowedSliceDangerous(items: []T) @This() { return .{ .items = items, .len = items.len, .ptr = items.ptr, .capacity = items.len }; }
        pub fn fromOwnedSlice(items: []T) @This() { return .{ .items = items, .len = items.len, .ptr = items.ptr, .capacity = items.len }; }
        pub fn fromSlice(allocator: std.mem.Allocator, items: []const T) !@This() {
            const owned = try allocator.dupe(T, items);
            return fromOwnedSlice(owned);
        }
        pub fn moveFromList(list: anytype) @This() {
            const items = list.items;
            return fromOwnedSlice(items);
        }
        pub fn moveToListManaged(list: *@This(), allocator: std.mem.Allocator) std.array_list.Managed(T) {
            var result = std.array_list.Managed(T).init(allocator);
            result.items = list.items;
            list.* = .{};
            return result;
        }
        pub fn append(list: *@This(), allocator: std.mem.Allocator, item: T) !void {
            if (list.items.len == list.capacity) {
                const next = if (list.capacity == 0) 8 else list.capacity * 2;
                const old = list.items.ptr[0..list.capacity];
                const grown = try allocator.realloc(old, next);
                list.items = grown[0 .. list.items.len + 1];
                list.capacity = next;
            } else {
                list.items = list.items.ptr[0 .. list.items.len + 1];
            }
            list.items[list.items.len - 1] = item;
            list.len = list.items.len;
            list.ptr = list.items.ptr;
        }
        pub fn appendSlice(list: *@This(), allocator: std.mem.Allocator, values: []const T) !void { for (values) |item| try list.append(allocator, item); }
        pub fn ensureUnusedCapacity(list: *@This(), allocator: std.mem.Allocator, n: usize) !void {
            if (list.capacity - list.items.len >= n) return;
            const next = list.items.len + n;
            const grown = try allocator.realloc(list.items.ptr[0..list.capacity], next);
            list.items = grown[0..list.items.len];
            list.capacity = next;
            list.len = list.items.len;
            list.ptr = list.items.ptr;
        }
        pub fn clearRetainingCapacity(list: *@This()) void { list.items = list.items.ptr[0..0]; list.len = 0; }
        pub fn pop(list: *@This()) ?T { if (list.items.len == 0) return null; const item = list.items[list.items.len - 1]; list.items = list.items[0 .. list.items.len - 1]; list.len = list.items.len; return item; }
        pub fn orderedRemove(list: *@This(), i: usize) T { const item = list.items[i]; std.mem.copyForwards(T, list.items[i .. list.items.len - 1], list.items[i + 1 ..]); list.items = list.items[0 .. list.items.len - 1]; list.len = list.items.len; return item; }
    };
}
pub fn MultiArrayList(comptime T: type) type { return std.MultiArrayList(T); }
pub fn GenericIndex(comptime T: type, comptime _: type) type {
    return struct { value: T = 0, pub const Optional = union(enum) { none, some: usize }; pub fn init(value: T) @This() { return .{ .value = value }; } pub fn get(index: @This()) T { return index.value; } };
}
pub const Runtime = struct { pub const Features = struct { pub const empty_bundler_feature_flags: StringSet = .{}; }; };
pub const perf = struct { pub const Tracer = struct { pub fn end(_: Tracer) void {} }; pub fn trace(_: []const u8) Tracer { return .{}; } };
pub const compat = struct {
    pub fn AutoArrayHashMapManaged(comptime K: type, comptime V: type) type { return std.AutoHashMap(K, V); }
    pub fn GenericWriter(comptime Context: type, comptime ErrorSet: type, comptime writeFn: anytype) type {
        return struct {
            context: Context,
            pub fn writeAll(self: @This(), bytes: []const u8) ErrorSet!void { _ = writeFn(self.context, bytes) catch unreachable; }
        };
    }
};
pub const ArenaAllocator = std.heap.ArenaAllocator;
pub fn HiveArray(comptime T: type, comptime _: usize) type {
    return struct {
        pub const Fallback = struct {
            allocator: std.mem.Allocator,
            pub fn init(allocator: std.mem.Allocator) @This() { return .{ .allocator = allocator }; }
            pub fn get(pool: *@This()) *T { return pool.allocator.create(T) catch @panic("out of memory"); }
            pub fn put(_: *@This(), _: *T) void {}
        };
    };
}
pub const StackCheck = struct { pub fn init() StackCheck { return .{}; } pub fn check(_: *StackCheck) !void {} pub fn isSafeToRecurse(_: *StackCheck) bool { return true; } };
pub const callmod_inline = .auto;
pub const bit_set = struct { pub fn IntegerBitSet(comptime n: usize) type { return std.bit_set.IntegerBitSet(n); } };
pub const meta = struct { pub fn ReturnOf(comptime f: anytype) type { return @typeInfo(@TypeOf(f)).@"fn".return_type.?; } };
pub const BakeSourceProvider = opaque {};
pub const DevServerSourceProvider = opaque {};
pub const transpiler = struct { pub const Transpiler = struct {}; pub const ResolveQueue = struct {}; pub const ResolveResults = struct {}; pub const PluginRunner = struct {}; };
pub fn LinearFifo(comptime T: type, comptime _: enum { Dynamic }) type {
    return struct { items: []T = &.{} };
}
pub const MacroJSCtx = opaque {};
pub const PluginRunner = struct {};
pub const MacroContext = struct {};
pub const FileSystem = struct {};
pub const fs = struct {
    pub const FileSystem = struct {};
    pub const Path = struct {
        text: []const u8 = "",
        name: @This().Name = .{},
        pretty: []const u8 = "",
        namespace: []const u8 = "",
        is_disabled: bool = false,
        pub const Name = struct {
            ext: []const u8 = "", dir: []const u8 = "", filename: []const u8 = "",
            pub fn init(text: []const u8) @This() { return .{ .filename = text }; }
            pub fn nonUniqueNameString(_: @This(), _: std.mem.Allocator) ![]const u8 { return "source"; }
            pub fn fmtIdentifier(self: @This()) fmt.IdentifierFormatter { return fmt.fmtIdentifier(self.filename); }
        };
        pub fn init(text: []const u8) @This() { return .{ .text = text, .pretty = text }; }
        pub fn packageName(_: @This()) ?[]const u8 { return null; }
        pub fn isNodeModule(_: @This()) bool { return false; }
        pub fn isFile(_: @This()) bool { return false; }
        pub fn isMacro(_: @This()) bool { return false; }
    };
};
pub const memory = struct { pub fn deinit(_: anytype) void {} };
pub const Path = fs.Path;
pub const PathName = fs.Path.Name;
pub const Resolver = struct {};
pub const Result = struct {};
pub const GlobalCache = enum { disable };
pub const PackageJSON = struct {};
pub const MacroMap = struct {};
pub const MacroImportReplacementMap = struct {};
pub const DataURL = struct {};
pub const URLFormatter = struct { text: []const u8 = "", pub fn fileURLFromString(value: String) @This() { return .{ .text = value.bytes }; } pub fn format(self: @This(), writer: *std.Io.Writer) !void { try writer.writeAll("file://"); try writer.writeAll(self.text); } };
pub const String = struct { bytes: []const u8 = "", pub fn fromBytes(bytes: []const u8) @This() { return .{ .bytes = bytes }; } pub fn deref(_: @This()) void {} };
pub const Timer = struct { pub fn start() !Timer { return .{}; } };
pub const Loader = struct {};
pub const BundlePackage = enum { none };
pub const Format = enum { esm, cjs, internal_bake_dev, pub fn isESM(format: Format) bool { return format == .esm; } };
pub const WindowsOptions = struct {};
pub const SavedFile = struct {};
pub const ImportRecord = @import("import_record.zig").ImportRecord;
pub const ImportKind = @import("import_record.zig").ImportKind;
pub const PendingResolution = struct { pub const List = struct {}; };
pub const ResolveResults = struct {};
pub const ResolveQueue = struct {};
pub const NodeFallbackModules = struct {};
pub const Router = struct {};
pub const MimeType = struct {};
pub const Output = struct {
    pub const ErrorWriter = struct { pub fn print(_: @This(), comptime _: []const u8, _: anytype) !void {} };
    pub fn scoped(comptime _: anytype, comptime _: anytype) Output { return .{}; }
    pub fn errorWriter() ErrorWriter { return .{}; }
    pub fn panic(_: []const u8, _: anytype) noreturn { @panic("transplit"); }
};
pub const fmt = struct {
    pub const FormatDouble = struct { pub fn dtoa(buf: *[124]u8, value: f64) []const u8 { return std.fmt.bufPrint(buf, "{d}", .{value}) catch ""; } };
    pub const QuotedFormatter = struct { text: []const u8, pub fn format(self: @This(), writer: *std.Io.Writer) !void { try writer.writeAll("'"); try writer.writeAll(self.text); try writer.writeAll("'"); } };
    pub const IdentifierFormatter = struct { text: []const u8, pub fn format(self: @This(), writer: *std.Io.Writer) !void { try writer.writeAll(self.text); } };
    pub fn fmtIdentifier(text: []const u8) IdentifierFormatter { return .{ .text = text }; }
    pub fn quote(text: []const u8) QuotedFormatter { return .{ .text = text }; }
    pub fn truncatedHash32(value: u64) u32 { return @truncate(value); }
};
pub fn hash(bytes: []const u8) u64 { return std.hash.Wyhash.hash(0, bytes); }
pub const base64 = struct {
    pub fn encodeLenFromSize(len: usize) usize { return std.base64.standard.Encoder.calcSize(len); }
    pub fn encode(dest: []u8, src: []const u8) usize { return std.base64.standard.Encoder.encode(dest, src).len; }
};
pub fn writeAnyToHasher(_: anytype, _: anytype) void {}
pub fn copy(comptime T: type, dest: []T, src: []const T) void { std.mem.copyBackwards(T, dest, src); }
pub fn outOfMemory() noreturn { @panic("Out of memory"); }
pub fn unreachablePanic(comptime _: []const u8, _: anytype) noreturn { @panic("unreachable"); }
pub const glob = struct { pub const Match = struct { pub fn matches(_: Match) bool { return false; } }; pub fn match(_: []const u8, _: []const u8) Match { return .{}; } };
pub fn todoPanic(_: anytype, _: []const u8, _: anytype) noreturn { @panic("TODO"); }
pub fn create(allocator: std.mem.Allocator, comptime T: type, value: T) *T { const result = allocator.create(T) catch @panic("out of memory"); result.* = value; return result; }
pub fn reinterpretSlice(comptime T: type, bytes: anytype) []const T { return std.mem.bytesAsSlice(T, std.mem.sliceAsBytes(bytes)); }
pub const ByteList = BabyList(u8);
pub const MutableString = struct {
    list: std.array_list.Managed(u8),
    pub fn initCopy(allocator: std.mem.Allocator, bytes: []const u8) !MutableString {
        var list = std.array_list.Managed(u8).init(allocator);
        try list.appendSlice(bytes);
        return .{ .list = list };
    }
    pub fn initEmpty(allocator: std.mem.Allocator) MutableString { return .{ .list = std.array_list.Managed(u8).init(allocator) }; }
    pub fn appendChar(this: *MutableString, byte: u8) !void { try this.list.append(byte); }
    pub fn appendCharNTimes(this: *MutableString, byte: u8, count: usize) !void { try this.list.appendNTimes(byte, count); }
    pub fn appendSlice(this: *MutableString, bytes: []const u8) !void { try this.list.appendSlice(bytes); }
    pub fn append(this: *MutableString, bytes: anytype) !void {
        const Slice = @TypeOf(bytes);
        if (Slice == []const u8 or Slice == []u8) {
            try this.list.appendSlice(bytes);
        } else if (@typeInfo(Slice) == .pointer and @typeInfo(Slice).pointer.size == .slice and @typeInfo(@typeInfo(Slice).pointer.child) == .int and @typeInfo(@typeInfo(Slice).pointer.child).int.bits == 8) {
            try this.list.appendSlice(bytes);
        } else {
            try this.list.appendSlice(std.mem.sliceAsBytes(bytes));
        }
    }
    pub fn growIfNeeded(this: *MutableString, size: usize) !void { try this.list.ensureTotalCapacity(size); }
    pub fn appendInt(this: *MutableString, value: anytype) !void { try this.list.writer().print("{d}", .{value}); }
    pub fn slice(this: *MutableString) []u8 { return this.list.items; }
    pub fn sliceWithSentinel(this: *MutableString) [:0]u8 { this.list.append(0) catch unreachable; return this.list.items[0 .. this.list.items.len - 1 :0]; }
    pub fn deinit(this: *MutableString) void { this.list.deinit(); }
    pub fn toOwnedSliceLength(this: *MutableString, len: usize) []const u8 { const owned = this.list.toOwnedSlice() catch unreachable; return owned[0..len]; }
};
pub const isPackagePath = false;
pub const targetFromJS = {};
pub const loaderFromJS = {};
pub const default_macro_js_value = {};
pub const toJS = {};
pub const toBlob = {};
pub const ESModule = struct { pub const ConditionsMap = struct {}; };
pub const logger = struct {
    pub const Source = struct {
        contents: []const u8,
        path: fs.Path = .{},
        index: Index = .runtime,
        pub fn fmtIdentifier(source: Source) fmt.IdentifierFormatter { return fmt.fmtIdentifier(source.path.name.filename); }
        pub fn rangeOfString(_: Source, loc: Loc) Range { return .{ .loc = loc, .len = 1 }; }
        pub fn rangeOfOperatorBefore(_: Source, loc: Loc, _: []const u8) Range { return .{ .loc = loc, .len = 1 }; }
        pub fn textForRange(source: Source, range: Range) []const u8 {
            const start = @as(usize, @intCast(@max(range.loc.start, 0)));
            const end = @min(source.contents.len, start + @as(usize, @intCast(@max(range.len, 0))));
            return source.contents[start..end];
        }
    };
    pub const Index = @import("js_parser/ast/base.zig").Index;
    pub const Data = struct { text: []const u8 = "", location: Location = .{} };
    pub const Location = struct {
        file: []const u8 = "",
        offset: usize = 0,
        line: i32 = -1,
        column: i32 = -1,
        pub fn initOrNull(source: anytype, range: Range) Location {
            return .{ .file = source.path.text, .offset = range.loc.toUsize() };
        }
    };
    pub const Msg = struct {};
    pub const Level = enum { silent, @"error", warn, info, debug, verbose };
    pub fn rangeData(_: anytype, _: anytype, _: anytype) Data { return .{}; }
    pub const Range = struct {
        loc: Loc = Loc.Empty,
        len: i32 = 0,
        pub const None: Range = .{};
        pub fn endI(range: Range) usize { return @intCast(@max(range.loc.start + range.len, 0)); }
        pub fn end(range: Range) Loc { return .{ .start = range.loc.start + range.len }; }
        pub fn isEmpty(range: Range) bool { return range.len == 0; }
    };
    pub const Loc = struct {
        start: i32 = -1,
        pub const Empty: Loc = .{ .start = -1 };
        pub fn eql(a: Loc, b: Loc) bool { return a.start == b.start; }
        pub fn toUsize(loc: Loc) usize { return @intCast(@max(loc.start, 0)); }
        pub fn i(loc: Loc) usize { return @intCast(@max(loc.start, 0)); }
        pub fn toNullable(loc: Loc) ?Loc { return if (loc.isEmpty()) null else loc; }
        pub fn isEmpty(loc: Loc) bool { return loc.start < 0; }
    };
    pub fn usize2Loc(value: usize) Loc { return .{ .start = @intCast(value) }; }
    pub const MsgList = struct { allocator: std.mem.Allocator = std.heap.page_allocator };
    pub const Log = struct {
        errors: usize = 0,
        level: Level = .@"error",
        msgs: MsgList = .{},
        pub fn hasErrors(_: *const Log) bool { return false; }
        pub fn addRangeWarning(_: *Log, _: anytype, _: anytype, _: []const u8) !void {}
        pub fn addWarning(_: *Log, _: anytype, _: Loc, _: []const u8) !void {}
        pub fn addErrorFmt(_: *Log, _: anytype, _: Loc, _: std.mem.Allocator, _: []const u8, _: anytype) !void {}
        pub fn addError(_: *Log, _: anytype, _: Loc, _: []const u8) !void {}
        pub fn addRangeError(_: *Log, _: anytype, _: Range, _: []const u8) !void {}
        pub fn addRangeErrorWithNotes(_: *Log, _: anytype, _: Range, _: []const u8, _: anytype) !void {}
        pub fn addRangeErrorFmt(_: *Log, _: anytype, _: Range, _: std.mem.Allocator, _: []const u8, _: anytype) !void {}
        pub fn addRangeErrorFmtWithNote(_: *Log, _: anytype, _: Range, _: std.mem.Allocator, _: []const u8, _: anytype, _: []const u8, _: anytype, _: Range) !void {}
        pub fn addRangeErrorFmtWithNotes(_: *Log, _: anytype, _: Range, _: std.mem.Allocator, _: anytype, _: []const u8, _: anytype) !void {}
        pub fn addDebugFmt(_: *Log, _: anytype, _: Loc, _: std.mem.Allocator, _: []const u8, _: anytype) !void {}
        pub fn print(_: *Log, _: anytype) !void {}
        pub fn addRangeWarningFmt(_: *Log, _: anytype, _: Range, _: std.mem.Allocator, _: []const u8, _: anytype) !void {}
        pub fn addSymbolAlreadyDeclaredError(_: *Log, _: std.mem.Allocator, _: anytype, _: []const u8, _: Loc, _: Loc) !void {}
        pub fn addRangeDebug(_: *Log, _: anytype, _: Range, _: []const u8) !void {}
    };
};
pub const strings = struct {
    pub const CodePoint = i32;
    pub const Encoding = enum { utf8, utf16, latin1, ascii };
    pub const CodepointIterator = struct {
        bytes: []const u8,
        i: usize = 0,
        pub const Cursor = struct { c: i32 = 0, width: u8 = 0, i: u32 = 0 };
        pub fn init(bytes: []const u8) CodepointIterator { return .{ .bytes = bytes }; }
        pub fn next(iterator: CodepointIterator, cursor: *Cursor) bool {
            if (cursor.i >= iterator.bytes.len) return false;
            const n = std.unicode.utf8ByteSequenceLength(iterator.bytes[cursor.i]) catch 1;
            cursor.c = @intCast(std.unicode.utf8Decode(iterator.bytes[cursor.i .. cursor.i + @min(n, iterator.bytes.len - cursor.i)]) catch 0xfffd);
            cursor.width = @intCast(n);
            cursor.i += @intCast(n);
            return true;
        }
    };
    pub const unicode_replacement: i32 = 0xfffd;
    pub fn indexOfAny(haystack: []const u8, needles: []const u8) ?usize {
        for (haystack, 0..) |c, i| if (std.mem.indexOfScalar(u8, needles, c) != null) return i;
        return null;
    }
    pub fn eqlComptime(a: []const u8, comptime b: []const u8) bool { return std.mem.eql(u8, a, b); }
    pub fn eqlLong(a: []const u8, b: []const u8, _: bool) bool { return std.mem.eql(u8, a, b); }
    pub fn countChar(a: []const u8, c: u8) usize { return std.mem.count(u8, a, &.{c}); }
    pub fn containsComptime(a: []const u8, comptime b: []const u8) bool { return std.mem.indexOf(u8, a, b) != null; }
    pub fn eql(a: []const u8, b: []const u8) bool { return std.mem.eql(u8, a, b); }
    pub fn eqlCaseInsensitiveASCIIICheckLength(a: []const u8, b: []const u8) bool { return std.ascii.eqlIgnoreCase(a, b); }
    pub fn sortDesc(values: [][]const u8) void {
        std.mem.sort([]const u8, values, {}, struct {
            fn lessThan(_: void, a: []const u8, b: []const u8) bool { return std.mem.order(u8, a, b) == .gt; }
        }.lessThan);
    }
    pub fn containsNonBmpCodePointOrIsInvalidIdentifier(_: []const u8) bool { return false; }
    pub fn encodeWTF8RuneT(buffer: []u8, comptime _: type, value: anytype) usize {
        const codepoint: u21 = @intCast(value);
        return std.unicode.utf8Encode(codepoint, buffer) catch 0;
    }
    pub fn isAllASCII(a: []const u8) bool { for (a) |c| if (c >= 128) return false; return true; }
    pub fn utf16EqlString(a: []const u16, b: []const u8) bool {
        const converted = std.unicode.utf16LeToUtf8Alloc(std.heap.page_allocator, a) catch return false;
        defer std.heap.page_allocator.free(converted);
        return std.mem.eql(u8, converted, b);
    }
    pub fn copyU16IntoU8(dest: []u8, source: []const u16) void { for (dest, source) |*d, s| d.* = @truncate(s); }
    pub fn indexOfNeedsEscapeForJavaScriptString(text: []const u8, quote: u8) ?usize {
        for (text, 0..) |c, i| if (c == quote or c == '\\' or c < 0x20 or c == '$') return i;
        return null;
    }
    pub fn decodeWTF8RuneT(bytes: *const [4]u8, len: usize, comptime T: type, replacement: T) T {
        return @intCast(std.unicode.utf8Decode(bytes[0..len]) catch @as(u21, @intCast(replacement)));
    }
    pub fn encodeWTF8Rune(buffer: []u8, codepoint: anytype) usize {
        return std.unicode.utf8Encode(@intCast(codepoint), buffer) catch 0;
    }
    pub fn indexOfChar(s: []const u8, c: u8) ?usize { return std.mem.indexOfScalar(u8, s, c); }
    pub fn firstNonASCII16(s: []const u16) ?usize { for (s, 0..) |c, i| if (c > 127) return i; return null; }
    pub fn concat(allocator: std.mem.Allocator, parts: []const []const u8) ![]u8 { return std.mem.concat(allocator, u8, parts); }
    pub fn append(allocator: std.mem.Allocator, a: []const u8, b: []const u8) ![]u8 { return std.mem.concat(allocator, u8, &.{ a, b }); }
    pub fn cat(allocator: std.mem.Allocator, a: []const u8, b: []const u8) ![]u8 { return std.mem.concat(allocator, u8, &.{ a, b }); }
    pub fn concatIfNeeded(allocator: std.mem.Allocator, destination: *[]const u8, parts: []const []const u8, _: anytype) !void { destination.* = try std.mem.concat(allocator, u8, parts); }
    pub fn eqlComptimeIgnoreLen(a: []const u8, comptime b: []const u8) bool { return std.mem.startsWith(u8, a, b); }
    pub fn eqlComptimeUTF16(a: []const u16, comptime b: []const u8) bool {
        const converted = std.unicode.utf16LeToUtf8Alloc(std.heap.page_allocator, a) catch return false;
        defer std.heap.page_allocator.free(converted);
        return std.mem.eql(u8, converted, b);
    }
    pub fn toUTF8Alloc(allocator: std.mem.Allocator, utf16: []const u16) OOM![]u8 { return std.unicode.utf16LeToUtf8Alloc(allocator, utf16) catch error.OutOfMemory; }
    pub fn indexEqualAny(values: anytype, value: []const u8) ?usize {
        for (values, 0..) |item, i| if (std.mem.eql(u8, item, value)) return i;
        return null;
    }
    pub fn hasPrefixComptime(a: []const u8, comptime b: []const u8) bool { return std.mem.startsWith(u8, a, b); }
    pub fn startsWith(a: []const u8, b: []const u8) bool { return std.mem.startsWith(u8, a, b); }
    pub fn toUTF8AllocWithType(allocator: std.mem.Allocator, utf16: []const u16) ![]u8 { return std.unicode.utf16LeToUtf8Alloc(allocator, utf16); }
    pub fn toUTF8AllocWithTypeWithoutInvalidSurrogatePairs(allocator: std.mem.Allocator, utf16: []const u16) ![]u8 { return std.unicode.utf16LeToUtf8Alloc(allocator, utf16); }
    pub fn toUTF16AllocForReal(allocator: std.mem.Allocator, utf8: []const u8, _: bool, _: bool) ![]u16 { return std.unicode.utf8ToUtf16LeAlloc(allocator, utf8); }
    pub fn indexOfSpaceOrNewlineOrNonASCII(bytes: []const u8, from: usize) ?usize {
        for (bytes[from..], from..) |c, i| if (c <= 32 or c >= 127) return i;
        return null;
    }
    pub fn hasPrefixWithWordBoundary(haystack: []const u8, needle: []const u8) bool {
        if (!std.mem.startsWith(u8, haystack, needle)) return false;
        return haystack.len == needle.len or !std.ascii.isAlphanumeric(haystack[needle.len]) and haystack[needle.len] != '_';
    }
    pub fn wtf8ByteSequenceLengthWithInvalid(byte: u8) usize {
        return std.unicode.utf8ByteSequenceLength(byte) catch 1;
    }
    pub fn decodeWTF8RuneTMultibyte(bytes: [*]const u8, len: u3, comptime T: type, replacement: T) T {
        return @intCast(std.unicode.utf8Decode(bytes[0..len]) catch @as(u21, @intCast(replacement)));
    }
};
pub const highway = struct {
    pub fn indexOfNewlineOrNonASCIIOrHashOrAt(_: []const u8) ?usize { return null; }
    pub fn indexOfInterestingCharacterInStringLiteral(text: []const u8, quote: u8) ?usize {
        for (text, 0..) |c, i| if (c == quote or c == '\\' or c < 0x20 or c >= 0x7f) return i;
        return null;
    }
};
pub const schema = struct { pub const api = struct { pub const TransformOptions = struct {}; pub const BunInstall = struct {}; pub const JsxRuntime = enum { classic, automatic }; pub const DotEnvBehavior = enum { disable }; pub const CssInJsBehavior = enum { facade, other }; }; };
pub const ast = @import("js_parser/js_parser.zig");
pub const SourceMap = struct {
    pub const SourceMapState = @import("sourcemap/sourcemap.zig").SourceMapState;
    pub const Chunk = @import("sourcemap/Chunk.zig");
    pub const LineOffsetTable = @import("sourcemap/LineOffsetTable.zig");
};
pub const cpp = struct { pub fn JSC__jsToNumber(_: anytype, _: anytype) f64 { return 0; } };
pub const jsc = struct { pub const URL = URLFormatter; pub const MAX_SAFE_INTEGER: f64 = 9007199254740991; pub const MIN_SAFE_INTEGER: f64 = -9007199254740991; pub const RuntimeTranspilerCache = struct { input_hash: ?u64 = null, pub fn put(_: *@This(), _: []const u8, _: []const u8, _: []const u8) void {} }; pub const math = struct { pub fn pow(a: f64, b: f64) f64 { return std.math.pow(f64, a, b); } }; };
pub const crash_handler = struct { pub var current_action: union(enum) { none, parse: []const u8, visit: []const u8 } = .none; };

pub const OOM = error{OutOfMemory};
pub fn handleOom(value: anytype) switch (@typeInfo(@TypeOf(value))) {
    .error_union => |u| u.payload,
    .error_set => noreturn,
    else => @TypeOf(value),
} {
    return switch (@typeInfo(@TypeOf(value))) {
        .error_union => value catch unreachable,
        .error_set => @panic("unexpected allocation failure"),
        else => value,
    };
}
pub fn parseDouble(text: []const u8) !f64 { return std.fmt.parseFloat(f64, text); }
pub fn assert(_: bool) void {}
pub fn assertf(_: bool, _: []const u8, _: anytype) void {}
pub fn assert_eql(_: anytype, _: anytype) void {}
pub fn debugAssert(_: bool) void {}
pub fn DebugOnlyDisabler(comptime _: type) type { return struct { pub fn disable(_: *@This()) void {} pub fn enable(_: *@This()) void {} pub fn assert() void {} }; }
pub fn throwStackOverflow() !void { return error.StackOverflow; }
