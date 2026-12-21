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

const Failures = struct {
    pub fn created(kind: uim.abi.CreateFailureKind, _: Language) []const u8 {
        return @tagName(kind);
    }
    pub fn failed(reason: uim.runtime.Failed.Reason, _: Language) []const u8 {
        return @tagName(reason);
    }
};

const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = struct {},
    .languages = Language,
    .core_failures = Failures,
    .forms = &.{.{ .name = .Note, .type = Note }},
    .views = &.{.{ .name = .Home, .kind = .main, .form = .Note }},
};

test {
    _ = uim.Compiled(machine).machine;
}
