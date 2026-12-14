//! Refused: an `.openAs` that takes a param from a field no view, operation or payload declares.

const uim = @import("uim");

const machine: uim.Machine = .{
    .start = .stay,
    .state = struct {},
    .windows = &.{.{ .name = .Shelf, .params = struct { shelf: u8 }, .start = .to(.Home) }},
    .app = &.{.{ .name = .go, .do = .openAs(.Shelf, .{ .shelf = .missing }), .payload = struct { pick: u8 } }},
    .global = &.{.{ .name = .close, .do = .close }},
    .views = &.{.{ .name = .Home, .kind = .main, .global = true }},
};

test {
    _ = uim.Compiled(machine).machine;
}
