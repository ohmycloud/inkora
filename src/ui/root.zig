pub const CandidateWindow = @import("candidate_window.zig").CandidateWindow;
pub const Layout = @import("candidate_window.zig").Layout;
pub const Appearance = @import("candidate_window.zig").Appearance;
pub const Settings = @import("candidate_window.zig").Settings;
pub const placement = @import("placement.zig");
pub const Preferences = @import("preferences.zig").Preferences;
pub const PreferencePage = @import("preferences.zig").Page;
pub const PreferenceAction = @import("preferences.zig").Action;

test {
    _ = placement;
    _ = @import("tests.zig");
    _ = @import("preferences_tests.zig");
}
