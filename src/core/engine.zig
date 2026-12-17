const std = @import("std");

pub const SessionId = enum(usize) { _ };
pub const Context = @import("candidate.zig").Context;
pub const Candidate = @import("candidate.zig").Candidate;
pub const Key = @import("event.zig").Key;
pub const PageDirection = @import("event.zig").PageDirection;

pub const Error = std.mem.Allocator.Error || error{
    UnsupportedApi,
    UnsupportedVersion,
    RequiredModuleUnavailable,
    InvalidModule,
    WorkspaceInUse,
    WorkspaceUnavailable,
    AlreadyInitialized,
    NotInitialized,
    MaintenanceInProgress,
    DeploymentFailed,
    SessionCreationFailed,
    InvalidSession,
    ContextUnavailable,
    InvalidContext,
    CandidateOutOfRange,
    CandidateSelectionFailed,
    SchemaUnavailable,
    InvalidPath,
    CustomizationConflict,
    CustomizationFailed,
    DictionaryNotInstalled,
};

/// A compile-time backend contract avoids a heap-allocated vtable for one backend.
pub fn validate(comptime Backend: type) void {
    for (.{ "initialize", "deinitialize", "createSession", "destroySession", "processKey", "getContext", "getCandidates", "selectCandidate", "changePage", "getCommit", "commitComposition", "clearComposition", "selectSchema", "setOption", "getOption" }) |name| {
        if (!@hasDecl(Backend, name)) @compileError("Engine backend is missing " ++ name);
    }
}
