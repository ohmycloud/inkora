const std = @import("std");
const inkora = @import("inkora");
const phrases = inkora.phrases;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var schema: ?phrases.Schema = null;
    var input: ?[]const u8 = null;
    var user: ?[]const u8 = null;
    var apply = false;
    var action_set = false;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const key = args[i];
        if (std.mem.eql(u8, key, "--help")) return print(init.io,
            \\Inkora offline private phrase import
            \\--schema rime_ice|double_pinyin_flypy --import PATH [--user-data PATH] [--dry-run|--apply]
            \\Default: validate only. --apply requires a marked, inactive Inkora Ice workspace.
            \\Rows: phrase<TAB>ASCII-letter-code[<TAB>nonnegative-integer-weight].
            \\Apply replaces only the selected private table after preserving its previous bytes.
            \\No phrase text is printed, no runtime is started and no files are deleted.
            \\
        , .{});
        if (std.mem.eql(u8, key, "--apply") or std.mem.eql(u8, key, "--dry-run")) {
            if (action_set) return error.InvalidArguments;
            action_set = true;
            apply = std.mem.eql(u8, key, "--apply");
            continue;
        }
        i += 1;
        if (i == args.len or args[i].len == 0) return error.InvalidArguments;
        if (std.mem.eql(u8, key, "--schema") and schema == null) {
            schema = std.meta.stringToEnum(phrases.Schema, args[i]) orelse return error.InvalidArguments;
        } else if (std.mem.eql(u8, key, "--import") and input == null) {
            input = args[i];
        } else if (std.mem.eql(u8, key, "--user-data") and user == null) {
            user = args[i];
        } else return error.InvalidArguments;
    }
    const selected = schema orelse return error.SchemaRequired;
    const path = input orelse return error.ImportRequired;
    if (apply and user == null) return error.UserDataRequired;
    const bytes = try phrases.readFile(init.gpa, init.io, .cwd(), path) orelse return error.PhraseFileMissing;
    defer init.gpa.free(bytes);
    var prepared = try phrases.Prepared.init(init.gpa, selected, bytes);
    defer prepared.deinit();
    if (user) |directory| {
        var manager = inkora.learning.Manager.open(init.io, directory) catch |err| {
            if (err == error.WouldBlock) return error.WorkspaceInUse;
            return err;
        };
        defer manager.deinit();
        if (apply) {
            if (try prepared.apply(&manager)) |id| {
                return print(init.io, "Imported {d} entries into {s}. Backup ID: {s}\nPrevious bytes, if present: {s}/{s}/{s}/previous.txt\nRestart the IME to reload private phrases.\n", .{ prepared.entries, phrases.fileName(selected), &id, directory, phrases.backup_root, &id });
            }
            return print(init.io, "Unchanged: {d} entries already match {s}. No backup created.\n", .{ prepared.entries, phrases.fileName(selected) });
        }
        const status = try prepared.inspect(&manager);
        return print(init.io, "Validated {d} entries for {s}. Current private table: {s}. No table published.\n", .{ prepared.entries, phrases.fileName(selected), if (status.identical) "identical" else if (status.present) "different" else "absent" });
    }
    try print(init.io, "Validated {d} entries for {s}. No workspace opened or table published.\n", .{ prepared.entries, phrases.fileName(selected) });
}

fn print(io: std.Io, comptime format: []const u8, args: anytype) !void {
    var buffer: [2048]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &buffer);
    try out.interface.print(format, args);
    try out.interface.flush();
}
