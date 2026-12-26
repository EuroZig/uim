//! `.openWith` of a window whose start is a detached call: the start shows its view when the
//! call is made, and the call holds the window's slot until it is done. The window goes on at
//! the target once that call is done, with the context of the call that found it; one whose
//! start fails goes on nowhere; and a blocking call of the window that is done later follows its
//! own `then` alone. A log of each replays to the same events.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

pub const State = struct {};
pub const Doc = enum { a, b };
/// Which document a window shows.
pub const DocRef = struct { doc: ?Doc = null };
/// What the person asks for, which a call looks for.
pub const Pick = struct { pick: Doc };
/// What a call of `Op.Find` found.
pub const Found = struct { found: ?Doc = null };
/// The dialog the window goes on at holds what the person asked for, of the call's context.
pub const Asked = struct { pick: ?Doc = null };

pub const machine: uim.Machine = .{
    .start = .stay,
    .state = State,
    .windows = &.{.{ .name = .Doc, .params = DocRef, .start = .to(.@"Op.Load") }},
    .app = &.{
        .{ .name = .find, .do = .to(.@"Op.Find"), .payload = Pick },
        .{ .name = .quit, .do = .quit },
    },
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{
        .{ .name = .DocView, .kind = .main, .global = true, .actions = &.{
            .{ .name = .wait, .do = .to(.@"Op.Wait") },
        } },
        .{ .name = .Failed, .kind = .main, .global = true },
        .{ .name = .Details, .kind = .dialog, .params = Asked, .actions = &.{.{ .name = .done, .do = .back }} },
    },
    .operations = &.{
        // In no window: the document a call finds, whose window shows the details of what was asked.
        .{
            .name = .@"Op.Find",
            .then = .openWith(.Doc, .to(.Details)),
            .request = Pick,
            .keeps = Found,
            .effects = &.{.Find},
        },
        // The start of a window: detached, it shows its view when it is made, and fails to a
        // view of its own.
        .{
            .name = .@"Op.Load",
            .mode = .detached,
            .then = .to(.DocView),
            .effects = &.{.Load},
            .errors = &.{.{ .name = .any, .do = .to(.Failed) }},
        },
        .{ .name = .@"Op.Wait", .then = .stay, .effects = &.{.Load} },
    },
    .effects = &.{
        .{ .name = .Find, .request = Pick, .result = Doc },
        .{ .name = .Load },
    },
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.runtime.Runtime(M);
const Log = uim.MessageLog(M);

const Core = struct {
    /// `reopens` answers the document `a` whatever the call found: a core whose hook disagrees.
    lies: bool = false,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn prepare(_: *const Core, _: Allocator, comptime op: M.Operation, call: Rt.Call(op)) Rt.Prepared(op) {
        if (comptime M.OpRequestOf(op) != Pick) return .{ .request = {} };
        return switch (call.action) {
            inline else => |picked| if (comptime @TypeOf(picked) == Pick) .{ .request = picked } else unreachable,
        };
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        switch (op) {
            .@"Op.Find" => {
                const l = last orelse return .{ .Find = call.request };
                switch (l.Find) {
                    .result => |doc| if (!call.stopping) {
                        call.kept.found = doc;
                    },
                    .failure => |err| return .{ .fail = err },
                }
                return .done;
            },
            .@"Op.Load", .@"Op.Wait" => {
                const l = last orelse return .Load;
                switch (l.Load) {
                    .result => {},
                    .failure => |err| return .{ .fail = err },
                }
                return .done;
            },
        }
    }

    pub fn reopens(c: *const Core, _: Allocator, comptime op: M.Operation, call: Rt.Call(op)) M.ReopensOf(op) {
        if (c.lies) return .{ .doc = .a };
        return switch (op) {
            .@"Op.Find" => .{ .doc = call.kept.?.found },
            else => comptime unreachable,
        };
    }
};

const queries = @import("queries.zig");
const shownOf = queries.shown;
const Q = queries.Of(M);

/// A session recorded in a log, on a core of its own.
const Recorded = struct {
    core: Core = .{},
    rt: *Rt,
    written: std.Io.Writer.Allocating,
    log: Log,

    fn init(r: *Recorded) void {
        r.* = .{ .rt = undefined, .written = .init(gpa), .log = undefined };
        r.log = .init(&r.written.writer, {}, null);
        r.rt = Rt.create(gpa, .of(&r.core));
        r.rt.recorder = r.log.recorder();
    }

    fn deinit(r: *Recorded) void {
        r.rt.destroy();
        r.written.deinit();
    }

    /// Replays the log on a fresh core whose `reopens` answers otherwise: every check holds.
    fn replays(r: *Recorded) !void {
        var reader = try Log.Reader.init(gpa, r.written.written());
        defer reader.deinit();
        var core: Core = .{ .lies = true };
        const copy = Rt.create(gpa, .of(&core));
        defer copy.destroy();
        var replaying = try reader.replaying(copy);
        while (try replaying.next()) |x| if (x.differs) |part| {
            std.debug.print("message {d} differs in its {t}: {s}\n", .{ x.index, part, x.text });
            return error.ReplayDiffers;
        };
    }
};

/// Sends `find` of `.a` in no window, finds `.b`, and returns the id of the window that opens:
/// its start shows its view at once, and its detached call holds the slot.
fn opening(rt: *Rt) !u64 {
    _ = try shownOf(rt.start());
    _ = try shownOf(rt.send(null, .find, .{ .pick = .a }, null));
    const f = try Q.startedOf(rt, .@"Op.Find");
    const shown = try shownOf(rt.resolve(f.call.id, f.step, .{ .result = .{ .Find = .b } }));
    try expectEqual(1, shown.windows.len);
    const w = shown.windows[0];
    try expectEqual(M.Window{ .Doc = .{ .doc = .b } }, w.params);
    try expectEqual(1, w.stack.len);
    try expectEqual(.DocView, w.top().?.view);
    return w.id;
}

fn loaded(rt: *Rt, r: *const Rt.Request) Rt.Event {
    return rt.resolve(r.call.id, r.step, .{ .result = .{ .Load = {} } });
}

test "a window whose start is detached goes on at the target once that call is done" {
    var r: Recorded = undefined;
    r.init();
    defer r.deinit();
    const rt = r.rt;
    const id = try opening(rt);
    const after = try shownOf(loaded(rt, try Q.startedOf(rt, .@"Op.Load")));
    const w = after.window(id).?;
    try expectEqual(2, w.stack.len);
    try expectEqual(.Details, w.top().?.view);
    try expectEqual(Asked{ .pick = .a }, w.top().?.params.Details);
    try r.replays();
}

test "a blocking call done after it follows its own then alone" {
    var r: Recorded = undefined;
    r.init();
    defer r.deinit();
    const rt = r.rt;
    const id = try opening(rt);
    _ = try shownOf(loaded(rt, try Q.startedOf(rt, .@"Op.Load")));
    const back = try shownOf(rt.send(id, .done, {}, null));
    try expectEqual(.DocView, back.window(id).?.top().?.view);
    _ = try shownOf(rt.send(id, .wait, {}, null));
    const after = try shownOf(loaded(rt, try Q.startedOf(rt, .@"Op.Wait")));
    try expectEqual(1, after.window(id).?.stack.len);
    try expectEqual(.DocView, after.window(id).?.top().?.view);
    try r.replays();
}

test "a window whose detached start fails goes on nowhere" {
    var r: Recorded = undefined;
    r.init();
    defer r.deinit();
    const rt = r.rt;
    const id = try opening(rt);
    const load = try Q.startedOf(rt, .@"Op.Load");
    const failure: Rt.Outcome = .{ .failure = .{ .name = .Internal, .cause = "x" } };
    const failed = try shownOf(rt.resolve(load.call.id, load.step, failure));
    try expectEqual(.Failed, failed.window(id).?.top().?.view);
    try expect(failed.window(id).?.find(.Details) == null);
    try r.replays();
}

test "the stacks a window of the machine holds are bounded" {
    try uim.stacks.expectBounded(M);
}
