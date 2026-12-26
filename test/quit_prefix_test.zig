//! The prefix of a point first reached in a session's own quit (`uim.sim.Prefix`): the place of
//! the session's budget, which the round came to, and from which the session of its turns with
//! the place as its budget quits as the round did, and reaches the point.
//!
//! The machine's one view offers eight actions that flip the light, each by a call of `Op.Flip`,
//! and `quit`, whose quit runs `Op.Save` first (`at_quit`). The save asks for `Write` only while
//! the light is on. A session that quits by a message it chose ends there; one that chose its
//! budget quits by its own message, and a session that sends one message more than it did may
//! flip the light before it quits.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const gpa = std.testing.allocator;
const io = std.testing.io;

pub const State = struct { on: bool };

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .at_quit = .@"Op.Save",
    .views = &.{.{ .name = .Home, .kind = .main, .actions = &.{
        .{ .name = .flip1, .do = .to(.@"Op.Flip") },
        .{ .name = .flip2, .do = .to(.@"Op.Flip") },
        .{ .name = .flip3, .do = .to(.@"Op.Flip") },
        .{ .name = .flip4, .do = .to(.@"Op.Flip") },
        .{ .name = .flip5, .do = .to(.@"Op.Flip") },
        .{ .name = .flip6, .do = .to(.@"Op.Flip") },
        .{ .name = .flip7, .do = .to(.@"Op.Flip") },
        .{ .name = .flip8, .do = .to(.@"Op.Flip") },
        .{ .name = .quit, .do = .quit },
    } }},
    .operations = &.{
        .{ .name = .@"Op.Flip", .then = .stay, .effects = &.{.Toggle} },
        .{ .name = .@"Op.Save", .then = .quit, .effects = &.{.Write} },
    },
    .effects = &.{ .{ .name = .Toggle }, .{ .name = .Write } },
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const S = uim.sim.Simulation(M);
const Rt = S.Rt;
const Made = @import("made.zig").Made;

/// The app core, and the world: a toggle that ends with a result turns the light on or off; the
/// save writes while it is on, and ends at once while it is off.
const Core = struct {
    on: bool = false,

    pub fn state(c: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{ .on = c.on };
    }

    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        switch (op) {
            .@"Op.Flip" => {
                const l = last orelse return .{ .Toggle = {} };
                switch (l.Toggle) {
                    .failure => |err| return .{ .fail = err },
                    .result => {
                        c.on = !c.on;
                        return .done;
                    },
                }
            },
            .@"Op.Save" => {
                const l = last orelse return if (c.on) .{ .Write = {} } else .done;
                return switch (l.Write) {
                    .failure => |err| .{ .fail = err },
                    .result => .done,
                };
            },
        }
    }

    const Make = struct {
        pub fn make(_: *const Make, a: Allocator) !*Made(M, Core) {
            return .create(a, .{});
        }
    };
};

const maker: Core.Make = .{};

test "a point first reached in a session's own quit has the place of its budget as its prefix" {
    if (!uim.sim.Scheduled.supported) return error.SkipZigTest;
    // One round, from nothing: what it reaches has the prefix of a place of its own session. The
    // session prefers an action it did not send yet, so it chooses the quit within a few.
    const budget: S.Budget = .{ .rounds = 1, .messages = 3 };
    var own_quits: usize = 0;
    for (0..16) |seed| {
        const explored = try S.exploreScheduled(gpa, io, &maker, &.{seed}, budget);
        defer explored.deinit();
        if (explored.violation) |v| {
            std.debug.print("seed {d}: {s}\n", .{ seed, v.problem });
            return error.TestUnexpectedViolation;
        }
        for (explored.coverage.reached) |r| {
            const p = r.prefix;
            // The round chose its budget's messages, and came to no place after them.
            if (p.at > budget.messages) {
                std.debug.print("seed {d}: {f} has its prefix at {d}, after the round's last place, {d}\n", .{
                    seed, r.point, p.at, budget.messages,
                });
                return error.TestUnexpectedPlace;
            }
            own_quits += @intFromBool(r.point == .ended and r.point.ended == .@"Op.Save" and p.at == budget.messages);
            // The session of the turns with the place as its budget reaches the point.
            const course = try S.courseTurns(gpa, &maker, p.turns, p.at, .{});
            defer course.deinit();
            if (course.problem) |problem| {
                std.debug.print("seed {d}: {f}, its prefix: {s}\n", .{ seed, r.point, problem });
                return error.TestUnexpectedViolation;
            }
            if (!course.reached.has(r.point)) {
                std.debug.print("seed {d}: {f} is not reached by its prefix, at {d}\n", .{ seed, r.point, p.at });
                return error.TestExpectedPoint;
            }
        }
    }
    // Some rounds chose no quit, and ended by their own.
    try std.testing.expect(own_quits >= 3);
}
