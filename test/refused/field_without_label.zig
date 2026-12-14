//! Refused by the checks: a form whose fields type declares labels, with one field it doesn't label
//! in one of its languages.

const std = @import("std");
const uim = @import("uim");

const Language = enum { english, german };

const Note = struct {
    title: ?[]const u8 = null,
    body: ?[]const u8 = null,

    pub fn label(field: std.meta.FieldEnum(Note), language: Language) []const u8 {
        return switch (language) {
            .english => if (field == .title) "Title" else "Body",
            .german => if (field == .title) "Titel" else "",
        };
    }
};

const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = struct {},
    .languages = Language,
    .forms = &.{.{ .name = .Note, .type = Note }},
    .views = &.{.{ .name = .Home, .kind = .main, .form = .Note }},
};

test {
    _ = uim.Compiled(machine).machine;
}
