//! The app core hears of each action the runtime takes (`onAction`, hooks.md): `Home` saves while
//! there are changes, opens `Options`, a popover that toggles them, `Note`, a dialog with a form
//! whose text an edit sends on (`on_edit`) and whose submit needs it valid, and unlocks with a
//! secret, which asks `Confirm` once its check ends; `about` is the app's.
//!
//! - Each action taken is told before what it does, in the window and by the view that take it:
//!   one under a popover before the popover closes, one an edit sends after the edit, the answer
//!   to a question, the app's with neither, and the one that quits.
//! - A message the runtime refuses is not told; a submit the form refuses is, then refused.
//! - The payload is the one sent, its `uim.Secret` of its own type, which the app core keeps as a
//!   log keeps it.
//! - A replay of the session's log tells a fresh core the same actions, and the simulator, whose
//!   Home shows how many actions were told, holds the count to what the calls did.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const must = uim.must;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;

pub const State = struct { dirty: bool = false };
pub const NoteFields = struct { text: ?[]const u8 = null };
/// The payload of `note.text.edited`: the text edited.
pub const Query = struct { text: []const u8 };
/// The payload of `unlock`.
pub const Key = struct { password: uim.Secret };
/// What Home shows: how many actions the app core was told of.
pub const Told = struct { count: u32 };

pub const conditions = struct {
    pub fn dirty(is: bool) bool {
        return is;
    }
};

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .conditions = &.{.{ .name = .dirty, .reads = &.{.state(.dirty)} }},
    .holds = conditions,
    .app = &.{.{ .name = .about, .do = .stay }},
    .forms = &.{.{ .name = .Note, .type = NoteFields }},
    .views = &.{
        .{
            .name = .Home,
            .kind = .main,
            .view_model = Told,
            .actions = &.{
                .{ .name = .save, .do = .to(.@"Op.Save"), .when = .dirty },
                .{ .name = .options, .do = .to(.Options) },
                .{ .name = .note, .do = .to(.Note) },
                .{ .name = .unlock, .do = .to(.@"Op.Unlock"), .payload = Key },
                .{ .name = .quit, .do = .quit },
            },
        },
        .{
            .name = .Options,
            .kind = .popover,
            .actions = &.{
                .{ .name = .toggle, .do = .to(.@"Op.Toggle") },
                .{ .name = .dismiss, .do = .back },
            },
        },
        .{
            .name = .Note,
            .kind = .dialog,
            .form = .Note,
            .actions = &.{
                .{ .name = .@"note.text.edited", .on_edit = .text, .do = .stay, .payload = Query },
                .{ .name = .submit, .do = .to(.@"Op.Note"), .valid_form = true },
                .{ .name = .done, .do = .back },
            },
        },
        .{
            .name = .Confirm,
            .kind = .dialog,
            .actions = &.{
                .{ .name = .yes, .do = .answer },
                .{ .name = .no, .do = .cancel },
            },
        },
    },
    .operations = &.{
        .{ .name = .@"Op.Toggle", .then = .stay },
        .{ .name = .@"Op.Save", .then = .stay },
        .{ .name = .@"Op.Note", .then = .back },
        .{ .name = .@"Op.Unlock", .then = .stay, .cancellable = true, .effects = &.{.Check}, .asks = &.{.Confirm} },
    },
    .effects = &.{.{ .name = .Check }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);
const S = uim.sim.Simulation(M);
const Log = uim.MessageLog(M);
const One = @import("one_window.zig").OneWindow(M);
const Made = @import("made.zig").Made;
const io = std.testing.io;

/// What the app core heard, in its order.
const Heard = union(enum) {
    /// An action told, with the window's id and the view that took it.
    action: struct { action: M.Action, window: ?u64, view: ?M.View },
    close: M.View,
    refused: M.Form,
    step: M.Operation,
};

const Core = struct {
    a: Allocator,
    forms: uim.FormStore(M),
    heard: std.ArrayList(Heard) = .empty,
    /// What the payload of the last `note.text.edited` held, and of the last `unlock` as a log
    /// keeps it; whether that `unlock` was handed the secret's text.
    edited: []const u8 = "",
    key: ?uim.Secret = null,
    saw_secret: bool = false,
    dirty: bool = false,
    told: u32 = 0,
    saved: u32 = 0,
    noted: u32 = 0,
    refused: u32 = 0,
    told_save: u32 = 0,
    told_submit: u32 = 0,

    fn init(a: Allocator) Core {
        return .{ .a = a, .forms = .init(a) };
    }

    pub fn deinit(c: *Core) void {
        c.forms.deinit();
        c.heard.deinit(c.a);
        c.a.free(c.edited);
    }

    const Make = struct {
        pub fn make(_: *const Make, a: Allocator) !*Made(M, Core) {
            return .create(a, .init(a));
        }
    };

    fn hear(c: *Core, h: Heard) void {
        must(c.heard.append(c.a, h));
    }

    /// The actions heard, in their order.
    fn actions(c: *const Core, a: Allocator) []const M.Action {
        var out: std.ArrayList(M.Action) = .empty;
        for (c.heard.items) |h| if (h == .action) must(out.append(a, h.action.action));
        return must(out.toOwnedSlice(a));
    }

    pub fn onAction(
        c: *Core,
        comptime action: M.Action,
        window: ?M.WindowRef,
        view: ?M.View,
        payload: M.PayloadOf(action),
    ) void {
        c.hear(.{ .action = .{ .action = action, .window = if (window) |w| w.id else null, .view = view } });
        c.told += 1;
        switch (action) {
            .save => c.told_save += 1,
            .submit => c.told_submit += 1,
            .@"note.text.edited" => {
                c.a.free(c.edited);
                c.edited = must(c.a.dupe(u8, payload.text));
            },
            // The secret is of its own type: the core keeps what a log keeps of it.
            .unlock => {
                c.saw_secret = std.mem.eql(u8, payload.password.text, password);
                c.key = payload.password.logged();
            },
            else => {},
        }
    }

    pub fn state(c: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{ .dirty = c.dirty };
    }

    pub fn viewModel(
        c: *const Core,
        _: Allocator,
        comptime view: M.View,
        _: M.WindowRef,
        _: M.ViewParamsOf(view),
        _: M.ErrorHeld(view),
        _: []const Rt.Running,
    ) M.ViewModelOf(view) {
        return switch (view) {
            .Home => .{ .count = c.told },
            else => {},
        };
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        c.hear(.{ .step = op });
        switch (op) {
            .@"Op.Toggle" => c.dirty = !c.dirty,
            .@"Op.Save" => {
                c.dirty = false;
                c.saved += 1;
            },
            .@"Op.Note" => c.noted += 1,
            .@"Op.Unlock" => {
                const l = last orelse return .{ .Check = {} };
                return switch (l) {
                    .Check => |how| switch (how) {
                        // A call that stops asks nothing.
                        .result => if (call.stopping) .done else .{ .ask = .{ .Confirm = {} } },
                        .failure => |e| .{ .fail = e },
                    },
                    .asked => |how| switch (how) {
                        .result => .done,
                        .failure => |e| .{ .fail = e },
                    },
                };
            },
        }
        return .done;
    }

    pub fn edit(c: *Core, comptime form: M.Form, _: M.WindowRef, fields: M.FieldsOf(form)) void {
        c.forms.edit(form, fields);
    }

    pub fn onRefused(c: *Core, comptime form: M.Form, _: M.WindowRef) void {
        c.hear(.{ .refused = form });
        c.refused += 1;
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
        c.hear(.{ .close = view });
        if (comptime M.formOf(view)) |form| c.forms.close(form);
    }

    pub fn validate(c: *const Core, _: Allocator, comptime form: M.Form, _: M.WindowRef) Rt.Checked(form) {
        const fields = c.forms.get(form).?;
        const text = fields.text orelse "";
        return .{ .fields = fields, .errors = .{ .text = if (text.len == 0) "Enter a text" else null } };
    }

    /// The world's: each save told made a call that saved, and each submit told a call or a
    /// refusal of its form.
    pub fn check(c: *Core, _: *const S.Simulator, _: *const Rt.Shown, problems: *uim.sim.Problems) !void {
        if (c.told_save != c.saved) try problems.add("{d} saves told, {d} made", .{ c.told_save, c.saved });
        if (c.told_submit != c.noted + c.refused)
            try problems.add("{d} submits told, {d} noted, {d} refused", .{ c.told_submit, c.noted, c.refused });
    }
};

const password = "hunter22";

fn started(core: *Core) !One {
    const rt = One.create(gpa, .of(core));
    try expect(rt.start() == .shown);
    return rt;
}

fn shown(ev: One.Event) !*const One.Shown {
    try expect(ev == .shown);
    return ev.shown;
}

fn expectHeard(core: *const Core, from: usize, expected: []const Heard) !void {
    const got = core.heard.items[from..];
    if (got.len == expected.len) {
        for (got, expected) |g, e| {
            if (!uim.typed.eql(g, e)) break;
        } else return;
    }
    std.debug.print("heard {any}\nexpected {any}\n", .{ got, expected });
    return error.TestUnexpectedHeard;
}

/// The one window's id.
const the_window = One.R.One.window;

test "each action taken is told before what it does, in the window and by the view that take it" {
    var core: Core = .init(gpa);
    defer core.deinit();
    const rt = try started(&core);
    defer rt.destroy();
    var at = core.heard.items.len;
    _ = try shown(rt.send(.options, {}, null));
    _ = try shown(rt.send(.toggle, {}, null));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .options, .window = the_window, .view = .Home } },
        .{ .action = .{ .action = .toggle, .window = the_window, .view = .Options } },
        .{ .step = .@"Op.Toggle" },
    });
    // Home's Save under the popover is told before the popover closes.
    at = core.heard.items.len;
    const s = try shown(rt.send(.save, {}, null));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .save, .window = the_window, .view = .Home } },
        .{ .close = .Options },
        .{ .step = .@"Op.Save" },
    });
    try expectEqual(3, s.stack[0].view_model.Home.count);
    // The app's acts in no window, whichever window it is sent to.
    at = core.heard.items.len;
    _ = try shown(rt.send(.about, {}, null));
    _ = try shown(rt.inner.oneEvent(rt.inner.send(null, .about, {}, null)));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .about, .window = null, .view = null } },
        .{ .action = .{ .action = .about, .window = null, .view = null } },
    });
    // The one that quits, before the session finishes.
    at = core.heard.items.len;
    try expect(rt.send(.quit, {}, null) == .finished);
    try expectHeard(&core, at, &.{.{ .action = .{ .action = .quit, .window = the_window, .view = .Home } }});
}

test "a message the runtime refuses is not told" {
    var core: Core = .init(gpa);
    defer core.deinit();
    const rt = try started(&core);
    defer rt.destroy();
    const first = try shown(rt.refresh());
    _ = try shown(rt.send(.options, {}, null));
    const at = core.heard.items.len;
    // Not available, of no view open, a stale revision, a payload of another type.
    try expectEqual(.not_available, rt.send(.save, {}, null).rejected.reason);
    try expectEqual(.no_such_action, rt.send(.yes, {}, null).rejected.reason);
    try expectEqual(.stale, rt.send(.dismiss, {}, first.revision).rejected.reason);
    try expectEqual(.wrong_payload, rt.sendAny(.dismiss, .{ .Query = .{ .text = "x" } }, null).rejected.reason);
    // One an edit sends is never the shell's to send.
    _ = rt.send(.dismiss, {}, null);
    _ = rt.send(.note, {}, null);
    const sent = rt.send(.@"note.text.edited", .{ .text = "x" }, null);
    try expectEqual(.not_available, sent.rejected.reason);
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .dismiss, .window = the_window, .view = .Options } },
        .{ .close = .Options },
        .{ .action = .{ .action = .note, .window = the_window, .view = .Home } },
    });
}

test "a submit the form refuses is told, then refused; one an edit sends is told after the edit" {
    var core: Core = .init(gpa);
    defer core.deinit();
    const rt = try started(&core);
    defer rt.destroy();
    _ = try shown(rt.send(.note, {}, null));
    var at = core.heard.items.len;
    _ = try shown(rt.send(.submit, {}, null));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .submit, .window = the_window, .view = .Note } },
        .{ .refused = .Note },
    });
    at = core.heard.items.len;
    _ = try shown(rt.edit(.{ .Note = .{ .text = "hello" } }, null));
    try expectEqualStrings("hello", core.edited);
    _ = try shown(rt.send(.submit, {}, null));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .@"note.text.edited", .window = the_window, .view = .Note } },
        .{ .action = .{ .action = .submit, .window = the_window, .view = .Note } },
        .{ .step = .@"Op.Note" },
        .{ .close = .Note },
    });
}

test "the answer to a question is told, and a payload's secret is handed of its own type" {
    var core: Core = .init(gpa);
    defer core.deinit();
    const rt = try started(&core);
    defer rt.destroy();
    const at = core.heard.items.len;
    _ = try shown(rt.send(.unlock, .{ .password = .{ .text = password } }, null));
    try expect(core.saw_secret);
    try expectEqualStrings("•", core.key.?.text);
    const effects = rt.inner.takeStarted();
    try expectEqual(1, effects.len);
    const s = try shown(rt.resolve(effects[0].call.id, effects[0].step, .{ .result = .Check }));
    try expectEqual(.Confirm, s.top().view);
    _ = try shown(rt.send(.yes, {}, null));
    try expectHeard(&core, at, &.{
        .{ .action = .{ .action = .unlock, .window = the_window, .view = .Home } },
        .{ .step = .@"Op.Unlock" },
        .{ .step = .@"Op.Unlock" },
        .{ .action = .{ .action = .yes, .window = the_window, .view = .Confirm } },
        .{ .step = .@"Op.Unlock" },
        .{ .close = .Confirm },
    });
}

/// A session of `core` that takes each kind of action, recorded into `out`.
fn session(core: *Core, out: *std.Io.Writer.Allocating) !void {
    const rt = One.create(gpa, .of(core));
    defer rt.destroy();
    var log: Log = .init(&out.writer, {}, null);
    rt.inner.recorder = log.recorder();
    _ = rt.start();
    _ = rt.send(.options, {}, null);
    _ = rt.send(.toggle, {}, null);
    _ = rt.send(.save, {}, null);
    _ = rt.send(.save, {}, null);
    _ = rt.send(.about, {}, null);
    _ = rt.send(.note, {}, null);
    _ = rt.send(.submit, {}, null);
    _ = rt.edit(.{ .Note = .{ .text = "hello" } }, null);
    _ = rt.send(.submit, {}, null);
    _ = rt.send(.unlock, .{ .password = .{ .text = password } }, null);
    const effects = rt.inner.takeStarted();
    try expectEqual(1, effects.len);
    _ = rt.resolve(effects[0].call.id, effects[0].step, .{ .result = .Check });
    _ = rt.send(.yes, {}, null);
    rt.inner.recorder = null;
    try expect(!log.failed);
}

test "a replay of a log tells a fresh core the same actions, and agrees at every check" {
    var core: Core = .init(gpa);
    defer core.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try session(&core, &out);
    try expect(std.mem.indexOf(u8, out.written(), password) == null);

    var read = try Log.Reader.init(gpa, out.written());
    defer read.deinit();
    var fresh: Core = .init(gpa);
    defer fresh.deinit();
    const again = Rt.create(gpa, .of(&fresh));
    defer again.destroy();
    var replay = try read.replaying(again);
    while (try replay.next()) |r| if (r.differs) |part| {
        std.debug.print("message {d} differs in its {t}: {s}\n", .{ r.index, part, r.text });
        return error.TestUnexpectedDifference;
    };
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const told = core.actions(arena.allocator());
    try std.testing.expectEqualSlices(M.Action, &.{
        .options, .toggle, .save, .about, .note, .submit, .@"note.text.edited", .submit, .unlock, .yes,
    }, told);
    try std.testing.expectEqualSlices(M.Action, told, fresh.actions(arena.allocator()));
    // The fresh core is handed what the log keeps of the secret, which is what the core kept.
    try expect(!fresh.saw_secret);
    try expectEqualStrings(core.key.?.text, fresh.key.?.text);
}

test "an exploration tells each action taken and none refused, and keeps every invariant" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    const mk: Core.Make = .{};
    const found = try S.exploreScheduled(gpa, io, &mk, &.{ 1, 2, 3 }, .{ .rounds = 60, .messages = 30 });
    defer found.deinit();
    if (found.violation) |v| {
        std.debug.print("{s}\n", .{v.problem});
        return error.TestUnexpectedViolation;
    }
    for ([_]S.Point{
        .{ .action = .{ .view = .Home, .action = .save } },
        .{ .action = .{ .view = .Note, .action = .submit } },
        .{ .action = .{ .view = .Confirm, .action = .yes } },
    }) |p| for (found.coverage.reached) |r| {
        if (uim.typed.eql(r.point, p)) break;
    } else {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try found.coverage.writeMissed(&out.writer);
        std.debug.print("{s}", .{out.written()});
        return error.TestExpectedReached;
    };
}
