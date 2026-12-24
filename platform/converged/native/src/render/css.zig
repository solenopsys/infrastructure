const std = @import("std");
const dom = @import("dom.zig");

pub const Display = enum(u8) { block, flex, none };
pub const FlexDirection = enum(u8) { row, column };
pub const JustifyContent = enum(u8) { flex_start, center, flex_end, space_between };
pub const AlignItems = enum(u8) { stretch, flex_start, center, flex_end };
pub const Position = enum(u8) { relative, absolute };
pub const Overflow = enum(u8) { visible, hidden, auto, scroll };

pub const Length = union(enum) {
    auto,
    px: i32,
    percent: i32, // 0..100
};

pub const Edges = struct {
    top: i32 = 0,
    right: i32 = 0,
    bottom: i32 = 0,
    left: i32 = 0,

    pub fn all(v: i32) Edges {
        return .{ .top = v, .right = v, .bottom = v, .left = v };
    }
};

/// RGBA8888 packed as 0xRRGGBBAA.
pub const Color = packed struct(u32) {
    a: u8 = 0,
    b: u8 = 0,
    g: u8 = 0,
    r: u8 = 0,

    pub const transparent: Color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const white: Color = .{ .r = 255, .g = 255, .b = 255, .a = 255 };
    pub const black: Color = .{ .r = 0, .g = 0, .b = 0, .a = 255 };

    pub fn rgba(r: u8, g: u8, b: u8, a: u8) Color {
        return .{ .r = r, .g = g, .b = b, .a = a };
    }
};

pub const ComputedStyle = struct {
    display: Display = .block,
    flex_direction: FlexDirection = .row,
    justify_content: JustifyContent = .flex_start,
    align_items: AlignItems = .stretch,
    flex_grow: u16 = 0,
    gap: i32 = 0,
    position: Position = .relative,
    top: Length = .auto,
    left: Length = .auto,
    width: Length = .auto,
    height: Length = .auto,
    padding: Edges = .{},
    margin: Edges = .{},
    background: Color = Color.transparent,
    color: Color = Color.white,
    border_width: i32 = 0,
    border_color: Color = Color.transparent,
    border_radius: i32 = 0,
    font_scale: u8 = 1, // 1 = 8x16, 2 = 16x32
    overflow: Overflow = .visible,
    opacity: u8 = 255,
};

pub const SelectorPart = struct {
    tag: ?dom.Tag = null,
    id: []const u8 = "",
    class: []const u8 = "",
    hover: bool = false,
    active: bool = false,
    disabled: bool = false,

    pub fn specificity(self: SelectorPart) u32 {
        var s: u32 = 0;
        if (self.id.len > 0) s += 100;
        if (self.class.len > 0) s += 10;
        if (self.hover or self.active or self.disabled) s += 10;
        if (self.tag != null) s += 1;
        return s;
    }

    pub fn matches(self: SelectorPart, node: *const dom.DomNode) bool {
        if (self.tag) |t| if (node.tag != t) return false;
        if (self.id.len > 0 and !std.mem.eql(u8, node.id_attr, self.id)) return false;
        if (self.class.len > 0 and !node.hasClass(self.class)) return false;
        if (self.hover and !node.pseudo.hover) return false;
        if (self.active and !node.pseudo.active) return false;
        if (self.disabled and !node.pseudo.disabled) return false;
        return true;
    }
};

pub const Rule = struct {
    parent_sel: ?SelectorPart = null, // supports `.parent > .child`
    sel: SelectorPart,
    declarations: []const u8,
    order: u32,

    pub fn specificity(self: Rule) u32 {
        return self.sel.specificity() + if (self.parent_sel) |p| p.specificity() else 0;
    }
};

pub const Stylesheet = struct {
    allocator: std.mem.Allocator,
    source: []u8 = &.{},
    rules: std.ArrayList(Rule) = .empty,
    vars: std.StringHashMapUnmanaged([]const u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) Stylesheet {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Stylesheet) void {
        self.rules.deinit(self.allocator);
        self.vars.deinit(self.allocator);
        if (self.source.len > 0) self.allocator.free(self.source);
    }

    pub fn parse(self: *Stylesheet, css_text: []const u8) !void {
        if (self.source.len > 0) self.allocator.free(self.source);
        self.rules.clearRetainingCapacity();
        self.vars.clearRetainingCapacity();
        self.source = try self.allocator.dupe(u8, css_text);

        var i: usize = 0;
        var order: u32 = 0;
        while (i < self.source.len) {
            i = skipWsAndComments(self.source, i);
            if (i >= self.source.len) break;

            const sel_start = i;
            while (i < self.source.len and self.source[i] != '{') : (i += 1) {}
            if (i >= self.source.len) break;
            const sel_str = std.mem.trim(u8, self.source[sel_start..i], " \t\r\n");
            i += 1; // '{'

            const decl_start = i;
            while (i < self.source.len and self.source[i] != '}') : (i += 1) {}
            const decl_str = std.mem.trim(u8, self.source[decl_start..i], " \t\r\n");
            if (i < self.source.len) i += 1; // '}'

            if (sel_str.len == 0) continue;

            // Extract CSS custom properties (`--token: value;`).
            var vit = std.mem.tokenizeScalar(u8, decl_str, ';');
            while (vit.next()) |item| {
                const colon = std.mem.indexOfScalar(u8, item, ':') orelse continue;
                const prop = std.mem.trim(u8, item[0..colon], " \t\r\n");
                if (std.mem.startsWith(u8, prop, "--")) {
                    const val = std.mem.trim(u8, item[colon + 1 ..], " \t\r\n");
                    try self.vars.put(self.allocator, prop, val);
                }
            }

            // Support child combinator `parent > child` or single selector.
            if (std.mem.indexOfScalar(u8, sel_str, '>')) |gt| {
                const p_str = std.mem.trim(u8, sel_str[0..gt], " \t\r\n");
                const c_str = std.mem.trim(u8, sel_str[gt + 1 ..], " \t\r\n");
                try self.rules.append(self.allocator, .{
                    .parent_sel = parseSelectorPart(p_str),
                    .sel = parseSelectorPart(c_str),
                    .declarations = decl_str,
                    .order = order,
                });
            } else {
                try self.rules.append(self.allocator, .{
                    .sel = parseSelectorPart(sel_str),
                    .declarations = decl_str,
                    .order = order,
                });
            }
            order += 1;
        }
    }

    pub fn computeAll(
        self: *const Stylesheet,
        allocator: std.mem.Allocator,
        tree: *const dom.DomTree,
    ) ![]ComputedStyle {
        const styles = try allocator.alloc(ComputedStyle, tree.nodes.items.len);
        for (tree.nodes.items, 0..) |*n, i| {
            styles[i] = self.computeForNode(tree, @enumFromInt(i), n);
        }
        return styles;
    }

    fn computeForNode(self: *const Stylesheet, tree: *const dom.DomTree, _: dom.NodeId, node: *const dom.DomNode) ComputedStyle {
        var style = ComputedStyle{};
        // Inherit text color and font_scale from parent.
        if (!node.parent.isNone()) {
            // Simple defaults for tags.
        }
        if (node.tag == .h1) style.font_scale = 2;

        // Collect matching rules and sort by (specificity, order).
        var matched: [32]Rule = undefined;
        var m_count: usize = 0;

        for (self.rules.items) |rule| {
            if (!rule.sel.matches(node)) continue;
            if (rule.parent_sel) |ps| {
                if (node.parent.isNone()) continue;
                if (!ps.matches(tree.nodeConst(node.parent))) continue;
            }
            if (m_count < matched.len) {
                matched[m_count] = rule;
                m_count += 1;
            }
        }

        std.mem.sort(Rule, matched[0..m_count], {}, struct {
            fn lessThan(_: void, a: Rule, b: Rule) bool {
                const sa = a.specificity();
                const sb = b.specificity();
                if (sa != sb) return sa < sb;
                return a.order < b.order;
            }
        }.lessThan);

        for (matched[0..m_count]) |r| {
            applyDeclarations(&style, r.declarations, &self.vars);
        }
        // Inline styles have highest specificity.
        if (node.inline_style.len > 0) {
            applyDeclarations(&style, node.inline_style, &self.vars);
        }
        return style;
    }
};

fn skipWsAndComments(s: []const u8, start: usize) usize {
    var i = start;
    while (i < s.len) {
        if (s[i] == ' ' or s[i] == '\t' or s[i] == '\r' or s[i] == '\n') {
            i += 1;
        } else if (i + 1 < s.len and s[i] == '/' and s[i + 1] == '*') {
            i += 2;
            while (i + 1 < s.len and !(s[i] == '*' and s[i + 1] == '/')) : (i += 1) {}
            if (i + 1 < s.len) i += 2;
        } else {
            break;
        }
    }
    return i;
}

fn parseSelectorPart(raw: []const u8) SelectorPart {
    var part = SelectorPart{};
    var s = raw;

    // Strip pseudo-class `:hover`, `:active`, `:disabled`.
    if (std.mem.indexOfScalar(u8, s, ':')) |colon| {
        const pseudo = s[colon + 1 ..];
        if (std.mem.eql(u8, pseudo, "hover")) part.hover = true;
        if (std.mem.eql(u8, pseudo, "active")) part.active = true;
        if (std.mem.eql(u8, pseudo, "disabled")) part.disabled = true;
        s = s[0..colon];
    }

    if (s.len == 0) return part;
    if (s[0] == '#') {
        part.id = s[1..];
    } else if (s[0] == '.') {
        part.class = s[1..];
    } else {
        part.tag = dom.Tag.fromName(s);
    }
    return part;
}

pub fn applyDeclarations(style: *ComputedStyle, decls: []const u8, vars: ?*const std.StringHashMapUnmanaged([]const u8)) void {
    var it = std.mem.tokenizeScalar(u8, decls, ';');
    while (it.next()) |item| {
        const colon = std.mem.indexOfScalar(u8, item, ':') orelse continue;
        const prop = std.mem.trim(u8, item[0..colon], " \t\r\n");
        if (std.mem.startsWith(u8, prop, "--")) continue;
        var val = std.mem.trim(u8, item[colon + 1 ..], " \t\r\n");

        // Resolve `var(--name)` if present.
        if (std.mem.startsWith(u8, val, "var(") and std.mem.endsWith(u8, val, ")")) {
            const var_name = std.mem.trim(u8, val[4 .. val.len - 1], " \t");
            if (vars) |vmap| {
                if (vmap.get(var_name)) |resolved| val = resolved;
            }
        }

        if (std.mem.eql(u8, prop, "display")) {
            if (std.mem.eql(u8, val, "flex")) style.display = .flex else if (std.mem.eql(u8, val, "none")) style.display = .none else style.display = .block;
        } else if (std.mem.eql(u8, prop, "flex-direction")) {
            style.flex_direction = if (std.mem.eql(u8, val, "column")) .column else .row;
        } else if (std.mem.eql(u8, prop, "justify-content")) {
            if (std.mem.eql(u8, val, "center")) style.justify_content = .center else if (std.mem.eql(u8, val, "flex-end")) style.justify_content = .flex_end else if (std.mem.eql(u8, val, "space-between")) style.justify_content = .space_between else style.justify_content = .flex_start;
        } else if (std.mem.eql(u8, prop, "align-items")) {
            if (std.mem.eql(u8, val, "center")) style.align_items = .center else if (std.mem.eql(u8, val, "flex-start")) style.align_items = .flex_start else if (std.mem.eql(u8, val, "flex-end")) style.align_items = .flex_end else style.align_items = .stretch;
        } else if (std.mem.eql(u8, prop, "flex-grow")) {
            style.flex_grow = std.fmt.parseInt(u16, val, 10) catch 0;
        } else if (std.mem.eql(u8, prop, "gap")) {
            style.gap = parsePx(val);
        } else if (std.mem.eql(u8, prop, "position")) {
            style.position = if (std.mem.eql(u8, val, "absolute")) .absolute else .relative;
        } else if (std.mem.eql(u8, prop, "top")) {
            style.top = parseLength(val);
        } else if (std.mem.eql(u8, prop, "left")) {
            style.left = parseLength(val);
        } else if (std.mem.eql(u8, prop, "width")) {
            style.width = parseLength(val);
        } else if (std.mem.eql(u8, prop, "height")) {
            style.height = parseLength(val);
        } else if (std.mem.eql(u8, prop, "padding")) {
            style.padding = Edges.all(parsePx(val));
        } else if (std.mem.eql(u8, prop, "margin")) {
            style.margin = Edges.all(parsePx(val));
        } else if (std.mem.eql(u8, prop, "background") or std.mem.eql(u8, prop, "background-color")) {
            style.background = parseColor(val);
        } else if (std.mem.eql(u8, prop, "color")) {
            style.color = parseColor(val);
        } else if (std.mem.eql(u8, prop, "border-width")) {
            style.border_width = parsePx(val);
        } else if (std.mem.eql(u8, prop, "border-color")) {
            style.border_color = parseColor(val);
        } else if (std.mem.eql(u8, prop, "border-radius")) {
            style.border_radius = parsePx(val);
        } else if (std.mem.eql(u8, prop, "font-size")) {
            const px = parsePx(val);
            style.font_scale = if (px >= 24) 2 else 1;
        } else if (std.mem.eql(u8, prop, "overflow")) {
            if (std.mem.eql(u8, val, "hidden")) style.overflow = .hidden else if (std.mem.eql(u8, val, "auto")) style.overflow = .auto else if (std.mem.eql(u8, val, "scroll")) style.overflow = .scroll else style.overflow = .visible;
        } else if (std.mem.eql(u8, prop, "opacity")) {
            const f = std.fmt.parseFloat(f32, val) catch 1.0;
            const clamped = @max(0.0, @min(1.0, f));
            style.opacity = @intFromFloat(clamped * 255.0);
        }
    }
}

fn parsePx(val: []const u8) i32 {
    // Support `calc(a + b)` / `calc(a - b)`, `min(a, b)`, `max(a, b)`, `clamp(lo, v, hi)`.
    if (std.mem.startsWith(u8, val, "calc(") and std.mem.endsWith(u8, val, ")")) {
        const inner = std.mem.trim(u8, val[5 .. val.len - 1], " \t");
        if (std.mem.indexOf(u8, inner, " + ")) |pos| {
            return parsePx(std.mem.trim(u8, inner[0..pos], " ")) + parsePx(std.mem.trim(u8, inner[pos + 3 ..], " "));
        }
        if (std.mem.indexOf(u8, inner, " - ")) |pos| {
            return parsePx(std.mem.trim(u8, inner[0..pos], " ")) - parsePx(std.mem.trim(u8, inner[pos + 3 ..], " "));
        }
        return parsePx(inner);
    }
    if (std.mem.startsWith(u8, val, "min(") and std.mem.endsWith(u8, val, ")")) {
        const inner = val[4 .. val.len - 1];
        if (std.mem.indexOfScalar(u8, inner, ',')) |c| {
            return @min(parsePx(std.mem.trim(u8, inner[0..c], " ")), parsePx(std.mem.trim(u8, inner[c + 1 ..], " ")));
        }
    }
    if (std.mem.startsWith(u8, val, "max(") and std.mem.endsWith(u8, val, ")")) {
        const inner = val[4 .. val.len - 1];
        if (std.mem.indexOfScalar(u8, inner, ',')) |c| {
            return @max(parsePx(std.mem.trim(u8, inner[0..c], " ")), parsePx(std.mem.trim(u8, inner[c + 1 ..], " ")));
        }
    }
    if (std.mem.startsWith(u8, val, "clamp(") and std.mem.endsWith(u8, val, ")")) {
        const inner = val[6 .. val.len - 1];
        var it = std.mem.splitScalar(u8, inner, ',');
        const lo = parsePx(std.mem.trim(u8, it.next() orelse "0", " "));
        const mid = parsePx(std.mem.trim(u8, it.next() orelse "0", " "));
        const hi = parsePx(std.mem.trim(u8, it.next() orelse "0", " "));
        return @max(lo, @min(hi, mid));
    }
    const trimmed = if (std.mem.endsWith(u8, val, "px")) val[0 .. val.len - 2] else val;
    return std.fmt.parseInt(i32, trimmed, 10) catch 0;
}

fn parseLength(val: []const u8) Length {
    if (std.mem.eql(u8, val, "auto")) return .auto;
    if (std.mem.endsWith(u8, val, "%")) {
        return .{ .percent = std.fmt.parseInt(i32, val[0 .. val.len - 1], 10) catch 0 };
    }
    return .{ .px = parsePx(val) };
}

pub fn parseColor(val: []const u8) Color {
    if (val.len == 7 and val[0] == '#') {
        const r = std.fmt.parseInt(u8, val[1..3], 16) catch return Color.transparent;
        const g = std.fmt.parseInt(u8, val[3..5], 16) catch return Color.transparent;
        const b = std.fmt.parseInt(u8, val[5..7], 16) catch return Color.transparent;
        return Color.rgba(r, g, b, 255);
    }
    if (val.len == 9 and val[0] == '#') {
        const r = std.fmt.parseInt(u8, val[1..3], 16) catch return Color.transparent;
        const g = std.fmt.parseInt(u8, val[3..5], 16) catch return Color.transparent;
        const b = std.fmt.parseInt(u8, val[5..7], 16) catch return Color.transparent;
        const a = std.fmt.parseInt(u8, val[7..9], 16) catch return Color.transparent;
        return Color.rgba(r, g, b, a);
    }
    if (std.mem.eql(u8, val, "white")) return Color.white;
    if (std.mem.eql(u8, val, "black")) return Color.black;
    if (std.mem.eql(u8, val, "red")) return Color.rgba(230, 60, 60, 255);
    if (std.mem.eql(u8, val, "green")) return Color.rgba(50, 200, 110, 255);
    if (std.mem.eql(u8, val, "blue")) return Color.rgba(60, 130, 240, 255);
    return Color.transparent;
}

test "css: color parsing, child combinator, specificity, and inline override" {
    const gpa = std.testing.allocator;
    try std.testing.expectEqual(Color.rgba(0x12, 0x34, 0x56, 255), parseColor("#123456"));
    try std.testing.expectEqual(Color.rgba(0x12, 0x34, 0x56, 0x80), parseColor("#12345680"));

    var tree = try dom.DomTree.init(gpa);
    defer tree.deinit();
    const box = try tree.createElement("div");
    try tree.setClass(box, "panel");
    const btn = try tree.createElement("button");
    try tree.setClass(btn, "cta");
    try tree.setInlineStyle(btn, "padding: 6px;");
    try tree.appendChild(tree.body_id, box);
    try tree.appendChild(box, btn);

    var sheet = Stylesheet.init(gpa);
    defer sheet.deinit();
    try sheet.parse(
        \\/* comment */
        \\button { width: 80px; padding: 2px; }
        \\.panel > .cta { width: 140px; background-color: #112233; }
    );

    const styles = try sheet.computeAll(gpa, &tree);
    defer gpa.free(styles);

    try std.testing.expectEqual(Length{ .px = 140 }, styles[btn.idx()].width);
    try std.testing.expectEqual(@as(i32, 6), styles[btn.idx()].padding.left);
    try std.testing.expectEqual(Color.rgba(0x11, 0x22, 0x33, 255), styles[btn.idx()].background);
}

test "css: custom variables var(), calc/min/max/clamp, overflow, and opacity" {
    const gpa = std.testing.allocator;
    var tree = try dom.DomTree.init(gpa);
    defer tree.deinit();
    const el = try tree.createElement("div");
    try tree.setClass(el, "card");
    try tree.appendChild(tree.body_id, el);

    var sheet = Stylesheet.init(gpa);
    defer sheet.deinit();
    try sheet.parse(
        \\body { --accent: #22cc88; }
        \\.card {
        \\  background-color: var(--accent);
        \\  width: calc(100px + 40px);
        \\  height: clamp(20px, 50px, 80px);
        \\  padding: min(12px, 8px);
        \\  overflow: hidden;
        \\  opacity: 0.5;
        \\}
    );

    const styles = try sheet.computeAll(gpa, &tree);
    defer gpa.free(styles);

    try std.testing.expectEqual(Color.rgba(0x22, 0xcc, 0x88, 255), styles[el.idx()].background);
    try std.testing.expectEqual(Length{ .px = 140 }, styles[el.idx()].width);
    try std.testing.expectEqual(Length{ .px = 50 }, styles[el.idx()].height);
    try std.testing.expectEqual(@as(i32, 8), styles[el.idx()].padding.left);
    try std.testing.expectEqual(Overflow.hidden, styles[el.idx()].overflow);
    try std.testing.expect(styles[el.idx()].opacity >= 127 and styles[el.idx()].opacity <= 128);
}
