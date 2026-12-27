//! An `.openEach(kind)` reached in a window of that kind: on a machine of one kind of window,
//! whose start restores documents and whose window can restore them again, from its view or from
//! a dialog over it. Where none of the params names that window, it becomes the first of them
//! that no window has, as `.reopen` makes it: the same id, its views closed, the app core told
//! of a close and an open, begun at the kind's start; the rest open beside it, and the last
//! comes to the front. Where the params name it, it stays as it is, and so with no params. The
//! simulator counts the window reopened as a point of the kind.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

pub const State = struct {};
pub const Doc = enum { a, b, c };
/// Which document a window shows.
pub const DocRef = struct { doc: Doc };

pub const machine: uim.Machine = .{
    .start = .to(.@"Op.Restore"),
    .state = State,
    .windows = &.{.{ .name = .Doc, .params = DocRef, .start = .to(.DocView) }},
    .app = &.{
        .{ .name = .new, .do = .open(.Doc), .payload = DocRef },
        .{ .name = .quit, .do = .quit },
    },
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{
        .{ .name = .DocView, .kind = .main, .global = true, .actions = &.{
            .{ .name = .restore, .do = .to(.@"Op.Restore") },
            .{ .name = .ask, .do = .to(.Ask) },
        } },
        .{ .name = .Ask, .kind = .dialog, .actions = &.{
            .{ .name = .restore, .do = .to(.@"Op.Restore") },
            .{ .name = .done, .do = .back },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.Restore", .then = .openEach(.Doc), .effects = &.{.Read} },
    },
    .effects = &.{.{ .name = .Read }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.runtime.Runtime(M);

const Core = struct {
    /// The documents a restore opens, in their order.
    restores: []const DocRef = &.{.{ .doc = .a }},
    opened: u32 = 0,
    closed: u32 = 0,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn opens(c: *const Core, a: Allocator, comptime kind: M.WindowKind) []const M.WindowParamsOf(kind) {
        return a.dupe(DocRef, c.restores) catch @panic("out of memory");
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (last != null) return .done;
        return .{ .Read = {} };
    }

    pub fn onOpenWindow(c: *Core, _: M.WindowRef) void {
        c.opened += 1;
    }

    pub fn onCloseWindow(c: *Core, _: M.WindowRef) void {
        c.closed += 1;
    }
};

const queries = @import("queries.zig");
const q = queries.Of(M);
const shownOf = queries.shown;

/// The id of the window that came to the front last in `shown`.
fn inFront(shown: *const Rt.Shown) u64 {
    var out = shown.windows[0];
    for (shown.windows) |w| if (w.front > out.front) {
        out = w;
    };
    return out.id;
}

/// The document the window `id` of `shown` shows.
fn docOf(shown: *const Rt.Shown, id: u64) Doc {
    return shown.window(id).?.params.Doc.doc;
}

/// Starts a session that restores the document a, in its window, whose id it returns.
fn started(rt: *Rt) !u64 {
    _ = try shownOf(rt.start());
    const shown = try shownOf(q.done(rt, try q.startedOf(rt, .@"Op.Restore")));
    try expectEqual(1, shown.windows.len);
    return shown.windows[0].id;
}

/// Restores the documents of the core again, from the window `id`.
fn restored(rt: *Rt, id: u64) !*const Rt.Shown {
    _ = try shownOf(rt.send(id, .restore, {}, null));
    return shownOf(q.done(rt, try q.startedOf(rt, .@"Op.Restore")));
}

test "the window an openEach is reached in becomes the first of the windows it opens" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const a = try started(rt);
    try expectEqual(1, core.opened);

    // From a dialog over the window of a, a restore of b and c: the window becomes b, with the
    // same id and its dialog closed, at the kind's start; c opens beside it, and comes to the front.
    core.restores = &.{ .{ .doc = .b }, .{ .doc = .c } };
    _ = try shownOf(rt.send(a, .ask, {}, null));
    const shown = try restored(rt, a);
    try expectEqual(2, shown.windows.len);
    try expectEqual(a, shown.windows[0].id);
    try expectEqual(.b, docOf(shown, a));
    try expectEqual(1, shown.window(a).?.stack.len);
    try expectEqual(.DocView, shown.window(a).?.top().?.view);
    const c = shown.windows[1].id;
    try expectEqual(.c, docOf(shown, c));
    try expectEqual(c, inFront(shown));
    // The app core heard of a close and an open of the same id, and of the open of c.
    try expectEqual(1, core.closed);
    try expectEqual(3, core.opened);
}

test "the window takes the first params no window has, and another that has some comes forward" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const a = try started(rt);
    const with_b = try shownOf(rt.send(null, .new, .{ .doc = .b }, null));
    const b = with_b.windows[1].id;

    core.restores = &.{ .{ .doc = .b }, .{ .doc = .c } };
    const shown = try restored(rt, a);
    try expectEqual(2, shown.windows.len);
    try expectEqual(.b, docOf(shown, b));
    try expectEqual(.c, docOf(shown, a));
    try expectEqual(a, inFront(shown));
}

test "a window the params name stays as it is, and so with no params" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const a = try started(rt);

    // Its dialog stays open over it, and b opens beside it.
    core.restores = &.{ .{ .doc = .b }, .{ .doc = .a } };
    _ = try shownOf(rt.send(a, .ask, {}, null));
    const shown = try restored(rt, a);
    try expectEqual(2, shown.windows.len);
    try expectEqual(.a, docOf(shown, a));
    try expectEqual(.Ask, shown.window(a).?.top().?.view);
    try expectEqual(.b, docOf(shown, shown.windows[1].id));
    try expectEqual(a, inFront(shown));
    try expectEqual(0, core.closed);

    core.restores = &.{};
    const none = try restored(rt, a);
    try expectEqual(2, none.windows.len);
    try expectEqual(.a, docOf(none, a));
    try expectEqual(.Ask, none.window(a).?.top().?.view);
    try expectEqual(0, core.closed);
}

test "the simulator counts a window an openEach reopens as reopened" {
    const S = uim.sim.Simulation(M);
    var found = false;
    for (S.points) |p| switch (p) {
        .window_reopened => |k| found = found or k == .Doc,
        else => {},
    };
    try expect(found);
}
