//! Refused by the header: a field of the speech called `class`, which C++ reserves, so no word of
//! the header could take it as a parameter of its name.

const std = @import("std");
const uim = @import("uim");

const Language = enum { english };
const Size = enum { small, large };
const Speech = struct { language: Language, class: Size };

const Texts = struct {
    open: []const u8,

    pub fn of(_: Speech) Texts {
        return .{ .open = "Open" };
    }
};

const Failures = struct {
    pub fn created(kind: uim.abi.CreateFailureKind, _: Speech) []const u8 {
        return @tagName(kind);
    }
    pub fn failed(reason: uim.runtime.Failed.Reason, _: Speech) []const u8 {
        return @tagName(reason);
    }
};

const machine: uim.Machine = .{
    .start = .to(.Home),
    .state = struct {},
    .languages = Language,
    .speech = Speech,
    .core_failures = Failures,
    .texts = Texts,
    .views = &.{.{ .name = .Home, .kind = .main }},
};

test {
    var buffer: [64]u8 = undefined;
    var discarding: std.Io.Writer.Discarding = .init(&buffer);
    try uim.header.write(uim.Compiled(machine), "t", &discarding.writer);
}
