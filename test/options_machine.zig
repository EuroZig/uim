//! A machine that imports a module of the build's options beside `uim`, for
//! options_test.zig: its text of the version is the option's.

const uim = @import("uim");
const options = @import("machine_options");

/// The one language the app speaks.
pub const Language = enum { english };

/// What the app says, on every platform.
pub const Texts = struct {
    version: []const u8,

    pub fn of(language: Language) Texts {
        return switch (language) {
            .english => .{ .version = "Version " ++ options.version },
        };
    }
};

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .languages = Language,
    .texts = Texts,
    .state = struct {},
    .views = &.{
        .{ .name = .Home, .kind = .main, .actions = &.{} },
    },
};

pub const M = uim.Compiled(machine);
