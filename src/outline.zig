//! `Outline(M)`: a compiled machine `M` listed whole, as nodes and the edges between them, for a
//! tool that shows the machine: a node for each kind of window, view, route, operation, effect,
//! task and source, by its name, and an edge for each target of the tables
//! (`machine.targetsOf`), from the node its place is of to the nodes it leads to, with what
//! guards it. Beside the targets, a use for each node one names that no target leads to: a task
//! an action, an operation or a source starts or stops, the operation a task runs, an effect an
//! operation lists and a dialog it asks with. Each node lists the edges and the uses that lead to
//! it and those that are of it, and an operation its mode.
//!
//! It is made at compile time from `M.machine` and the machine as its author wrote it, and holds
//! names and indices alone: no type and no value of the machine. It reads nothing at run time.

const std = @import("std");
const def = @import("def.zig");
const m = @import("machine.zig");
const Index = m.Index;

/// What a node of an outline is: a value of which enum of the compiled machine.
pub const Kind = enum { window, view, route, operation, effect, task, source };

/// A kind of window, a view, a route, an operation, an effect, a task or a source.
pub const Node = struct {
    kind: Kind,
    /// Its index in its table: the value of its enum of the compiled machine.
    index: Index,
    name: []const u8,
    /// The edges that lead to it, by their place in `edges`, each once, in their order.
    into: []const Index,
    /// The edges whose place is of it, by their place in `edges`, in their order.
    out: []const Index,
    /// The uses that name it, by their place in `uses`, in their order.
    used_by: []const Index,
    /// The uses that are of it, by their place in `uses`, in their order.
    uses: []const Index,
    /// The mode of an operation; null for a node of another kind.
    mode: ?m.Mode,
};

/// How a use's node, or action, uses the node it names.
pub const UseKind = enum {
    /// An action, an operation or a source starts the task beside it (`starts`).
    starts,
    /// An action or an operation starts the task in every window of its kind
    /// (`starts_everywhere`).
    starts_everywhere,
    /// An action or an operation cancels the calls of the task (`stops`).
    stops,
    /// A task runs the operation.
    runs,
    /// An operation lists the effect: the app core's `step` may ask for it in a call of it.
    lists,
    /// An operation may ask the person with the view, a dialog (`asks`).
    asks,
};

/// The outline of the compiled machine `M`.
pub fn Outline(comptime M: type) type {
    return struct {
        /// A target of the tables, with where it stands and where it leads.
        pub const Edge = struct {
            /// Where the target stands.
            place: m.Place,
            /// The node the place is of, by its place in `nodes`: the kind of window of its `start`
            /// and its error routes, the view of its own action and its `requires`, the route of a
            /// case or its `otherwise`, the operation of its `then` and its error routes. Null for
            /// the machine's start and error routes, and for a global or an app action, which
            /// stand in no one node.
            from: ?Index,
            /// The action of an action's `do` or `then`; null at another place.
            action: ?M.Action,
            /// The target as the tables hold it.
            target: m.Target,
            /// The nodes the target leads to, by their place in `nodes`, each once, in the order it
            /// goes to them: the view, route or operation it names, the kind of window it opens or
            /// reopens, the view an `.over` shows, and those of the target an `.openAt`, an
            /// `.openWith`, an `.over`, a `.replace` or a `.cancelOf` goes on at. The operation a
            /// `.cancelOf` cancels is not among them. None for `.back`, `.home`, `.stay`, `.quit`
            /// and `.close`.
            to: []const Index,
            guard: Guard,
        };

        /// A node that a node, or an action, names beside its targets.
        pub const Use = struct {
            kind: UseKind,
            /// The node it is of, by its place in `nodes`: the view of its own action, the
            /// operation, the task or the source. Null for a global or an app action, which stands
            /// in no one node.
            from: ?Index,
            /// The action that starts or stops a task; null for a use of another node.
            action: ?M.Action,
            /// The node it names, by its place in `nodes`.
            to: Index,
        };

        /// What the machine takes an edge on.
        pub const Guard = union(enum) {
            /// Nothing more than reaching its place: the start, the `then` of an operation, an
            /// action without a `when`, and the `otherwise` of a route, where none of its cases
            /// holds.
            none,
            /// The condition holds: the `when` of an action, for its `do` and its `then`, and the
            /// `when` of a case of a route that names no value.
            holds: M.Condition,
            /// The route's variable has the value, and the condition holds where the case names
            /// one too: a case of a route that names a value, `is`.
            is: Value,
            /// The condition doesn't hold: the `requires` of a view, and the condition a dialog
            /// the model opens opens on.
            fails: M.Condition,
            /// The call ended with the error: an error route that names it.
            @"error": M.Error,
            /// The call ended with an error no route before it names: an error route `.any`.
            any_error,
        };

        /// A case of a route that names a value of the route's variable.
        pub const Value = struct {
            /// The route's variable, its `on`.
            variable: M.Variable,
            /// The name of the value, a value of the variable's enum.
            value: []const u8,
            /// The condition the case names beside the value, its `when`; null for none.
            when: ?M.Condition,
        };

        /// The name of the variable `v` in words: the path of a value of the state or of a
        /// window's, or the name of a param or of a projection, such as `trail.back`; the
        /// view, the context, … by that name.
        pub fn variableName(v: M.Variable) []const u8 {
            const name = @tagName(v);
            const dot = std.mem.indexOfScalar(u8, name, '.') orelse return name;
            return name[dot + 1 ..];
        }

        const t = &M.machine;
        const d = M.definition;

        /// How many nodes of each kind there are, in the order of `Kind`.
        const counts = [_]usize{
            t.windows.len, t.views.len, t.routes.len,  t.operations.len,
            t.effects.len, t.tasks.len, t.sources.len,
        };

        /// The place in `nodes` of the first node of each kind.
        const firsts: [counts.len]Index = blk: {
            var out: [counts.len]Index = undefined;
            var at = 0;
            for (&out, counts) |*first, n| {
                first.* = at;
                at += n;
            }
            break :blk out;
        };

        /// The place in `nodes` of the node of `kind` with the index `index` in its table, the
        /// value of its enum.
        pub fn nodeOf(kind: Kind, index: usize) Index {
            return @intCast(firsts[@backingInt(kind)] + index);
        }

        /// Every edge, one for each target `machine.targetsOf` lists, in its order.
        pub const edges: []const Edge = blk: {
            @setEvalBranchQuota(100_000_000);
            const placed = m.targetsOf(t);
            var out: [placed.len]Edge = undefined;
            for (&out, placed) |*e, p| e.* = .{
                .place = p.place,
                .from = fromOf(p.place),
                .action = actionOf(p.place),
                .target = p.target,
                .to = onceEach(leadsOf(p.target)),
                .guard = guardOf(p.place),
            };
            const done = out;
            break :blk &done;
        };

        /// Every use, in the order of the tables: the tasks each global action, each of the app's
        /// and each of every view starts and stops; of each operation the effects it lists, the
        /// dialogs it asks with and the tasks it starts and stops; the operation of each task; and
        /// the tasks each source starts.
        pub const uses: []const Use = blk: {
            @setEvalBranchQuota(100_000_000);
            var out: []const Use = &.{};
            for (t.global) |a| out = out ++ actionUses(null, a);
            for (t.app) |info| out = out ++ actionUses(null, info.def.*);
            for (t.views, 0..) |v, vi| {
                for (v.actions) |a| out = out ++ actionUses(nodeOf(.view, vi), a);
            }
            for (t.operations, d.operations, 0..) |op, written, oi| {
                const from = nodeOf(.operation, oi);
                for (written.effects) |name| {
                    const effect = @backingInt(@field(M.Effect, @tagName(name)));
                    out = out ++ .{Use{ .kind = .lists, .from = from, .action = null, .to = nodeOf(.effect, effect) }};
                }
                out = out ++ usesOf(.asks, from, null, .view, op.asks) ++
                    usesOf(.starts, from, null, .task, op.starts) ++
                    usesOf(.starts_everywhere, from, null, .task, op.starts_everywhere) ++
                    usesOf(.stops, from, null, .task, op.stops);
            }
            for (t.tasks, 0..) |task, ti| {
                out = out ++ usesOf(.runs, nodeOf(.task, ti), null, .operation, &.{task.operation});
            }
            for (t.sources, 0..) |source, si| {
                out = out ++ usesOf(.starts, nodeOf(.source, si), null, .task, source.starts);
            }
            break :blk out;
        };

        /// Every node: the kinds of windows, the views, the routes, the operations, the effects,
        /// the tasks and the sources, each in the order of its enum.
        pub const nodes: []const Node = blk: {
            @setEvalBranchQuota(100_000_000);
            const total = firsts[counts.len - 1] + counts[counts.len - 1];
            var edges_to: [edges.len][]const Index = undefined;
            var edges_from: [edges.len][]const Index = undefined;
            for (edges, &edges_to, &edges_from) |e, *to, *from| {
                to.* = e.to;
                from.* = if (e.from) |f| &.{f} else &.{};
            }
            var uses_to: [uses.len][]const Index = undefined;
            var uses_from: [uses.len][]const Index = undefined;
            for (uses, &uses_to, &uses_from) |u, *to, *from| {
                to.* = &.{u.to};
                from.* = if (u.from) |f| &.{f} else &.{};
            }
            const into = byNode(total, &edges_to);
            const out_edges = byNode(total, &edges_from);
            const used_by = byNode(total, &uses_to);
            const out_uses = byNode(total, &uses_from);
            var out: [total]Node = undefined;
            for (counts, 0..) |n, ki| {
                const kind: Kind = @fromBackingInt(ki);
                for (0..n) |i| {
                    const at = firsts[ki] + i;
                    out[at] = .{
                        .kind = kind,
                        .index = i,
                        .name = nameOf(kind, i),
                        .into = into[at],
                        .out = out_edges[at],
                        .used_by = used_by[at],
                        .uses = out_uses[at],
                        .mode = if (kind == .operation) t.operations[i].mode else null,
                    };
                }
            }
            const done = out;
            break :blk &done;
        };

        /// For each of `total` nodes, the places in a list of the items that name it, in their
        /// order: `named[i]` holds the nodes item `i` names, each once.
        fn byNode(comptime total: usize, comptime named: []const []const Index) [total][]const Index {
            var lens: [total]usize = @splat(0);
            var sum = 0;
            for (named) |ns| for (ns) |n| {
                lens[n] += 1;
                sum += 1;
            };
            var starts: [total]usize = undefined;
            var at = 0;
            for (&starts, lens) |*start, len| {
                start.* = at;
                at += len;
            }
            var flat: [sum]Index = undefined;
            var next = starts;
            for (named, 0..) |ns, i| for (ns) |n| {
                flat[next[n]] = i;
                next[n] += 1;
            };
            const done = flat;
            var out: [total][]const Index = undefined;
            for (&out, starts, lens) |*o, start, len| o.* = done[start..][0..len];
            return out;
        }

        /// The tasks the action `a`, of the node `from` or of none, starts, starts in every window
        /// of their kind, and stops.
        fn actionUses(comptime from: ?Index, comptime a: m.Action) []const Use {
            const action = m.toEnum(M.Action, a.action);
            return usesOf(.starts, from, action, .task, a.starts) ++
                usesOf(.starts_everywhere, from, action, .task, a.starts_everywhere) ++
                usesOf(.stops, from, action, .task, a.stops);
        }

        /// A use of `kind` of `from` for each of `named`, values of the enum of the nodes of `of`.
        fn usesOf(
            comptime kind: UseKind,
            comptime from: ?Index,
            comptime action: ?M.Action,
            comptime of: Kind,
            comptime named: []const Index,
        ) []const Use {
            var out: [named.len]Use = undefined;
            for (&out, named) |*u, n| u.* = .{ .kind = kind, .from = from, .action = action, .to = nodeOf(of, n) };
            const done = out;
            return &done;
        }

        fn nameOf(comptime kind: Kind, comptime i: usize) []const u8 {
            return switch (kind) {
                .window => t.windows[i].name,
                .view => t.views[i].name,
                .route => t.routes[i].name,
                .operation => t.operations[i].name,
                .effect => t.effects[i].name,
                .task => t.tasks[i].name,
                .source => t.sources[i].name,
            };
        }

        fn fromOf(comptime p: m.Place) ?Index {
            return switch (p) {
                .start, .machine_error => null,
                .window_start => |k| nodeOf(.window, k),
                .action => |a| switch (a.of) {
                    .view => |v| nodeOf(.view, v),
                    .global, .app => null,
                },
                .requires => |v| nodeOf(.view, v),
                .route => |r| nodeOf(.route, r.route),
                .then => |o| nodeOf(.operation, o),
                .operation_error => |e| nodeOf(.operation, e.of),
                .kind_error => |e| nodeOf(.window, e.of),
            };
        }

        fn actionOf(comptime p: m.Place) ?M.Action {
            const a = switch (p) {
                .action => |a| a,
                else => return null,
            };
            return m.toEnum(M.Action, switch (a.of) {
                .global => t.global[a.place].action,
                .app => t.app[a.place].def.action,
                .view => |v| t.views[v].actions[a.place].action,
            });
        }

        /// The nodes `target` leads to, in the order it goes to them.
        fn leadsOf(comptime target: m.Target) []const Index {
            return switch (target) {
                .view => |v| &.{nodeOf(.view, v)},
                .route => |r| &.{nodeOf(.route, r)},
                .operation => |o| &.{nodeOf(.operation, o)},
                .back, .home, .stay, .quit, .close => &.{},
                .open, .open_each, .reopen, .reopen_with => |k| &.{nodeOf(.window, k)},
                .open_as => |x| &.{nodeOf(.window, x.kind)},
                .open_at, .open_with => |x| @as([]const Index, &.{nodeOf(.window, x.kind)}) ++ leadsOf(x.target.*),
                .over => |x| @as([]const Index, &.{nodeOf(.view, x.view)}) ++ leadsOf(x.target.*),
                .replace => |inner| leadsOf(inner.*),
                .cancel_of => |x| leadsOf(x.target.*),
            };
        }

        /// `list` with each node once, at its first place.
        fn onceEach(comptime list: []const Index) []const Index {
            var out: []const Index = &.{};
            for (list) |n| {
                for (out) |seen| {
                    if (seen == n) break;
                } else out = out ++ .{n};
            }
            return out;
        }

        fn guardOf(comptime p: m.Place) Guard {
            return switch (p) {
                .start, .window_start, .then => .none,
                .action => |a| {
                    const written = switch (a.of) {
                        .global => d.global[a.place],
                        .app => d.app[a.place],
                        .view => |v| d.views[v].actions[a.place],
                    };
                    return if (written.when) |name| .{ .holds = conditionOf(name) } else .none;
                },
                .requires => |v| {
                    const view = d.views[v];
                    return .{ .fails = conditionOf(if (view.requires) |r| r.holds else view.opens.?.when) };
                },
                .route => |r| {
                    const c = d.routes[r.route].cases[r.case orelse return .none];
                    const when: ?M.Condition = if (c.when) |name| conditionOf(name) else null;
                    const value = c.is orelse return .{ .holds = when.? };
                    return .{ .is = .{
                        .variable = M.conditions.onOf(@fromBackingInt(r.route)).?,
                        .value = @tagName(value),
                        .when = when,
                    } };
                },
                .operation_error => |e| errorGuard(t.operations[e.of].errors[e.place]),
                .kind_error => |e| errorGuard(t.windows[e.of].errors[e.place]),
                .machine_error => |i| errorGuard(t.errors[i]),
            };
        }

        fn conditionOf(comptime name: def.Name) M.Condition {
            return @field(M.Condition, @tagName(name));
        }

        fn errorGuard(comptime route: m.ErrorRoute) Guard {
            return if (route.@"error") |e| .{ .@"error" = m.toEnum(M.Error, e) } else .any_error;
        }
    };
}
