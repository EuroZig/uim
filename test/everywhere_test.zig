//! A call starts a task in every window of its kind (`Action.starts_everywhere`,
//! `Operation.starts_everywhere`, ui-machine-format.md, section 5.1), on a small eBook reader:
//! the night setting is one for the whole app, and every open book of prose lays its pages out
//! again as it turns. `night` saves it from a book's window and from the window of the
//! preferences (`Op.SaveNight`), and the app's `dark` turns it with no call; each starts `Reflow`
//! in every window of `Book` where its condition holds, as a call of that window's own.
//!
//! - Each book of prose lays out again, with the setting saved, in a call of its window, its own
//!   params, its own errors and its own cancel; a book of pictures does not.
//! - A save while the layouts run marks each once more, in its own window.
//! - An action of another kind and an action of the app start it too.
//! - `start_task` of it is refused; the checks refuse lists that can't work; the digest names it.
//! - A simulation keeps every invariant and reaches the layout, and a log replays.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;
const io = std.testing.io;

pub const State = struct {};
pub const Book = enum { a, b, c };
/// Which book a window of `Book` shows.
pub const BookRef = struct { book: Book };
/// A book of prose lays its pages out by the setting; one of pictures keeps them.
pub const BookState = struct { prose: bool };
/// What a layout lays out by: the setting as the call began.
pub const Layout = struct { night: bool };

const holds = struct {
    pub fn reflows(prose: bool) bool {
        return prose;
    }
};

pub const machine: uim.Machine = .{
    .start = .open(.Prefs),
    .state = State,
    .conditions = &.{.{ .name = .reflows, .reads = &.{.window(.prose)} }},
    .holds = holds,
    .windows = &.{
        .{ .name = .Prefs, .start = .to(.PrefsView) },
        .{ .name = .Book, .params = BookRef, .state = BookState, .start = .to(.BookView) },
    },
    .app = &.{
        .{ .name = .open, .do = .open(.Book), .payload = BookRef },
        .{ .name = .dark, .do = .stay, .starts_everywhere = &.{.Reflow} },
    },
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{
        .{ .name = .PrefsView, .kind = .main, .actions = &.{.{ .name = .night, .do = .to(.@"Op.SaveNight") }} },
        .{ .name = .BookView, .kind = .main, .global = true, .actions = &.{
            .{ .name = .night, .do = .to(.@"Op.SaveNight") },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.SaveNight", .then = .stay, .effects = &.{.Write}, .starts_everywhere = &.{.Reflow} },
        .{
            .name = .@"Op.Reflow",
            .then = .stay,
            .mode = .concurrent,
            .cancellable = true,
            .params = BookRef,
            .request = Layout,
            .effects = &.{.Read},
        },
    },
    .effects = &.{ .{ .name = .Read }, .{ .name = .Write } },
    .tasks = &.{.{
        .name = .Reflow,
        .op = .@"Op.Reflow",
        .window = .Book,
        .when = .reflows,
        .while_running = .once_more,
    }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const S = uim.sim.Simulation(M);
const Rt = S.Rt;
const Made = @import("made.zig").Made;
const Log = uim.MessageLog(M);
const queries = @import("queries.zig");
const q = queries.Of(M);
const shown = queries.shown;
const rejected = queries.rejected;

/// The app core, and the world of the simulator. A save turns the setting in its first step, so
/// the layouts it starts lay out by the new one; each layout is prepared with the book of its
/// window, which `laid` records. An effect told to stop ends `Cancelled`.
const Core = struct {
    night: bool = false,
    laid: [8]struct { book: Book, night: bool } = undefined,
    laid_len: usize = 0,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn windowState(
        _: *const Core,
        _: Allocator,
        comptime kind: M.WindowKind,
        window: M.WindowRef,
        _: []const Rt.Running,
    ) M.WindowStateOf(kind) {
        return switch (kind) {
            .Book => .{ .prose = window.window.Book.book != .c },
            .Prefs => {},
        };
    }

    pub fn prepare(c: *const Core, _: Allocator, comptime op: M.Operation, _: Rt.Call(op)) Rt.Prepared(op) {
        if (comptime op != .@"Op.Reflow") return .{ .request = {} };
        return .{ .request = .{ .night = c.night } };
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (last) |l| switch (l) {
            inline else => |how| return if (how == .failure) .{ .fail = how.failure } else .done,
        };
        switch (op) {
            .@"Op.SaveNight" => {
                c.night = !c.night;
                return .{ .Write = {} };
            },
            .@"Op.Reflow" => {
                if (c.laid_len < c.laid.len) {
                    c.laid[c.laid_len] = .{ .book = call.params.book, .night = call.request.night };
                    c.laid_len += 1;
                }
                return .{ .Read = {} };
            },
        }
    }

    pub fn execute(_: *Core, _: Allocator, comptime _: M.Effect, job: *S.Job) !void {
        if (job.told_to_stop) return job.fail(.Cancelled, "told to stop");
    }

    const Make = struct {
        pub fn make(_: *const Make, a: Allocator) !*Made(M, Core) {
            return .create(a, .{});
        }
    };
};

const failed: Rt.Outcome = .{ .failure = .{ .name = .Cancelled, .cause = "no such page" } };

/// Starts a session with the preferences and the books a, b and c open; returns the window of
/// the preferences and those of the books, in that order.
fn opened(rt: *Rt) ![4]u64 {
    const first = try shown(rt.start());
    var ids: [4]u64 = undefined;
    ids[0] = first.windows[0].id;
    for ([_]Book{ .a, .b, .c }, 1..) |book, i| {
        const ev = try shown(rt.send(null, .open, .{ .book = book }, null));
        ids[i] = ev.windows[ev.windows.len - 1].id;
    }
    try expectEqual(0, rt.takeStarted().len);
    return ids;
}

/// The requests the last message started of the layout, by the window of each.
fn layouts(rt: *Rt, out: []*const Rt.Request) []*const Rt.Request {
    var n: usize = 0;
    for (rt.takeStarted()) |r| if (r.call.task == .Reflow) {
        out[n] = r;
        n += 1;
    };
    return out[0..n];
}

fn bookOf(r: *const Rt.Request) Book {
    return r.call.window.?.window.Book.book;
}

test "a setting saved in one window lays out each book of prose, each in a call of its own window" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const ids = try opened(rt);
    const ev = try shown(rt.send(ids[1], .night, {}, null));
    var buffer: [4]*const Rt.Request = undefined;
    const started = layouts(rt, &buffer);
    // The books a and b, in the order their windows opened; c is of pictures.
    try expectEqual(2, started.len);
    try expectEqual(Book.a, bookOf(started[0]));
    try expectEqual(Book.b, bookOf(started[1]));
    try expect(started[0].call.id != started[1].call.id);
    // Each laid out with its own book, by the setting the save turned.
    try expectEqual(2, core.laid_len);
    for (core.laid[0..2], [_]Book{ .a, .b }) |l, book| {
        try expectEqual(book, l.book);
        try expect(l.night);
    }
    var tasks: usize = 0;
    for (ev.running) |r| tasks += @intFromBool(r.task == .Reflow);
    try expectEqual(2, tasks);

    // A failure of one stays in its window: the other runs on, and its cancel is its own.
    const a = started[0].*;
    const b = started[1].*;
    _ = try shown(rt.resolve(a.call.id, a.step, failed));
    try expect(!rt.isInFlight(a.call.id) and rt.isInFlight(b.call.id));
    _ = rt.cancel(b.call.id);
    try expect(rt.isCancelling(b.call.id));
    _ = rt.resolve(b.call.id, b.step, failed);
    try expect(!rt.isInFlight(b.call.id));
}

test "a save while the layouts run marks each once more, and each begins again in its window" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const ids = try opened(rt);
    _ = rt.send(ids[2], .night, {}, null);
    var buffer: [4]*const Rt.Request = undefined;
    const first = layouts(rt, &buffer);
    const a = first[0].*;
    const b = first[1].*;
    // The save of the first is done; a second save starts no new call of either.
    _ = try shown(rt.send(ids[0], .night, {}, null));
    try expectEqual(0, layouts(rt, &buffer).len);
    _ = rt.resolve(a.call.id, a.step, q.ok(.Read));
    const again = layouts(rt, &buffer);
    try expectEqual(1, again.len);
    try expectEqual(Book.a, bookOf(again[0]));
    _ = rt.resolve(b.call.id, b.step, q.ok(.Read));
    try expectEqual(Book.b, bookOf(layouts(rt, &buffer)[0]));
}

test "an action of the app, which acts in no window, lays out every book of prose too" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const ids = try opened(rt);
    _ = try shown(rt.send(null, .dark, {}, null));
    var buffer: [4]*const Rt.Request = undefined;
    const first = layouts(rt, &buffer);
    try expectEqual(2, first.len);
    const a = first[0].*;
    const b = first[1].*;
    _ = rt.resolve(a.call.id, a.step, q.ok(.Read));
    _ = rt.resolve(b.call.id, b.step, q.ok(.Read));
    // A window closed is passed: the next start lays out the one book of prose left.
    _ = try shown(rt.send(ids[1], .close, {}, null));
    _ = try shown(rt.send(ids[0], .night, {}, null));
    const left = layouts(rt, &buffer);
    try expectEqual(1, left.len);
    try expectEqual(Book.b, bookOf(left[0]));
}

test "start_task of a task a way starts in every window is refused" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const ids = try opened(rt);
    try expectEqual(.wrong_source, try rejected(rt.startTask(ids[1], .Reflow)));
    try expect(M.wayStarts(.Reflow));
}

/// The problem `uim.Compiled` fails the compilation of `d` with.
fn expectProblem(comptime d: uim.Machine, expected: []const u8) !void {
    try expectEqualStrings(expected, comptime uim.Compiled(d).problem orelse "no problem");
}

/// The reader with `Op.SaveNight` in place of its own, and the tasks `tasks`, with `Op.Ping`
/// where they name `Ping`.
fn withSave(comptime save: uim.def.Operation, comptime tasks: []const uim.def.Task) uim.Machine {
    var d = machine;
    var ops = machine.operations[0..2].*;
    ops[0] = save;
    const pinged = for (tasks) |t| {
        if (t.name == .Ping) break true;
    } else false;
    const done = if (pinged) ops ++ [_]uim.def.Operation{.{ .name = .@"Op.Ping", .then = .stay }} else ops;
    d.operations = &done;
    d.tasks = tasks;
    return d;
}

/// `Op.SaveNight` starting `tasks` in every window.
fn starting(comptime tasks: []const uim.def.Name) uim.def.Operation {
    var save = machine.operations[0];
    save.starts_everywhere = tasks;
    return save;
}

const reflow: uim.def.Task = machine.tasks[0];
const ping: uim.def.Task = .{ .name = .Ping, .op = .@"Op.Ping" };

test "the checks refuse a name that is no task, one listed twice, and a task of the app" {
    try expectProblem(
        withSave(comptime starting(&.{.Layout}), &.{reflow}),
        "operations.Op.SaveNight.starts_everywhere.Layout: the machine has no such task",
    );
    try expectProblem(
        withSave(comptime starting(&.{ .Reflow, .Reflow }), &.{reflow}),
        "operations.Op.SaveNight.starts_everywhere.Reflow: the task is already listed",
    );
    try expectProblem(
        withSave(comptime starting(&.{.Ping}), &.{ reflow, ping }),
        "operations.Op.SaveNight.starts_everywhere.Ping: Ping is the app's task, which runs in no window: name it " ++
            "in starts",
    );
}

test "the checks refuse a task in starts and in starts_everywhere, and either on a task's operation" {
    // An action of a book's view, which may start Reflow in its own window.
    const d = comptime blk: {
        var out = machine;
        var views = machine.views[0..2].*;
        views[1].actions = &.{.{
            .name = .night,
            .do = .to(.@"Op.SaveNight"),
            .starts = &.{.Reflow},
            .starts_everywhere = &.{.Reflow},
        }};
        const done = views;
        out.views = &done;
        break :blk out;
    };
    try expectProblem(
        d,
        "views.BookView.actions.night.starts_everywhere.Reflow: the task is in starts too: a start in every " ++
            "window of its kind starts it in the way's own",
    );
    const on_task = comptime blk: {
        var ops = machine.operations[0..2].*;
        ops[1].starts_everywhere = &.{.Reflow};
        const done = ops;
        var out = machine;
        out.operations = &done;
        break :blk out;
    };
    try expectProblem(
        on_task,
        "operations.Op.Reflow.starts_everywhere: the task Reflow runs it, and a task's call starts and stops no task",
    );
}

test "a machine that starts a task in every window has a digest of its own" {
    try expect(uim.Compiled(withSave(comptime starting(&.{}), &.{reflow})).digest != M.digest);
}

test "the outline names each way that starts the task in every window" {
    const O = uim.outline.Outline(M);
    var found: usize = 0;
    for (O.uses) |u| found += @intFromBool(u.kind == .starts_everywhere);
    try expectEqual(2, found);
}

test "a simulation of the reader keeps every invariant, and lays out books in many windows" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    const mk: Core.Make = .{};
    const found = try S.exploreScheduled(gpa, io, &mk, &.{ 1, 2 }, .{ .rounds = 120, .messages = 30 });
    defer found.deinit();
    if (found.violation) |v| {
        std.debug.print("{f}\n", .{v});
        return error.TestUnexpectedViolation;
    }
    for ([_]S.Point{
        .{ .action = .{ .view = .BookView, .action = .night } },
        .{ .action = .{ .view = .PrefsView, .action = .night } },
        .{ .task = .Reflow },
        .{ .once_more = .Reflow },
    }) |p| if (!found.coverage.has(p)) {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try found.coverage.writeMissed(&out.writer);
        std.debug.print("{s}", .{out.written()});
        return error.TestExpectedReached;
    };
}

test "a log of a session that lays out every book replays to the same events" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var log: Log = .init(&out.writer, {}, null);
    rt.recorder = log.recorder();
    const ids = try opened(rt);
    _ = rt.send(ids[1], .night, {}, null);
    var buffer: [4]*const Rt.Request = undefined;
    const started = layouts(rt, &buffer);
    const a = started[0].*;
    _ = rt.resolve(a.call.id, a.step, q.ok(.Read));
    _ = rt.send(null, .dark, {}, null);
    rt.recorder = null;

    var reader = try Log.Reader.init(gpa, out.written());
    defer reader.deinit();
    var copy: Core = .{};
    const again = Rt.create(gpa, .of(&copy));
    defer again.destroy();
    var replay = try reader.replaying(again);
    var messages: usize = 0;
    while (try replay.next()) |r| {
        if (r.differs) |part| {
            std.debug.print("message {d} differs in its {t}: {s}\n", .{ r.index, part, r.text });
            return error.TestUnexpectedDifference;
        }
        messages += 1;
    }
    try expectEqual(7, messages);
}
