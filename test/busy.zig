//! An app core for the machine `busy`, which takes every kind of message, and a world for the
//! simulator: what the tests of a log record sessions of.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const machines = @import("sim_machines.zig");
const gpa = std.testing.allocator;
const must = uim.must;

/// An app core for the machine `busy`, which takes every kind of message,
/// and a world for the simulator. The core writes down what each hook was
/// handed in `trail`, so two cores that were handed the same agree on it.
pub const Busy = struct {
    pub const M = machines.busy.M;
    pub const S = uim.sim.Simulation(M);
    pub const Rt = S.Rt;
    pub const Log = uim.MessageLog(M);

    runtime: *Rt,
    world: S.World,
    forms: uim.FormStore(M) = .init(gpa),
    ok: bool = true,
    trail: std.ArrayList(u8) = .empty,
    /// The simulator's session ends without destroying it: the test reads it afterwards, and
    /// frees it (`free`).
    kept: bool = false,

    pub fn create() *Busy {
        const c = must(gpa.create(Busy));
        c.* = .{ .runtime = undefined, .world = .of(c) };
        c.runtime = Rt.create(gpa, .of(c));
        return c;
    }

    pub fn destroy(c: *Busy) void {
        if (!c.kept) c.free();
    }

    pub fn free(c: *Busy) void {
        c.trail.deinit(gpa);
        c.forms.deinit();
        c.runtime.destroy();
        gpa.destroy(c);
    }

    /// Makes the one core of a session, kept past its end in `core`, with `recorder` as its
    /// runtime's, which the session passes what its runtime tells it on to.
    pub const Keep = struct {
        core: *?*Busy,
        recorder: Rt.Recorder,

        pub fn make(k: *const Keep, _: Allocator) !*Busy {
            const c = create();
            c.kept = true;
            c.runtime.recorder = k.recorder;
            k.core.* = c;
            return c;
        }
    };

    fn note(c: *Busy, comptime format: []const u8, args: anytype) void {
        must(c.trail.print(gpa, format ++ ";", args));
    }

    // ---- the app core ----

    pub fn state(c: *const Busy, _: Allocator, _: []const Rt.Running) M.State {
        return .{ .ok = c.ok };
    }

    /// The lines of the machine, and an interval of a second.
    pub fn sources(
        c: *const Busy,
        _: Allocator,
        comptime source: M.Source,
        _: ?M.WindowRef,
    ) M.SourceRequestsOf(source) {
        return switch (source) {
            .Lines => machines.busy.lines(c.ok),
            .Beat => .{ .milliseconds = 1000 },
        };
    }

    pub fn onSourceEnded(
        c: *Busy,
        comptime source: M.Source,
        _: ?M.WindowRef,
        _: M.SourceRequestOf(source),
        err: ?Rt.OpError,
    ) void {
        c.note("{t} ended {s}", .{ source, if (err) |e| @tagName(e.name) else "-" });
    }

    pub fn step(c: *Busy, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), last: ?M.Last(op)) M.Next(op) {
        const effects = comptime uim.compile.tagNames(M.EffectOf(op));
        const l = last orelse {
            if (comptime std.mem.eql(u8, @tagName(op), "Op.Pick")) c.note("pick {s}", .{call.action.pick.path});
            if (comptime effects.len != 0) return @unionInit(M.Next(op), effects[0], {});
            if (op == .@"Op.Flip") c.ok = !c.ok;
            return .done;
        };
        if (comptime effects.len == 0) unreachable;
        switch (l) {
            inline else => |ended| switch (ended) {
                .result => {
                    c.note("{t} {d} done", .{ op, call.id });
                    return .done;
                },
                .failure => |err| {
                    c.note("{t} {d} {t}", .{ op, call.id, err.name });
                    return .{ .fail = err };
                },
            },
        }
    }

    pub fn onProgress(c: *Busy, comptime op: M.Operation, call: Rt.Call(op), data: M.StepProgress(op)) void {
        if (comptime std.mem.eql(u8, @tagName(op), "Op.Push")) c.note("push {d} {d}%", .{ call.id, data.Push.percent });
    }

    pub fn edit(c: *Busy, comptime form: M.Form, _: M.WindowRef, fields: M.FieldsOf(form)) void {
        c.note("edit {s}", .{fields.title orelse "-"});
        c.forms.edit(form, fields);
    }

    pub fn onExternal(c: *Busy, comptime kind: M.NotificationKind, _: ?M.WindowRef, _: M.NotificationOf(kind)) void {
        c.note("{t}", .{kind});
    }

    pub fn onOpen(
        c: *Busy,
        comptime view: M.View,
        _: M.WindowRef,
        params: M.ViewParamsOf(view),
        _: M.ErrorHeld(view),
    ) void {
        c.forms.openFor(view, params);
    }

    pub fn onClose(c: *Busy, comptime view: M.View, _: M.WindowRef, _: M.ViewParamsOf(view)) void {
        if (comptime M.formOf(view) != null) c.forms.close(.F);
    }

    pub fn validate(c: *const Busy, _: Allocator, comptime form: M.Form, _: M.WindowRef) Rt.Checked(form) {
        const fields = c.forms.get(form).?;
        const title = fields.title orelse "";
        return .{ .fields = fields, .errors = .{ .title = if (title.len == 0) "Required" else null } };
    }

    // ---- the world ----

    pub fn fail(_: *Busy, _: Allocator, comptime _: M.DataError, _: *const Rt.Request) !?M.DataOf(.@"E.Slow") {
        return .{ .why = "slow", .again = &.{ .why = "still" } };
    }

    pub fn disturb(_: *Busy, _: Allocator, _: std.Random) !S.Disturbed {
        return .{ .notified = .{ .watcher = .{} } };
    }

    /// A run of a line sees its line.
    pub fn post(
        _: *Busy,
        _: Allocator,
        comptime source: M.Source,
        request: M.SourceRequestOf(source),
        _: std.Random,
    ) !?S.Posted {
        return switch (source) {
            .Lines => .{ .notification = .{ .seen = request } },
            .Beat => null,
        };
    }
};
