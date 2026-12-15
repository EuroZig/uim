//! uim-page: writes the page of one machine, its outline as one HTML file (`uim.page`). The build
//! compiles it with the machine as the module `machine`, which declares `M`, the compiled machine
//! (`uim.Compiled(...)`).
//!
//!     uim-page --title=<title> [--source=<folder> ...] [--deps=<file>] <out.html>
//!
//! Each `--source` is a folder whose files declare types of the machine, the folder of its
//! module's root first: the page carries the doc comments it reads there (`uim.docs`). `--deps`
//! names a file it writes the files it read to, as a Makefile's rule, so that the build writes the
//! page again when one of them changes.

const std = @import("std");
const uim = @import("uim");
const M = @import("machine").M;
const doc_files = @import("doc_files.zig");

const usage = "usage: uim-page --title=<title> [--source=<folder> ...] [--deps=<file>] <out.html>\n";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    var title: ?[]const u8 = null;
    var out_path: ?[]const u8 = null;
    var deps_path: ?[]const u8 = null;
    var sources: std.ArrayList([]const u8) = .empty;
    for (args[1..]) |arg| {
        if (std.mem.startsWith(u8, arg, "--title=")) {
            title = arg["--title=".len..];
        } else if (std.mem.startsWith(u8, arg, "--source=")) {
            try sources.append(arena, arg["--source=".len..]);
        } else if (std.mem.startsWith(u8, arg, "--deps=")) {
            deps_path = arg["--deps=".len..];
        } else if (std.mem.startsWith(u8, arg, "--") or out_path != null) {
            std.debug.print(usage, .{});
            return 2;
        } else out_path = arg;
    }
    if (title == null or out_path == null) {
        std.debug.print(usage, .{});
        return 2;
    }

    var docs: uim.docs.Docs = .init(init.gpa);
    defer docs.deinit();
    const read = try doc_files.read(arena, io, &docs, comptime uim.page.documented(M), sources.items);

    var out: std.Io.Writer.Allocating = .init(init.gpa);
    defer out.deinit();
    try uim.page.write(M, title.?, &docs, &out.writer);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path.?, .data = out.written() });
    if (deps_path) |deps| try doc_files.writeRule(init.gpa, io, deps, out_path.?, read);
    return 0;
}
