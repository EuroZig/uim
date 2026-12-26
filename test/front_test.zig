//! A shell reports that a window came to the front (`Runtime.front`): on a machine of two
//! windows, the report is taken whatever the window shows on top and whatever call blocks it,
//! and counted in the same `front` as a window the runtime brings forward itself; the app core
//! hears each window that came to the front, with its count (`onFront`), the shell's report and
//! the runtime's own alike; a report for a window that closed is `stale`, for an id never handed
//! out `unknown_request`, and before the session `not_running`; a message log holds the reports,
//! and its replay has the same order.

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
            .{ .name = .save, .do = .to(.@"Op.Save") },
            .{ .name = .ask, .do = .to(.Ask) },
        } },
        .{ .name = .Ask, .kind = .dialog, .actions = &.{.{ .name = .done, .do = .back }} },
    },
    .operations = &.{
        .{ .name = .@"Op.Restore", .then = .openEach(.Doc), .effects = &.{.Read} },
        .{ .name = .@"Op.Save", .then = .stay, .effects = &.{.Write} },
    },
    .effects = &.{ .{ .name = .Read }, .{ .name = .Write } },
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.runtime.Runtime(M);

const Core = struct {
    /// The front of each window as the app core heard it last, by the window's id.
    fronts: [8]u64 = @splat(0),
    heard: u32 = 0,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn opens(_: *const Core, a: Allocator, comptime kind: M.WindowKind) []const M.WindowParamsOf(kind) {
        return a.dupe(DocRef, &.{ .{ .doc = .a }, .{ .doc = .b } }) catch @panic("out of memory");
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (last != null) return .done;
        return switch (op) {
            .@"Op.Save" => if (comptime @hasField(M.Next(op), "Write")) .{ .Write = {} } else unreachable,
            else => if (comptime @hasField(M.Next(op), "Read")) .{ .Read = {} } else unreachable,
        };
    }

    pub fn onFront(c: *Core, window: M.WindowRef, front: u64) void {
        // Each window comes to the front after the last one did.
        for (c.fronts) |f| std.debug.assert(f < front);
        c.fronts[window.id] = front;
        c.heard += 1;
    }
};

const queries = @import("queries.zig");
const q = queries.Of(M);
const shownOf = queries.shown;
const rejectedOf = queries.rejected;

/// The id of the window that came to the front last in `shown`.
fn inFront(shown: *const Rt.Shown) u64 {
    var out = shown.windows[0];
    for (shown.windows) |w| if (w.front > out.front) {
        out = w;
    };
    return out.id;
}

/// Starts a session that restores the documents a and b, each in a window.
fn started(rt: *Rt) ![2]u64 {
    _ = try shownOf(rt.start());
    const shown = try shownOf(q.done(rt, try q.startedOf(rt, .@"Op.Restore")));
    try expectEqual(2, shown.windows.len);
    return .{ shown.windows[0].id, shown.windows[1].id };
}

test "a report that a window came to the front is taken whatever is on top or blocks" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    try expectEqual(.not_running, try rejectedOf(rt.front(1)));
    const ids = try started(rt);
    const a = ids[0];
    const b = ids[1];
    // The runtime brought each restored window forward, and the app core heard of each.
    try expectEqual(2, core.heard);
    try expectEqual(b, inFront(try shownOf(rt.refresh())));

    // A dialog is on top of a, and a blocking call runs in b.
    _ = try shownOf(rt.send(a, .ask, {}, null));
    const saving = try shownOf(rt.send(b, .save, {}, null));
    const save = (try q.startedOf(rt, .@"Op.Save")).*;
    try expect(saving.blocking(b) != null);

    const to_a = try shownOf(rt.front(a));
    try expectEqual(a, inFront(to_a));
    try expectEqual(.Ask, to_a.window(a).?.top().?.view);
    try expectEqual(to_a.window(a).?.front, core.fronts[a]);
    const to_b = try shownOf(rt.front(b));
    try expectEqual(b, inFront(to_b));
    try expectEqual(to_b.window(b).?.front, core.fronts[b]);
    try expect(to_b.blocking(b) != null);

    // The runtime's own bringing forward counts in the same front, and the app core hears it.
    const opened = try shownOf(rt.send(null, .new, .{ .doc = .a }, null));
    try expectEqual(2, opened.windows.len);
    try expectEqual(a, inFront(opened));
    try expectEqual(opened.window(a).?.front, core.fronts[a]);
    try expectEqual(5, core.heard);

    _ = try shownOf(q.done(rt, &save));
    _ = try shownOf(rt.send(a, .done, {}, null));
    _ = try shownOf(rt.send(a, .close, {}, null));
    try expectEqual(.stale, try rejectedOf(rt.front(a)));
    try expectEqual(.unknown_request, try rejectedOf(rt.front(99)));
    try expectEqual(5, core.heard);
}

test "a message log holds the reports, and its replay has the same order" {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var log: uim.MessageLog(M) = .init(&out.writer, {}, null);
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    rt.recorder = log.recorder();
    const ids = try started(rt);
    _ = try shownOf(rt.front(ids[0]));
    _ = try shownOf(rt.send(ids[1], .ask, {}, null));
    _ = try shownOf(rt.front(ids[1]));
    const last = try shownOf(rt.front(ids[0]));
    const before = [2]u64{ last.window(ids[0]).?.front, last.window(ids[1]).?.front };
    try expect(std.mem.indexOf(u8, out.written(), "{\"message\":{\"front\":") != null);

    var read = try uim.MessageLog(M).Reader.init(gpa, out.written());
    defer read.deinit();
    var fresh: Core = .{};
    const again = Rt.create(gpa, .of(&fresh));
    defer again.destroy();
    const replayed = (try read.replay(again)).?;
    try expectEqual(null, replayed.differs);
    const shown = replayed.event.shown;
    try expectEqual(ids[0], inFront(shown));
    try expectEqual(before[0], shown.window(ids[0]).?.front);
    try expectEqual(before[1], shown.window(ids[1]).?.front);
    try expectEqual(core.fronts, fresh.fronts);
}
