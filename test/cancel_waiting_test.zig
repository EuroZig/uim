//! A `.cancelOf` that ends the call in the slot inside its own message. `Op.Load`, concurrent,
//! writes through the turn `Disk`, and `Op.Sync`, detached and cancellable, too; every error
//! routes to the dialog `Failed`. `Home`'s `stop` cancels the sync and goes on to the popover `Tip`.
//!
//! - While a load holds the turn, the sync's step waits for it, so `stop` ends that step
//!   `Cancelled` at once: `Failed` opens, then `Tip` over it, a stack of three views in one message.
//!   Sent one message after the other, the dialog closes the popover.
//! - `uim.stacks` lists that stack and refuses the machine where its `max_depth` is 2, as the
//!   runtime fails it there.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;

pub const State = struct {};

/// The machine, with the bound `depth`.
fn machineOf(comptime depth: usize) uim.Machine {
    const close: uim.def.Action = .{ .name = .close, .do = .back };
    return .{
        .start = .to(.Home),
        .state = State,
        .max_depth = depth,
        .turns = &.{.Disk},
        .views = &.{
            .{ .name = .Home, .kind = .main, .actions = &.{
                .{ .name = .load, .do = .to(.@"Op.Load") },
                .{ .name = .sync, .do = .to(.@"Op.Sync") },
                .{ .name = .stop, .do = .cancelOf(.@"Op.Sync", .to(.Tip)) },
            } },
            .{ .name = .Tip, .kind = .popover, .actions = &.{close} },
            .{ .name = .Failed, .kind = .dialog, .actions = &.{close} },
        },
        .operations = &.{
            .{ .name = .@"Op.Load", .mode = .concurrent, .then = .stay, .effects = &.{.Write} },
            .{ .name = .@"Op.Sync", .mode = .detached, .then = .stay, .cancellable = true, .effects = &.{.Write} },
        },
        .effects = &.{.{ .name = .Write, .turn = .Disk }},
        .errors = &.{.{ .name = .any, .do = .to(.Failed) }},
    };
}

test "the stacks list what the end of a call a .cancelOf cancels and its target open in one message" {
    try expectEqualStrings(
        "a window of main can hold a stack of 3 views, and the machine's max_depth is 2: Home, Failed, Tip",
        uim.stacks.problem(uim.Compiled(machineOf(2))) orelse "no problem",
    );
    const M = uim.Compiled(machineOf(3));
    try expectEqual(null, uim.stacks.problem(M));
    var names: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&names);
    for (uim.stacks.listing(M, .{}).deepest(0), 0..) |view, i| {
        try w.print("{s}{s}", .{ if (i == 0) "" else ", ", M.machine.views[view].name });
    }
    try expectEqualStrings("Home, Failed, Tip", w.buffered());
}

const Bounded = uim.Compiled(machineOf(2));
const Rt = uim.Runtime(Bounded);
const One = @import("one_window.zig").OneWindow(Bounded);

/// Each call asks for its effect once, and fails with what it is told.
const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn step(
        _: *Core,
        _: Allocator,
        comptime op: Bounded.Operation,
        _: Rt.StepCall(op),
        last: ?Bounded.Last(op),
    ) Bounded.Next(op) {
        const l = last orelse return .{ .Write = {} };
        return switch (l) {
            inline else => |ended| switch (ended) {
                .result => .done,
                .failure => |e| .{ .fail = e },
            },
        };
    }
};

test "the runtime ends the waiting call a .cancelOf cancels before its target, and fails the machine there" {
    var core: Core = .{};
    const rt = One.create(gpa, .of(&core));
    defer rt.destroy();
    _ = rt.start();
    // The load holds the turn of `Disk`, so the sync's step waits for it.
    _ = rt.send(.load, {}, null);
    try expectEqual(1, rt.takeStarted().len);
    _ = rt.send(.sync, {}, null);
    try expectEqual(0, rt.takeStarted().len);
    const ev = rt.send(.stop, {}, null);
    try expect(ev == .failed);
    try expectEqual(.internal, ev.failed.reason);
    try expectEqualStrings(
        "a window's stack holds 2 views at most (max_depth), and Tip would be one more: Home, Failed, Tip",
        ev.failed.cause,
    );
}
