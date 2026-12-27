const std = @import("std");

pub const NodeId = enum(u32) {
    none = std.math.maxInt(u32),
    _,

    pub fn isNone(self: NodeId) bool {
        return self == .none;
    }

    pub fn idx(self: NodeId) usize {
        return @intFromEnum(self);
    }
};

/// Minimal Converged UI Profile tags (dynamic app UI, no legacy HTML bloat).
pub const Tag = enum(u8) {
    document,
    text,
    html,
    head,
    body,
    div,
    span,
    p,
    h1,
    h2,
    h3,
    button,
    input,
    textarea,
    label,
    a,
    img,
    canvas,
    svg,
    style,
    script,

    pub fn fromName(tag_name: []const u8) Tag {
        const map = std.StaticStringMap(Tag).initComptime(.{
            .{ "html", .html },
            .{ "head", .head },
            .{ "body", .body },
            .{ "div", .div },
            .{ "span", .span },
            .{ "p", .p },
            .{ "h1", .h1 },
            .{ "h2", .h2 },
            .{ "h3", .h3 },
            .{ "button", .button },
            .{ "input", .input },
            .{ "textarea", .textarea },
            .{ "label", .label },
            .{ "a", .a },
            .{ "img", .img },
            .{ "canvas", .canvas },
            .{ "svg", .svg },
            .{ "style", .style },
            .{ "script", .script },
        });
        return map.get(tag_name) orelse .div;
    }

    pub fn name(self: Tag) []const u8 {
        return @tagName(self);
    }
};

pub const PseudoState = packed struct(u8) {
    hover: bool = false,
    active: bool = false,
    focus: bool = false,
    disabled: bool = false,
    _pad: u4 = 0,
};

pub const DomNode = struct {
    tag: Tag,
    parent: NodeId = .none,
    children: std.ArrayList(NodeId) = .empty,
    id_attr: []u8 = &.{},
    class_attr: []u8 = &.{},
    inline_style: []u8 = &.{},
    text: []u8 = &.{},
    pseudo: PseudoState = .{},
    /// Optional click handler identifier registered from JS (`zRun`).
    click_handler_id: u32 = 0,
    /// Optional Canvas 2D surface index (if `tag == .canvas`).
    canvas_id: ?u32 = null,

    pub fn deinit(self: *DomNode, allocator: std.mem.Allocator) void {
        self.children.deinit(allocator);
        if (self.id_attr.len > 0) allocator.free(self.id_attr);
        if (self.class_attr.len > 0) allocator.free(self.class_attr);
        if (self.inline_style.len > 0) allocator.free(self.inline_style);
        if (self.text.len > 0) allocator.free(self.text);
    }

    pub fn hasClass(self: *const DomNode, cls: []const u8) bool {
        var it = std.mem.tokenizeAny(u8, self.class_attr, " \t\r\n");
        while (it.next()) |tok| {
            if (std.mem.eql(u8, tok, cls)) return true;
        }
        return false;
    }
};

/// Flat DOM tree optimized for programmatic React-like mutations and fast SoA layout/paint passes.
pub const DomTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(DomNode) = .empty,
    root_id: NodeId = .none,
    body_id: NodeId = .none,
    style_dirty: bool = true,
    layout_dirty: bool = true,
    paint_dirty: bool = true,

    pub fn init(allocator: std.mem.Allocator) !DomTree {
        var tree = DomTree{ .allocator = allocator };
        errdefer tree.deinit();
        tree.root_id = try tree.createNode(.document);
        tree.body_id = try tree.createNode(.body);
        try tree.appendChild(tree.root_id, tree.body_id);
        return tree;
    }

    pub fn deinit(self: *DomTree) void {
        for (self.nodes.items) |*n| n.deinit(self.allocator);
        self.nodes.deinit(self.allocator);
    }

    pub fn markDirty(self: *DomTree) void {
        self.style_dirty = true;
        self.layout_dirty = true;
        self.paint_dirty = true;
    }

    pub fn createNode(self: *DomTree, tag: Tag) !NodeId {
        const id: NodeId = @enumFromInt(self.nodes.items.len);
        try self.nodes.append(self.allocator, .{ .tag = tag });
        self.markDirty();
        return id;
    }

    pub fn createElement(self: *DomTree, tag_name: []const u8) !NodeId {
        return self.createNode(Tag.fromName(tag_name));
    }

    pub fn createTextNode(self: *DomTree, content: []const u8) !NodeId {
        const id = try self.createNode(.text);
        try self.setText(id, content);
        return id;
    }

    pub fn node(self: *DomTree, id: NodeId) *DomNode {
        return &self.nodes.items[id.idx()];
    }

    pub fn nodeConst(self: *const DomTree, id: NodeId) *const DomNode {
        return &self.nodes.items[id.idx()];
    }

    pub fn appendChild(self: *DomTree, parent_id: NodeId, child_id: NodeId) !void {
        // Detach from old parent if needed.
        const old_parent = self.nodes.items[child_id.idx()].parent;
        if (!old_parent.isNone()) {
            self.removeChild(old_parent, child_id);
        }
        self.nodes.items[child_id.idx()].parent = parent_id;
        try self.nodes.items[parent_id.idx()].children.append(self.allocator, child_id);
        self.markDirty();
    }

    pub fn removeChild(self: *DomTree, parent_id: NodeId, child_id: NodeId) void {
        const list = &self.nodes.items[parent_id.idx()].children;
        for (list.items, 0..) |c, i| {
            if (c == child_id) {
                _ = list.orderedRemove(i);
                self.nodes.items[child_id.idx()].parent = .none;
                self.markDirty();
                return;
            }
        }
    }

    pub fn setId(self: *DomTree, id: NodeId, value: []const u8) !void {
        const n = self.node(id);
        if (n.id_attr.len > 0) self.allocator.free(n.id_attr);
        n.id_attr = if (value.len > 0) try self.allocator.dupe(u8, value) else &.{};
        self.markDirty();
    }

    pub fn setClass(self: *DomTree, id: NodeId, value: []const u8) !void {
        const n = self.node(id);
        if (n.class_attr.len > 0) self.allocator.free(n.class_attr);
        n.class_attr = if (value.len > 0) try self.allocator.dupe(u8, value) else &.{};
        self.markDirty();
    }

    pub fn setInlineStyle(self: *DomTree, id: NodeId, value: []const u8) !void {
        const n = self.node(id);
        if (n.inline_style.len > 0) self.allocator.free(n.inline_style);
        n.inline_style = if (value.len > 0) try self.allocator.dupe(u8, value) else &.{};
        self.markDirty();
    }

    pub fn setText(self: *DomTree, id: NodeId, value: []const u8) !void {
        const n = self.node(id);
        if (n.text.len > 0) self.allocator.free(n.text);
        n.text = if (value.len > 0) try self.allocator.dupe(u8, value) else &.{};
        self.markDirty();
    }

    pub fn getElementById(self: *const DomTree, target_id: []const u8) ?NodeId {
        for (self.nodes.items, 0..) |*n, i| {
            if (std.mem.eql(u8, n.id_attr, target_id)) return @enumFromInt(i);
        }
        return null;
    }

    pub fn setAttribute(self: *DomTree, id: NodeId, name: []const u8, value: []const u8) !void {
        if (std.mem.eql(u8, name, "id")) {
            try self.setId(id, value);
        } else if (std.mem.eql(u8, name, "class")) {
            try self.setClass(id, value);
        } else if (std.mem.eql(u8, name, "style")) {
            try self.setInlineStyle(id, value);
        } else if (std.mem.eql(u8, name, "disabled")) {
            self.node(id).pseudo.disabled = true;
            self.markDirty();
        }
    }
};

test "dom: create, append, reparent, remove, attributes, and getElementById" {
    const gpa = std.testing.allocator;
    var tree = try DomTree.init(gpa);
    defer tree.deinit();

    const p1 = try tree.createElement("div");
    const p2 = try tree.createElement("div");
    const child = try tree.createElement("button");
    try tree.setAttribute(child, "id", "ok_btn");
    try tree.setAttribute(child, "class", "btn primary");
    try tree.setText(child, "OK");

    try tree.appendChild(tree.body_id, p1);
    try tree.appendChild(tree.body_id, p2);
    try tree.appendChild(p1, child);
    try std.testing.expectEqual(@as(usize, 1), tree.nodeConst(p1).children.items.len);
    try std.testing.expectEqual(child, tree.getElementById("ok_btn").?);
    try std.testing.expect(tree.nodeConst(child).hasClass("primary"));
    try std.testing.expect(!tree.nodeConst(child).hasClass("danger"));

    // Reparenting detaches from p1 and attaches to p2.
    try tree.appendChild(p2, child);
    try std.testing.expectEqual(@as(usize, 0), tree.nodeConst(p1).children.items.len);
    try std.testing.expectEqual(@as(usize, 1), tree.nodeConst(p2).children.items.len);
    try std.testing.expectEqual(p2, tree.nodeConst(child).parent);

    tree.removeChild(p2, child);
    try std.testing.expectEqual(@as(usize, 0), tree.nodeConst(p2).children.items.len);
    try std.testing.expect(tree.nodeConst(child).parent.isNone());
}
