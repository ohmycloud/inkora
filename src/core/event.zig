/// X11/Rime KeySyms, not macOS virtual key codes. Platform adapters translate.
pub const Key = struct {
    code: c_int,
    modifiers: c_int = 0,

    pub const backspace: Key = .{ .code = 0xff08 };
    pub const enter: Key = .{ .code = 0xff0d };
    pub const escape: Key = .{ .code = 0xff1b };
    pub const space: Key = .{ .code = 0x20 };
    pub const page_up: Key = .{ .code = 0xff55 };
    pub const page_down: Key = .{ .code = 0xff56 };
    pub const left: Key = .{ .code = 0xff51 };
    pub const right: Key = .{ .code = 0xff53 };
    pub const up: Key = .{ .code = 0xff52 };
    pub const down: Key = .{ .code = 0xff54 };
};

pub const PageDirection = enum { previous, next };
