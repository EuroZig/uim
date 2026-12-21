//! Refused by the header: a word of a union called `tag`, whose function would have the C name of
//! the union's enum of cases.

const std = @import("std");
const uim = @import("uim");

const Language = enum { english };

const Shape = union(enum) {
    none,
    label: []const u8,

    pub fn tag(case: std.meta.Tag(Shape), _: Language) []const u8 {
        return @tagName(case);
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
    .views = &.{.{
        .name = .Home,
        .kind = .main,
        .actions = &.{.{ .name = .draw, .do = .back, .payload = Shape }},
    }},
};

test {
    var buffer: [64]u8 = undefined;
    var discarding: std.Io.Writer.Discarding = .init(&buffer);
    try uim.header.write(uim.Compiled(machine), "t", &discarding.writer);
}
