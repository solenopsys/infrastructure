const std = @import("std");

pub const Violation = struct {
    kind: Kind,
    token: []const u8,

    pub const Kind = enum {
        forbidden_css_property,
        forbidden_html_tag,
    };
};

/// Validates CSS against the Converged UI Profile (`rd/br-minimal.md §7 & §10`),
/// rejecting legacy/unsupported layout features (`float`, `grid`, `table`).
pub fn validateCssProfile(allocator: std.mem.Allocator, css_text: []const u8) !std.ArrayList(Violation) {
    var violations: std.ArrayList(Violation) = .empty;
    errdefer violations.deinit(allocator);

    const forbidden = [_][]const u8{
        "float:",
        "display: grid",
        "display: table",
        "display: inline-table",
    };

    for (forbidden) |pat| {
        if (std.mem.indexOf(u8, css_text, pat) != null) {
            try violations.append(allocator, .{ .kind = .forbidden_css_property, .token = pat });
        }
    }
    return violations;
}

/// Validates HTML snippets against the Converged UI Profile (rejecting `<iframe>`, `<table>`).
pub fn validateHtmlProfile(allocator: std.mem.Allocator, html_text: []const u8) !std.ArrayList(Violation) {
    var violations: std.ArrayList(Violation) = .empty;
    errdefer violations.deinit(allocator);

    const forbidden = [_][]const u8{ "<iframe", "<table", "<marquee", "<frameset" };
    for (forbidden) |pat| {
        if (std.mem.indexOf(u8, html_text, pat) != null) {
            try violations.append(allocator, .{ .kind = .forbidden_html_tag, .token = pat });
        }
    }
    return violations;
}

test "validator: accepts valid Converged UI Profile and rejects legacy float/grid/iframe" {
    const gpa = std.testing.allocator;

    var ok_css = try validateCssProfile(gpa, ".box { display: flex; flex-direction: column; gap: 8px; }");
    defer ok_css.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 0), ok_css.items.len);

    var bad_css = try validateCssProfile(gpa, ".legacy { float: left; display: grid; }");
    defer bad_css.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), bad_css.items.len);

    var bad_html = try validateHtmlProfile(gpa, "<div><iframe src=\"x\"></iframe></div>");
    defer bad_html.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 1), bad_html.items.len);
}
