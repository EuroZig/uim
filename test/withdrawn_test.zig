//! A question withdrawn: a view an operation asks with may have a `requires`, and where its
//! condition stops holding, the question is withdrawn (ui-machine-format.md, section 5). The
//! blocking `Op.Fetch` asks with `Ask`, which `requires` that the helper of the call that asks is
//! there: a change from outside, `went`, says that the helpers of the calls that ask went, as an
//! executor that knows its program ended would. The detached `Op.Sync` asks with `Sure`, which
//! has no `requires`, so its `M.Asked` has no case for it.
//!
//! - The question is withdrawn: `Ask` closes, and `step` is handed `withdrawn` with the view, not
//!   `Cancelled`: the call is not cancelling, and goes on to its end, `Wait` and then its `then`.
//!   An answer sent after it, with the revision of the question, is stale.
//! - The log holds no line of its own for it: a session with a question withdrawn replays.
//! - A simulated session and an exploration withdraw questions, reach the point of it, and keep
//!   every invariant; the point is one per view with a `requires` an operation asks with.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

/// What `Work` ends with: the question asked of the person, if one is.
pub const Done = struct { question: ?[]const u8 = null };
/// The params of `Ask`: the question.
pub const Question = struct { text: []const u8 };
pub const Nothing = struct {};
/// `here`: the helper of the call that asks is there.
pub const State = struct { here: bool = false };

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .conditions = &.{.{ .name = .helperHere, .reads = &.{.state(.here)} }},
    .holds = struct {
        pub fn helperHere(here: bool) bool {
            return here;
        }
    },
    .notifications = &.{.{ .name = .went, .type = Nothing }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .actions = &.{
            .{ .name = .fetch, .do = .to(.@"Op.Fetch") },
            .{ .name = .sync, .do = .to(.@"Op.Sync") },
        } },
        .{ .name = .Fetched, .kind = .dialog, .actions = &.{.{ .name = .ok, .do = .back }} },
        .{
            .name = .Ask,
            .kind = .dialog,
            .params = Question,
            .requires = .{ .holds = .helperHere, .otherwise = .back },
            .actions = &.{
                .{ .name = .submit, .do = .answer },
                .{ .name = .refuse, .do = .cancel },
            },
        },
        .{ .name = .Sure, .kind = .dialog, .actions = &.{
            .{ .name = .yes, .do = .answer },
            .{ .name = .no, .do = .cancel },
        } },
    },
    .operations = &.{
        .{
            .name = .@"Op.Fetch",
            .then = .to(.Fetched),
            .cancellable = true,
            .effects = &.{ .Work, .Wait, .Drop },
            .asks = &.{.Ask},
        },
        .{
            .name = .@"Op.Sync",
            .mode = .detached,
            .then = .stay,
            .cancellable = true,
            .effects = &.{ .Work, .Drop },
            .asks = &.{.Sure},
        },
    },
    .effects = &.{
        .{ .name = .Work, .result = Done },
        .{ .name = .Wait },
        .{ .name = .Drop },
    },
    .errors = &.{ .{ .name = .Cancelled, .do = .stay, .quiet = true }, .{ .name = .any, .do = .stay } },
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);
const S = uim.sim.Simulation(M);
const Log = uim.MessageLog(M);

comptime {
    // `M.Asked(op)` has a case for a question withdrawn only where `op` asks with a view that
    // has a `requires`.
    std.debug.assert(@hasField(M.Asked(.@"Op.Fetch"), "withdrawn"));
    std.debug.assert(!@hasField(M.Asked(.@"Op.Sync"), "withdrawn"));
    std.debug.assert(@typeInfo(M.WithdrawnOf(.@"Op.Fetch")).@"enum".field_names.len == 1);
}

/// What the app core saw, which a simulation counts across its sessions.
const Seen = struct {
    questions: std.atomic.Value(usize) = .init(0),
    withdrawn: std.atomic.Value(usize) = .init(0),
    answers: std.atomic.Value(usize) = .init(0),
    /// A step handed a question withdrawn while its call was cancelling.
    cancelling: std.atomic.Value(usize) = .init(0),
};

const Core = struct {
    seen: *Seen,
    /// The ids of the calls that ask, and whether their helper went.
    asking: std.AutoArrayHashMapUnmanaged(u64, bool) = .empty,
    gpa: Allocator,
    /// How the last call ended: "done" or the error's name.
    ended: []const u8 = "",

    fn deinit(c: *Core) void {
        c.asking.deinit(c.gpa);
    }

    /// The helper is there where a call asks whose helper did not go.
    pub fn state(c: *const Core, _: Allocator, running: []const Rt.Running) State {
        for (running) |r| if (r.asking != null) if (c.asking.get(r.id)) |went| if (!went) return .{ .here = true };
        return .{};
    }

    /// The helpers of the calls that ask go.
    pub fn onExternal(c: *Core, comptime kind: M.NotificationKind, _: ?M.WindowRef, _: M.NotificationOf(kind)) void {
        for (c.asking.values()) |*went| went.* = true;
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const l = last orelse return .{ .Work = {} };
        switch (l) {
            .asked => |how| {
                _ = c.asking.swapRemove(call.id);
                // `Op.Sync` asks with no view that has a `requires`: its `M.Asked` has no
                // `withdrawn`.
                if (comptime !@hasField(@TypeOf(how), "withdrawn")) return switch (how) {
                    .result => .done,
                    .failure => .{ .Drop = {} },
                };
                switch (how) {
                    .result => {
                        _ = c.seen.answers.fetchAdd(1, .monotonic);
                        c.ended = "done";
                        return .done;
                    },
                    .failure => return .{ .Drop = {} },
                    // Withdrawn, the call is not cancelling: it waits for what the effect
                    // before left running.
                    .withdrawn => |view| {
                        std.debug.assert(view == .Ask);
                        _ = c.seen.withdrawn.fetchAdd(1, .monotonic);
                        if (call.cancelling) _ = c.seen.cancelling.fetchAdd(1, .monotonic);
                        return .{ .Wait = {} };
                    },
                }
            },
            inline else => |how, effect| switch (how) {
                .failure => |e| {
                    c.ended = @tagName(e.name);
                    return .{ .fail = e };
                },
                .result => |result| switch (@field(M.Effect, @tagName(effect))) {
                    .Work => {
                        const text = result.question orelse {
                            c.ended = "done";
                            return .done;
                        };
                        if (call.task != null or call.window == null or call.stopping)
                            return .{ .fail = .{ .name = .Internal, .cause = "no question can be asked here" } };
                        _ = c.seen.questions.fetchAdd(1, .monotonic);
                        c.asking.put(c.gpa, call.id, false) catch @panic("out of memory");
                        if (comptime op == .@"Op.Fetch") return .{ .ask = .{ .Ask = .{ .text = text } } };
                        return .{ .ask = .{ .Sure = {} } };
                    },
                    .Wait => {
                        c.ended = "done";
                        return .done;
                    },
                    .Drop => {
                        c.ended = "Cancelled";
                        return .{ .fail = .{ .name = .Cancelled, .cause = "given up" } };
                    },
                },
            },
        }
    }
};

const question = "Enter passphrase for key: ";

/// A runtime of a core, its one window open.
const Driven = struct {
    seen: Seen = .{},
    core: Core,
    rt: *Rt,
    w: u64,

    fn init(d: *Driven, recorder: ?Rt.Recorder) !void {
        d.seen = .{};
        d.core = .{ .seen = &d.seen, .gpa = gpa };
        d.rt = Rt.create(gpa, .of(&d.core));
        d.rt.recorder = recorder;
        try expect(d.rt.start() == .shown);
        d.w = d.rt.windows(d.rt.scratch.allocator())[0].id;
    }

    fn deinit(d: *Driven) void {
        d.rt.destroy();
        d.core.deinit();
    }

    fn top(d: *Driven) M.View {
        return d.rt.top(d.w).?.view;
    }

    /// The one effect handed out, of `effect`: its call's id and its step.
    fn handed(d: *Driven, effect: M.Effect) !struct { id: u64, step: u32 } {
        const started = d.rt.takeStarted();
        try expectEqual(1, started.len);
        try expectEqual(effect, started[0].waitsFor().?);
        return .{ .id = started[0].call.id, .step = started[0].step };
    }

    /// Fetches, and `Work` asks: `Ask` is open, and the revision of the window is returned.
    fn ask(d: *Driven) !u64 {
        try expect(d.rt.send(d.w, .fetch, {}, null) == .shown);
        const work = try d.handed(.Work);
        const result: M.Result = .{ .Work = .{ .question = question } };
        try expect(d.rt.resolve(work.id, work.step, .{ .result = result }) == .shown);
        try expectEqual(.Ask, d.top());
        return d.rt.revisionOf(d.w).?;
    }

    /// The helper goes: `Ask` closes, and the call waits for `Wait`, which ends it.
    fn withdraw(d: *Driven) !void {
        try expect(d.rt.notify(.{ .went = .{} }) == .shown);
        try expectEqual(.Home, d.top());
        const wait = try d.handed(.Wait);
        try expect(d.rt.resolve(wait.id, wait.step, .{ .result = .{ .Wait = {} } }) == .shown);
    }
};

test "a question whose requires stops holding is withdrawn: its call is not cancelling and goes on" {
    var d: Driven = undefined;
    try d.init(null);
    defer d.deinit();
    const asked = try d.ask();
    const entry = d.rt.refresh().shown.running[0];
    try expectEqual(.Ask, entry.asking.?);

    // The helper goes: the question is withdrawn, `Ask` closes, and `step` is handed `withdrawn`
    // with the call not cancelling. It waits for `Wait`, and the call blocks again.
    try expect(d.rt.notify(.{ .went = .{} }) == .shown);
    try expectEqual(1, d.seen.withdrawn.load(.monotonic));
    try expectEqual(0, d.seen.cancelling.load(.monotonic));
    try expectEqual(.Home, d.top());
    try expectEqual(1, d.rt.depth(d.w));
    const wait = try d.handed(.Wait);
    const shown = d.rt.refresh().shown;
    try expectEqual(null, shown.running[0].asking);
    try expect(!shown.running[0].cancelling);
    try expectEqual(.@"Op.Fetch", shown.blocking(d.w).?.op);

    // An answer sent after it, with the revision of the question, is stale.
    try expectEqual(.stale, d.rt.send(d.w, .submit, {}, asked).rejected.reason);
    try expectEqual(0, d.seen.answers.load(.monotonic));

    // The call goes on to its end, and follows its `then`.
    try expect(d.rt.resolve(wait.id, wait.step, .{ .result = .{ .Wait = {} } }) == .shown);
    try std.testing.expectEqualStrings("done", d.core.ended);
    try expectEqual(.Fetched, d.top());
    try expectEqual(0, d.rt.refresh().shown.running.len);
}

test "a question whose requires holds is answered as any" {
    var d: Driven = undefined;
    try d.init(null);
    defer d.deinit();
    _ = try d.ask();
    try expect(d.rt.send(d.w, .submit, {}, null) == .shown);
    try expectEqual(1, d.seen.answers.load(.monotonic));
    try expectEqual(0, d.seen.withdrawn.load(.monotonic));
    try expectEqual(.Fetched, d.top());
}

test "a session with a question withdrawn records and replays: the log holds no line of its own for it" {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    {
        var log: Log = .init(&out.writer, {}, null);
        var d: Driven = undefined;
        try d.init(log.recorder());
        defer d.deinit();
        _ = try d.ask();
        try d.withdraw();
        try expectEqual(.Fetched, d.top());
        d.rt.recorder = null;
        try expect(!log.failed);
    }

    var read = try Log.Reader.init(gpa, out.written());
    defer read.deinit();
    var seen: Seen = .{};
    var fresh: Core = .{ .seen = &seen, .gpa = gpa };
    defer fresh.deinit();
    const again = Rt.create(gpa, .of(&fresh));
    defer again.destroy();
    var replay = try read.replaying(again);
    var count: usize = 0;
    while (try replay.next()) |r| : (count += 1) {
        if (r.differs) |part| {
            std.debug.print("message {d} differs in its {t}: {s}\n", .{ r.index, part, r.text });
            return error.TestUnexpectedDifference;
        }
    }
    // start, fetch, the result that asked, the change from outside, the result of `Wait`
    try expectEqual(5, count);
    try expectEqual(1, seen.withdrawn.load(.monotonic));
    try expectEqual(.Fetched, again.top(1).?.view);
}

test "the point of a question withdrawn is one per view with a requires an operation asks with" {
    var count: usize = 0;
    for (S.points) |p| switch (p) {
        .question_withdrawn => |x| {
            try expectEqual(Rt.Way.Asking{ .op = .@"Op.Fetch", .view = .Ask }, x);
            count += 1;
        },
        else => {},
    };
    try expectEqual(1, count);
}

/// The world: `Work` always asks.
const Simulated = struct {
    gpa: Allocator,
    core: Core,
    runtime: *S.Rt,
    world: S.World,

    pub fn destroy(s: *Simulated) void {
        s.runtime.destroy();
        s.core.deinit();
        s.gpa.destroy(s);
    }

    /// Now and then the helpers of the calls that ask go, as a change from outside says.
    pub fn disturb(_: *Simulated, _: Allocator, random: std.Random) !S.Disturbed {
        return if (random.uintLessThan(u8, 3) == 0) .{ .notified = .{ .went = .{} } } else .unchanged;
    }

    pub fn execute(_: *Simulated, _: Allocator, comptime effect: M.Effect, _: *S.Job) !M.ResultOf(effect) {
        return switch (effect) {
            .Work => .{ .question = question },
            .Wait, .Drop => {},
        };
    }

    const Make = struct {
        seen: *Seen,

        pub fn make(mk: *const Make, a: Allocator) !*Simulated {
            const s = try a.create(Simulated);
            s.* = .{ .gpa = a, .core = .{ .seen = mk.seen, .gpa = a }, .runtime = undefined, .world = .of(s) };
            s.runtime = S.Rt.create(a, .of(&s.core));
            return s;
        }
    };
};

test "a simulated session withdraws questions, reaches the point of it, and keeps every invariant" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    var seen: Seen = .{};
    const mk: Simulated.Make = .{ .seen = &seen };
    for (0..64) |seed| {
        const course = try S.courseScheduled(gpa, &mk, seed, 40);
        defer course.deinit();
        if (course.problem) |problem| {
            std.debug.print("seed {d}: {s}\n", .{ seed, problem });
            return error.TestUnexpectedViolation;
        }
    }
    try expect(seen.withdrawn.load(.monotonic) > 0);
    try expect(seen.answers.load(.monotonic) > 0);
    try expectEqual(0, seen.cancelling.load(.monotonic));

    const found = try S.exploreScheduled(gpa, std.testing.io, &mk, &.{1}, .{ .rounds = 100, .messages = 20 });
    defer found.deinit();
    if (found.violation) |v| {
        std.debug.print("{f}\n", .{v});
        return error.TestUnexpectedViolation;
    }
    for ([_]S.Point{
        .{ .question_withdrawn = .{ .op = .@"Op.Fetch", .view = .Ask } },
        .{ .answered = .{ .op = .@"Op.Fetch", .view = .Ask } },
        .{ .question_cancelled = .{ .op = .@"Op.Fetch", .view = .Ask } },
        .{ .answered = .{ .op = .@"Op.Sync", .view = .Sure } },
    }) |p| {
        if (!found.coverage.has(p)) std.debug.print("missed: {f}\n", .{p});
        try expect(found.coverage.has(p));
    }

    // Through a host on threads, and replayed through its log, the same.
    for (0..8) |seed| if (try S.simulateHosted(gpa, std.testing.io, &mk, seed, 40)) |v| {
        defer v.deinit();
        std.debug.print("{f}\n", .{v});
        return error.TestUnexpectedViolation;
    };
}
