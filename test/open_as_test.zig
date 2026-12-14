//! `.openAs(.Kind, .{ .param = .field })`: a window opened with a param taken from a field of the
//! context of another name. A reader whose windows each show a shelf, `Shelf {shelf}`; a shelf's
//! menu holds the shelf nested in it, `nested`, and opens that one in a window of its own, where
//! `.open(.Shelf)` would take the window's own `shelf` and bring it to the front.
//!
//! - The tables hold the kind and each param with the field it is taken from, by their places
//!   among the fields of the context.
//! - The window opens with the param of the field, whatever the context holds of the param's own
//!   name; one open with those params comes to the front. An action's `do`, a route's case and an
//!   app action in no window open it so.
//! - The checks hold the field to the window's required param: a context that has the param of
//!   its own name and not the field doesn't open it. A field of another type, a param the kind
//!   lacks and a field nothing declares don't compile (`test/refused/open_as_*.zig`).
//! - A simulation opens the windows and keeps every invariant; a log replays to the same events.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;

pub const State = struct {};
/// The shelf a window shows.
pub const ShelfRef = struct { shelf: u8 };
/// The shelf nested in the one a window shows, which its menu is on.
pub const Nested = struct { nested: u8 };
/// The shelf the person asks for with no window.
pub const Pick = struct { pick: u8 };

pub const holds = struct {
    pub fn even(nested: u8) bool {
        return nested % 2 == 0;
    }
};

pub const machine: uim.Machine = .{
    .start = .stay,
    .state = State,
    .conditions = &.{.{ .name = .even, .reads = &.{.param(.nested)} }},
    .holds = holds,
    .windows = &.{.{ .name = .Shelf, .params = ShelfRef, .start = .to(.ShelfView) }},
    .app = &.{
        .{ .name = .go, .do = .openAs(.Shelf, .{ .shelf = .pick }), .payload = Pick },
        .{ .name = .quit, .do = .quit },
    },
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{
        .{ .name = .ShelfView, .kind = .main, .global = true, .params = ShelfRef, .actions = &.{
            .{ .name = .menu, .do = .to(.ShelfMenu), .payload = Nested },
        } },
        .{ .name = .ShelfMenu, .kind = .menu, .params = Nested, .actions = &.{
            .{ .name = .open, .do = .openAs(.Shelf, .{ .shelf = .nested }) },
            .{ .name = .pick, .do = .to(.@"Even.Route") },
            .{ .name = .dismiss, .do = .back },
        } },
    },
    .routes = &.{.{ .name = .@"Even.Route", .cases = &.{
        .{ .when = .even, .do = .openAs(.Shelf, .{ .shelf = .nested }) },
    }, .otherwise = .back }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.runtime.Runtime(M);
const Log = uim.MessageLog(M);
const shownOf = @import("queries.zig").shown;

const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }
};

/// The shelf the window `id` shows.
fn shelfOf(shown: anytype, id: u64) !u8 {
    return (shown.window(id) orelse return error.TestWindowClosed).params.Shelf.shelf;
}

/// The id of the window that came to the front last.
fn front(shown: anytype) u64 {
    var out = shown.windows[0];
    for (shown.windows) |w| if (w.front > out.front) {
        out = w;
    };
    return out.id;
}

// ---- the tables ----

test "the tables hold the kind and each param with the field it is taken from" {
    try expectEqual(null, M.problem);
    const menu = M.machine.views[@backingInt(M.View.ShelfMenu)];
    const do = menu.actions[0].do;
    try expect(do == .open_as);
    try expectEqual(@backingInt(M.WindowKind.Shelf), do.open_as.kind);
    try expectEqual(1, do.open_as.from.len);
    try expectEqual(std.meta.fieldIndex(M.Context, "shelf").?, do.open_as.from[0].param);
    try expectEqual(std.meta.fieldIndex(M.Context, "nested").?, do.open_as.from[0].field);
    const case = M.machine.routes[@backingInt(M.Route.@"Even.Route")].cases[0];
    try expect(case == .open_as);
    try expectEqual(do.open_as.from[0], case.open_as.from[0]);
}

// ---- the runtime ----

test "the window opens with the param of the field, not the context's param of its own name" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    try expectEqual(0, (try shownOf(rt.start())).windows.len);
    // An app action in no window: the payload's `pick` is the shelf.
    const first = try shownOf(rt.send(null, .go, .{ .pick = 1 }, null));
    try expectEqual(1, first.windows.len);
    const one = first.windows[0].id;
    try expectEqual(1, try shelfOf(first, one));
    try expectEqual(.ShelfView, first.window(one).?.top().?.view);
    // In the window of shelf 1, whose context holds `shelf` 1: the menu on shelf 2 opens shelf 2.
    _ = try shownOf(rt.send(one, .menu, .{ .nested = 2 }, null));
    const opened = try shownOf(rt.send(one, .open, {}, null));
    try expectEqual(2, opened.windows.len);
    const two = front(opened);
    try expect(two != one);
    try expectEqual(2, try shelfOf(opened, two));
    try expectEqual(.ShelfView, opened.window(two).?.top().?.view);
    // The first window keeps its shelf, its menu open.
    try expectEqual(1, try shelfOf(opened, one));
    try expectEqual(.ShelfMenu, opened.window(one).?.top().?.view);
    // The window of shelf 2 is open: it comes to the front, and no other opens.
    _ = try shownOf(rt.send(one, .dismiss, {}, null));
    _ = try shownOf(rt.send(one, .menu, .{ .nested = 2 }, null));
    _ = try shownOf(rt.send(null, .go, .{ .pick = 1 }, null));
    const again = try shownOf(rt.send(one, .open, {}, null));
    try expectEqual(2, again.windows.len);
    try expectEqual(two, front(again));
}

test "a route's case opens the window with the param of the field" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    _ = rt.start();
    const one = (try shownOf(rt.send(null, .go, .{ .pick = 1 }, null))).windows[0].id;
    // An odd shelf takes the otherwise, which closes the menu.
    _ = try shownOf(rt.send(one, .menu, .{ .nested = 3 }, null));
    const odd = try shownOf(rt.send(one, .pick, {}, null));
    try expectEqual(1, odd.windows.len);
    try expectEqual(.ShelfView, odd.window(one).?.top().?.view);
    // An even one opens in a window of its own.
    _ = try shownOf(rt.send(one, .menu, .{ .nested = 4 }, null));
    const even = try shownOf(rt.send(one, .pick, {}, null));
    try expectEqual(2, even.windows.len);
    try expectEqual(4, try shelfOf(even, front(even)));
}

test "a log of a session with .openAs replays to the same events" {
    var core: Core = .{};
    var written: std.Io.Writer.Allocating = .init(gpa);
    defer written.deinit();
    var log: Log = .init(&written.writer, {}, null);
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    rt.recorder = log.recorder();
    _ = rt.start();
    const one = (try shownOf(rt.send(null, .go, .{ .pick = 1 }, null))).windows[0].id;
    _ = rt.send(one, .menu, .{ .nested = 2 }, null);
    _ = rt.send(one, .open, {}, null);
    _ = rt.send(one, .menu, .{ .nested = 4 }, null);
    _ = rt.send(one, .pick, {}, null);

    var reader = try Log.Reader.init(gpa, written.written());
    defer reader.deinit();
    var again: Core = .{};
    const copy = Rt.create(gpa, .of(&again));
    defer copy.destroy();
    var replaying = try reader.replaying(copy);
    var count: usize = 0;
    while (try replaying.next()) |x| {
        count += 1;
        if (x.differs) |part| {
            std.debug.print("message {d} differs in its {t}: {s}\n", .{ x.index, part, x.text });
            return error.ReplayDiffers;
        }
    }
    // The start and the five messages after it.
    try expectEqual(6, count);
}

// ---- the checks ----

/// A machine whose `Home`, in a window of `Shelf {shelf}`, sends `go` with `Sent` as its payload
/// to `.openAs(.Shelf, .{ .shelf = .nested })`, and whose `start` is `start`.
fn checked(comptime Sent: ?type, comptime start: uim.def.Target) ?[]const u8 {
    const m: uim.Machine = .{
        .start = start,
        .state = State,
        .windows = &.{.{ .name = .Shelf, .params = ShelfRef, .start = .to(.Home) }},
        .app = &.{
            .{ .name = .new, .do = .openAs(.Shelf, .{ .shelf = .pick }), .payload = Pick },
            .{ .name = .quit, .do = .quit },
        },
        .global = &.{.{ .name = .close, .do = .close }},
        .views = &.{.{ .name = .Home, .kind = .main, .global = true, .params = ShelfRef, .actions = &.{
            .{ .name = .go, .do = .openAs(.Shelf, .{ .shelf = .nested }), .payload = Sent },
            .{ .name = .peek, .do = .stay, .payload = Nested },
        } }},
    };
    return uim.Compiled(m).problem;
}

test "the checks hold the field to the window's required param" {
    try expectEqual(null, comptime checked(Nested, .stay));
    // The view holds `shelf`, the param of its own name, which the window doesn't take.
    try expectEqualStrings(
        "views.Home.actions.go: reaches the window Shelf without its required params: shelf",
        comptime checked(null, .stay).?,
    );
    try expectEqualStrings(
        "views.Home.actions.go: reaches the window Shelf without its required params: shelf",
        comptime checked(struct { nested: ?u8 = null }, .stay).?,
    );
    // The start, in no window, has no `pick`.
    try expectEqualStrings(
        "start: reaches the window Shelf without its required params: shelf",
        comptime checked(Nested, .openAs(.Shelf, .{ .shelf = .pick })).?,
    );
}

// ---- the stacks and the simulation ----

const S = uim.sim.Simulation(M);
const Made = @import("made.zig").Made;

/// The app core as the simulator's world: it has no effects.
const Simulated = struct {
    core: Core = .{},

    pub const Make = struct {
        pub fn make(_: *const Make, a: Allocator) !*Made(M, Simulated) {
            return .create(a, .{});
        }
    };

    pub fn state(s: *const Simulated, a: Allocator, running: []const Rt.Running) State {
        return s.core.state(a, running);
    }
};

test "the listing of the stacks is bounded" {
    try uim.stacks.expectBounded(M);
}

test "a simulation opens the windows of the fields, and every session keeps every invariant" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    const mk: Simulated.Make = .{};
    const found = try S.exploreScheduled(gpa, std.testing.io, &mk, &.{ 1, 2 }, .{ .rounds = 40, .messages = 20 });
    defer found.deinit();
    if (found.violation) |v| {
        std.debug.print("{s}\n", .{v.problem});
        return error.TestUnexpectedViolation;
    }
    const wanted = [_]S.Point{
        .{ .view = .ShelfMenu },
        .{ .case = .{ .route = .@"Even.Route", .case = 0 } },
        .{ .otherwise = .@"Even.Route" },
    };
    for (wanted) |w| {
        for (found.coverage.reached) |r| {
            if (uim.typed.eql(r.point, w)) break;
        } else {
            std.debug.print("not reached: {any}\n", .{w});
            return error.TestExpectedReached;
        }
    }
}
