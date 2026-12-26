//! A job that starts cancelled is told to stop as one cancelled while it runs is: `Op.Save`
//! writes, then reads, also where it stops. A quit while the write runs tells its job to stop;
//! the write ends all the same, and the read it asks for next starts cancelled.
//!
//! - The job of the read has its stop event set, so an executor that waits on `job.stop` returns
//!   at once, and the quit finishes.
//! - A test job cancelled before it runs is the same.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const recording = @import("recorder.zig");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;
const io = std.testing.io;

pub const State = struct {};

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .global = &.{.{ .name = .quit, .do = .quit }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .global = true, .actions = &.{
            .{ .name = .save, .do = .to(.@"Op.Save") },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.Save", .then = .stay, .effects = &.{ .Write, .Read } },
    },
    .effects = &.{ .{ .name = .Write }, .{ .name = .Read } },
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);
const Host = uim.Host(M);

/// Reads after its write, also where it stops.
const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn doing(_: *const Core, _: Allocator, comptime op: M.Operation, _: Rt.Call(op)) []const u8 {
        return "Saving";
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const l = last orelse return .{ .Write = {} };
        return switch (l) {
            .Write => .{ .Read = {} },
            .Read => .done,
        };
    }
};

/// Long enough that a wait that ends by it is one the job never stopped.
const patience: std.Io.Timeout = .{ .duration = .{ .raw = .fromSeconds(5), .clock = .awake } };

/// The write goes on until it is told to stop, and ends all the same; the read waits on the
/// job's stop event alone.
const Executor = struct {
    /// Whether the read's job had been told to stop as it started, and whether its wait ended
    /// by the stop event.
    read_started_cancelled: std.atomic.Value(bool) = .init(false),
    read_stopped: std.atomic.Value(bool) = .init(false),

    pub fn run(x: *Executor, comptime effect: M.Effect, job: *Host.Job, _: M.RequestOf(effect)) !void {
        switch (effect) {
            .Write => while (!job.isCancelled()) try job.io.sleep(.fromMilliseconds(1), .awake),
            .Read => {
                x.read_started_cancelled.store(job.isCancelled(), .release);
                job.stop.waitTimeout(job.io, patience) catch |e| switch (e) {
                    error.Timeout => return error.Canceled,
                    error.Canceled => return error.Canceled,
                };
                x.read_stopped.store(true, .release);
                return error.Canceled;
            },
        }
    }

    pub fn cancel(_: *Executor, _: *Host.Job) void {}
};

const Events = struct {
    /// 's' for a `shown`, 'f' for `finished`.
    marks: recording.Recorder(recording.Marks) = .{ .io = io, .seen = .{} },

    fn onEvent(ctx: ?*anyopaque, event: Host.Event, _: Host.Answers) void {
        const e: *Events = @ptrCast(@alignCast(ctx.?));
        e.marks.lock().add(switch (event) {
            .shown => "s",
            .finished => "f",
            else => "?",
        });
        e.marks.unlock();
    }
};

test "a job that starts cancelled has its stop event set, and the quit that waits for it finishes" {
    var core: Core = .{};
    const runtime = Rt.create(gpa, .of(&core));
    defer runtime.destroy();
    var x: Executor = .{};
    var events: Events = .{};
    const routes = Host.routesOf(&.{ .Write, .Read }, &x);
    const host = try Host.create(gpa, io, runtime, .{ .routes = &routes, .ctx = &events, .onEvent = Events.onEvent });
    defer host.destroy();
    _ = host.start();
    const main = uim.runtime.main_window;
    _ = host.send(main, .save, {}, null);
    _ = host.send(main, .quit, {}, null);
    _ = try events.marks.wait("f", recording.Marks.upTo);
    try expect(x.read_started_cancelled.load(.acquire));
    try expect(x.read_stopped.load(.acquire));
}

test "a test job cancelled before it runs has its stop event set" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var x: Executor = .{};
    const routes = Host.routesOf(&.{.Read}, &x);
    const tj = Host.TestJob(.Read).create(arena.allocator(), io, {}, null);
    tj.cancel(null);
    try std.testing.expectError(error.OpFailed, tj.run(routes[0].executor));
    try expectEqual(.Cancelled, tj.job.failure.?.name);
    try expect(x.read_stopped.load(.acquire));
}
