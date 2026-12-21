//! The outline of a machine (`uim.Outline`): a node for every value of each enum of the machine
//! that names a kind of window, a view, a route, an operation, an effect, a task or a source, and
//! an edge for every target `machine.targetsOf` lists, each once, with the condition that guards
//! it, checked on each machine of the files of `test/` that hold machines alone, and on a machine
//! of its own, whose outline is checked by name.

const std = @import("std");
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const expectEqualDeep = std.testing.expectEqualDeep;

const Place = uim.machine.Place;
const Target = uim.machine.Target;
const Kind = uim.outline.Kind;
const Index = uim.machine.Index;

/// The files of `test/` that hold machines and no tests, whose import runs no test twice, but
/// `options_machine.zig`, which reads a module its own build gives it.
const machine_files = .{
    @import("header_machine.zig"),
    @import("host_machine.zig"),
    @import("large_machine.zig"),
    @import("late_types_machine.zig"),
    @import("many_actions_machine.zig"),
    @import("many_reasons_machine.zig"),
    @import("places_machine.zig"),
    @import("reasons_machine.zig"),
    @import("runtime_machines.zig"),
    @import("sim_machines.zig"),
    @import("sometimes_machine.zig"),
    @import("typed_machine.zig"),
    @import("windows_machine.zig"),
};

test "the outline of each machine has every node and every target once, with its condition" {
    inline for (machine_files) |file| {
        const found = comptime machinesIn(file);
        try expect(found.len > 0);
        inline for (found) |M| try expectWhole(M);
    }
    try expectWhole(Notes);
}

/// The compiled machines a file declares, at its top or in a namespace at its top.
fn machinesIn(comptime file: type) []const type {
    var out: []const type = &.{};
    for (@typeInfo(file).@"struct".decl_names) |name| {
        const decl = @field(file, name);
        if (@TypeOf(decl) != type or @typeInfo(decl) != .@"struct") continue;
        if (isCompiled(decl)) {
            out = out ++ .{decl};
            continue;
        }
        for (@typeInfo(decl).@"struct".decl_names) |inner| {
            const held = @field(decl, inner);
            if (@TypeOf(held) == type and @typeInfo(held) == .@"struct" and isCompiled(held)) out = out ++ .{held};
        }
    }
    return out;
}

fn isCompiled(comptime T: type) bool {
    return @hasDecl(T, "machine") and @TypeOf(T.machine) == uim.machine.Tables and @hasDecl(T, "definition");
}

/// The enum of `M` whose values are the nodes of `kind`.
fn EnumOf(comptime M: type, comptime kind: Kind) type {
    return switch (kind) {
        .window => M.WindowKind,
        .view => M.View,
        .route => M.Route,
        .operation => M.Operation,
        .effect => M.Effect,
        .task => M.Task,
        .source => M.Source,
    };
}

fn expectWhole(comptime M: type) !void {
    const O = uim.Outline(M);

    // A node for every value of each enum, by its name, each once.
    var total: usize = 0;
    inline for (@typeInfo(Kind).@"enum".field_names) |kind_name| {
        const kind = @field(Kind, kind_name);
        const E = EnumOf(M, kind);
        inline for (@typeInfo(E).@"enum".field_names, 0..) |name, i| {
            const node = O.nodes[O.nodeOf(kind, i)];
            try expectEqual(kind, node.kind);
            try expectEqual(i, node.index);
            try expectEqualStrings(name, node.name);
        }
        total += @typeInfo(E).@"enum".field_names.len;
    }
    try expectEqual(total, O.nodes.len);

    // An edge for every target, each once, in the order `targetsOf` lists them.
    const placed = comptime uim.machine.targetsOf(&M.machine);
    const held = comptime uim.machine.withHeld(placed);
    try expectEqual(placed.len, O.edges.len);
    const expected = comptime expectedEdges(M, O, placed);
    for (O.edges, placed, expected) |e, p, x| {
        try expectEqualDeep(p.place, e.place);
        try expectEqualDeep(p.target, e.target);
        try expectEqualDeep(x.guard, e.guard);
        try expectEqual(x.from, e.from);
        try expectEqual(x.action, e.action);
        // The nodes it leads to: those the target and each it holds name, each once.
        for (e.to, 0..) |n, i| try expect(std.mem.indexOfScalar(Index, e.to[0..i], n) == null);
        var named: usize = 0;
        for (held) |h| if (std.meta.eql(h.place, p.place)) if (namedBy(O, h.target)) |n| {
            try expect(std.mem.indexOfScalar(Index, e.to, n) != null);
            named += 1;
        };
        try expect(e.to.len <= named);
    }

    // Each node lists the edges that lead to it and those of its places, each once, in order.
    for (O.nodes, 0..) |node, n| {
        var into: usize = 0;
        var out: usize = 0;
        for (O.edges, 0..) |e, ei| {
            if (std.mem.indexOfScalar(Index, e.to, @intCast(n)) != null) {
                try expectEqual(ei, node.into[into]);
                into += 1;
            }
            if (e.from == @as(Index, @intCast(n))) {
                try expectEqual(ei, node.out[out]);
                out += 1;
            }
        }
        try expectEqual(into, node.into.len);
        try expectEqual(out, node.out.len);
    }

    // A use for every task, effect and dialog a node or an action names beside its targets, in
    // the order of the tables, and each node lists those that name it and those of it, in order.
    const expected_uses = comptime expectedUses(M, O);
    try expectEqual(expected_uses.len, O.uses.len);
    for (O.uses, expected_uses) |u, x| try expectEqualDeep(x, u);
    for (O.nodes, 0..) |node, n| {
        var used_by: usize = 0;
        var uses: usize = 0;
        for (O.uses, 0..) |u, ui| {
            if (u.to == n) {
                try expectEqual(ui, node.used_by[used_by]);
                used_by += 1;
            }
            if (u.from == @as(Index, @intCast(n))) {
                try expectEqual(ui, node.uses[uses]);
                uses += 1;
            }
        }
        try expectEqual(used_by, node.used_by.len);
        try expectEqual(uses, node.uses.len);
    }

    // An operation has its mode as its author wrote it; a node of another kind has none.
    inline for (M.definition.operations, 0..) |op, oi| {
        try expectEqual(op.mode, O.nodes[O.nodeOf(.operation, oi)].mode.?);
    }
    for (O.nodes) |node| if (node.kind != .operation) try expectEqual(null, node.mode);
}

/// The uses of `M`, read from the machine as its author wrote it.
fn expectedUses(comptime M: type, comptime O: type) []const O.Use {
    @setEvalBranchQuota(100_000_000);
    const d = M.definition;
    var out: []const O.Use = &.{};
    for (d.global) |a| out = out ++ writtenActionUses(M, O, null, a);
    for (d.app) |a| out = out ++ writtenActionUses(M, O, null, a);
    for (d.views, 0..) |v, vi| for (v.actions) |a| {
        out = out ++ writtenActionUses(M, O, O.nodeOf(.view, vi), a);
    };
    for (d.operations, 0..) |op, oi| {
        const from = O.nodeOf(.operation, oi);
        out = out ++ usesNamed(M, O, .lists, from, null, .effect, op.effects) ++
            usesNamed(M, O, .asks, from, null, .view, op.asks) ++
            usesNamed(M, O, .starts, from, null, .task, op.starts) ++
            usesNamed(M, O, .stops, from, null, .task, op.stops);
    }
    for (d.tasks, 0..) |task, ti| {
        out = out ++ usesNamed(M, O, .runs, O.nodeOf(.task, ti), null, .operation, &.{task.op});
    }
    for (d.sources, 0..) |s, si| out = out ++ usesNamed(M, O, .starts, O.nodeOf(.source, si), null, .task, s.starts);
    return out;
}

fn writtenActionUses(
    comptime M: type,
    comptime O: type,
    comptime from: ?Index,
    comptime a: uim.def.Action,
) []const O.Use {
    const action = @field(M.Action, @tagName(a.name));
    return usesNamed(M, O, .starts, from, action, .task, a.starts) ++
        usesNamed(M, O, .stops, from, action, .task, a.stops);
}

/// A use of `kind` of `from` for each of `names`, the names of nodes of `of`.
fn usesNamed(
    comptime M: type,
    comptime O: type,
    comptime kind: uim.outline.UseKind,
    comptime from: ?Index,
    comptime action: ?M.Action,
    comptime of: Kind,
    comptime names: []const uim.def.Name,
) []const O.Use {
    var out: []const O.Use = &.{};
    for (names) |name| {
        const to = O.nodeOf(of, @backingInt(@field(EnumOf(M, of), @tagName(name))));
        out = out ++ .{O.Use{ .kind = kind, .from = from, .action = action, .to = to }};
    }
    return out;
}

/// The node `target` names itself, not through a target it holds.
fn namedBy(comptime O: type, target: Target) ?Index {
    return switch (target) {
        .view => |v| O.nodeOf(.view, v),
        .route => |r| O.nodeOf(.route, r),
        .operation => |o| O.nodeOf(.operation, o),
        .open, .open_each, .reopen, .reopen_with => |k| O.nodeOf(.window, k),
        .open_as => |x| O.nodeOf(.window, x.kind),
        .open_at, .open_with => |x| O.nodeOf(.window, x.kind),
        .over => |x| O.nodeOf(.view, x.view),
        .back, .home, .stay, .quit, .close, .replace, .cancel_of => null,
    };
}

/// What an edge is expected to hold at a place, beside its target.
fn Expected(comptime M: type, comptime O: type) type {
    return struct { guard: O.Guard, from: ?Index, action: ?M.Action };
}

fn fromOf(comptime O: type, comptime place: Place) ?Index {
    return switch (place) {
        .start, .machine_error => null,
        .window_start => |k| O.nodeOf(.window, k),
        .kind_error => |e| O.nodeOf(.window, e.of),
        .action => |a| if (a.of == .view) O.nodeOf(.view, a.of.view) else null,
        .requires => |v| O.nodeOf(.view, v),
        .route => |r| O.nodeOf(.route, r.route),
        .then => |o| O.nodeOf(.operation, o),
        .operation_error => |e| O.nodeOf(.operation, e.of),
    };
}

fn actionOf(comptime M: type, comptime place: Place) ?M.Action {
    const a = switch (place) {
        .action => |a| a,
        else => return null,
    };
    const t = &M.machine;
    return uim.machine.toEnum(M.Action, switch (a.of) {
        .global => t.global[a.place].action,
        .app => t.app[a.place].def.action,
        .view => |v| t.views[v].actions[a.place].action,
    });
}

/// What the edge of each place holds: the node it is of, its action, and its guard, as the compiled
/// machine's `conditions` name the condition there.
fn expectedEdges(
    comptime M: type,
    comptime O: type,
    comptime placed: []const uim.machine.Placed,
) []const Expected(M, O) {
    @setEvalBranchQuota(100_000_000);
    var out: [placed.len]Expected(M, O) = undefined;
    for (&out, placed) |*x, p| x.* = .{
        .guard = guardOf(M, O, p.place),
        .from = fromOf(O, p.place),
        .action = actionOf(M, p.place),
    };
    const done = out;
    return &done;
}

fn guardOf(comptime M: type, comptime O: type, comptime place: Place) O.Guard {
    const t = &M.machine;
    const C = M.conditions;
    return switch (place) {
        .start, .window_start, .then => .none,
        .action => |a| holds(O, switch (a.of) {
            .view => |v| C.whenOf(@fromBackingInt(v), @fromBackingInt(t.views[v].actions[a.place].action)),
            .app => C.appWhenOf(@fromBackingInt(t.app[a.place].def.action)),
            .global => globalWhen(M, a.place),
        }),
        .requires => |v| .{ .fails = C.requiresOf(@fromBackingInt(v)) orelse
            @field(M.Condition, @tagName(M.definition.views[v].opens.?.when)) },
        // The machines here have no route by a value: each case names a condition.
        .route => |r| if (r.case) |c| .{ .holds = C.caseOf(@fromBackingInt(r.route), c).? } else .none,
        .operation_error => |e| errorGuard(O, t.operations[e.of].errors[e.place]),
        .kind_error => |e| errorGuard(O, t.windows[e.of].errors[e.place]),
        .machine_error => |i| errorGuard(O, t.errors[i]),
    };
}

fn holds(comptime O: type, comptime condition: anytype) O.Guard {
    return if (condition) |c| .{ .holds = c } else .none;
}

/// The `when` of the global action at `place`, where a view takes it, or as written where none
/// does.
fn globalWhen(comptime M: type, comptime place: usize) ?M.Condition {
    const t = &M.machine;
    for (t.views, 0..) |v, vi| for (v.accepts) |info| {
        if (!info.app and info.source == null and info.place == place) {
            return M.conditions.whenOf(@fromBackingInt(vi), @fromBackingInt(info.def.action));
        }
    };
    const name = M.definition.global[place].when orelse return null;
    return @field(M.Condition, @tagName(name));
}

/// The guard of an error route: the value of the machine's `Error` enum it names, or every other.
fn errorGuard(comptime O: type, comptime route: uim.machine.ErrorRoute) O.Guard {
    return if (route.@"error") |e| .{ .@"error" = @fromBackingInt(e) } else .any_error;
}

// A machine with a place of every kind, and its outline checked by name.

const State = struct { ready: bool = true, shown: bool = false };

const conditions = struct {
    pub fn ready(r: bool) bool {
        return r;
    }
    pub fn shown(s: bool) bool {
        return s;
    }
};

const notes: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .conditions = &.{
        .{ .name = .ready, .reads = &.{.state(.ready)} },
        .{ .name = .shown, .reads = &.{.state(.shown)} },
    },
    .holds = conditions,
    .global = &.{.{ .name = .help, .do = .to(.Help) }},
    .app = &.{.{ .name = .quit, .do = .quit }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .global = true, .actions = &.{
            .{ .name = .pick, .do = .to(.@"Pick.Route"), .when = .ready },
            .{ .name = .sync, .do = .to(.@"Op.Sync") },
            .{ .name = .@"sync.stop", .do = .cancelOf(.@"Op.Sync", .stay) },
            .{ .name = .save, .do = .to(.@"Op.Save"), .then = .to(.List) },
        } },
        .{ .name = .List, .kind = .main, .actions = &.{
            .{ .name = .home, .do = .to(.Home) },
            .{ .name = .refresh, .do = .stay, .starts = &.{.Refresh} },
        } },
        .{ .name = .Help, .kind = .dialog, .actions = &.{.{ .name = .done, .do = .back }} },
        .{ .name = .Confirm, .kind = .dialog, .actions = &.{
            .{ .name = .yes, .do = .answer },
            .{ .name = .no, .do = .cancel },
        } },
        .{
            .name = .Detail,
            .kind = .dialog,
            .requires = .{ .holds = .ready, .otherwise = .back },
            .actions = &.{.{ .name = .done, .do = .back }},
        },
        .{ .name = .Notice, .kind = .dialog, .opens = .{ .when = .shown }, .actions = &.{
            .{ .name = .reload, .do = .to(.@"Op.Load") },
        } },
    },
    .routes = &.{.{ .name = .@"Pick.Route", .cases = &.{
        .{ .when = .shown, .do = .over(.List, .to(.Detail)) },
    }, .otherwise = .to(.List) }},
    .operations = &.{
        .{
            .name = .@"Op.Sync",
            .mode = .detached,
            .then = .stay,
            .cancellable = true,
            .effects = &.{.Work},
            .asks = &.{.Confirm},
            .starts = &.{.Refresh},
        },
        .{ .name = .@"Op.Save", .then = .stay, .effects = &.{.Work}, .stops = &.{.Refresh}, .errors = &.{
            .{ .name = .Denied, .do = .to(.Help) },
        } },
        .{ .name = .@"Op.Load", .mode = .concurrent, .then = .stay, .cancellable = true, .effects = &.{.Work} },
    },
    .effects = &.{.{ .name = .Work }},
    .tasks = &.{.{ .name = .Refresh, .op = .@"Op.Load" }},
    .sources = &.{.{ .name = .Ticks, .starts = &.{.Refresh} }},
    .errors = &.{ .{ .name = .Cancelled, .do = .stay, .quiet = true }, .{ .name = .any, .do = .stay } },
};

const Notes = uim.Compiled(notes);
const NotesOutline = uim.Outline(Notes);

/// The node of `kind` called `name`.
fn nodeNamed(kind: Kind, name: []const u8) uim.outline.Node {
    for (NotesOutline.nodes) |n| if (n.kind == kind and std.mem.eql(u8, n.name, name)) return n;
    unreachable;
}

/// The names of the nodes an edge leads to.
fn namesTo(e: NotesOutline.Edge, buffer: [][]const u8) []const []const u8 {
    for (e.to, 0..) |n, i| buffer[i] = NotesOutline.nodes[n].name;
    return buffer[0..e.to.len];
}

/// The edges at the places of the action `action`: its `do`, and its `then` where it has one.
fn edgesOf(action: Notes.Action, buffer: []NotesOutline.Edge) []const NotesOutline.Edge {
    var len: usize = 0;
    for (NotesOutline.edges) |e| if (e.action == action) {
        buffer[len] = e;
        len += 1;
    };
    return buffer[0..len];
}

test "an outline names each node, where each edge stands, where it leads and what guards it" {
    var names: [4][]const u8 = undefined;
    var found: [4]NotesOutline.Edge = undefined;

    // The start, in no node, opens the kind `main` of a machine that names none, which starts at Home.
    const start = NotesOutline.edges[0];
    try expect(start.place == .start);
    try expectEqual(null, start.from);
    try expectEqualDeep(&[_][]const u8{"main"}, namesTo(start, &names));
    const main = nodeNamed(.window, "main");
    try expectEqual(1, main.out.len);
    try expectEqualDeep(&[_][]const u8{"Home"}, namesTo(NotesOutline.edges[main.out[0]], &names));

    // A view's action with a `when` leads to a route, which leads on by its case or its otherwise.
    const pick = edgesOf(.pick, &found);
    try expectEqual(1, pick.len);
    try expectEqualStrings("Home", NotesOutline.nodes[pick[0].from.?].name);
    try expectEqualDeep(NotesOutline.Guard{ .holds = .ready }, pick[0].guard);
    try expectEqualDeep(&[_][]const u8{"Pick.Route"}, namesTo(pick[0], &names));
    const route = nodeNamed(.route, "Pick.Route");
    try expectEqual(2, route.out.len);
    const case = NotesOutline.edges[route.out[0]];
    try expectEqualDeep(NotesOutline.Guard{ .holds = .shown }, case.guard);
    try expectEqualDeep(&[_][]const u8{ "List", "Detail" }, namesTo(case, &names));
    const otherwise = NotesOutline.edges[route.out[1]];
    try expectEqualDeep(NotesOutline.Guard.none, otherwise.guard);
    try expectEqualDeep(&[_][]const u8{"List"}, namesTo(otherwise, &names));

    // An action's `do` and its `then`, both under its `when`, which it has none of.
    const save = edgesOf(.save, &found);
    try expectEqual(2, save.len);
    try expectEqualDeep(&[_][]const u8{"Op.Save"}, namesTo(save[0], &names));
    try expectEqualDeep(&[_][]const u8{"List"}, namesTo(save[1], &names));
    try expect(save[1].place.action.then);
    try expectEqualDeep(NotesOutline.Guard.none, save[1].guard);

    // The global and the app's actions stand in no node; a `.cancelOf` leads to no operation.
    const help = edgesOf(.help, &found);
    try expectEqual(1, help.len);
    try expectEqual(null, help[0].from);
    const quit = edgesOf(.quit, &found);
    try expectEqual(1, quit.len);
    try expectEqual(null, quit[0].from);
    try expectEqual(0, quit[0].to.len);
    const stop = edgesOf(.@"sync.stop", &found);
    try expectEqual(1, stop.len);
    try expectEqualStrings("Home", NotesOutline.nodes[stop[0].from.?].name);
    try expectEqual(0, stop[0].to.len);

    // A view's `requires`, and the dialog the model opens, are left where their condition fails.
    const detail = nodeNamed(.view, "Detail");
    try expectEqual(2, detail.out.len);
    try expectEqualDeep(NotesOutline.Guard{ .fails = .ready }, NotesOutline.edges[detail.out[1]].guard);
    const notice = nodeNamed(.view, "Notice");
    try expectEqual(2, notice.out.len);
    try expectEqualDeep(NotesOutline.Guard{ .fails = .shown }, NotesOutline.edges[notice.out[1]].guard);
    try expectEqual(0, notice.into.len);

    // An operation's `then` and its error routes, and the machine's, by their errors.
    const op_save = nodeNamed(.operation, "Op.Save");
    try expectEqual(2, op_save.out.len);
    try expectEqualDeep(NotesOutline.Guard.none, NotesOutline.edges[op_save.out[0]].guard);
    try expectEqualDeep(NotesOutline.Guard{ .@"error" = .Denied }, NotesOutline.edges[op_save.out[1]].guard);
    const last = NotesOutline.edges[NotesOutline.edges.len - 1];
    try expectEqual(null, last.from);
    try expectEqualDeep(NotesOutline.Guard.any_error, last.guard);

    // What leads to a node: Help, by the global action and the error route.
    const into_help = nodeNamed(.view, "Help").into;
    try expectEqual(2, into_help.len);
    try expectEqual(Notes.Action.help, NotesOutline.edges[into_help[0]].action.?);
    try expect(NotesOutline.edges[into_help[1]].place == .operation_error);

    // The effects, the tasks and the sources are nodes that no target leads to.
    try expectEqual(0, nodeNamed(.effect, "Work").into.len);
    try expectEqual(0, nodeNamed(.task, "Refresh").into.len);
    try expectEqual(0, nodeNamed(.source, "Ticks").into.len);
}

/// The names of the nodes `node`'s uses of `kind` name, and the actions of those that have one.
fn usedNames(node: uim.outline.Node, kind: uim.outline.UseKind, buffer: [][]const u8) []const []const u8 {
    var len: usize = 0;
    for (node.uses) |ui| {
        const u = NotesOutline.uses[ui];
        if (u.kind != kind) continue;
        buffer[len] = NotesOutline.nodes[u.to].name;
        len += 1;
    }
    return buffer[0..len];
}

test "an outline names the tasks, the operations, the effects and the dialogs that nodes use" {
    var names: [4][]const u8 = undefined;

    // An operation lists its effects, asks with its dialogs, starts and stops tasks, in its mode.
    const sync = nodeNamed(.operation, "Op.Sync");
    try expectEqual(uim.machine.Mode.detached, sync.mode.?);
    try expectEqualDeep(&[_][]const u8{"Work"}, usedNames(sync, .lists, &names));
    try expectEqualDeep(&[_][]const u8{"Confirm"}, usedNames(sync, .asks, &names));
    try expectEqualDeep(&[_][]const u8{"Refresh"}, usedNames(sync, .starts, &names));
    try expectEqualDeep(&[_][]const u8{"Refresh"}, usedNames(nodeNamed(.operation, "Op.Save"), .stops, &names));
    try expectEqual(uim.machine.Mode.concurrent, nodeNamed(.operation, "Op.Load").mode.?);
    try expectEqual(null, nodeNamed(.view, "Home").mode);

    // A task runs its operation; an action and a source start it.
    const refresh = nodeNamed(.task, "Refresh");
    try expectEqualDeep(&[_][]const u8{"Op.Load"}, usedNames(refresh, .runs, &names));
    try expectEqual(1, nodeNamed(.operation, "Op.Load").used_by.len);
    try expectEqualDeep(&[_][]const u8{"Refresh"}, usedNames(nodeNamed(.source, "Ticks"), .starts, &names));
    try expectEqualDeep(&[_][]const u8{"Refresh"}, usedNames(nodeNamed(.view, "List"), .starts, &names));
    try expectEqual(4, refresh.used_by.len);
    const by_list = NotesOutline.uses[refresh.used_by[0]];
    try expectEqual(Notes.Action.refresh, by_list.action.?);
    try expectEqualStrings("List", NotesOutline.nodes[by_list.from.?].name);

    // The effect is listed by each operation, and the dialog asked with by one.
    try expectEqual(3, nodeNamed(.effect, "Work").used_by.len);
    try expectEqual(1, nodeNamed(.view, "Confirm").used_by.len);
}
