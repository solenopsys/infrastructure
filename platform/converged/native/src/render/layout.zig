const std = @import("std");
const dom = @import("dom.zig");
const css = @import("css.zig");
const font = @import("font.zig");

pub const LayoutBox = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    visible: bool = false,

    pub fn contains(self: LayoutBox, px: i32, py: i32) bool {
        return self.visible and px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }
};

/// Compute flat `[]LayoutBox` for the entire DOM tree (Flex Row, Flex Column, Absolute, Inline Text).
pub fn computeLayout(
    allocator: std.mem.Allocator,
    tree: *const dom.DomTree,
    styles: []const css.ComputedStyle,
    viewport_w: i32,
    viewport_h: i32,
) ![]LayoutBox {
    const boxes = try allocator.alloc(LayoutBox, tree.nodes.items.len);
    @memset(boxes, .{});

    if (!tree.body_id.isNone()) {
        layoutNode(tree, styles, boxes, tree.body_id, 0, 0, viewport_w, viewport_h);
    }
    return boxes;
}

fn resolveLen(len: css.Length, avail: i32, fallback: i32) i32 {
    return switch (len) {
        .auto => fallback,
        .px => |v| v,
        .percent => |p| @divTrunc(avail * p, 100),
    };
}

fn intrinsicTextWidth(node: *const dom.DomNode, style: css.ComputedStyle) i32 {
    return @as(i32, @intCast(node.text.len)) * font.glyph_width * @as(i32, style.font_scale);
}

fn intrinsicTextHeight(style: css.ComputedStyle) i32 {
    return font.glyph_height * @as(i32, style.font_scale);
}

fn layoutNode(
    tree: *const dom.DomTree,
    styles: []const css.ComputedStyle,
    boxes: []LayoutBox,
    id: dom.NodeId,
    x: i32,
    y: i32,
    avail_w: i32,
    avail_h: i32,
) void {
    const node = tree.nodeConst(id);
    const style = styles[id.idx()];
    if (style.display == .none) return;

    const pad_h = style.padding.left + style.padding.right;
    const pad_v = style.padding.top + style.padding.bottom;

    const fallback_w: i32 = if (node.text.len > 0) intrinsicTextWidth(node, style) + pad_h else avail_w;
    const fallback_h: i32 = if (node.text.len > 0) intrinsicTextHeight(style) + pad_v else avail_h;

    const box_w = @max(0, resolveLen(style.width, avail_w, fallback_w));
    const box_h = @max(0, resolveLen(style.height, avail_h, fallback_h));

    boxes[id.idx()] = .{
        .x = x + style.margin.left,
        .y = y + style.margin.top,
        .w = box_w,
        .h = box_h,
        .visible = true,
    };

    const inner_x = boxes[id.idx()].x + style.padding.left;
    const inner_y = boxes[id.idx()].y + style.padding.top;
    const inner_w = @max(0, box_w - pad_h);
    const inner_h = @max(0, box_h - pad_v);

    if (node.children.items.len == 0) return;

    // Separate flow children from `position: absolute` children.
    var flow_count: usize = 0;
    var total_grow: u32 = 0;
    var fixed_main: i32 = 0;

    const is_row = style.display == .flex and style.flex_direction == .row;

    for (node.children.items) |cid| {
        const cs = styles[cid.idx()];
        if (cs.display == .none) continue;
        if (cs.position == .absolute) {
            const ax = inner_x + resolveLen(cs.left, inner_w, 0);
            const ay = inner_y + resolveLen(cs.top, inner_h, 0);
            layoutNode(tree, styles, boxes, cid, ax, ay, inner_w, inner_h);
            continue;
        }
        flow_count += 1;
        total_grow += cs.flex_grow;
        if (is_row) {
            fixed_main += resolveLen(cs.width, inner_w, 0) + cs.margin.left + cs.margin.right;
        } else {
            fixed_main += resolveLen(cs.height, inner_h, 0) + cs.margin.top + cs.margin.bottom;
        }
    }

    if (flow_count == 0) return;
    const total_gap = style.gap * @as(i32, @intCast(flow_count - 1));
    const main_avail = (if (is_row) inner_w else inner_h) - total_gap;
    const remaining = @max(0, main_avail - fixed_main);

    var cursor: i32 = 0;
    var extra_gap: i32 = 0;
    if (total_grow == 0 and remaining > 0) {
        switch (style.justify_content) {
            .flex_start => {},
            .center => cursor = @divTrunc(remaining, 2),
            .flex_end => cursor = remaining,
            .space_between => if (flow_count > 1) {
                extra_gap = @divTrunc(remaining, @as(i32, @intCast(flow_count - 1)));
            },
        }
    }

    var flow_idx: usize = 0;
    for (node.children.items) |cid| {
        const cs = styles[cid.idx()];
        if (cs.display == .none or cs.position == .absolute) continue;

        const child_node = tree.nodeConst(cid);
        const grow_share: i32 = if (total_grow > 0 and cs.flex_grow > 0)
            @divTrunc(remaining * @as(i32, cs.flex_grow), @as(i32, @intCast(total_grow)))
        else
            0;

        if (is_row) {
            const default_w = if (child_node.text.len > 0)
                intrinsicTextWidth(child_node, cs) + cs.padding.left + cs.padding.right
            else
                @divTrunc(main_avail, @as(i32, @intCast(flow_count)));
            const cw = if (cs.width == .auto and grow_share > 0) grow_share else resolveLen(cs.width, inner_w, default_w) + grow_share;
            const ch = resolveLen(cs.height, inner_h, inner_h);
            const cy = inner_y + alignOffset(style.align_items, inner_h, ch);
            layoutNode(tree, styles, boxes, cid, inner_x + cursor, cy, cw, ch);
            cursor += boxes[cid.idx()].w + cs.margin.left + cs.margin.right;
        } else {
            const default_h = if (child_node.text.len > 0)
                intrinsicTextHeight(cs) + cs.padding.top + cs.padding.bottom
            else
                36;
            const ch = if (cs.height == .auto and grow_share > 0) grow_share else resolveLen(cs.height, inner_h, default_h) + grow_share;
            const cw = resolveLen(cs.width, inner_w, inner_w);
            const cx = inner_x + alignOffset(style.align_items, inner_w, cw);
            layoutNode(tree, styles, boxes, cid, cx, inner_y + cursor, cw, ch);
            cursor += boxes[cid.idx()].h + cs.margin.top + cs.margin.bottom;
        }

        flow_idx += 1;
        if (flow_idx < flow_count) {
            cursor += style.gap + extra_gap;
        }
    }
}

fn alignOffset(align_items: css.AlignItems, container_cross: i32, child_cross: i32) i32 {
    return switch (align_items) {
        .stretch, .flex_start => 0,
        .center => @max(0, @divTrunc(container_cross - child_cross, 2)),
        .flex_end => @max(0, container_cross - child_cross),
    };
}

/// Topmost visible node hit-test at pointer coordinates `(px, py)`.
pub fn hitTest(tree: *const dom.DomTree, boxes: []const LayoutBox, px: i32, py: i32) ?dom.NodeId {
    if (tree.body_id.isNone()) return null;
    return hitTestRec(tree, boxes, tree.body_id, px, py);
}

fn hitTestRec(tree: *const dom.DomTree, boxes: []const LayoutBox, id: dom.NodeId, px: i32, py: i32) ?dom.NodeId {
    if (!boxes[id.idx()].contains(px, py)) return null;
    const node = tree.nodeConst(id);
    // Reverse order so later (topmost) children win.
    var i = node.children.items.len;
    while (i > 0) {
        i -= 1;
        if (hitTestRec(tree, boxes, node.children.items[i], px, py)) |hit| return hit;
    }
    return id;
}

test "layout: flex row grow/gap, absolute positioning, and hitTest" {
    const gpa = std.testing.allocator;
    var tree = try dom.DomTree.init(gpa);
    defer tree.deinit();

    try tree.setInlineStyle(tree.body_id, "display: flex; flex-direction: row; padding: 10px; gap: 10px;");
    const left = try tree.createElement("div");
    try tree.setInlineStyle(left, "width: 100px; height: 40px;");
    const right = try tree.createElement("div");
    try tree.setInlineStyle(right, "flex-grow: 1; height: 40px;");
    const badge = try tree.createElement("div");
    try tree.setInlineStyle(badge, "position: absolute; left: 20px; top: 15px; width: 30px; height: 20px;");

    try tree.appendChild(tree.body_id, left);
    try tree.appendChild(tree.body_id, right);
    try tree.appendChild(tree.body_id, badge);

    var sheet = css.Stylesheet.init(gpa);
    defer sheet.deinit();
    const styles = try sheet.computeAll(gpa, &tree);
    defer gpa.free(styles);

    const boxes = try computeLayout(gpa, &tree, styles, 300, 100);
    defer gpa.free(boxes);

    // inner_w = 280, gap = 10, left = 100 -> right gets 170
    try std.testing.expectEqual(@as(i32, 10), boxes[left.idx()].x);
    try std.testing.expectEqual(@as(i32, 120), boxes[right.idx()].x);
    try std.testing.expectEqual(@as(i32, 170), boxes[right.idx()].w);
    // badge is absolute at (10+20, 10+15) = (30, 25) and sits on top of `left`
    try std.testing.expectEqual(badge, hitTest(&tree, boxes, 35, 30).?);
    try std.testing.expectEqual(right, hitTest(&tree, boxes, 150, 20).?);
}
