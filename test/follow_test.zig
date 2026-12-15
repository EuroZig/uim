//! Following a log as it grows: each message replayed as its line is whole, with what it led to
//! kept as the session had it, a replay that differs stopped at its message, and the state of a
//! message reached again.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const uim = @import("uim");
const machines = @import("sim_machines.zig");
const Busy = @import("busy.zig").Busy;
const One = @import("one_window.zig").OneWindow;
const gpa = std.testing.allocator;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const must = uim.must;

const M = Busy.M;
const Rt = Busy.Rt;
const Follow = uim.Follow(M);
const Way = std.meta.Tag(Rt.Way);

/// Makes a core of `busy` for each runtime a follow replays on.
const Maker = struct {
    pub fn make(_: *Maker, _: M.Settings) Follow.Made {
        const c = Busy.create();
        return .{ .rt = c.runtime, .core = c };
    }

    pub fn destroy(_: *Maker, made: Follow.Made) void {
        const c: *Busy = @ptrCast(@alignCast(made.core));
        c.destroy();
    }
};

/// `value` as a log writes it, in `a`.
fn jsonOf(a: Allocator, value: anytype) []const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    var jw: std.json.Stringify = .{ .writer = &out.writer };
    uim.message_log.writeValue(&jw, value) catch @panic("out of memory");
    return out.written();
}

/// A session's log, and what the session had at each message, as its runtime told its recorder
/// and its probe: the effects it handed out, the runs it turned on and off, the ways it went, the
/// result or failure it was handed, and the state of its core after it.
const Truth = struct {
    arena: ArenaAllocator,
    out: std.Io.Writer.Allocating,
    log: Busy.Log,
    core: ?*Busy = null,
    had: std.ArrayList(Had) = .empty,
    ways: std.ArrayList(Way) = .empty,
    resolved: ?Resolved = null,

    const Had = struct {
        effects: []const Handed,
        runs: []const Ran,
        ways: []const Way,
        resolved: ?Resolved,
        state: []const u8,
    };
    const Handed = struct { id: u64, step: u32, effect: M.Effect, request: []const u8 };
    const Ran = struct { on: bool, id: u64, source: M.Source, request: []const u8 };
    const Resolved = struct { id: u64, step: u32, outcome: []const u8, failure: ?M.Error };

    fn create() *Truth {
        const t = must(gpa.create(Truth));
        t.* = .{ .arena = .init(gpa), .out = .init(gpa), .log = undefined };
        t.log = .init(&t.out.writer, {}, null);
        return t;
    }

    fn destroy(t: *Truth) void {
        t.out.deinit();
        t.arena.deinit();
        gpa.destroy(t);
    }

    fn text(t: *Truth) []const u8 {
        return t.out.written();
    }

    fn recorder(t: *Truth) Rt.Recorder {
        return .{ .ptr = t, .heard = heard, .led = led };
    }

    fn probe(t: *Truth) Rt.Probe {
        return .{ .ptr = t, .took = took };
    }

    fn heard(ptr: *anyopaque, input: Rt.Input) void {
        const t: *Truth = @ptrCast(@alignCast(ptr));
        const log = t.log.recorder();
        log.heard(log.ptr, input);
        t.resolved = switch (input) {
            .resolve => |r| .{
                .id = r.id,
                .step = r.step,
                .outcome = jsonOf(t.arena.allocator(), r.outcome),
                .failure = switch (r.outcome) {
                    .result => null,
                    .failure => |err| err.name,
                },
            },
            else => null,
        };
    }

    fn led(ptr: *anyopaque, to: Rt.Led) void {
        const t: *Truth = @ptrCast(@alignCast(ptr));
        const log = t.log.recorder();
        log.led(log.ptr, to);
        const a = t.arena.allocator();
        const effects = must(a.alloc(Handed, to.started.len));
        for (effects, to.started) |*e, r| e.* = .{
            .id = r.call.id,
            .step = r.step,
            .effect = r.waitsFor().?,
            .request = jsonOf(a, r.effect.?),
        };
        const runs = must(a.alloc(Ran, to.switched.len));
        for (runs, to.switched) |*ran, s| ran.* = switch (s) {
            .on => |run| .{ .on = true, .id = run.id, .source = run.source, .request = jsonOf(a, run.request) },
            .off => |run| .{ .on = false, .id = run.id, .source = run.source, .request = jsonOf(a, run.request) },
        };
        must(t.had.append(a, .{
            .effects = effects,
            .runs = runs,
            .ways = must(a.dupe(Way, t.ways.items)),
            .resolved = t.resolved,
            .state = jsonOf(a, M.State{ .ok = t.core.?.ok }),
        }));
        t.ways.clearRetainingCapacity();
    }

    fn took(ptr: *anyopaque, way: Rt.Way) void {
        const t: *Truth = @ptrCast(@alignCast(ptr));
        must(t.ways.append(t.arena.allocator(), std.meta.activeTag(way)));
    }
};

/// Does each step of `follow` hold what the session had at its message: the effects it handed
/// out with their requests, each with the outcome the session was handed for it, the runs it
/// turned on and off, and the state after it?
fn expectAsHad(follow: *const Follow, truth: *const Truth) !void {
    try expectEqual(truth.had.items.len, follow.steps.items.len);
    for (follow.steps.items, truth.had.items, 0..) |step, had, index| {
        try expectEqual(index, step.index);
        try expectEqualStrings(had.state, step.state);
        try expectEqual(had.effects.len, step.effects.len);
        for (step.effects, had.effects) |place, handed| {
            const effect = follow.effects.items[place];
            try expectEqual(index, effect.at);
            try expectEqual(handed.id, effect.id);
            try expectEqual(handed.step, effect.step);
            try expectEqual(handed.effect, effect.effect);
            try expectEqualStrings(handed.request, effect.request);
        }
        try expectEqual(had.runs.len, step.runs.len);
        for (step.runs, had.runs) |ran, run| {
            try expectEqual(run.on, ran.on);
            try expectEqual(run.id, ran.id);
            try expectEqual(run.source, ran.source);
            try expectEqualStrings(run.request, ran.request);
        }
        // A result or a failure is beside the effect it reports on.
        if (had.resolved) |resolved| if (step.reports) |place| {
            const effect = follow.effects.items[place];
            try expectEqual(resolved.id, effect.id);
            try expectEqual(resolved.step, effect.step);
        };
    }
    // Each effect holds the outcome the session was handed for it first, at its message, and one
    // that none was handed for none.
    for (follow.effects.items, 0..) |effect, place| {
        const at = for (truth.had.items, 0..) |had, index| {
            const resolved = had.resolved orelse continue;
            if (resolved.id == effect.id and resolved.step == effect.step) break index;
        } else null;
        const index = at orelse {
            try expectEqual(null, effect.ended);
            continue;
        };
        const ended = effect.ended.?;
        const resolved = truth.had.items[index].resolved.?;
        try expectEqual(index, ended.at);
        try expectEqual(resolved.failure, ended.failure);
        try expectEqualStrings(resolved.outcome, ended.outcome);
        try expectEqual(place, follow.steps.items[index].reports.?);
    }
}

/// How many times `way` is in `ways`.
fn count(ways: []const Follow.Took, way: Way) usize {
    var n: usize = 0;
    for (ways) |took| n += @intFromBool(took.way == way);
    return n;
}

test "a log the simulator records, followed a part of a line at a time, keeps what the session had" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    var failures: usize = 0;
    var reports: usize = 0;
    // A report of progress comes from the shell for an effect it runs, of an operation few
    // sessions send: the 26th seed is the first to send one.
    for (0..26) |seed| {
        const truth = Truth.create();
        defer truth.destroy();
        const keep: Busy.Keep = .{ .core = &truth.core, .recorder = truth.recorder() };
        const course = try Busy.S.courseScheduledWith(gpa, &keep, seed, 300, .{ .replay_log = false });
        try expect(course.violation() == null);
        const original = truth.core.?;
        defer original.free();
        original.runtime.recorder = null;
        original.runtime.probe = null;

        var maker: Maker = .{};
        var follow: Follow = .init(gpa, .of(&maker));
        defer follow.deinit();
        const text = truth.text();
        // Handed the text as a file that grows is read: a few bytes more each time.
        const part = 5 + seed;
        var read: usize = 0;
        var lines: usize = 0;
        while (read < text.len) {
            const more = @min(text.len, read + part);
            lines += std.mem.count(u8, text[read..more], "\n");
            read = more;
            try follow.more(text[0..read]);
            // Each whole line after the first is a step; the one being written is not yet.
            try expectEqual(lines -| 1, follow.steps.items.len);
        }
        try expectEqual(null, follow.differed);
        try expectAsHad(&follow, truth);

        for (follow.steps.items) |step| {
            // The ways the session went where it handed out an effect, turned a run on or off,
            // or opened a window: a step of the call that asked for each effect, at its operation.
            for (step.effects) |place| {
                const effect = follow.effects.items[place];
                const op = Follow.Outline.nodeOf(.operation, @backingInt(effect.op));
                var buffer: [64]u8 = undefined;
                const id = try std.fmt.bufPrint(&buffer, "{{\"stepping\":{{\"id\":{d},", .{effect.id});
                for (step.ways) |took| {
                    if (took.way == .stepping and took.node == op and std.mem.startsWith(u8, took.json, id)) break;
                } else return error.TestNoStepping;
            }
            var on: usize = 0;
            for (step.runs) |ran| on += @intFromBool(ran.on);
            try expectEqual(on, count(step.ways, .source_on));
            try expectEqual(step.runs.len - on, count(step.ways, .source_off));
            if (step.kind == .start) try expect(count(step.ways, .window_opened) == 1);
            for (step.ways) |took| if (took.way == .source_on) {
                try expectEqual(.source, Follow.Outline.nodes[took.node.?].kind);
            };
        }
        for (follow.effects.items) |effect| {
            if (effect.ended) |ended| failures += @intFromBool(ended.failure != null);
            reports += effect.progress.items.len;
            for (effect.progress.items) |at| {
                try expectEqual(.progress, follow.steps.items[at].kind);
                try expectEqual(effect.id, follow.effects.items[follow.steps.items[at].reports.?].id);
            }
        }
        // The windows after the last message, with their stacks, are those of the session.
        const last = follow.steps.items[follow.steps.items.len - 1];
        const windows = original.runtime.windows(gpa);
        defer gpa.free(windows);
        try expectEqual(windows.len, last.windows.len);
        for (windows, last.windows) |w, kept| {
            try expectEqual(w.id, kept.id);
            try expectEqual(original.runtime.depth(w.id), kept.stack.len);
            for (kept.stack, 0..) |v, i| try expectEqual(original.runtime.frameAt(w.id, i).view, v.view);
        }
    }
    try expect(failures != 0);
    try expect(reports != 0);
}

/// A session of `busy` driven by hand, with the probe set: every kind of way the machine goes
/// with an error, an effect that reports its progress, runs of sources, and a message refused.
fn session() *Truth {
    const truth = Truth.create();
    const original = Busy.create();
    truth.core = original;
    original.runtime.recorder = truth.recorder();
    original.runtime.probe = truth.probe();
    const rt = One(M).of(original.runtime);
    // Before the session starts: refused.
    _ = rt.send(.open, {}, null);
    _ = rt.start();
    // The two lines, then the interval: `ok` holds.
    const on = rt.takeSources();
    const line = on[0].on.id;
    const beat = on[2].on.id;
    _ = rt.send(.slow, {}, rt.refresh().shown.revision);
    const why: machines.Why = .{ .why = "slow", .again = &.{ .why = "still" } };
    _ = rt.resolve(rt.takeStarted()[0].call.id, 1, .{ .failure = .of(M.Failure{ .@"E.Slow" = why }, "timed out") });
    _ = rt.send(.open, {}, rt.refresh().shown.revision);
    _ = rt.send(.run, {}, rt.refresh().shown.revision);
    _ = rt.resolve(rt.takeStarted()[0].call.id, 1, .{ .failure = .of(.Sometimes, "gone") });
    // The error's view, and the dialog under it, closed.
    while (rt.top().?.view != .Home) _ = rt.send(.close, {}, rt.refresh().shown.revision);
    _ = rt.send(.push, {}, rt.refresh().shown.revision);
    const push = rt.takeStarted()[0].call.id;
    _ = rt.progress(push, 1, .{ .Push = .{ .percent = 40 } });
    _ = rt.progress(push, 1, .{ .Push = .{ .percent = 80 } });
    _ = rt.resolve(push, 1, .{ .result = .Push });
    _ = rt.post(line, .{ .seen = .{ .line = 1 } });
    _ = rt.postTask(beat, .Pulse);
    _ = rt.resolve(rt.takeStarted()[0].call.id, 1, .{ .result = .Bg });
    _ = rt.send(.flip, {}, rt.refresh().shown.revision);
    original.runtime.recorder = null;
    original.runtime.probe = null;
    return truth;
}

fn endSession(truth: *Truth) void {
    truth.core.?.destroy();
    truth.destroy();
}

test "each step holds the ways the session went, each at its node and edge of the outline" {
    const truth = session();
    defer endSession(truth);
    var maker: Maker = .{};
    var follow: Follow = .init(gpa, .of(&maker));
    defer follow.deinit();
    try follow.more(truth.text());
    try expectAsHad(&follow, truth);
    var routes: std.EnumSet(Way) = .empty;
    for (follow.steps.items, truth.had.items) |step, had| {
        try expectEqual(had.ways.len, step.ways.len);
        for (step.ways, had.ways) |took, way| {
            try expectEqual(way, took.way);
            // A way through a route or an error route is at its edge, from the node it is at.
            const edge = took.edge orelse continue;
            routes.insert(took.way);
            const kept = Follow.Outline.edges[edge];
            switch (took.way) {
                .op_error => try expectEqual(.operation_error, std.meta.activeTag(kept.place)),
                .machine_error => try expectEqual(.machine_error, std.meta.activeTag(kept.place)),
                else => {},
            }
            try expectEqual(.operation, Follow.Outline.nodes[took.node.?].kind);
        }
    }
    try expect(routes.contains(.op_error));
    try expect(routes.contains(.machine_error));

    // The refusal before the start, the open dialog over the home view, the two reports of
    // progress beside the effect of the push, and its result.
    const steps = follow.steps.items;
    try expectEqual(.rejected, steps[0].event);
    try expectEqual(.not_running, steps[0].rejected.?);
    const opened = for (steps) |step| {
        if (step.kind == .send and std.mem.indexOf(u8, step.message, "\"open\"") != null and
            step.event == .shown) break step;
    } else return error.TestNoOpen;
    try expectEqual(1, opened.windows.len);
    try expectEqual(2, opened.windows[0].stack.len);
    try expectEqual(M.View.Home, opened.windows[0].stack[0].view);
    try expectEqual(M.View.Dlg, opened.windows[0].stack[1].view);
    const push = for (follow.effects.items) |effect| {
        if (effect.effect == .Push) break effect;
    } else return error.TestNoPush;
    try expectEqual(2, push.progress.items.len);
    try expectEqual(null, push.ended.?.failure);
    try expectEqual(uim.runtime.main_window, push.window.?);
    for (push.progress.items) |at| try expectEqual(uim.runtime.main_window, steps[at].window.?);
    try expect(push.ended.?.at > push.progress.items[1]);
    // The state the flip left.
    try expectEqualStrings("{\"ok\":false}", steps[steps.len - 1].state);
}

test "a replay whose line differs stops at it, naming the part" {
    const truth = session();
    defer endSession(truth);
    inline for (comptime std.enums.values(uim.message_log.Part)) |part| {
        const changed = try gpa.dupe(u8, truth.text());
        defer gpa.free(changed);
        // The first line, then the messages at 0 to 3: the check of the one at 4 changed.
        var at: usize = 0;
        for (0..5) |_| at = std.mem.indexOfScalarPos(u8, changed, at, '\n').? + 1;
        const name = "\"" ++ @tagName(part) ++ "\":\"";
        const hash = std.mem.indexOfPos(u8, changed, at, name).? + name.len;
        changed[hash] = if (changed[hash] == '0') '1' else '0';

        var maker: Maker = .{};
        var follow: Follow = .init(gpa, .of(&maker));
        defer follow.deinit();
        // The line before it, then the rest.
        try follow.more(changed[0..at]);
        try expectEqual(4, follow.steps.items.len);
        try expectEqual(null, follow.differed);
        try follow.more(changed);
        try expectEqual(5, follow.steps.items.len);
        try expectEqual(4, follow.differed.?.index);
        try expectEqual(part, follow.differed.?.part);
        try expectEqual(part, follow.steps.items[4].differs.?);
        // Nothing after it is read.
        try follow.more(changed);
        try expectEqual(5, follow.steps.items.len);
    }
}

test "at(k) reaches the state and the windows of the message k, back and forth" {
    const truth = session();
    defer endSession(truth);
    var maker: Maker = .{};
    var follow: Follow = .init(gpa, .of(&maker));
    defer follow.deinit();
    try follow.more(truth.text());
    const steps = follow.steps.items;
    var order: std.ArrayList(usize) = .empty;
    defer order.deinit(gpa);
    // From the last back to the first, then on from the first in steps of three.
    var k = steps.len;
    while (k > 0) {
        k -= 1;
        try order.append(gpa, k);
    }
    k = 0;
    while (k < steps.len) : (k += 3) try order.append(gpa, k);
    var arena: ArenaAllocator = .init(gpa);
    defer arena.deinit();
    for (order.items) |at| {
        _ = arena.reset(.retain_capacity);
        const a = arena.allocator();
        const rt = (try follow.at(at)).?;
        try expectEqualStrings(steps[at].state, jsonOf(a, rt.state().*));
        try expectEqualStrings(truth.had.items[at].state, jsonOf(a, rt.state().*));
        const windows = rt.windows(a);
        try expectEqual(steps[at].windows.len, windows.len);
        for (windows, steps[at].windows) |w, kept| {
            try expectEqual(kept.id, w.id);
            try expectEqual(kept.stack.len, rt.depth(w.id));
            for (kept.stack, 0..) |v, i| {
                try expectEqual(v.view, rt.frameAt(w.id, i).view);
                try expectEqualStrings(v.params, jsonOf(a, rt.frameAt(w.id, i).params));
            }
        }
    }
    // A message no step is kept of yet.
    try expectEqual(null, try follow.at(steps.len));
}

test "a first line not yet whole waits, and a log of another machine is refused before any message" {
    const truth = session();
    defer endSession(truth);
    const text = truth.text();
    const first_end = std.mem.indexOfScalar(u8, text, '\n').?;
    var maker: Maker = .{};
    var follow: Follow = .init(gpa, .of(&maker));
    defer follow.deinit();
    try follow.more(text[0..0]);
    try follow.more(text[0 .. first_end - 3]);
    try expectEqual(null, follow.reader);
    try follow.more(text[0 .. first_end + 1]);
    try expect(follow.reader != null);
    try expectEqual(0, follow.steps.items.len);
    try follow.more(text);
    try expectEqual(truth.had.items.len, follow.steps.items.len);

    const first = "{\"machine\":\"0123456789abcdef\",\"settings\":{}}";
    const other = try std.mem.concat(gpa, u8, &.{ first, text[first_end..] });
    defer gpa.free(other);
    var refused: Follow = .init(gpa, .of(&maker));
    defer refused.deinit();
    try std.testing.expectError(error.OtherMachine, refused.more(other));
    try expectEqual(0, refused.steps.items.len);
    try expectEqual(null, refused.made);
}

test "a log of a machine without operations, sources or tasks is followed" {
    const N = machines.signup.M;
    const NRt = uim.Runtime(N);
    const Core = struct {
        forms: uim.FormStore(N) = .init(gpa),
        pub fn state(_: *const @This(), _: Allocator, _: []const NRt.Running) N.State {
            return .{ .ok = true };
        }
        pub fn edit(c: *@This(), comptime form: N.Form, _: N.WindowRef, fields: N.FieldsOf(form)) void {
            c.forms.edit(form, fields);
        }
        pub fn onOpen(
            c: *@This(),
            comptime view: N.View,
            _: N.WindowRef,
            params: N.ViewParamsOf(view),
            _: N.ErrorHeld(view),
        ) void {
            c.forms.openFor(view, params);
        }
        pub fn onClose(c: *@This(), comptime view: N.View, _: N.WindowRef, _: N.ViewParamsOf(view)) void {
            if (comptime N.formOf(view)) |form| c.forms.close(form);
        }
        pub fn validate(c: *const @This(), _: Allocator, comptime form: N.Form, _: N.WindowRef) NRt.Checked(form) {
            return .{ .fields = c.forms.get(form).? };
        }
    };
    const F = uim.Follow(N);
    const Makes = struct {
        pub fn make(_: *@This(), _: N.Settings) F.Made {
            const c = must(gpa.create(Core));
            c.* = .{};
            return .{ .rt = NRt.create(gpa, .of(c)), .core = c };
        }
        pub fn destroy(_: *@This(), made: F.Made) void {
            const c: *Core = @ptrCast(@alignCast(made.core));
            made.rt.destroy();
            c.forms.deinit();
            gpa.destroy(c);
        }
    };

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var log: uim.MessageLog(N) = .init(&out.writer, {}, null);
    var core: Core = .{};
    defer core.forms.deinit();
    const rt = One(N).create(gpa, .of(&core));
    defer rt.destroy();
    rt.inner.recorder = log.recorder();
    const home = rt.start().shown.revision;
    const sign = rt.send(.sign, {}, home).shown.revision;
    _ = rt.edit(.{ .Member = .{ .name = "Ada", .city = "London" } }, sign);
    rt.inner.recorder = null;

    var makes: Makes = .{};
    var follow: F = .init(gpa, .of(&makes));
    defer follow.deinit();
    try follow.more(out.written());
    try expectEqual(3, follow.steps.items.len);
    try expectEqual(null, follow.differed);
    const last = follow.steps.items[2];
    try expectEqual(.edit, last.kind);
    try expectEqual(0, last.effects.len);
    try expectEqual(0, last.runs.len);
    try expectEqual(2, last.windows[0].stack.len);
    try expect(std.mem.indexOf(u8, last.message, "\"Ada\"") != null);
}
