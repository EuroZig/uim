//! The view models of late_model_machine.zig, which hold the compiled machine's `Action` and
//! `Payload`: its views name these functions as their `view_model_of`, and this file imports no
//! machine.

/// The model of the main view, for the compiled machine `M`: the action it offers first.
pub fn Home(comptime M: type) type {
    return struct {
        first: M.Action,
    };
}

/// The model of the list of commands, for the compiled machine `M`: a row for each command.
pub fn Commands(comptime M: type) type {
    return struct {
        rows: []const Row(M) = &.{},
    };
}

/// A command of the list, for the compiled machine `M`: its label and the action it sends.
pub fn Row(comptime M: type) type {
    return struct {
        label: []const u8,
        action: M.Action,
    };
}

/// The model of the view that shows what was picked last, for the compiled machine `M`: the
/// payload of the last pick, `none` before the first.
pub fn Picked(comptime M: type) type {
    return struct {
        last: M.Payload = .none,
    };
}
