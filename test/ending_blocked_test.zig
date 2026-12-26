//! The bound on a session's end (`Options.ending`) where the session can send nothing: a blocking
//! call of the start, before any view is shown, that asks for one effect after another without end
//! leaves a session that holds no effect no message to choose, so it never sends its budget. It
//! ends as a violation that names the call all the same, once the runtime received so many
//! messages since the session chose its last; the same app core whose call ends passes, in the
//! course it takes with no bound.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const gpa = std.testing.allocator;

pub const State = struct {};

pub const machine: uim.Machine = .{
    .start = .to(.@"Op.Watch"),
    .state = State,
    .views = &.{.{ .name = .Home, .kind = .main, .actions = &.{
        .{ .name = .watch, .do = .to(.@"Op.Watch") },
    } }},
    .operations = &.{
        .{ .name = .@"Op.Watch", .then = .to(.Home), .mode = .blocking, .effects = &.{.Tick} },
    },
    .effects = &.{.{ .name = .Tick }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const S = uim.sim.Simulation(M);
const Rt = S.Rt;
const Made = @import("made.zig").Made;

/// The app core, and the world: a watch asks for a tick after each tick, until every third tick
/// the core heard, or without end.
const Core = struct {
    endless: bool,
    ticks: u64 = 0,

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const l = last orelse return .{ .Tick = {} };
        c.ticks += 1;
        return switch (l.Tick) {
            .failure => |err| .{ .fail = err },
            .result => if (c.endless or c.ticks % 3 != 0) .{ .Tick = {} } else .done,
        };
    }

    const Make = struct {
        endless: bool,

        pub fn make(mk: *const Make, a: Allocator) !*Made(M, Core) {
            return .create(a, .{ .endless = mk.endless });
        }
    };
};

test "a blocking call without end, with nothing to send meanwhile, is a violation that names it" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    const mk: Core.Make = .{ .endless = true };
    // The session of seed 1 holds no effect and plays the shell for none: it never sends its budget.
    inline for (.{ (uim.sim.Options{}).ending, 20 }) |ending| {
        const course = try S.courseScheduledWith(gpa, &mk, 1, 30, .{ .ending = ending });
        const v = course.violation() orelse return error.TestExpectedViolation;
        defer v.deinit();
        const named = std.fmt.comptimePrint("the session chose no message for {d} messages the runtime received: ", .{
            ending,
        });
        try std.testing.expectStringStartsWith(v.problem, named ++ "it holds Op.Watch #1 at step ");
        try expect(std.mem.endsWith(u8, v.problem, ", waiting for Tick"));
    }
}

test "a blocking call that ends keeps the course it takes with no bound" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    const ends: Core.Make = .{ .endless = false };
    for (0..8) |seed| {
        const bounded = try S.courseScheduledWith(gpa, &ends, seed, 30, .{ .ending = 100 });
        defer bounded.deinit();
        const free = try S.courseScheduled(gpa, &ends, seed, 30);
        defer free.deinit();
        try expect(free.problem == null);
        try expect(bounded.eql(&free));
    }
}
