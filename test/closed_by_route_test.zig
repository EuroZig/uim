//! A call made in a window that the error route of another call closed in the same message: a
//! newer call of a concurrent operation replaces an older one whose effect the driver has not
//! taken yet, a detached call that waited for their subject begins and fails at its first step,
//! and its error route closes the window. The newer call stops before it began, as the close
//! stops a call that waits, `applyError` handed `Cancelled`, and follows no `then`: the session
//! goes on.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const must = uim.must;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

pub const State = struct {};

pub const Doc = enum { a };
/// What a call writes: one document.
pub const Folder = struct { doc: Doc };

pub const machine: uim.Machine = .{
    .start = .open(.Library),
    .state = State,
    .subject = Folder,
    .windows = &.{
        .{ .name = .Library, .start = .to(.LibraryView) },
        .{ .name = .Doc, .start = .to(.DocView) },
    },
    .app = &.{
        .{ .name = .new, .do = .open(.Doc) },
        .{ .name = .quit, .do = .quit },
    },
    .views = &.{
        .{ .name = .LibraryView, .kind = .main },
        .{ .name = .DocView, .kind = .main, .actions = &.{
            .{ .name = .save, .do = .to(.@"Op.Save") },
            .{ .name = .sync, .do = .to(.@"Op.Sync") },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.Save", .then = .stay, .mode = .concurrent, .subject = true, .effects = &.{.Write} },
        // It fails at its first step, and its error closes the window.
        .{
            .name = .@"Op.Sync",
            .then = .stay,
            .mode = .detached,
            .subject = true,
            .effects = &.{.Write},
            .errors = &.{.{ .name = .any, .do = .close }},
        },
    },
    .effects = &.{.{ .name = .Write }},
    .other_errors = &.{.@"Disk.Full"},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);

const Core = struct {
    /// The saves `applyError` was handed `Cancelled` for.
    cancelled_saves: u32 = 0,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn subject(_: *const Core, _: Allocator, comptime _: M.Operation, _: anytype) M.Subject {
        return .{ .doc = .a };
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (op == .@"Op.Sync") return .{ .fail = .{ .name = .@"Disk.Full", .cause = "the disk is full" } };
        return if (last == null) .Write else .done;
    }

    pub fn applyError(c: *Core, comptime op: M.Operation, _: Rt.Call(op), err: Rt.OpError) void {
        if (op == .@"Op.Save" and err.name == .Cancelled) c.cancelled_saves += 1;
    }
};

const shownOf = @import("queries.zig").shown;

test "a call made in a window a waiting call's error route closed in the same message stops" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    _ = try shownOf(rt.start());
    const opened = try shownOf(rt.send(null, .new, {}, null));
    try expectEqual(2, opened.windows.len);
    const doc = for (opened.windows) |w| {
        if (w.top().?.view == .DocView) break w.id;
    } else return error.TestExpectedDoc;

    // A save asks for its write, which the driver does not take; a sync waits for the save.
    _ = try shownOf(rt.send(doc, .save, {}, null));
    _ = try shownOf(rt.send(doc, .sync, {}, null));
    try expectEqual(2, rt.calls(arena.allocator()).len);

    // A newer save replaces the first, which ends at once: the sync begins, fails, and its error
    // route closes the window, whose newer save stops.
    const after = try shownOf(rt.send(doc, .save, {}, null));
    try expectEqual(1, after.windows.len);
    try expectEqual(null, after.window(doc));
    try expectEqual(0, after.running.len);
    try expectEqual(0, rt.calls(arena.allocator()).len);
    try expectEqual(0, rt.takeStarted().len);
    try expectEqual(1, core.cancelled_saves);
}
