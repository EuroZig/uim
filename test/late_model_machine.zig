//! A machine whose view models are made of the compiled machine, in a file of their own that
//! imports no machine (late_model_models.zig): one holds an action, one a list of rows that each
//! hold one, and one a payload.

const uim = @import("uim");
const models = @import("late_model_models.zig");

/// What a pick sends: the name of what is picked.
pub const Pick = struct { name: []const u8 };

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = struct {},
    .views = &.{
        .{ .name = .Home, .kind = .main, .view_model_of = models.Home, .actions = &.{
            .{ .name = .commands, .do = .to(.Commands) },
            .{ .name = .pick, .do = .to(.@"Op.Pick"), .payload = Pick },
        } },
        .{ .name = .Commands, .kind = .dialog, .view_model_of = models.Commands, .actions = &.{
            .{ .name = .close, .do = .back },
        } },
        .{ .name = .Picked, .kind = .dialog, .view_model_of = models.Picked, .actions = &.{
            .{ .name = .close, .do = .back },
        } },
    },
    .operations = &.{.{ .name = .@"Op.Pick", .then = .to(.Picked), .params = Pick }},
};

pub const M = uim.Compiled(machine);
