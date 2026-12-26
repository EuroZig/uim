//! An edit of a form under a dialog that is no question. `Home` has the form `Find`, whose edit
//! of `text` sends `find.text.edited` to `Op.Find`, a concurrent read whose error routes to the
//! dialog `Oops`; `note` opens the dialog `Note` over `Home`, and `fetch` starts `Op.Fetch`,
//! blocking, which asks with `Ask`.
//!
//! - The runtime takes the action of an edit of `Find` under `Note`, which stays open: `Oops`
//!   opens over it, a stack of three views.
//! - `uim.stacks` lists that stack and refuses the machine where its `max_depth` is 2, as the
//!   runtime fails it there. Under the question `Ask` an edit takes no action, so the stacks list
//!   nothing over it.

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
/// The params of the question: its text.
pub const Question = struct { text: []const u8 };

/// The machine, with the dialog `Note` where `note` is true, and the bound `depth`.
fn machineOf(comptime note: bool, comptime depth: usize) uim.Machine {
    const edited: uim.def.Action = .{
        .name = .@"find.text.edited",
        .on_edit = .text,
        .do = .to(.@"Op.Find"),
        .payload = Query,
    };
    const fetch: uim.def.Action = .{ .name = .fetch, .do = .to(.@"Op.Fetch") };
    const oops: uim.def.View = .{ .name = .Oops, .kind = .dialog, .actions = &.{.{ .name = .ok, .do = .back }} };
    const ask: uim.def.View = .{ .name = .Ask, .kind = .dialog, .params = Question, .actions = &.{
        .{ .name = .submit, .do = .answer },
        .{ .name = .refuse, .do = .cancel },
    } };
    return .{
        .start = .open(.Main),
        .state = State,
        .max_depth = depth,
        .windows = &.{.{ .name = .Main, .start = .to(.Home) }},
        .forms = &.{.{ .name = .Find, .type = FindFields }},
        .views = if (note) &.{
            .{ .name = .Home, .kind = .main, .form = .Find, .actions = &.{
                edited, fetch, .{ .name = .note, .do = .to(.Note) },
            } },
            .{ .name = .Note, .kind = .dialog, .actions = &.{.{ .name = .close, .do = .back }} },
            oops,
            ask,
        } else &.{
            .{ .name = .Home, .kind = .main, .form = .Find, .actions = &.{ edited, fetch } },
            oops,
            ask,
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
        .effects = &.{ .{ .name = .Search }, .{ .name = .Work } },
        .other_errors = &.{.NotFound},
        .errors = &.{.{ .name = .any, .do = .stay }},
    };
}

test "the stacks list the dialog an edit's action opens over a dialog that is no question" {
    try expectEqualStrings(
        "a window of Main can hold a stack of 3 views, and the machine's max_depth is 2: Home, Note, Oops",
        uim.stacks.problem(uim.Compiled(machineOf(true, 2))) orelse "no problem",
    );
    const M = uim.Compiled(machineOf(true, 3));
    try expectEqual(null, uim.stacks.problem(M));
    var names: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&names);
    for (uim.stacks.listing(M, .{}).deepest(0), 0..) |view, i| {
        try w.print("{s}{s}", .{ if (i == 0) "" else ", ", M.machine.views[view].name });
    }
    try expectEqualStrings("Home, Note, Oops", w.buffered());
}

test "under a question an edit takes no action, and the stacks list nothing it opens there" {
    const M = uim.Compiled(machineOf(false, 2));
    try expectEqual(null, uim.stacks.problem(M));
    try uim.stacks.expectBounded(M);
}

const Bounded = uim.Compiled(machineOf(true, 2));
const Rt = uim.Runtime(Bounded);

const Core = struct {
    forms: uim.FormStore(Bounded),

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn edit(c: *Core, comptime form: Bounded.Form, _: Bounded.WindowRef, fields: Bounded.FieldsOf(form)) void {
        c.forms.edit(form, fields);
    }

    pub fn onOpen(
        c: *Core,
        comptime view: Bounded.View,
        _: Bounded.WindowRef,
        params: Bounded.ViewParamsOf(view),
        _: Bounded.ErrorHeld(view),
    ) void {
        c.forms.openFor(view, params);
    }

    pub fn onClose(c: *Core, comptime view: Bounded.View, _: Bounded.WindowRef, _: Bounded.ViewParamsOf(view)) void {
        if (comptime Bounded.formOf(view)) |form| c.forms.close(form);
    }

    pub fn validate(c: *const Core, _: Allocator, comptime form: Bounded.Form, _: Bounded.WindowRef) Rt.Checked(form) {
        return .{ .fields = c.forms.get(form).? };
    }

    /// `Op.Find` fails at its first step.
    pub fn step(
        _: *Core,
        _: Allocator,
        comptime op: Bounded.Operation,
        _: Rt.StepCall(op),
        _: ?Bounded.Last(op),
    ) Bounded.Next(op) {
        return .{ .fail = .{ .name = .NotFound, .cause = "nothing found" } };
    }
};

test "the runtime takes an edit's action under a dialog, and fails the machine at the stack the check names" {
    var core: Core = .{ .forms = .init(gpa) };
    defer core.forms.deinit();
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    try expect(rt.start() == .shown);
    const w = rt.windows(rt.scratch.allocator())[0].id;
    try expect(rt.send(w, .note, {}, null) == .shown);
    const ev = rt.edit(w, .{ .Find = .{ .text = "whale" } }, null);
    try expect(ev == .failed);
    try expectEqualStrings(
        "a window's stack holds 2 views at most (max_depth), and Oops would be one more: Home, Note, Oops",
        ev.failed.cause,
    );
}
