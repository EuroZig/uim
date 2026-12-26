//! The page of a machine: its outline (`uim.Outline`) written as one HTML file, with its style
//! inline and no script, for a person who reads the machine. A section with an anchor for each
//! node, by its kind and its name, holds the doc comments of the types it names, the edges and the
//! uses of it, each a link to the anchors of the nodes it leads to with what guards it, and what
//! leads to it, each a link to the node it is of and to the edge or the use. A section of the
//! machine holds the edges and the uses of no one node: the start, the global and the app's
//! actions, and the machine's error routes. It draws no graph of the machine. `uim-page` writes
//! it at build time, with the doc comments it reads from the source (`uim.docs`).

const std = @import("std");
const Writer = std.Io.Writer;
const m = @import("machine.zig");
const outline = @import("outline.zig");
const Kind = outline.Kind;
const Docs = @import("docs.zig").Docs;

/// A type a node names, by what it is to the node and the name Zig gives it.
const Typed = struct { label: []const u8, name: []const u8 };

/// The names Zig gives the types the nodes of `M` name, `@typeName` of each, whose doc comments
/// `write` writes: what `uim-page` reads the files of.
pub fn documented(comptime M: type) []const []const u8 {
    comptime {
        var out: []const []const u8 = &.{};
        for (typesOfNodes(M)) |types| for (types) |t| {
            out = out ++ .{t.name};
        };
        return out;
    }
}

/// Writes the page of the compiled machine `M`, called `title`, with the doc comments `docs`
/// holds of the types its nodes name, or none for null.
pub fn write(comptime M: type, title: []const u8, docs: ?*const Docs, w: *Writer) Writer.Error!void {
    const O = outline.Outline(M);
    const p: Page(M) = .{ .w = w, .docs = docs };
    try w.writeAll("<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n" ++
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>");
    try writeText(w, title);
    try w.writeAll("</title>\n<style>\n" ++ style ++ "</style>\n</head>\n<body>\n<nav>\n<p class=\"title\">");
    try writeText(w, title);
    try w.writeAll("</p>\n<ul>\n<li><a href=\"#machine\">The machine</a></li>\n</ul>\n");
    for (std.enums.values(Kind)) |kind| {
        if (count(O, kind) == 0) continue;
        try w.print("<h2>{s}</h2>\n<ul>\n", .{plural(kind)});
        for (O.nodes) |node| if (node.kind == kind) {
            try w.writeAll("<li>");
            try p.link(node);
            try w.writeAll("</li>\n");
        };
        try w.writeAll("</ul>\n");
    }
    try w.writeAll("</nav>\n<main>\n<h1>");
    try writeText(w, title);
    try w.writeAll("</h1>\n<p class=\"counts\">");
    var first = true;
    for (std.enums.values(Kind)) |kind| {
        const n = count(O, kind);
        if (n == 0) continue;
        if (!first) try w.writeAll(", ");
        first = false;
        try w.print("{d} {s}", .{ n, if (n == 1) @tagName(kind) else plural(kind) });
    }
    try w.writeAll("</p>\n");

    try w.writeAll("<section id=\"machine\">\n<h2>The machine</h2>\n" ++
        "<p class=\"about\">What stands in no one node: the start, the global actions, which the views " ++
        "that take them offer, the app's actions, and the error routes of every call.</p>\n");
    try p.leads(null);
    try w.writeAll("</section>\n");

    for (std.enums.values(Kind)) |kind| {
        if (count(O, kind) == 0) continue;
        try w.print("<h2 class=\"kind\">{s}</h2>\n", .{plural(kind)});
        for (O.nodes, 0..) |node, n| if (node.kind == kind) try p.section(@intCast(n));
    }
    try w.writeAll("</main>\n</body>\n</html>\n");
}

/// Writes the id of the anchor of the node of `kind` called `name`: the kind, a hyphen, and the
/// name with each byte but a letter, a digit, `.`, `_` and `-` written as `~` and its two hex
/// digits, so that two nodes have two ids and an id needs no escaping in an attribute or a link.
pub fn writeAnchor(w: *Writer, kind: Kind, name: []const u8) Writer.Error!void {
    try w.print("{s}-", .{@tagName(kind)});
    for (name) |ch| switch (ch) {
        'a'...'z', 'A'...'Z', '0'...'9', '.', '_', '-' => try w.writeByte(ch),
        else => try w.print("~{X:0>2}", .{ch}),
    };
}

/// Writes `text` as HTML text, which may stand in an attribute in quotes.
pub fn writeText(w: *Writer, text: []const u8) Writer.Error!void {
    for (text) |ch| switch (ch) {
        '&' => try w.writeAll("&amp;"),
        '<' => try w.writeAll("&lt;"),
        '>' => try w.writeAll("&gt;"),
        '"' => try w.writeAll("&quot;"),
        '\'' => try w.writeAll("&#39;"),
        else => try w.writeByte(ch),
    };
}

fn Page(comptime M: type) type {
    return struct {
        w: *Writer,
        docs: ?*const Docs,

        const O = outline.Outline(M);
        const types = typesOfNodes(M);
        const Self = @This();

        /// The section of the node at `n` in `O.nodes`.
        fn section(p: Self, n: m.Index) Writer.Error!void {
            const w = p.w;
            const node = O.nodes[n];
            try w.writeAll("<section class=\"node\" id=\"");
            try writeAnchor(w, node.kind, node.name);
            try w.print("\">\n<h3><span class=\"kind\">{s}</span> ", .{@tagName(node.kind)});
            try writeText(w, node.name);
            if (node.kind == .view) try w.print(" <span class=\"tag\">{s}</span>", .{
                @tagName(M.machine.views[node.index].kind),
            });
            if (node.mode) |mode| try w.print(" <span class=\"tag\">{s}</span>", .{@tagName(mode)});
            try w.writeAll("</h3>\n");
            for (types[n]) |t| {
                try w.print("<div class=\"type\"><p>{s} <code>", .{t.label});
                try writeText(w, t.name);
                try w.writeAll("</code></p>\n");
                if (p.docs) |docs| if (docs.of(t.name)) |text| try writeDoc(w, text);
                try w.writeAll("</div>\n");
            }
            if (node.kind == .view and M.machine.views[node.index].global) {
                try w.writeAll("<p class=\"about\">It offers the <a href=\"#machine\">global actions</a>.</p>\n");
            }
            if (node.out.len + node.uses.len != 0) {
                try w.writeAll("<h4>Leads to</h4>\n");
                try p.leads(n);
            }
            try w.writeAll("<h4>Reached from</h4>\n");
            if (node.into.len + node.used_by.len == 0) {
                try w.writeAll("<p class=\"none\">Nothing leads to it.</p>\n");
            } else {
                try w.writeAll("<ul>\n");
                for (node.into) |ei| try p.into(ei);
                for (node.used_by) |ui| try p.usedBy(ui);
                try w.writeAll("</ul>\n");
            }
            try w.writeAll("</section>\n");
        }

        /// Is the error route of each edge quiet: false for an edge of another place.
        const quiet: [O.edges.len]bool = blk: {
            @setEvalBranchQuota(100_000_000);
            var out: [O.edges.len]bool = undefined;
            for (&out, O.edges) |*q, e| q.* = switch (e.place) {
                .operation_error => |x| M.machine.operations[x.of].errors[x.place].quiet,
                .kind_error => |x| M.machine.windows[x.of].errors[x.place].quiet,
                .machine_error => |i| M.machine.errors[i].quiet,
                else => false,
            };
            break :blk out;
        };

        /// The edges and the uses of the node at `from`, or of no node for null, each with the
        /// anchor of its own.
        fn leads(p: Self, from: ?m.Index) Writer.Error!void {
            try p.w.writeAll("<ul>\n");
            if (from) |n| {
                for (O.nodes[n].out) |ei| try p.edge(ei);
                for (O.nodes[n].uses) |ui| try p.use(ui);
            } else {
                for (O.edges, 0..) |e, ei| if (e.from == null) try p.edge(@intCast(ei));
                for (O.uses, 0..) |u, ui| if (u.from == null) try p.use(@intCast(ui));
            }
            try p.w.writeAll("</ul>\n");
        }

        /// The edge at `ei`, with its place, its guard and its target.
        fn edge(p: Self, ei: m.Index) Writer.Error!void {
            const w = p.w;
            try w.print("<li id=\"edge-{d}\">", .{ei});
            try p.place(ei);
            try w.writeAll(" &rarr; ");
            try p.target(O.edges[ei].target);
            try w.writeAll("</li>\n");
        }

        /// The use at `ui`, with its action and what it does to the node it names.
        fn use(p: Self, ui: m.Index) Writer.Error!void {
            const w = p.w;
            // A machine without uses names none.
            const u = if (comptime O.uses.len == 0) unreachable else O.uses[ui];
            try w.print("<li id=\"use-{d}\">", .{ui});
            const v = verb(u.kind);
            if (u.action) |a| {
                try p.action("Action ", a);
                try w.print(" {s} ", .{v});
            } else try w.print("{c}{s} ", .{ std.ascii.toUpper(v[0]), v[1..] });
            try p.link(O.nodes[u.to]);
            try w.writeAll("</li>\n");
        }

        /// An edge that leads to a node, in its section: the node it is of, or the machine, its
        /// place and its guard, and a link to it.
        fn into(p: Self, ei: m.Index) Writer.Error!void {
            const w = p.w;
            try w.writeAll("<li>");
            try p.of(O.edges[ei].from);
            try w.writeAll(": ");
            try p.place(ei);
            try w.print(" <a class=\"edge\" href=\"#edge-{d}\">&rarr;</a></li>\n", .{ei});
        }

        /// A use that names a node, in its section: the node it is of, or the machine, its action
        /// and what it does, and a link to it.
        fn usedBy(p: Self, ui: m.Index) Writer.Error!void {
            const w = p.w;
            // A machine without uses names none.
            const u = if (comptime O.uses.len == 0) unreachable else O.uses[ui];
            try w.writeAll("<li>");
            try p.of(u.from);
            if (u.action) |a| {
                try p.action(": Action ", a);
            }
            try w.print(" {s} it <a class=\"edge\" href=\"#use-{d}\">&rarr;</a></li>\n", .{ verb(u.kind), ui });
        }

        /// A link to the node at `from`, or to the section of the machine for null.
        fn of(p: Self, from: ?m.Index) Writer.Error!void {
            if (from) |f| try p.link(O.nodes[f]) else try p.w.writeAll("<a href=\"#machine\">The machine</a>");
        }

        /// Where the edge at `ei` stands, and what guards it.
        fn place(p: Self, ei: m.Index) Writer.Error!void {
            const w = p.w;
            const e = O.edges[ei];
            switch (e.place) {
                .start => try w.writeAll("Start"),
                .window_start => try w.writeAll("A new window starts"),
                .action => |a| {
                    try p.action(switch (a.of) {
                        .global => "Global action ",
                        .app => "App action ",
                        .view => "Action ",
                    }, e.action.?);
                    if (a.then) try w.writeAll(", then");
                },
                .requires => |v| try w.writeAll(if (m.openedOf(&M.machine, v) != null) "Opened" else "Requires"),
                .route => |r| if (r.case) |c| try w.print("Case {d}", .{c + 1}) else try w.writeAll("Otherwise"),
                .then => try w.writeAll("Then"),
                .operation_error, .kind_error, .machine_error => try w.writeAll("Error route"),
            }
            switch (e.guard) {
                .none => {},
                .holds => |c| try code(w, " when ", @tagName(c), ""),
                .is => |x| {
                    try code(w, " when ", O.variableName(x.variable), "");
                    try code(w, " is ", x.value, "");
                    if (x.when) |c| try code(w, " and ", @tagName(c), "");
                },
                .fails => |c| try code(w, " where ", @tagName(c), " fails"),
                .@"error" => |x| try code(w, " on ", @tagName(x), ""),
                .any_error => try w.writeAll(" on any other error"),
            }
            if (quiet[ei]) try w.writeAll(", quiet");
        }

        /// `before` and the name of the action as code.
        fn action(p: Self, before: []const u8, a: M.Action) Writer.Error!void {
            try code(p.w, before, @tagName(a), "");
        }

        /// Where a target goes, each node it names a link.
        fn target(p: Self, t: m.Target) Writer.Error!void {
            const w = p.w;
            switch (t) {
                .view => |v| try p.link(O.nodes[O.nodeOf(.view, v)]),
                .route => |r| try p.link(O.nodes[O.nodeOf(.route, r)]),
                .operation => |o| try p.link(O.nodes[O.nodeOf(.operation, o)]),
                .back, .home, .stay, .quit, .close => try w.print("<span class=\"word\">{s}</span>", .{@tagName(t)}),
                .replace => |inner| {
                    try w.writeAll("<span class=\"word\">replace</span> ");
                    try p.target(inner.*);
                },
                .open, .open_each, .reopen, .reopen_with => |k| {
                    try w.print("<span class=\"word\">{s}</span> ", .{switch (t) {
                        .open => "open",
                        .open_each => "open each",
                        .reopen => "reopen",
                        else => "reopen with",
                    }});
                    try p.link(O.nodes[O.nodeOf(.window, k)]);
                },
                .open_as => |x| {
                    try w.writeAll("<span class=\"word\">open as</span> ");
                    try p.link(O.nodes[O.nodeOf(.window, x.kind)]);
                },
                .open_at, .open_with => |x| {
                    try w.print("<span class=\"word\">{s}</span> ", .{if (t == .open_at) "open" else "open with"});
                    try p.link(O.nodes[O.nodeOf(.window, x.kind)]);
                    try w.writeAll(", at ");
                    try p.target(x.target.*);
                },
                .over => |x| {
                    try p.link(O.nodes[O.nodeOf(.view, x.view)]);
                    try w.writeAll(" <span class=\"word\">over</span> ");
                    try p.target(x.target.*);
                },
                .cancel_of => |x| {
                    try w.writeAll("<span class=\"word\">cancel</span> ");
                    try p.link(O.nodes[O.nodeOf(.operation, x.operation)]);
                    try w.writeAll(", then ");
                    try p.target(x.target.*);
                },
            }
        }

        /// A link to the anchor of `node`, by its name.
        fn link(p: Self, node: outline.Node) Writer.Error!void {
            try p.w.writeAll("<a href=\"#");
            try writeAnchor(p.w, node.kind, node.name);
            try p.w.writeAll("\">");
            try writeText(p.w, node.name);
            try p.w.writeAll("</a>");
        }
    };
}

/// How many nodes of `kind` the outline `O` has.
fn count(comptime O: type, kind: Kind) usize {
    var n: usize = 0;
    for (O.nodes) |node| n += @intFromBool(node.kind == kind);
    return n;
}

/// Writes `before`, the name as code, and `after`.
fn code(w: *Writer, before: []const u8, name: []const u8, after: []const u8) Writer.Error!void {
    try w.print("{s}<code>", .{before});
    try writeText(w, name);
    try w.print("</code>{s}", .{after});
}

/// What a use's node, or action, does to the node it names.
fn verb(kind: outline.UseKind) []const u8 {
    return switch (kind) {
        .starts => "starts",
        .starts_everywhere => "starts in every window",
        .stops => "stops",
        .runs => "runs",
        .lists => "lists",
        .asks => "asks with",
    };
}

fn plural(kind: Kind) []const u8 {
    return switch (kind) {
        .window => "kinds of windows",
        .view => "views",
        .route => "routes",
        .operation => "operations",
        .effect => "effects",
        .task => "tasks",
        .source => "sources",
    };
}

/// The types each node of `M` names, in the order of `Outline(M).nodes`.
fn typesOfNodes(comptime M: type) []const []const Typed {
    comptime {
        @setEvalBranchQuota(100_000_000);
        const O = outline.Outline(M);
        const d = M.definition;
        var out: [O.nodes.len][]const Typed = undefined;
        for (&out, O.nodes) |*types, node| {
            const i = node.index;
            types.* = switch (node.kind) {
                // A machine that names no kinds of windows has the kind `main`, of no types.
                .window => if (i < d.windows.len) typed(.{
                    .{ "Params", d.windows[i].params },
                    .{ "State", d.windows[i].state },
                }) else &.{},
                .view => typed(.{ .{ "Params", d.views[i].params }, .{ "View model", d.views[i].view_model } }),
                .operation => typed(.{
                    .{ "Params", d.operations[i].params },
                    .{ "Request", d.operations[i].request },
                }),
                .effect => typed(.{
                    .{ "Request", d.effects[i].request },
                    .{ "Result", d.effects[i].result },
                    .{ "Progress", d.effects[i].progress },
                }),
                .source => typed(.{.{ "Request", d.sources[i].request }}),
                .route, .task => &.{},
            };
        }
        const done = out;
        return &done;
    }
}

/// Each of `pairs`, a label and a type or null, that has a type.
fn typed(comptime pairs: anytype) []const Typed {
    var out: []const Typed = &.{};
    for (pairs) |pair| if (pair[1]) |T| {
        out = out ++ .{Typed{ .label = pair[0], .name = @typeName(T) }};
    };
    return out;
}

/// Writes a doc comment: its paragraphs, between empty lines, with what stands in backticks as
/// code.
fn writeDoc(w: *Writer, text: []const u8) Writer.Error!void {
    var paragraphs = std.mem.splitSequence(u8, text, "\n\n");
    while (paragraphs.next()) |paragraph| {
        if (paragraph.len == 0) continue;
        try w.writeAll("<p class=\"doc\">");
        var parts = std.mem.splitScalar(u8, paragraph, '`');
        var in_code = false;
        while (parts.next()) |part| : (in_code = !in_code) {
            if (in_code) try w.writeAll("<code>");
            try writeText(w, part);
            if (in_code) try w.writeAll("</code>");
        }
        try w.writeAll("</p>\n");
    }
}

const style =
    \\:root { --bg: #ffffff; --fg: #1d1d1f; --muted: #6e6e73; --line: #d2d2d7; --link: #0066cc;
    \\  --panel: #f5f5f7; --tag: #e8e8ed; --target: #fff7d6; }
    \\@media (prefers-color-scheme: dark) {
    \\  :root { --bg: #1c1c1e; --fg: #f2f2f7; --muted: #98989d; --line: #3a3a3c; --link: #4da3ff;
    \\    --panel: #242426; --tag: #3a3a3c; --target: #3d3510; }
    \\}
    \\* { box-sizing: border-box; }
    \\body { margin: 0; background: var(--bg); color: var(--fg); display: flex; align-items: flex-start;
    \\  font: 15px/1.5 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    \\nav { position: sticky; top: 0; height: 100vh; overflow-y: auto; width: 16rem; flex: none;
    \\  padding: 1rem; background: var(--panel); border-right: 1px solid var(--line); font-size: 13px; }
    \\nav .title { font-weight: 600; font-size: 15px; margin: 0 0 .5rem; }
    \\nav h2 { font-size: 11px; text-transform: uppercase; letter-spacing: .05em; color: var(--muted);
    \\  margin: 1rem 0 .25rem; }
    \\nav ul { list-style: none; margin: 0; padding: 0; }
    \\nav li { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    \\main { flex: 1; min-width: 0; padding: 1rem 2rem 4rem; max-width: 60rem; }
    \\h1 { margin: .5rem 0 0; }
    \\h2.kind { margin: 2.5rem 0 .5rem; padding-bottom: .25rem; border-bottom: 1px solid var(--line); }
    \\h2.kind::first-letter { text-transform: uppercase; }
    \\section { padding: .5rem 0 1rem; border-bottom: 1px solid var(--line); }
    \\section:target { background: var(--target); }
    \\h3 { margin: .5rem 0; font-size: 17px; overflow-wrap: anywhere; }
    \\h3 .kind { color: var(--muted); font-weight: 400; font-size: 13px; }
    \\h4 { margin: .75rem 0 .25rem; font-size: 13px; color: var(--muted); }
    \\.tag { background: var(--tag); border-radius: 4px; padding: 0 .4em; font-size: 12px; font-weight: 400; }
    \\.counts, .about, .none { color: var(--muted); }
    \\.type p { margin: .25rem 0; }
    \\.doc { margin: .25rem 0 .5rem 1rem; }
    \\ul { margin: 0; padding-left: 1.25rem; }
    \\li { overflow-wrap: anywhere; }
    \\li:target { background: var(--target); }
    \\a { color: var(--link); text-decoration: none; }
    \\a:hover { text-decoration: underline; }
    \\a.edge { color: var(--muted); }
    \\.word { font-style: italic; }
    \\code { font: 13px ui-monospace, SFMono-Regular, Menlo, monospace; }
    \\@media (max-width: 40rem) { body { display: block; } nav { position: static; height: auto; width: auto; }
    \\  main { padding: 1rem; } }
    \\
;
