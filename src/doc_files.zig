//! What `uim-gen` and `uim-page` read beside the machine, and what they write of it: the doc
//! comments of the files that may declare the types they name (`uim.docs`), and those files, as
//! a Makefile's rule, so that the build writes their output again when one of them changes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");

/// Adds to `docs` the doc comments of the files that may declare what Zig names each of `names`,
/// each looked for in `folders`, in their order, the folder of the machine's module's root first.
/// Returns the paths of the files it read.
pub fn read(
    arena: Allocator,
    io: std.Io,
    docs: *uim.docs.Docs,
    names: []const []const u8,
    folders: []const []const u8,
) ![]const []const u8 {
    var read_paths: std.StringArrayHashMapUnmanaged(void) = .empty;
    var tried: std.StringHashMapUnmanaged(void) = .empty;
    for (names) |name| for (try uim.docs.filesOf(arena, name)) |file| {
        if ((try tried.getOrPut(arena, file.path)).found_existing) continue;
        for (folders) |folder| {
            const path = try std.fs.path.join(arena, &.{ folder, file.path });
            const source = std.Io.Dir.cwd().readFileAllocOptions(io, path, arena, .unlimited, .of(u8), 0) catch |err|
                switch (err) {
                    error.FileNotFound, error.NotDir => continue,
                    else => |e| return e,
                };
            try docs.add(file.prefix, source);
            try read_paths.put(arena, path, {});
            break;
        }
    };
    return read_paths.keys();
}

/// Writes to the file `deps` the rule that `out` depends on each of `paths`.
pub fn writeRule(
    gpa: Allocator,
    io: std.Io,
    deps: []const u8,
    out: []const u8,
    paths: []const []const u8,
) !void {
    var rule: std.Io.Writer.Allocating = .init(gpa);
    defer rule.deinit();
    try escaped(&rule.writer, out);
    try rule.writer.writeByte(':');
    for (paths) |path| {
        try rule.writer.writeAll(" \\\n  ");
        try escaped(&rule.writer, path);
    }
    try rule.writer.writeByte('\n');
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = deps, .data = rule.written() });
}

/// Writes `path` as a Makefile's rule reads it: a space with a backslash before it.
fn escaped(w: *std.Io.Writer, path: []const u8) std.Io.Writer.Error!void {
    for (path) |ch| {
        if (ch == ' ') try w.writeByte('\\');
        try w.writeByte(ch);
    }
}
