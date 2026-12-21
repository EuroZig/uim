//! Refused by the header: a word of a form's field called `hint`, whose function would have the C
//! name of the function that reads the hint of a field.

const std = @import("std");
const uim = @import("uim");

const Language = enum { english };

const Note = struct {
    title: ?[]const u8 = null,

    pub fn hint(_: std.meta.FieldEnum(Note), _: Language) []const u8 {
        return "A title";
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
    var buffer: [64]u8 = undefined;
    var discarding: std.Io.Writer.Discarding = .init(&buffer);
    try uim.header.write(uim.Compiled(machine), "t", &discarding.writer);
}
