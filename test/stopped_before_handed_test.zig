//! An effect a call asked for before it stopped, which the driver takes after: `Op.Load` reads,
//! then writes through the turn `Disk`, which a detached `Op.Sync` of the same window holds. The
//! load's write waits for the turn; the sync's write fails, which hands the load the turn, and
//! the sync's error route closes the window in the same message, which stops the load. Its write
//! is handed out after its call stopped.
//!
//! - The host tells that effect to stop as it hands it out, and the request says so
//!   (`Request.stopping`), which the simulator reads where it runs an effect of the shell's: the
//!   two tell the same effect to stop.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;
const io = std.testing.io;

pub const State = struct {};

pub const machine: uim.Machine = .{
    .start = .open(.Library),
    .state = State,
    .turns = &.{.Disk},
    .windows = &.{
        .{ .name = .Library, .start = .to(.LibraryView) },
        .{ .name = .Doc, .start = .to(.DocView) },
    },
    .app = &.{
        .{ .name = .new, .do = .open(.Doc) },
        .{ .name = .quit, .do = .quit },
    },
    .views = &.{
        .{ .name = .LibraryView, .kind = .main },
        .{ .name = .DocView, .kind = .main, .actions = &.{
            .{ .name = .load, .do = .to(.@"Op.Load") },
            .{ .name = .sync, .do = .to(.@"Op.Sync") },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.Load", .mode = .concurrent, .then = .stay, .effects = &.{ .Read, .Write } },
        // Its error closes the window.
        .{
            .name = .@"Op.Sync",
            .mode = .detached,
            .then = .stay,
            .effects = &.{.Write},
            .errors = &.{.{ .name = .any, .do = .close }},
        },
    },
    .effects = &.{ .{ .name = .Read }, .{ .name = .Write, .turn = .Disk } },
    .other_errors = &.{.@"Disk.Full"},
    .errors = &.{ .{ .name = .Cancelled, .do = .stay, .quiet = true }, .{ .name = .any, .do = .stay } },
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);
const Host = uim.host.Host(M);

/// The app core: a load reads, then writes; a sync writes. A step handed a failure fails.
const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const l = last orelse return switch (op) {
            .@"Op.Load" => .{ .Read = {} },
            .@"Op.Sync" => .{ .Write = {} },
        };
        return switch (l) {
            inline else => |ended, effect| switch (ended) {
                .failure => |e| .{ .fail = e },
                .result => if (comptime std.mem.eql(u8, @tagName(effect), "Read")) .{ .Write = {} } else .done,
            },
        };
    }
};

/// A step of a call, handed to the shell, and how it was told.
const Handed = struct {
    id: u64,
    step: u32,
    /// What the simulator tells the world of an effect of the shell's it runs as it is handed
    /// out: to stop where the request is marked, or its call is cancelling.
    told_as_simulated: bool,
};

/// What the shell of a host is handed, and told to stop. The hooks run on the core thread.
const Shell = struct {
    rt: *Rt,
    handed: [8]Handed = undefined,
    handed_count: std.atomic.Value(usize) = .init(0),
    stops: [8]Handed = undefined,
    stops_count: std.atomic.Value(usize) = .init(0),

    fn onEffect(ctx: ?*anyopaque, request: *const Rt.Request) void {
        const s: *Shell = @ptrCast(@alignCast(ctx.?));
        const at = s.handed_count.load(.acquire);
        s.handed[at] = .{
            .id = request.call.id,
            .step = request.step,
            .told_as_simulated = request.stopping or s.rt.isCancelling(request.call.id),
        };
        s.handed_count.store(at + 1, .release);
    }

    fn onEffectStop(ctx: ?*anyopaque, request_id: u64, step: u32) void {
        const s: *Shell = @ptrCast(@alignCast(ctx.?));
        const at = s.stops_count.load(.acquire);
        s.stops[at] = .{ .id = request_id, .step = step, .told_as_simulated = false };
        s.stops_count.store(at + 1, .release);
    }

    fn handedAt(s: *const Shell, id: u64, step: u32) ?Handed {
        for (s.handed[0..s.handed_count.load(.acquire)]) |h| if (h.id == id and h.step == step) return h;
        return null;
    }

    fn told(s: *const Shell, id: u64, step: u32) bool {
        for (s.stops[0..s.stops_count.load(.acquire)]) |h| if (h.id == id and h.step == step) return true;
        return false;
    }
};

const full: Rt.Outcome = .{ .failure = .{ .name = .@"Disk.Full", .cause = "the disk is full" } };
const cancelled: Rt.Outcome = .{ .failure = .{ .name = .Cancelled, .cause = "told to stop" } };

fn idOf(running: []const Rt.Entry, op: M.Operation) !u64 {
    for (running) |r| if (r.op == op) return r.id;
    return error.TestExpectedCall;
}

test "an effect asked for before its call stopped, handed out after, is told to stop by host and simulator" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    var shell: Shell = .{ .rt = rt };
    // No executor: the shell runs every effect.
    const host = try Host.create(gpa, io, rt, .{
        .ctx = &shell,
        .onEffect = Shell.onEffect,
        .onEffectStop = Shell.onEffectStop,
    });
    defer host.destroy();
    const driver = host.driver(.{ .duration = .{ .raw = .fromSeconds(20), .clock = .awake } });
    defer driver.destroy();
    _ = try driver.start();
    const opened = (try driver.send(null, .new, {}, null)).?;
    try expectEqual(2, opened.shown.windows.len);
    const doc = for (opened.shown.windows) |w| {
        if (w.top().?.view == .DocView) break w.id;
    } else return error.TestExpectedDoc;

    // The load reads; the sync writes, holding the turn.
    const load = try idOf((try driver.send(doc, .load, {}, null)).?.shown.running, .@"Op.Load");
    const sync = try idOf((try driver.send(doc, .sync, {}, null)).?.shown.running, .@"Op.Sync");
    // The load's write waits for the turn the sync holds.
    _ = try driver.resolve(load, 1, .{ .result = .Read });
    try expectEqual(null, shell.handedAt(load, 2));
    // The sync's write fails: the load is handed the turn, and the sync's route closes the
    // window, which stops the load before the host hands its write out.
    const closing = (try driver.resolve(sync, 1, full)).?;
    try expectEqual(2, closing.shown.windows.len);
    const write = shell.handedAt(load, 2) orelse return error.TestExpectedWrite;
    try expect(shell.told(load, 2));
    try expect(write.told_as_simulated);

    // The write ends `Cancelled`, and the window closes.
    const closed = (try driver.resolve(load, 2, cancelled)).?;
    try expectEqual(1, closed.shown.windows.len);
    try expectEqual(0, closed.shown.running.len);
}
