//! A fixed visual thumb with a separate, wider hit rail. Uses nanoui's public
//! context scroll maps; never changes dependency cache/source or text clipping.
const std = @import("std");
const ui = @import("nanoui").ui;

pub const ShortScrollbar = struct {
    pub const thumb_height: f32 = 24;
    grab: f32 = 12,

    /// Call beside a closed scrolling column, inside a full-height row.
    pub fn build(self: *ShortScrollbar, c: *ui.Context, scroller: u32) void {
        // An external scroll-linked decoration needs a rebuilt frame. The
        // retained-scene fast path only knows nanoui's proportional thumb.
        c.retain.virtual_list = true;
        const id = c.node(scroller).id;
        const max = c.scroll_max.get(id) orelse 0;
        const view = c.rects.get(id);
        const height = if (view) |r| r.h else 0;
        const travel = @max(0, height - thumb_height);
        var offset = c.scroll.get(id) orelse 0;
        ui.keyInt(c, id ^ 0x5343_524f_4c4c);
        const hit = ui.pressable(c, .{ .width = .{ .px = 14 }, .height = .fill, .clip = true, .control = true }, null);
        defer ui.end(c);
        if (view == null) c.frameIn(1.0 / 60.0);
        if (max <= 0 or travel <= 0) return;
        const node = c.stack.items[c.stack.items.len - 1];
        c.addA11y(node, .slider, "垂直滚动条", "", false, true);
        if (hit.rect) |rail| {
            const top = travel * std.math.clamp(offset / max, 0, 1);
            if (c.input.pressed and hit.hovered and c.input.button == .left) {
                const pointer = c.input.mouse.y - rail.y;
                self.grab = if (pointer >= top and pointer <= top + thumb_height) pointer - top else thumb_height / 2;
            }
            if (hit.pressed and !c.input.pointer_cancelled) {
                offset = std.math.clamp((c.input.mouse.y - rail.y - self.grab) / travel, 0, 1) * max;
                c.scroll.put(c.gpa, id, offset) catch {};
                c.changed = true;
            }
            if (hit.a11y_step != 0) {
                offset = std.math.clamp(offset + @as(f32, @floatFromInt(hit.a11y_step)) * height * 0.8, 0, max);
                c.scroll.put(c.gpa, id, offset) catch {};
                c.changed = true;
            }
        }
        ui.column(c, .{ .absolute = true, .width = .{ .px = 4 }, .height = .{ .px = thumb_height }, .offset = .{ .x = 5, .y = travel * std.math.clamp(offset / max, 0, 1) }, .radius = 2, .background = c.theme.muted.alpha(if (hit.hovered or hit.pressed) 0.75 else 0.48) });
        ui.end(c);
    }
};
