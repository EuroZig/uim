//! The page of a machine (`uim.page`): an anchor for every node of its outline, a link for every
//! edge and every use to the anchors of the nodes it leads to, in the section of the node it is
//! of, and one back in the section of each of those, with names escaped; the doc comments of the
//! types the nodes name; and no script. Checked on a machine of two kinds of windows, whose doc
//! comments the test reads from its file, and on a machine whose names HTML must escape.

const std = @import("std");
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const windows = @import("windows_machine.zig");

/// The page of `M`, with the doc comments `docs` holds.
fn pageOf(comptime M: type, docs: ?*const uim.docs.Docs) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    errdefer out.deinit();
    try uim.page.write(M, "A <machine>", docs, &out.writer);
    return out.toOwnedSlice();
}

/// `id="<anchor of node>"`.
fn idOf(buffer: []u8, node: uim.outline.Node) ![]const u8 {
    var w: std.Io.Writer = .fixed(buffer);
    try w.writeAll("id=\"");
    try uim.page.writeAnchor(&w, node.kind, node.name);
    try w.writeAll("\"");
    return w.buffered();
}

/// `href="#<anchor of node>"`.
fn hrefOf(buffer: []u8, node: uim.outline.Node) ![]const u8 {
    var w: std.Io.Writer = .fixed(buffer);
    try w.writeAll("href=\"#");
    try uim.page.writeAnchor(&w, node.kind, node.name);
    try w.writeAll("\"");
    return w.buffered();
}

/// The part of `page` from `start` to the end of the element that ends with `end` after it.
fn partAt(page: []const u8, start: usize, end: []const u8) []const u8 {
    const stop = std.mem.indexOfPos(u8, page, start, end).?;
    return page[start .. stop + end.len];
}

/// The section of the node, or of the machine for null.
fn sectionOf(comptime O: type, page: []const u8, node: ?uim.machine.Index) ![]const u8 {
    var buffer: [512]u8 = undefined;
    const id = if (node) |n| try idOf(&buffer, O.nodes[n]) else "id=\"machine\"";
    return partAt(page, std.mem.indexOf(u8, page, id).?, "</section>");
}

/// The list item whose id is `<prefix>-<i>`, which is in the page once.
fn itemOf(page: []const u8, comptime prefix: []const u8, i: usize) ![]const u8 {
    var buffer: [64]u8 = undefined;
    const id = try std.fmt.bufPrint(&buffer, "<li id=\"" ++ prefix ++ "-{d}\">", .{i});
    try expectEqual(1, std.mem.count(u8, page, id));
    return partAt(page, std.mem.indexOf(u8, page, id).?, "</li>");
}

fn expectContains(haystack: []const u8, needle: []const u8) !void {
    if (std.mem.indexOf(u8, haystack, needle) == null) {
        std.debug.print("\"{s}\" holds no \"{s}\"\n", .{ haystack, needle });
        return error.TestExpectedContains;
    }
}

/// The page of `M` has an anchor for each node, and each edge and each use is linked from where it
/// stands to the nodes it leads to and back.
fn expectWhole(comptime M: type, page: []const u8) !void {
    const O = uim.Outline(M);
    var buffer: [512]u8 = undefined;

    // An anchor for each node, once, in a section with its name.
    for (O.nodes, 0..) |node, n| {
        try expectEqual(1, std.mem.count(u8, page, try idOf(&buffer, node)));
        var escaped: std.Io.Writer = .fixed(&buffer);
        try uim.page.writeText(&escaped, node.name);
        try expectContains(try sectionOf(O, page, @intCast(n)), escaped.buffered());
    }

    // Each edge, in the section it stands in, links to each node it leads to, which links back.
    for (O.edges, 0..) |e, ei| {
        const item = try itemOf(page, "edge", ei);
        try expectContains(try sectionOf(O, page, e.from), item);
        var back_buffer: [64]u8 = undefined;
        const back = try std.fmt.bufPrint(&back_buffer, "href=\"#edge-{d}\"", .{ei});
        for (e.to) |n| {
            try expectContains(item, try hrefOf(&buffer, O.nodes[n]));
            try expectContains(try sectionOf(O, page, n), back);
        }
    }

    // So each use.
    for (O.uses, 0..) |u, ui| {
        const item = try itemOf(page, "use", ui);
        try expectContains(try sectionOf(O, page, u.from), item);
        try expectContains(item, try hrefOf(&buffer, O.nodes[u.to]));
        var back_buffer: [64]u8 = undefined;
        const back = try std.fmt.bufPrint(&back_buffer, "href=\"#use-{d}\"", .{ui});
        try expectContains(try sectionOf(O, page, u.to), back);
    }

    // One file: its style inline, no script and nothing from elsewhere.
    try expectEqual(0, std.mem.count(u8, page, "<script"));
    try expectEqual(0, std.mem.count(u8, page, "http"));
    try expectEqual(0, std.mem.count(u8, page, "<link"));
    try expectContains(page, "<title>A &lt;machine&gt;</title>");
}

test "the page of a machine of windows links every node, edge and use, with the doc comments of its types" {
    var docs: uim.docs.Docs = .init(std.testing.allocator);
    defer docs.deinit();
    try docs.add("windows_machine", @embedFile("windows_machine.zig"));
    const page = try pageOf(windows.M, &docs);
    defer std.testing.allocator.free(page);
    try expectWhole(windows.M, page);

    // The kind `Doc` names its params, with their doc comment, and its start.
    const O = uim.Outline(windows.M);
    const doc = try sectionOf(O, page, O.nodeOf(.window, @backingInt(windows.M.WindowKind.Doc)));
    try expectContains(doc, "Params <code>windows_machine.DocRef</code>");
    try expectContains(doc, "<p class=\"doc\">Which document a window of the kind <code>Doc</code> shows.</p>");
    try expectContains(doc, "A new window starts &rarr; <a href=\"#operation-Op.Load\">Op.Load</a>");

    // The types the nodes name are those `uim-page` reads the doc comments of.
    const documented = comptime uim.page.documented(windows.M);
    for ([_][]const u8{ "windows_machine.DocRef", "windows_machine.DocState" }) |name| {
        for (documented) |d| {
            if (std.mem.eql(u8, d, name)) break;
        } else return error.TestUndocumented;
    }
}

// A machine whose names HTML must escape, with a node of every kind and a use of every kind.

const State = struct { ready: bool = true };

const conditions = struct {
    pub fn ready(r: bool) bool {
        return r;
    }
};

const odd: uim.Machine = .{
    .start = .to(.@"Home <main>"),
    .state = State,
    .conditions = &.{.{ .name = .ready, .reads = &.{.state(.ready)} }},
    .holds = conditions,
    .global = &.{.{ .name = .@"help & more", .do = .to(.@"Help \"dialog\"") }},
    .views = &.{
        .{ .name = .@"Home <main>", .kind = .main, .global = true, .actions = &.{
            .{ .name = .@"pick 'one'", .do = .to(.@"Pick & Route"), .when = .ready },
            .{ .name = .sync, .do = .to(.@"Op <sync>"), .starts = &.{.@"Tick & Tock"} },
            .{ .name = .stop, .do = .cancelOf(.@"Op <sync>", .stay), .stops = &.{.@"Tick & Tock"} },
        } },
        .{ .name = .@"Help \"dialog\"", .kind = .dialog, .actions = &.{.{ .name = .done, .do = .back }} },
        .{ .name = .@"Ask <it>", .kind = .dialog, .actions = &.{
            .{ .name = .yes, .do = .answer },
            .{ .name = .no, .do = .cancel },
        } },
    },
    .routes = &.{.{ .name = .@"Pick & Route", .cases = &.{
        .{ .when = .ready, .do = .over(.@"Home <main>", .to(.@"Help \"dialog\"")) },
    }, .otherwise = .stay }},
    .operations = &.{
        .{
            .name = .@"Op <sync>",
            .mode = .detached,
            .cancellable = true,
            .then = .stay,
            .effects = &.{.@"Work & play"},
            .asks = &.{.@"Ask <it>"},
            .errors = &.{.{ .name = .@"No <way>", .do = .to(.@"Help \"dialog\""), .quiet = true }},
        },
        .{
            .name = .@"Op 'load'",
            .mode = .concurrent,
            .cancellable = true,
            .then = .stay,
            .effects = &.{.@"Work & play"},
        },
    },
    .effects = &.{.{ .name = .@"Work & play" }},
    .tasks = &.{.{ .name = .@"Tick & Tock", .op = .@"Op 'load'" }},
    .sources = &.{.{ .name = .@"Clock <1s>", .starts = &.{.@"Tick & Tock"} }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

const Odd = uim.Compiled(odd);

test "the page of a machine whose names HTML must escape links every node, edge and use" {
    const page = try pageOf(Odd, null);
    defer std.testing.allocator.free(page);
    try expectWhole(Odd, page);

    // No name stands in the page as it is written, but escaped.
    for ([_][]const u8{ "Home <main>", "Help \"dialog\"", "Pick & Route", "Op 'load'", "Clock <1s>" }) |raw| {
        try expectEqual(0, std.mem.count(u8, page, raw));
    }
    try expectContains(page, ">Home &lt;main&gt;</a>");
    try expectContains(page, ">Help &quot;dialog&quot;</a>");
    try expectContains(page, ">Op &#39;load&#39;</a>");
    try expectContains(page, "action <code>help &amp; more</code>");
    try expectContains(page, "on <code>No &lt;way&gt;</code>, quiet");

    // The operation's mode, its effect, its dialog and its cancel.
    const O = uim.Outline(Odd);
    const sync = try sectionOf(O, page, O.nodeOf(.operation, @backingInt(Odd.Operation.@"Op <sync>")));
    try expectContains(sync, "<span class=\"tag\">detached</span>");
    try expectContains(sync, "Lists <a href=\"#effect-Work~20~26~20play\">Work &amp; play</a>");
    try expectContains(sync, "Asks with <a href=\"#view-Ask~20~3Cit~3E\">Ask &lt;it&gt;</a>");
    try expectContains(page, "Action <code>sync</code> starts <a href=\"#task-Tick~20~26~20Tock\">");
    try expectContains(page, "<span class=\"word\">cancel</span> <a href=\"#operation-Op~20~3Csync~3E\">");
}

test "an anchor is the kind and the name, each byte that needs it written as ~ and its hex digits" {
    var buffer: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buffer);
    try uim.page.writeAnchor(&w, .view, "A b<\"~é.x_y-z");
    try expectEqualStrings("view-A~20b~3C~22~7E~C3~A9.x_y-z", w.buffered());
}
