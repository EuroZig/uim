//! An edit of a form under a question. `Home` has the form `Find`, whose edit of `text` sends
//! `find.text.edited` to `Op.Find`, a concurrent read whose error routes to the dialog `Oops`;
//! `fetch` starts `Op.Fetch`, blocking, which asks with `Ask` over `Home`.
//!
//! - While a call asks, the window waits for the person: an edit of a form under the question is
//!   applied, and takes no action, so nothing opens over the question.
//! - The driver's cancel, the close of the window and a quit then end the question as they do
//!   with no edit.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;

pub const State = struct {};
pub const FindFields = struct { text: ?[]const u8 = null };
/// The payload of `find.text.edited`: the text edited.
pub const Query = struct { text: []const u8 };
/// What `Work` ends with: the question asked of the person.
pub const Done = struct { question: []const u8 };
/// The params of the dialog: the question.
pub const Question = struct { text: []const u8 };

pub const machine: uim.Machine = .{
    .start = .open(.Main),
    .state = State,
    .windows = &.{.{ .name = .Main, .start = .to(.Home) }},
    .app = &.{.{ .name = .quit, .do = .quit }},
    .global = &.{.{ .name = .close, .do = .close }},
    .forms = &.{.{ .name = .Find, .type = FindFields }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .form = .Find, .actions = &.{
            .{ .name = .@"find.text.edited", .on_edit = .text, .do = .to(.@"Op.Find"), .payload = Query },
            .{ .name = .fetch, .do = .to(.@"Op.Fetch") },
        } },
        .{ .name = .Oops, .kind = .dialog, .actions = &.{.{ .name = .ok, .do = .back }} },
        .{ .name = .Ask, .kind = .dialog, .params = Question, .actions = &.{
            .{ .name = .submit, .do = .answer },
            .{ .name = .refuse, .do = .cancel },
        } },
    },
    .operations = &.{
        .{
            .name = .@"Op.Find",
            .mode = .concurrent,
            .then = .stay,
            .effects = &.{.Search},
            .errors = &.{.{ .name = .any, .do = .to(.Oops) }},
        },
        .{ .name = .@"Op.Fetch", .then = .stay, .cancellable = true, .effects = &.{.Work}, .asks = &.{.Ask} },
    },
    .effects = &.{
        .{ .name = .Search },
        .{ .name = .Work, .result = Done },
    },
    .other_errors = &.{.NotFound},
    .errors = &.{ .{ .name = .Cancelled, .do = .stay, .quiet = true }, .{ .name = .any, .do = .stay } },
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);

fn expectEqualSlices(expected: []const M.View, actual: []const M.View) !void {
    return std.testing.expectEqualSlices(M.View, expected, actual);
}

const Core = struct {
    forms: uim.FormStore(M),
    /// Reads `Op.Find` began, each of which fails at once.
    finds: usize = 0,
    /// How the last call of `Op.Fetch` ended: "done" or the error's name.
    ended: []const u8 = "",

    fn init() Core {
        return .{ .forms = .init(gpa) };
    }

    fn deinit(c: *Core) void {
        c.forms.deinit();
    }

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn edit(c: *Core, comptime form: M.Form, _: M.WindowRef, fields: M.FieldsOf(form)) void {
        c.forms.edit(form, fields);
    }

    pub fn onOpen(
        c: *Core,
        comptime view: M.View,
        _: M.WindowRef,
        params: M.ViewParamsOf(view),
        _: M.ErrorHeld(view),
    ) void {
        c.forms.openFor(view, params);
    }

    pub fn onClose(c: *Core, comptime view: M.View, _: M.WindowRef, _: M.ViewParamsOf(view)) void {
        if (comptime M.formOf(view)) |form| c.forms.close(form);
    }

    pub fn validate(c: *const Core, _: Allocator, comptime form: M.Form, _: M.WindowRef) Rt.Checked(form) {
        return .{ .fields = c.forms.get(form).? };
    }

    /// `Op.Find` fails at its first step; `Op.Fetch` works, then asks, and ends as its question did.
    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (comptime op == .@"Op.Find") {
            c.finds += 1;
            return .{ .fail = .{ .name = .NotFound, .cause = "nothing found" } };
        }
        const l = last orelse return .{ .Work = {} };
        switch (l) {
            .Work => |how| switch (how) {
                .result => |done| return .{ .ask = .{ .Ask = .{ .text = done.question } } },
                .failure => |e| return .{ .fail = e },
            },
            .asked => |how| switch (how) {
                .result => {
                    c.ended = "done";
                    return .done;
                },
                .failure => |e| {
                    c.ended = @tagName(e.name);
                    return .{ .fail = e };
                },
            },
        }
    }
};

const Driven = struct {
    core: Core,
    rt: *Rt,
    w: u64,
    fetch: u64,

    fn init(d: *Driven) void {
        d.core = .init();
        d.rt = Rt.create(gpa, .of(&d.core));
    }

    /// Started, with `Op.Fetch` asking with `Ask` over `Home`, and `text` typed into `Find`.
    fn edited(d: *Driven) !void {
        try expect(d.rt.start() == .shown);
        d.w = d.rt.windows(d.rt.scratch.allocator())[0].id;
        try expect(d.rt.send(d.w, .fetch, {}, null) == .shown);
        const started = d.rt.takeStarted();
        try expectEqual(1, started.len);
        d.fetch = started[0].call.id;
        const result: M.Result = .{ .Work = .{ .question = "Passphrase: " } };
        try expect(d.rt.resolve(d.fetch, started[0].step, .{ .result = result }) == .shown);
        try expectEqualSlices(&.{ .Home, .Ask }, d.views());

        // The edit is applied, and takes no action: nothing opens over the question.
        try expect(d.rt.edit(d.w, .{ .Find = .{ .text = "whale" } }, null) == .shown);
        try expectEqualStrings("whale", d.core.forms.get(.Find).?.text.?);
        try expectEqual(0, d.core.finds);
        try expectEqual(0, d.rt.takeStarted().len);
        try expectEqualSlices(&.{ .Home, .Ask }, d.views());
        try expectEqual(.Ask, d.rt.askingWith(d.fetch).?);
    }

    fn deinit(d: *Driven) void {
        d.rt.destroy();
        d.core.deinit();
    }

    fn views(d: *Driven) []const M.View {
        const out = d.rt.scratch.allocator().alloc(M.View, d.rt.depth(d.w)) catch unreachable;
        for (out, 0..) |*v, i| v.* = d.rt.frameAt(d.w, i).view;
        return out;
    }
};

test "an edit under a question takes no action, and the driver's cancel ends the question" {
    var d: Driven = undefined;
    d.init();
    defer d.deinit();
    try d.edited();
    const ended = d.rt.cancel(d.fetch).shown;
    try expectEqualStrings("Cancelled", d.core.ended);
    try expectEqual(0, ended.running.len);
    try expectEqualSlices(&.{.Home}, d.views());
}

test "an edit under a question takes no action, and the close of the window ends the question" {
    var d: Driven = undefined;
    d.init();
    defer d.deinit();
    try d.edited();
    const closed = d.rt.send(d.w, .close, {}, null).shown;
    try expectEqualStrings("Cancelled", d.core.ended);
    try expectEqual(0, closed.windows.len);
    try expectEqual(0, closed.running.len);
}

test "an edit under a question takes no action, and a quit ends the question" {
    var d: Driven = undefined;
    d.init();
    defer d.deinit();
    try d.edited();
    try expect(d.rt.send(null, .quit, {}, null) == .finished);
    try expectEqualStrings("Cancelled", d.core.ended);
}

test "with no question over it, the edit takes its action, whose error opens over the form" {
    var core: Core = .init();
    defer core.deinit();
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    try expect(rt.start() == .shown);
    const w = rt.windows(rt.scratch.allocator())[0].id;
    try expect(rt.edit(w, .{ .Find = .{ .text = "whale" } }, null) == .shown);
    try expectEqual(1, core.finds);
    try expectEqual(.Oops, rt.top(w).?.view);
}
