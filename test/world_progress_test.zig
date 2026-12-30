//! A world's `execute` reports progress of the effect it runs (`Job.progress`), as an executor of a
//! host's does: the runtime receives each report before the outcome, as the effect's, whether an
//! executor of the host's runs it or the session plays the shell for it. The world reports twice
//! for each copy, and the app core holds that it heard both before the copy's result. A history
//! keeps each report as a message the runtime received, and a replay of it hears each once: the
//! world's `execute` runs again there, and what it reports goes nowhere.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;
const io = std.testing.io;
const Scheduled = uim.sim.Scheduled;

pub const State = struct {};

/// How far a copy is: `from` is 1 for a report of the world's, and 0 for one the session makes up
/// as the shell (`candidates`).
pub const Copied = struct { from: u8 };

/// A copy that ended: how many reports the world made of it.
pub const Done = struct { reports: u8 };

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .global = &.{.{ .name = .quit, .do = .quit }},
    .errors = &.{.{ .name = .any, .do = .stay }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .global = true, .actions = &.{.{ .name = .copy, .do = .to(.@"Op.Copy") }} },
    },
    .operations = &.{.{ .name = .@"Op.Copy", .then = .stay, .effects = &.{.Copy} }},
    .effects = &.{.{ .name = .Copy, .result = Done, .progress = Copied }},
};

pub const M = uim.Compiled(machine);
const S = uim.sim.Simulation(M);
const Rt = S.Rt;

/// The app core, and the world.
const Core = struct {
    gpa: Allocator,
    runtime: *Rt,
    world: S.World,
    /// Where the world's check adds the reports of the world's the app core heard, as the session
    /// ends.
    total: ?*u64,
    /// The app core: the reports of the world's it heard, and of the call it heard the last for.
    heard: u64 = 0,
    heard_of: u64 = 0,
    heard_last: u8 = 0,
    /// The app core: a copy whose result came before the reports the world made of it.
    early: ?u64 = null,
    /// The world: the reports it made.
    reported: u64 = 0,

    pub fn destroy(c: *Core) void {
        if (c.total) |total| total.* += c.heard;
        c.runtime.destroy();
        c.gpa.destroy(c);
    }

    // ---- the app core ----

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const l = last orelse return .{ .Copy = {} };
        switch (l.Copy) {
            .failure => |err| return .{ .fail = err },
            .result => |done| {
                const heard = if (c.heard_of == call.id) c.heard_last else 0;
                if (heard != done.reports and c.early == null) c.early = call.id;
                return .done;
            },
        }
    }

    pub fn onProgress(c: *Core, comptime op: M.Operation, call: Rt.Call(op), data: M.StepProgress(op)) void {
        if (data.Copy.from != 1) return;
        c.heard += 1;
        if (c.heard_of != call.id) c.heard_last = 0;
        c.heard_of = call.id;
        c.heard_last += 1;
    }

    // ---- the world ----

    /// A copy reports twice how far it is, and ends.
    pub fn execute(c: *Core, _: Allocator, comptime effect: M.Effect, job: *S.Job) !M.ResultOf(effect) {
        for (0..2) |_| {
            c.reported += 1;
            job.progress(.{ .Copy = .{ .from = 1 } });
        }
        return .{ .reports = 2 };
    }

    /// The reports the session makes up as the shell are told apart from the world's.
    pub fn candidates(
        _: *Core,
        _: Allocator,
        place: S.Place,
        field: []const u8,
        _: ?*const Rt.OpenWindow,
    ) !?uim.sim.Candidates {
        if (place == .progress and std.mem.eql(u8, field, "from")) return .{ .int = &.{0} };
        return null;
    }

    pub fn check(c: *Core, sim: *const S.Simulator, _: *const Rt.Shown, problems: *uim.sim.Problems) !void {
        if (c.early) |id| try problems.add("the result of #{d} came before the world's reports of it", .{id});
        if (sim.quiet() and c.heard != c.reported)
            try problems.add("the app core heard {d} reports, and the world made {d}", .{ c.heard, c.reported });
    }

    const Make = struct {
        total: ?*u64 = null,

        pub fn make(mk: *const Make, a: Allocator) !*Core {
            const c = try a.create(Core);
            c.* = .{ .gpa = a, .runtime = undefined, .world = .of(c), .total = mk.total };
            c.runtime = Rt.create(a, .of(c));
            return c;
        }
    };
};

test "the world's reports of progress reach the app core before the outcome, from an executor and the shell" {
    // An executor of the host's runs every effect, the session plays the shell for every one, and
    // for one in two.
    for ([_]f64{ 0, 1, 0.5 }) |shell_chance| {
        var total: u64 = 0;
        const counting: Core.Make = .{ .total = &total };
        for (0..16) |seed| if (try S.simulateHostedWith(gpa, io, &counting, seed, 120, .{
            .shell_chance = shell_chance,
        })) |v| {
            defer v.deinit();
            std.debug.print("{f}\n", .{v});
            return error.TestUnexpectedViolation;
        };
        try expect(total > 16 * 2);
    }
}

test "a history keeps the world's reports as messages, and a replay hears each once" {
    if (!Scheduled.supported) return error.SkipZigTest;
    const fine: Core.Make = .{};
    var replayed: usize = 0;
    for (0..12) |seed| {
        const course = try S.courseScheduled(gpa, &fine, seed, 120);
        defer course.deinit();
        if (course.problem) |problem| {
            std.debug.print("seed {d}: {s}\n", .{ seed, problem });
            return error.TestUnexpectedViolation;
        }
        // Two reports of the world's for each copy the world's `execute` ran.
        var executed: usize = 0;
        var reports: usize = 0;
        for (course.history) |entry| switch (entry) {
            .execute => executed += 1,
            .message => |m| if (m.input == .progress) {
                reports += @intFromBool(m.input.progress.data.Copy.from == 1);
            },
            else => {},
        };
        try expectEqual(executed * 2, reports);
        if (executed == 0) continue;
        replayed += 1;
        // Replayed, the app core hears the reports the history holds, and the world's `execute`,
        // run again, reports nothing more: the check holds the two to each other.
        if (try S.replayHosted(gpa, &fine, course.history)) |v| {
            defer v.deinit();
            std.debug.print("{f}\n", .{v});
            return error.TestUnexpectedViolation;
        }
    }
    try expect(replayed > 6);
}
