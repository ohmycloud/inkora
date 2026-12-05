//! Fixed, platform-independent expectations for the disposable keyboard probe.
//! Observations borrow text for one comparison; no text or events are retained.
const std = @import("std");

pub const Selection = struct { location: usize, length: usize };
pub const Observation = struct {
    text: []const u8,
    marked: bool,
    panel: bool,
    observed_composition: bool,
    selection: Selection,
};

pub const Step = struct {
    instruction: []const u8,
    expected: union(enum) { preedit: []const u8, commit: []const u8, single_han },
    selection: ?Selection = null,
    needs_composition: bool = false,
    clear_after: bool = false,

    pub fn matches(self: Step, observation: Observation) bool {
        if (self.needs_composition and !observation.observed_composition) return false;
        if (self.selection) |expected| {
            if (expected.location != observation.selection.location or expected.length != observation.selection.length) return false;
        }
        return switch (self.expected) {
            .preedit => |input| observation.marked and observation.panel and canonicalEqual(observation.text, input),
            .commit => |text| !observation.marked and !observation.panel and std.mem.eql(u8, observation.text, text),
            .single_han => !observation.marked and !observation.panel and singleHan(observation.text),
        };
    }
};

pub const steps = [_]Step{
    .{ .instruction = "Type nihao, then wait for the next instruction.", .expected = .{ .preedit = "nihao" } },
    .{ .instruction = "Press Escape. The composition should disappear without committing.", .expected = .{ .commit = "" }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Type nihaox, then wait for the next instruction.", .expected = .{ .preedit = "nihaox" } },
    .{ .instruction = "Press Backspace once. The final x should disappear.", .expected = .{ .preedit = "nihao" } },
    .{ .instruction = "Press Space to commit the edited composition.", .expected = .{ .commit = "你好" }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Type nihao again, then wait.", .expected = .{ .preedit = "nihao" } },
    .{ .instruction = "Press 1 to select the first candidate.", .expected = .{ .commit = "你好" }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Type nihao without committing, then wait.", .expected = .{ .preedit = "nihao" } },
    .{ .instruction = "Press Command+A. The composition should commit, and all committed text should be selected.", .expected = .{ .commit = "你好" }, .selection = .{ .location = 0, .length = 2 }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Type nihao without committing, then wait.", .expected = .{ .preedit = "nihao" } },
    .{ .instruction = "Press Return to commit the literal input code nihao.", .expected = .{ .commit = "nihao" }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Tap Shift once, then type abc. It should stay literal, without a candidate window.", .expected = .{ .commit = "abc" } },
    .{ .instruction = "Press Option+Left. The cursor should move to the start of abc.", .expected = .{ .commit = "abc" }, .selection = .{ .location = 0, .length = 0 } },
    .{ .instruction = "Press Option+Right. The cursor should return to the end of abc.", .expected = .{ .commit = "abc" }, .selection = .{ .location = 3, .length = 0 } },
    .{ .instruction = "Tap Shift once, type zhongguo, then Space. Chinese conversion should resume.", .expected = .{ .commit = "abc中国" }, .needs_composition = true, .clear_after = true },
    .{ .instruction = "Type shi, then wait. The next step checks paging and highlight movement visually.", .expected = .{ .preedit = "shi" } },
    .{ .instruction = "Press PageDown and verify the page changes; PageUp to return. Press Down and verify the highlight moves; Up to return. Then press 1. On compact keyboards, Fn+Down/Up may provide PageDown/PageUp. Page/highlight behavior needs your visual confirmation.", .expected = .single_han, .needs_composition = true },
};

fn canonicalEqual(text: []const u8, input: []const u8) bool {
    var index: usize = 0;
    for (text) |byte| {
        if (byte == ' ') continue;
        if (index >= input.len or byte != input[index]) return false;
        index += 1;
    }
    return index == input.len;
}

fn singleHan(text: []const u8) bool {
    const count = std.unicode.utf8CountCodepoints(text) catch return false;
    if (count != 1) return false;
    const scalar = std.unicode.utf8Decode(text) catch return false;
    return (scalar >= 0x3400 and scalar <= 0x9fff) or (scalar >= 0x20000 and scalar <= 0x323af);
}
