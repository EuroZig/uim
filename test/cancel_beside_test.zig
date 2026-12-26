//! The tasks a cancel's calls start. `Home`'s `fetch` starts `Op.Fetch`, blocking and
//! cancellable, which works with `Work` and then asks with `Ask`; `save` starts `Op.Save`, which
//! holds the turn of `Disk`, which `Work` waits for too. `Op.Fetch`'s `Cancelled` routes to
//! `Op.Tidy`, whose call starts the task `Sweep`.
//!
//! - A cancel that ends the call at once, while it asks or while its step waits for the turn of
//!   its effect, starts `Sweep` as the same route reached by a resolve does.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const gpa = std.testing.allocator;

pub const State = struct {};
/// The params of the dialog: the question.
pub const Question = struct { text: []const u8 };

pub const machine: uim.Machine = .{
    .start = .open(.Main),
    .state = State,
    .turns = &.{.Disk},
    .windows = &.{.{ .name = .Main, .start = .to(.Home) }},
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .actions = &.{
            .{ .name = .fetch, .do = .to(.@"Op.Fetch") },
            .{ .name = .save, .do = .to(.@"Op.Save") },
        } },
        .{ .name = .Ask, .kind = .dialog, .params = Question, .actions = &.{
            .{ .name = .submit, .do = .answer },
            .{ .name = .refuse, .do = .cancel },
        } },
    },
    .operations = &.{
        .{
            .name = .@"Op.Fetch",
            .then = .stay,
            .cancellable = true,
            .effects = &.{.Work},
            .asks = &.{.Ask},
            .errors = &.{.{ .name = .Cancelled, .do = .to(.@"Op.Tidy") }},
        },
        .{ .name = .@"Op.Save", .then = .stay, .mode = .concurrent, .effects = &.{.@"Disk.Write"} },
        .{ .name = .@"Op.Tidy", .then = .stay, .mode = .concurrent, .effects = &.{.Note}, .starts = &.{.Sweep} },
        .{ .name = .@"Op.Sweep", .then = .stay, .mode = .concurrent, .effects = &.{.Note} },
    },
    .effects = &.{
        .{ .name = .Work, .turn = .Disk },
        .{ .name = .@"Disk.Write", .turn = .Disk },
        .{ .name = .Note },
    },
    .tasks = &.{.{ .name = .Sweep, .op = .@"Op.Sweep" }},
    .errors = &.{.{ .name = .any, .do = .stay }},
};

pub const M = uim.Compiled(machine);
const Rt = uim.Runtime(M);

const Core = struct {
    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) State {
        return .{};
    }

    /// `Op.Fetch` works, then asks, and ends as its question did; the others ask for their one
    /// effect and end as it ended.
    pub fn step(_: *Core, _: Allocator, comptime op: M.Operation, _: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        if (comptime op == .@"Op.Fetch") {
            const l = last orelse return .{ .Work = {} };
            return switch (l) {
                .Work => |how| switch (how) {
                    .result => .{ .ask = .{ .Ask = .{ .text = "Passphrase: " } } },
                    .failure => |e| .{ .fail = e },
                },
                .asked => |how| switch (how) {
                    .result => .done,
                    .failure => |e| .{ .fail = e },
                },
            };
        }
        if (last) |l| switch (l) {
            inline else => |how| return if (how == .failure) .{ .fail = how.failure } else .done,
        };
        return switch (op) {
            .@"Op.Save" => .{ .@"Disk.Write" = {} },
            .@"Op.Tidy", .@"Op.Sweep" => .{ .Note = {} },
            else => unreachable,
        };
    }
};

/// The requests the last message started, by their operation.
fn startedOps(rt: *Rt) []const M.Operation {
    const started = rt.takeStarted();
    const out = rt.scratch.allocator().alloc(M.Operation, started.len) catch unreachable;
    for (out, started) |*o, r| o.* = r.call.op;
    return out;
}

/// Started, with `Op.Fetch` asking with `Ask`. Returns the call of `Op.Fetch`.
fn asking(rt: *Rt) !u64 {
    try expect(rt.start() == .shown);
    const w = rt.windows(rt.scratch.allocator())[0].id;
    try expect(rt.send(w, .fetch, {}, null) == .shown);
    const started = rt.takeStarted();
    try expectEqual(1, started.len);
    const fetch = started[0].call.id;
    try expect(rt.resolve(fetch, started[0].step, .{ .result = .Work }) == .shown);
    try expectEqual(.Ask, rt.askingWith(fetch).?);
    return fetch;
}

/// Started, with `Op.Save` holding the turn of `Disk` and `Op.Fetch`'s step waiting for it.
/// Returns the call of `Op.Fetch`.
fn waiting(rt: *Rt) !u64 {
    try expect(rt.start() == .shown);
    const w = rt.windows(rt.scratch.allocator())[0].id;
    try expect(rt.send(w, .save, {}, null) == .shown);
    try expectEqual(1, rt.takeStarted().len);
    const ev = rt.send(w, .fetch, {}, null).shown;
    try expectEqual(0, rt.takeStarted().len);
    for (ev.running) |r| if (r.op == .@"Op.Fetch") return r.id;
    return error.TestUnexpectedResult;
}

test "a Cancelled a resolve hands the step makes the route's call, whose task starts" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    try expect(rt.start() == .shown);
    const w = rt.windows(rt.scratch.allocator())[0].id;
    try expect(rt.send(w, .fetch, {}, null) == .shown);
    const started = rt.takeStarted();
    try expectEqual(1, started.len);
    try expect(rt.resolve(started[0].call.id, started[0].step, .{
        .failure = .{ .name = .Cancelled, .cause = "stopped" },
    }) == .shown);
    try std.testing.expectEqualSlices(M.Operation, &.{ .@"Op.Tidy", .@"Op.Sweep" }, startedOps(rt));
}

test "a cancel of a call that asks makes the route's call, whose task starts" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const fetch = try asking(rt);
    try expect(rt.cancel(fetch) == .shown);
    try std.testing.expectEqualSlices(M.Operation, &.{ .@"Op.Tidy", .@"Op.Sweep" }, startedOps(rt));
}

test "a cancel of a step that waits for its turn makes the route's call, whose task starts" {
    var core: Core = .{};
    const rt = Rt.create(gpa, .of(&core));
    defer rt.destroy();
    const fetch = try waiting(rt);
    try expect(rt.cancel(fetch) == .shown);
    try std.testing.expectEqualSlices(M.Operation, &.{ .@"Op.Tidy", .@"Op.Sweep" }, startedOps(rt));
}
