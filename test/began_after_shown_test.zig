//! The event of a message in which the calls that waited for a subject begin shows each of them
//! as it began. `Op.Hold`, concurrent, writes the subject and holds it; `Op.Quick`, detached,
//! and `Op.Later`, concurrent, wait for it in that order. As the hold ends, the quick call begins
//! and ends at its first step, and its window shows its view again; the later call begins after
//! it and asks for its read, which the event shows, as the runtime holds it after the message.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

pub const State = struct {};

pub const Doc = enum { a };
/// What a call writes: one document.
pub const Folder = struct { doc: Doc };

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = State,
    .subject = Folder,
    .views = &.{
        .{ .name = .Home, .kind = .main, .actions = &.{
            .{ .name = .hold, .do = .to(.@"Op.Hold") },
            .{ .name = .quick, .do = .to(.@"Op.Quick") },
            .{ .name = .later, .do = .to(.@"Op.Later") },
        } },
    },
    .operations = &.{
        .{ .name = .@"Op.Hold", .then = .stay, .mode = .concurrent, .subject = true, .effects = &.{.Write} },
        // It ends at its first step, with no effect.
        .{ .name = .@"Op.Quick", .then = .stay, .mode = .detached, .subject = true, .effects = &.{.Write} },
        .{ .name = .@"Op.Later", .then = .stay, .mode = .concurrent, .subject = true, .effects = &.{.Read} },
    },
    .effects = &.{ .{ .name = .Write }, .{ .name = .Read } },
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const One = @import("one_window.zig").OneWindow(M);
const Rt = One.R;
const shownOf = @import("queries.zig").shown;

const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    pub fn subject(_: *const Core, _: Allocator, comptime _: M.Operation, _: anytype) M.Subject {
        return .{ .doc = .a };
    }

    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (last != null) return .done;
        return switch (op) {
            .@"Op.Hold" => .Write,
            .@"Op.Quick" => .done,
            .@"Op.Later" => .Read,
        };
    }
};

test "a call that begins after another that waited ended in the same message is shown as it began" {
    var core: Core = .{};
    const rt = One.create(gpa, .of(&core));
    defer rt.destroy();
    _ = try shownOf(rt.start());
    _ = try shownOf(rt.send(.hold, {}, null));
    const hold = rt.inner.takeStarted();
    try expectEqual(1, hold.len);
    const id = hold[0].call.id;
    const step = hold[0].step;
    // Both wait for the hold, the quick call first.
    _ = try shownOf(rt.send(.quick, {}, null));
    _ = try shownOf(rt.send(.later, {}, null));
    try expectEqual(0, rt.inner.takeStarted().len);

    const shown = try shownOf(rt.resolve(id, step, .{ .result = .Write }));
    try expectEqual(1, shown.running.len);
    try expectEqual(.@"Op.Later", shown.running[0].op);
    try expectEqual(@as(?M.Effect, .Read), shown.running[0].effect);
    const started = rt.inner.takeStarted();
    try expectEqual(1, started.len);
    try expect(started[0].call.op == .@"Op.Later");
}
