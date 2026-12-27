const std = @import("std");
const rt = @import("rutineset");

/// VirtIO-Input 1.2 device ID on VirtIO-MMIO transport.
pub const virtio_device_id: u32 = 18;

/// Linux/VirtIO input event wire struct (8 bytes).
pub const VirtioInputEvent = extern struct {
    event_type: u16,
    code: u16,
    value: i32,
};

comptime {
    if (@sizeOf(VirtioInputEvent) != 8) @compileError("VirtioInputEvent must be 8 bytes");
}

pub const ev_syn: u16 = 0x00;
pub const ev_key: u16 = 0x01;
pub const ev_rel: u16 = 0x02;
pub const ev_abs: u16 = 0x03;

pub const abs_x: u16 = 0x00;
pub const abs_y: u16 = 0x01;
pub const rel_wheel: u16 = 0x08;
pub const btn_left: u16 = 0x110;
pub const key_backspace: u16 = 14;
pub const key_enter: u16 = 28;

pub const UiEvent = union(enum) {
    pointer_move: struct { x: i32, y: i32 },
    pointer_down: struct { x: i32, y: i32 },
    pointer_up: struct { x: i32, y: i32 },
    wheel: struct { delta_y: i32 },
    key_down: struct { keycode: u16, ascii: u8 },
};

/// Normalizes raw VirtIO-Input tablet/keyboard events into Converged UI events.
pub const InputNormalizer = struct {
    viewport_w: u32,
    viewport_h: u32,
    cur_x: i32 = 0,
    cur_y: i32 = 0,

    pub fn feed(self: *InputNormalizer, ev: VirtioInputEvent) ?UiEvent {
        switch (ev.event_type) {
            ev_abs => {
                // VirtIO tablet reports absolute coordinates in [0..32767].
                const clamped: u32 = @intCast(@max(0, @min(32767, ev.value)));
                if (ev.code == abs_x) {
                    self.cur_x = @intCast((@as(u64, clamped) * self.viewport_w) / 32768);
                    return .{ .pointer_move = .{ .x = self.cur_x, .y = self.cur_y } };
                } else if (ev.code == abs_y) {
                    self.cur_y = @intCast((@as(u64, clamped) * self.viewport_h) / 32768);
                    return .{ .pointer_move = .{ .x = self.cur_x, .y = self.cur_y } };
                }
            },
            ev_key => {
                if (ev.code == btn_left) {
                    return if (ev.value != 0)
                        .{ .pointer_down = .{ .x = self.cur_x, .y = self.cur_y } }
                    else
                        .{ .pointer_up = .{ .x = self.cur_x, .y = self.cur_y } };
                }
                if (ev.value != 0) {
                    return .{ .key_down = .{ .keycode = ev.code, .ascii = scancodeToAscii(ev.code) } };
                }
            },
            ev_rel => {
                if (ev.code == rel_wheel) {
                    return .{ .wheel = .{ .delta_y = ev.value } };
                }
            },
            else => {},
        }
        return null;
    }
};

pub fn scancodeToAscii(code: u16) u8 {
    return switch (code) {
        2 => '1', 3 => '2', 4 => '3', 5 => '4', 6 => '5',
        7 => '6', 8 => '7', 9 => '8', 10 => '9', 11 => '0',
        16 => 'q', 17 => 'w', 18 => 'e', 19 => 'r', 20 => 't',
        21 => 'y', 22 => 'u', 23 => 'i', 24 => 'o', 25 => 'p',
        30 => 'a', 31 => 's', 32 => 'd', 33 => 'f', 34 => 'g',
        35 => 'h', 36 => 'j', 37 => 'k', 38 => 'l',
        44 => 'z', 45 => 'x', 46 => 'c', 47 => 'v', 48 => 'b',
        49 => 'n', 50 => 'm', 57 => ' ',
        else => 0,
    };
}

test "virtio_input: tablet coordinate scaling, click, wheel, and keyboard scancodes" {
    var norm = InputNormalizer{ .viewport_w = 640, .viewport_h = 360 };

    // Halfway across tablet (16384 / 32768) -> (320, 180)
    const mx = norm.feed(.{ .event_type = ev_abs, .code = abs_x, .value = 16384 }).?;
    try std.testing.expectEqual(@as(i32, 320), mx.pointer_move.x);
    const my = norm.feed(.{ .event_type = ev_abs, .code = abs_y, .value = 16384 }).?;
    try std.testing.expectEqual(@as(i32, 180), my.pointer_move.y);

    const down = norm.feed(.{ .event_type = ev_key, .code = btn_left, .value = 1 }).?;
    try std.testing.expectEqual(@as(i32, 320), down.pointer_down.x);
    const up = norm.feed(.{ .event_type = ev_key, .code = btn_left, .value = 0 }).?;
    try std.testing.expectEqual(@as(i32, 180), up.pointer_up.y);

    const wh = norm.feed(.{ .event_type = ev_rel, .code = rel_wheel, .value = -3 }).?;
    try std.testing.expectEqual(@as(i32, -3), wh.wheel.delta_y);

    const kd = norm.feed(.{ .event_type = ev_key, .code = 30, .value = 1 }).?;
    try std.testing.expectEqual(@as(u8, 'a'), kd.key_down.ascii);
}
