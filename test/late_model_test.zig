//! A view's model made of the compiled machine (ui-machine-format.md, sections 1 and 3):
//! `view_model_of` is called with the machine `Compiled` builds, so its file names the machine's
//! `Action` and `Payload` and imports no machine (late_model_machine.zig). The model is built,
//! shown and written for the C ABI as one `view_model` names is, and an action in it crosses as
//! its id.

const std = @import("std");
const Allocator = std.mem.Allocator;
const uim = @import("uim");
const lm = @import("late_model_machine.zig");
const models = @import("late_model_models.zig");
const must = uim.must;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const gpa = std.testing.allocator;

const M = lm.M;
const Rt = uim.Runtime(M);
const One = @import("one_window.zig").OneWindow(M);
const shown = @import("queries.zig").shown;

/// The rows the list of commands shows, each with the action it sends.
const rows = [_]models.Row(M){
    .{ .label = "Commands", .action = .commands },
    .{ .label = "Close", .action = .close },
};

/// The app core: the main view offers the list of commands first, and the view of the last pick
/// shows its payload.
const Core = struct {
    gpa: Allocator,
    runtime: *Rt,
    last: M.Payload = .none,

    fn create(a: Allocator) *Core {
        const c = must(a.create(Core));
        c.* = .{ .gpa = a, .runtime = undefined };
        c.runtime = Rt.create(a, .of(c));
        return c;
    }

    fn one(c: *Core) One {
        return .of(c.runtime);
    }

    /// Frees the name of the last pick, which the core owns.
    fn dropLast(c: *Core) void {
        switch (c.last) {
            .none => {},
            .Pick => |pick| c.gpa.free(pick.name),
        }
    }

    fn destroy(c: *Core) void {
        c.dropLast();
        c.runtime.destroy();
        c.gpa.destroy(c);
    }

    pub fn state(_: *const Core, _: Allocator, _: []const Rt.Running) M.State {
        return .{};
    }

    /// Keeps the payload of the pick, which the view of the last pick shows.
    pub fn step(c: *Core, _: Allocator, comptime op: M.Operation, call: Rt.StepCall(op), _: ?M.Last(op)) M.Next(op) {
        c.dropLast();
        c.last = M.payloadOf(.pick, .{ .name = must(c.gpa.dupe(u8, call.params.name)) });
        return .done;
    }

    pub fn viewModel(
        c: *const Core,
        _: Allocator,
        comptime view: M.View,
        _: M.WindowRef,
        _: M.ViewParamsOf(view),
        _: M.ErrorHeld(view),
        _: []const Rt.Running,
    ) M.ViewModelOf(view) {
        return switch (view) {
            .Home => .{ .first = .commands },
            .Commands => .{ .rows = &rows },
            .Picked => .{ .last = c.last },
        };
    }
};

test "the type view_model_of gives is the view's model, of the compiled machine" {
    try expectEqual(null, M.problem);
    try expect(M.ViewModelOf(.Home) == models.Home(M));
    try expect(M.ViewModelOf(.Commands) == models.Commands(M));
    try expect(M.ViewModelOf(.Picked) == models.Picked(M));
    try expect(@FieldType(M.ViewModelOf(.Home), "first") == M.Action);
    try expect(@FieldType(models.Row(M), "action") == M.Action);
    try expect(@FieldType(M.ViewModelOf(.Picked), "last") == M.Payload);
    try expect(M.view_models[0] == models.Home(M));
}

test "a shown view holds the model view_model_of gives, with its actions" {
    const c = Core.create(gpa);
    defer c.destroy();
    const home = try shown(c.one().start());
    const model = home.stack[0].modelOf(.Home).?;
    try expectEqual(M.Action.commands, model.first);
    const commands = try shown(c.one().send(.commands, {}, null));
    const list = commands.stack[1].modelOf(.Commands).?;
    try expectEqual(2, list.rows.len);
    try expectEqual(M.Action.close, list.rows[1].action);
    _ = try shown(c.one().send(.close, {}, null));
    const picked = try shown(c.one().send(.pick, .{ .name = "a" }, null));
    const last = picked.stack[1].modelOf(.Picked).?.last;
    try expectEqualStrings("a", last.Pick.name);
}

test "the header declares an action of a model as the action's id, and no type of the actions" {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try uim.header.write(M, "lm", &out.writer);
    const h = out.written();
    try expect(std.mem.indexOf(u8, h, "lm_action_id first;") != null);
    try expect(std.mem.indexOf(u8, h, "lm_action_id action;") != null);
    try expect(std.mem.indexOf(u8, h, "lm_Action") == null);
}

test "an action of a model crosses the C ABI as its id" {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const home = try uim.cabi.write(arena.allocator(), M.ViewModelOf(.Home){ .first = .close });
    try expectEqual(u32, @TypeOf(home.first));
    try expectEqual(@backingInt(M.Action.close), home.first);
    const list = try uim.cabi.write(arena.allocator(), M.ViewModelOf(.Commands){ .rows = &rows });
    try expectEqual(2, list.rows_len);
    const Held = uim.cabi.Held(models.Row(M));
    const held: [*]const Held = @ptrCast(@alignCast(list.rows.?));
    try expectEqualStrings("Close", std.mem.span(held[1].label.?));
    try expectEqual(@backingInt(M.Action.close), held[1].action);
}
