//! What a route by the value of a variable relies on: a route names one variable, `on`, an
//! enum or an optional of one, and a case names a value of it, `is`, as an enum literal, with
//! or without a condition, `when`, that must hold too. A machine makes such cases from a list of
//! enum literals at compile time; each value is checked against the variable's enum there; the
//! route is decided at run time by comparing the variable's value with the case's; and the ways
//! it can take are worked out at compile time over every value. The spike stands beside the
//! library, on a route and a window of its own, and a Zig that can't do one of these fails here.
//! It imports none of the library and is in no step of its build: `zig test` runs it.

const std = @import("std");

/// A name in a machine, an enum literal, as `uim.def.Name`.
const Name = @TypeOf(.name);

/// A case: the value of the route's variable it matches, the condition that must hold too, or
/// both; and where it leads.
const Case = struct {
    when: ?Name = null,
    is: ?Name = null,
    do: Name,
};

/// A route: the variable its cases' values are of, a field of `Window`, and its cases.
const Route = struct {
    name: Name,
    on: ?Name = null,
    cases: []const Case,
    otherwise: Name,
};

const Place = enum { history, commit, issues, files };
const Pane = enum { contents, bookmarks, notes };

/// What the conditions and the routes read: a window's state.
const Window = struct {
    back: ?Place = null,
    pane: Pane = .contents,
    showIssues: bool = true,
};

/// The functions of the conditions a case's `when` names.
const conditions = struct {
    pub fn showIssues(w: Window) bool {
        return w.showIssues;
    }
};

/// The places of a trail, each with the operation that shows it, as a machine writes them once:
/// enum literals, from which the cases are made.
const places = [_]struct { place: Name, show: Name }{
    .{ .place = .history, .show = .@"Op.ShowHistory" },
    .{ .place = .commit, .show = .@"Op.ShowCommit" },
    .{ .place = .issues, .show = .@"Op.ShowIssues" },
};

/// The route of the trail, its cases made from `places`; Issues only while they are shown.
fn trailRoute(comptime on: Name) Route {
    comptime {
        var cases: [places.len]Case = undefined;
        for (places, &cases) |p, *c| c.* = .{
            .is = p.place,
            .when = if (p.place == .issues) .showIssues else null,
            .do = p.show,
        };
        const done = cases;
        return .{ .name = .@"Back.Route", .on = on, .cases = &done, .otherwise = .@"Op.ShowChanges" };
    }
}

/// A route whose cases cover every value of a variable that is never null, one of them twice.
const pane_route: Route = .{ .name = .@"Pane.Route", .on = .pane, .cases = &.{
    .{ .is = .contents, .do = .@"Op.ShowContents" },
    .{ .is = .bookmarks, .do = .@"Op.ShowBookmarks" },
    .{ .is = .notes, .do = .@"Op.ShowNotes" },
    .{ .is = .notes, .do = .@"Op.ShowNotesAgain" },
}, .otherwise = .@"Op.ShowContents" };

/// The enum of the variable `on`, without its `?`.
fn EnumOf(comptime on: Name) type {
    const T = @FieldType(Window, @tagName(on));
    return switch (@typeInfo(T)) {
        .optional => |o| o.child,
        else => T,
    };
}

/// What the checks say of `r`: null where it is right.
fn problem(comptime r: Route) ?[]const u8 {
    comptime {
        const on = r.on orelse {
            for (r.cases) |c| if (c.is != null) return "a case names a value, and its route names no variable";
            return null;
        };
        if (!@hasField(Window, @tagName(on))) return "the window has no " ++ @tagName(on);
        const E = EnumOf(on);
        if (@typeInfo(E) != .@"enum") return @tagName(on) ++ " is no enum";
        for (r.cases) |c| {
            if (c.is == null and c.when == null) return "a case names neither a value nor a condition";
            if (c.is) |v| if (!@hasField(E, @tagName(v))) return @tagName(v) ++ " is no value of " ++ @tagName(on);
        }
        return null;
    }
}

/// Does the case `c` of `r` hold in `w`: its value is the variable's, and its condition holds?
fn caseHolds(comptime r: Route, comptime c: Case, w: Window) bool {
    if (c.is) |v| {
        const E = EnumOf(r.on.?);
        if (@field(w, @tagName(r.on.?)) != @field(E, @tagName(v))) return false;
    }
    if (c.when) |n| if (!@field(conditions, @tagName(n))(w)) return false;
    return true;
}

/// The way `r` takes in `w`: the place of the first case that holds, or `cases.len` for its
/// `otherwise`.
fn way(comptime r: Route, w: Window) usize {
    if (comptime problem(r)) |p| @compileError(p);
    inline for (r.cases, 0..) |c, i| if (caseHolds(r, c, w)) return i;
    return r.cases.len;
}

/// The ways `r` can take, a flag per case and one for its `otherwise`, tried at compile time
/// over every value of its variable, null too where it is optional, and of `showIssues`.
fn waysTaken(comptime r: Route) [r.cases.len + 1]bool {
    comptime {
        const on = r.on.?;
        const T = @FieldType(Window, @tagName(on));
        const E = EnumOf(on);
        var values: []const T = &.{};
        for (std.enums.values(E)) |v| values = values ++ .{@as(T, v)};
        if (@typeInfo(T) == .optional) values = values ++ .{@as(T, null)};
        var out: [r.cases.len + 1]bool = @splat(false);
        for (values) |v| for ([_]bool{ false, true }) |shown| {
            var w: Window = .{ .showIssues = shown };
            @field(w, @tagName(on)) = v;
            out[way(r, w)] = true;
        };
        return out;
    }
}

test "a route's cases made from a list of enum literals match the values of its variable" {
    const back = comptime trailRoute(.back);
    try std.testing.expectEqual(null, comptime problem(back));
    try std.testing.expectEqual(0, way(back, .{ .back = .history }));
    try std.testing.expectEqual(1, way(back, .{ .back = .commit }));
    try std.testing.expectEqual(2, way(back, .{ .back = .issues }));
    // A case's condition holds too: Issues only while they are shown.
    try std.testing.expectEqual(3, way(back, .{ .back = .issues, .showIssues = false }));
    // A value no case names, and null, take the `otherwise`.
    try std.testing.expectEqual(3, way(back, .{ .back = .files }));
    try std.testing.expectEqual(3, way(back, .{ .back = null }));
}

test "the ways a route by a value takes are worked out at compile time" {
    // Every case of the trail, and the `otherwise` for Files, null and Issues hidden.
    try std.testing.expectEqual([_]bool{ true, true, true, true }, comptime waysTaken(trailRoute(.back)));
    // Cases that cover every value leave the `otherwise` untaken, and a value named twice
    // takes its first case alone.
    try std.testing.expectEqual([_]bool{ true, true, true, false, false }, comptime waysTaken(pane_route));
}

test "the checks find a value that is not the variable's and a variable that is no enum" {
    const wrong_value: Route = .{
        .name = .R,
        .on = .pane,
        .cases = &.{.{ .is = .history, .do = .A }},
        .otherwise = .B,
    };
    try std.testing.expectEqualStrings("history is no value of pane", comptime problem(wrong_value).?);
    const no_enum: Route = .{ .name = .R, .on = .showIssues, .cases = &.{.{ .is = .yes, .do = .A }}, .otherwise = .B };
    try std.testing.expectEqualStrings("showIssues is no enum", comptime problem(no_enum).?);
    const no_variable: Route = .{ .name = .R, .cases = &.{.{ .is = .notes, .do = .A }}, .otherwise = .B };
    try std.testing.expectEqualStrings(
        "a case names a value, and its route names no variable",
        comptime problem(no_variable).?,
    );
    const neither: Route = .{ .name = .R, .on = .pane, .cases = &.{.{ .do = .A }}, .otherwise = .B };
    try std.testing.expectEqualStrings("a case names neither a value nor a condition", comptime problem(neither).?);
}

test "a case written as today, with its condition alone, is still a case" {
    const today: Route = .{ .name = .R, .cases = &.{.{ .when = .showIssues, .do = .A }}, .otherwise = .B };
    try std.testing.expectEqual(null, comptime problem(today));
    try std.testing.expectEqual(0, way(today, .{}));
    try std.testing.expectEqual(1, way(today, .{ .showIssues = false }));
}
