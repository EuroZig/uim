//! `Outline(M)`: a compiled machine `M` listed whole, as nodes and the edges between them, for a
//! tool that shows the machine: a node for each kind of window, view, route, operation, effect,
//! task and source, by its name, and an edge for each target of the tables
//! (`machine.targetsOf`), from the node its place is of to the nodes it leads to, with what
//! guards it. Each node lists the edges that lead to it and those whose place is of it.
//!
//! It is made at compile time from `M.machine` and the machine as its author wrote it, and holds
//! names and indices alone: no type and no value of the machine. It reads nothing at run time.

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

        /// What the machine takes an edge on.
        pub const Guard = union(enum) {
            /// Nothing more than reaching its place: the start, the `then` of an operation, an
            /// action without a `when`, and the `otherwise` of a route, where none of its cases
            /// holds.
            none,
            /// The condition holds: the `when` of an action, for its `do` and its `then`, and the
            /// `when` of a case of a route.
            holds: M.Condition,
            /// The condition doesn't hold: the `requires` of a view, and the condition a dialog
            /// the model opens opens on.
            fails: M.Condition,
            /// The call ended with the error: an error route that names it.
            @"error": M.Error,
            /// The call ended with an error no route before it names: an error route `.any`.
            any_error,
        };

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

        /// Every node: the kinds of windows, the views, the routes, the operations, the effects,
        /// the tasks and the sources, each in the order of its enum.
        pub const nodes: []const Node = blk: {
            @setEvalBranchQuota(100_000_000);
            const total = firsts[counts.len - 1] + counts[counts.len - 1];
            var into_counts: [total]usize = @splat(0);
            var out_counts: [total]usize = @splat(0);
            var into_total = 0;
            var out_total = 0;
            for (edges) |e| {
                for (e.to) |n| into_counts[n] += 1;
                into_total += e.to.len;
                if (e.from) |f| {
                    out_counts[f] += 1;
                    out_total += 1;
                }
            }
            var into_starts: [total]usize = undefined;
            var out_starts: [total]usize = undefined;
            var into_at = 0;
            var out_at = 0;
            for (0..total) |n| {
                into_starts[n] = into_at;
                out_starts[n] = out_at;
                into_at += into_counts[n];
                out_at += out_counts[n];
            }
            var into_flat: [into_total]Index = undefined;
            var out_flat: [out_total]Index = undefined;
            var into_next = into_starts;
            var out_next = out_starts;
            for (edges, 0..) |e, ei| {
                for (e.to) |n| {
                    into_flat[into_next[n]] = ei;
                    into_next[n] += 1;
                }
                if (e.from) |f| {
                    out_flat[out_next[f]] = ei;
                    out_next[f] += 1;
                }
            }
            const into_done = into_flat;
            const out_done = out_flat;
            var out: [total]Node = undefined;
            for (counts, 0..) |n, ki| {
                const kind: Kind = @fromBackingInt(ki);
                for (0..n) |i| {
                    const at = firsts[ki] + i;
                    out[at] = .{
                        .kind = kind,
                        .index = i,
                        .name = nameOf(kind, i),
                        .into = into_done[into_starts[at]..][0..into_counts[at]],
                        .out = out_done[out_starts[at]..][0..out_counts[at]],
                    };
                }
            }
            const done = out;
            break :blk &done;
        };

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
                .route => |r| if (r.case) |c| .{ .holds = conditionOf(d.routes[r.route].cases[c].when) } else .none,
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
