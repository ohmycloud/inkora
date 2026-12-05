const std = @import("std");

/// All strings and candidate storage belong to this snapshot's allocator.
pub const Candidate = struct {
    text: []const u8,
    comment: []const u8,
};

pub const Context = struct {
    allocator: std.mem.Allocator,
    preedit: []const u8,
    /// UTF-8 byte offsets as returned by librime, not Cocoa UTF-16 offsets.
    cursor: usize,
    selection_start: usize,
    selection_end: usize,
    candidates: []Candidate,
    page: usize,
    page_size: usize,
    is_last_page: bool,
    highlighted: usize,

    pub fn deinit(self: *Context) void {
        self.allocator.free(self.preedit);
        for (self.candidates) |candidate| {
            self.allocator.free(candidate.text);
            self.allocator.free(candidate.comment);
        }
        self.allocator.free(self.candidates);
        self.* = undefined;
    }
};
