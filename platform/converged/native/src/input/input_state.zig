const std = @import("std");
const dom = @import("../render/dom.zig");
const virtio_input = @import("virtio_input.zig");

/// Focus, text input caret, and scroll state manager for Converged dynamic UI.
pub const InteractionState = struct {
    focused: dom.NodeId = .none,
    caret: usize = 0,
    scroll_y: std.AutoHashMapUnmanaged(dom.NodeId, i32) = .empty,

    pub fn deinit(self: *InteractionState, allocator: std.mem.Allocator) void {
        self.scroll_y.deinit(allocator);
    }

    pub fn focus(self: *InteractionState, tree: *dom.DomTree, target: dom.NodeId) void {
        if (!self.focused.isNone()) {
            tree.node(self.focused).pseudo.focus = false;
        }
        self.focused = target;
        if (!target.isNone()) {
            const n = tree.node(target);
            n.pseudo.focus = true;
            self.caret = n.text.len;
        }
        tree.markDirty();
    }

    /// Apply a keyboard event to the focused `<input>` / `<textarea>` node.
    /// Returns true if the node's text value changed.
    pub fn handleKeyDown(self: *InteractionState, tree: *dom.DomTree, keycode: u16, ascii: u8) !bool {
        if (self.focused.isNone()) return false;
        const n = tree.node(self.focused);
        if (n.tag != .input and n.tag != .textarea) return false;
        if (n.pseudo.disabled) return false;

        if (keycode == virtio_input.key_backspace) {
            if (n.text.len == 0 or self.caret == 0) return false;
            const new_text = try tree.allocator.alloc(u8, n.text.len - 1);
            @memcpy(new_text[0 .. self.caret - 1], n.text[0 .. self.caret - 1]);
            @memcpy(new_text[self.caret - 1 ..], n.text[self.caret..]);
            tree.allocator.free(n.text);
            n.text = new_text;
            self.caret -= 1;
            tree.markDirty();
            return true;
        }

        if (ascii >= 32 and ascii < 127) {
            const new_text = try tree.allocator.alloc(u8, n.text.len + 1);
            @memcpy(new_text[0..self.caret], n.text[0..self.caret]);
            new_text[self.caret] = ascii;
            @memcpy(new_text[self.caret + 1 ..], n.text[self.caret..]);
            if (n.text.len > 0) tree.allocator.free(n.text);
            n.text = new_text;
            self.caret += 1;
            tree.markDirty();
            return true;
        }
        return false;
    }

    /// Update vertical scroll offset clamped to `[0 .. max_scroll]`.
    pub fn scrollBy(self: *InteractionState, allocator: std.mem.Allocator, node: dom.NodeId, delta_y: i32, max_scroll: i32) !i32 {
        const gop = try self.scroll_y.getOrPut(allocator, node);
        if (!gop.found_existing) gop.value_ptr.* = 0;
        const next = @max(0, @min(max_scroll, gop.value_ptr.* + delta_y));
        gop.value_ptr.* = next;
        return next;
    }

    pub fn scrollOffsetY(self: *const InteractionState, node: dom.NodeId) i32 {
        return self.scroll_y.get(node) orelse 0;
    }
};

test "input_state: focus, typing, backspace, and clamped scrolling" {
    const gpa = std.testing.allocator;
    var tree = try dom.DomTree.init(gpa);
    defer tree.deinit();

    const inp = try tree.createElement("input");
    try tree.appendChild(tree.body_id, inp);

    var inter = InteractionState{};
    defer inter.deinit(gpa);

    inter.focus(&tree, inp);
    try std.testing.expect(tree.nodeConst(inp).pseudo.focus);
    try std.testing.expect(try inter.handleKeyDown(&tree, 16, 'q'));
    try std.testing.expect(try inter.handleKeyDown(&tree, 17, 'w'));
    try std.testing.expectEqualStrings("qw", tree.nodeConst(inp).text);

    try std.testing.expect(try inter.handleKeyDown(&tree, virtio_input.key_backspace, 0));
    try std.testing.expectEqualStrings("q", tree.nodeConst(inp).text);

    try std.testing.expectEqual(@as(i32, 40), try inter.scrollBy(gpa, tree.body_id, 40, 100));
    try std.testing.expectEqual(@as(i32, 100), try inter.scrollBy(gpa, tree.body_id, 200, 100));
    try std.testing.expectEqual(@as(i32, 0), try inter.scrollBy(gpa, tree.body_id, -500, 100));
}
