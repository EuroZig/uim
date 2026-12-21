//! A route that decides by the value of one variable it reads, its `on`: its cases name values
//! of that variable's enum, `is`, made at compile time from a list of enum literals, each with
//! or without a condition, `when`, that must hold too. The tests compile a machine of such
//! routes and read what the library makes of them: which case holds at run time, which ways can
//! be taken, what the checks refuse, what the outline and the page say of a case, and what the
//! digest hashes.

const std = @import("std");
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualSlices = std.testing.expectEqualSlices;
const expectEqualStrings = std.testing.expectEqualStrings;

const Place = enum { history, commit, issues, files };
const Pane = enum { contents, bookmarks, notes };

const State = struct {
    /// The place behind on a trail, none at its start.
    back: ?Place = null,
    pane: Pane = .contents,
    show_issues: bool = true,
};

/// What the action `pick` sends: the pane picked.
const Pick = struct { area: Pane };

const close: uim.def.Action = .{ .name = .close, .do = .back };

fn dialog(comptime name: uim.def.Name) uim.def.View {
    return .{ .name = name, .kind = .dialog, .actions = &.{close} };
}

/// The places of the trail, each with the view that shows it, as a machine writes them once.
const places = [_]struct { place: uim.def.Name, show: uim.def.Name }{
    .{ .place = .history, .show = .History },
    .{ .place = .commit, .show = .Commit },
    .{ .place = .issues, .show = .Issues },
};

/// The route of the trail, a case per place made from `places`; Issues only while they are shown.
const back_route: uim.def.Route = blk: {
    var cases: [places.len]uim.def.Case = undefined;
    for (places, &cases) |p, *c| c.* = .{
        .is = p.place,
        .when = if (p.place == .issues) .showIssues else null,
        .do = .to(p.show),
    };
    const done = cases;
    break :blk .{ .name = .@"Back.Route", .on = .state(.back), .cases = &done, .otherwise = .stay };
};

/// Home, with an action to each route, and the views the routes show.
const views = [_]uim.def.View{
    .{ .name = .Home, .kind = .main, .actions = &.{
        .{ .name = .back, .do = .to(.@"Back.Route") },
        .{ .name = .pane, .do = .to(.@"Pane.Route") },
        .{ .name = .pick, .do = .to(.@"Area.Route"), .payload = Pick },
    } },
    dialog(.History),
    dialog(.Commit),
    dialog(.Issues),
    dialog(.Contents),
    dialog(.Bookmarks),
    dialog(.Notes),
};

fn machineOf(comptime routes: []const uim.def.Route) uim.Machine {
    return .{
        .start = .to(.Home),
        .state = State,
        .conditions = &.{.is(.showIssues, .state(.show_issues))},
        .holds = struct {},
        .views = &views,
        .routes = routes,
    };
}

/// A route whose cases cover every value of a variable that is never null, one of them twice.
const pane_route: uim.def.Route = .{ .name = .@"Pane.Route", .on = .state(.pane), .cases = &.{
    .{ .is = .contents, .do = .to(.Contents) },
    .{ .is = .bookmarks, .do = .to(.Bookmarks) },
    .{ .is = .notes, .do = .to(.Notes) },
    .{ .is = .notes, .do = .stay },
}, .otherwise = .stay };

/// A route on a param, whose cases mix a value with a condition, and a condition alone.
const area_route: uim.def.Route = .{ .name = .@"Area.Route", .on = .param(.area), .cases = &.{
    .{ .is = .notes, .when = .showIssues, .do = .to(.Notes) },
    .{ .is = .bookmarks, .do = .to(.Bookmarks) },
    .{ .when = .showIssues, .do = .to(.Contents) },
}, .otherwise = .stay };

const M = uim.Compiled(machineOf(&.{ back_route, pane_route, area_route }));

/// What a route reads where it is decided.
const RouteCx = struct {
    state: *const M.State,
    view: ?M.View = .Home,
    context: M.Context = .{},
    payload: M.Payload = .none,
    @"error": ?M.ErrorInfo = null,
};

fn taken(route: M.Route, cx: RouteCx) ?usize {
    const cases = M.definition.routes[@backingInt(route)].cases.len;
    for (0..cases) |i| if (M.conditions.routeCase(route, i, cx)) return i;
    return null;
}

test "a route's cases made from a list of enum literals match the value of its variable" {
    const at = struct {
        fn back(b: ?Place, shown: bool) ?usize {
            const s: M.State = .{ .back = b, .show_issues = shown };
            return taken(.@"Back.Route", .{ .state = &s });
        }
    };
    try expectEqual(0, at.back(.history, true));
    try expectEqual(1, at.back(.commit, true));
    try expectEqual(2, at.back(.issues, true));
    // A case's condition holds too: Issues only while they are shown.
    try expectEqual(null, at.back(.issues, false));
    // A value no case names, and null, take the `otherwise`.
    try expectEqual(null, at.back(.files, true));
    try expectEqual(null, at.back(null, true));
}

test "a route on a param reads the context, and a case of a condition alone takes its null" {
    const shown: M.State = .{};
    const hidden: M.State = .{ .show_issues = false };
    try expectEqual(0, taken(.@"Area.Route", .{ .state = &shown, .context = .{ .area = .notes } }));
    try expectEqual(null, taken(.@"Area.Route", .{ .state = &hidden, .context = .{ .area = .notes } }));
    try expectEqual(1, taken(.@"Area.Route", .{ .state = &hidden, .context = .{ .area = .bookmarks } }));
    try expectEqual(2, taken(.@"Area.Route", .{ .state = &shown, .context = .{ .area = .contents } }));
    try expectEqual(2, taken(.@"Area.Route", .{ .state = &shown, .context = .{} }));
    try expectEqual(null, taken(.@"Area.Route", .{ .state = &hidden, .context = .{} }));
}

test "the ways a route by a value takes are worked out at compile time" {
    const ways = M.conditions.ways_taken;
    // Every case of the trail, and the `otherwise` for Files, null and Issues hidden.
    try expectEqualSlices(bool, &.{ true, true, true, true }, ways[@backingInt(M.Route.@"Back.Route")]);
    // Cases that cover every value of a variable that is never null leave the `otherwise`
    // untaken, and a value named twice takes its first case alone.
    try expectEqualSlices(bool, &.{ true, true, true, false, false }, ways[@backingInt(M.Route.@"Pane.Route")]);
    try expectEqualSlices(bool, &.{ true, true, true, true }, ways[@backingInt(M.Route.@"Area.Route")]);
}

test "a route's variable is a variable of the machine, and a case of a value alone has no condition" {
    const c = M.conditions;
    try expectEqual(M.Variable.@"state.back", comptime c.onOf(.@"Back.Route").?);
    try expectEqual(M.Variable.@"param.area", comptime c.onOf(.@"Area.Route").?);
    try expectEqual(null, comptime c.caseOf(.@"Back.Route", 0));
    try expectEqual(M.Condition.showIssues, comptime c.caseOf(.@"Back.Route", 2).?);
    try expectEqual(M.Condition.showIssues, comptime c.caseOf(.@"Area.Route", 2).?);
    // The conditions are those the machine declares: none for a value.
    try expectEqual(1, std.enums.values(M.Condition).len);
}

test "the outline guards a case of a value by the variable, the value and its condition" {
    const O = uim.outline.Outline(M);
    var found: usize = 0;
    for (O.edges) |e| switch (e.place) {
        .route => |r| if (r.route == @backingInt(M.Route.@"Back.Route")) {
            switch (r.case orelse continue) {
                0 => {
                    try expectEqual(M.Variable.@"state.back", e.guard.is.variable);
                    try expectEqualStrings("back", O.variableName(e.guard.is.variable));
                    try expectEqualStrings("history", e.guard.is.value);
                    try expectEqual(null, e.guard.is.when);
                },
                2 => try expectEqual(M.Condition.showIssues, e.guard.is.when.?),
                else => {},
            }
            found += 1;
        } else if (r.route == @backingInt(M.Route.@"Area.Route") and r.case == 2) {
            try expectEqual(M.Condition.showIssues, e.guard.holds);
            found += 1;
        },
        else => {},
    };
    try expectEqual(4, found);
}

test "the machine's page words a case of a value" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try uim.page.write(M, "Routes", null, &out.writer);
    const html = out.written();
    try expect(std.mem.indexOf(u8, html, "Case 1 when <code>back</code> is <code>history</code>") != null);
    try expect(std.mem.indexOf(u8, html, "is <code>issues</code> and <code>showIssues</code>") != null);
}

/// A machine whose route names no variable.
const Plain = uim.Compiled(.{
    .start = .to(.Home),
    .state = State,
    .conditions = &.{.is(.showIssues, .state(.show_issues))},
    .holds = struct {},
    .views = &.{
        .{ .name = .Home, .kind = .main, .actions = &.{.{ .name = .pane, .do = .to(.@"Pane.Route") }} },
        dialog(.Notes),
    },
    .routes = &.{.{
        .name = .@"Pane.Route",
        .cases = &.{.{ .when = .showIssues, .do = .to(.Notes) }},
        .otherwise = .stay,
    }},
});

test "the digest hashes a route's variable and its values only where some route names a variable" {
    // The digest `Plain` had before routes could name a variable.
    try expectEqual(65495885548149667, Plain.digest);
    // A value of a case changes the digest.
    const other = comptime machineOf(&.{ back_route, pane_route, .{
        .name = .@"Area.Route",
        .on = .param(.area),
        .cases = &.{
            .{ .is = .contents, .when = .showIssues, .do = .to(.Notes) },
            .{ .is = .bookmarks, .do = .to(.Bookmarks) },
            .{ .when = .showIssues, .do = .to(.Contents) },
        },
        .otherwise = .stay,
    } });
    try expect(comptime uim.Compiled(other).digest != M.digest);
}

fn expectProblem(comptime machine: uim.Machine, expected: []const u8) !void {
    const problem = comptime uim.Compiled(machine).problem;
    try expectEqualStrings(expected, problem orelse "no problem");
}

/// The machine with `Pane.Route` on `on`, of the one case `case`.
fn routed(comptime on: ?uim.def.Read, comptime case: uim.def.Case) uim.Machine {
    const route: uim.def.Route = .{ .name = .@"Pane.Route", .on = on, .cases = &.{case}, .otherwise = .stay };
    return machineOf(&.{ back_route, route, area_route });
}

test "the checks refuse a value of no variable, of another enum, a variable that is no enum and an empty case" {
    try expectProblem(
        routed(null, .{ .is = .notes, .do = .stay }),
        "routes.Pane.Route.cases[0]: it names the value \"notes\", but its route names no variable, `on`",
    );
    try expectProblem(
        routed(.state(.pane), .{ .is = .history, .do = .stay }),
        "routes.Pane.Route.cases[0]: \"history\" is no value of the state pane, a value_route_test.Pane",
    );
    try expectProblem(
        routed(.state(.show_issues), .{ .is = .yes, .do = .stay }),
        "routes.Pane.Route.on: it reads the state show_issues, a bool; " ++
            "a route decides by an exhaustive enum or an optional of one",
    );
    try expectProblem(
        routed(.params, .{ .is = .notes, .do = .stay }),
        "routes.Pane.Route.on: it reads the params, which a route doesn't have: it reads the context",
    );
    try expectProblem(routed(.state(.nowhere), .{ .is = .notes, .do = .stay }), "routes.Pane.Route.on: " ++
        "the live state has no nowhere");
    try expectProblem(
        routed(.state(.pane), .{ .do = .stay }),
        "routes.Pane.Route.cases[0]: it names neither a value, `is`, nor a condition, `when`",
    );
    try expectProblem(
        routed(.window(.pane), .{ .is = .notes, .do = .stay }),
        "routes.Pane.Route.on: it reads the window's pane, which the state of no kind of window has",
    );
}

test "a case written with its condition alone is still a case" {
    const p: M.State = .{};
    const RouteOf = Plain.conditions;
    try expect(RouteOf.routeCase(.@"Pane.Route", 0, RouteCx{ .state = &p }));
    try expectEqual(Plain.Condition.showIssues, comptime RouteOf.caseOf(.@"Pane.Route", 0).?);
    try expectEqual(null, comptime RouteOf.onOf(.@"Pane.Route"));
}
