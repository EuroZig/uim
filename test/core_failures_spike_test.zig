//! What a header that words the library's own failures relies on: a type of the project's, beside
//! its machine, declares a word for each case of an enum of the library's, `uim.abi.CreateFailureKind`
//! and `uim.abi.Failed`'s reason, in each language of the machine; a function of the header
//! (`<p>_create_failure_text(language, kind)`, `<p>_failed_text(language, reason)`) is written from
//! it at compile time, as the words of an enum of the machine are, and a type that words a case
//! wrongly, or not at all, is found before the header is written. A Zig that can't do so fails here.

const std = @import("std");
const uim = @import("uim");

const Kind = uim.abi.CreateFailureKind;
const Reason = @FieldType(uim.abi.Failed, "reason");

const Language = enum { english, german };

/// The project's words for why its core could not be made, and why its session stopped.
const CoreFailures = struct {
    pub fn created(kind: Kind, language: Language) []const u8 {
        return switch (language) {
            .english => switch (kind) {
                .settings => "The settings could not be read.",
                .memory => "There is not enough memory to start.",
                .threads => "The work in the background could not start.",
                .project => "The app could not be set up with its settings.",
                .routes => "The app is put together wrongly.",
            },
            .german => switch (kind) {
                .settings => "Die Einstellungen konnten nicht gelesen werden.",
                .memory => "Zum Starten fehlt Arbeitsspeicher.",
                .threads => "Die Arbeit im Hintergrund konnte nicht starten.",
                .project => "Die App konnte mit ihren Einstellungen nicht eingerichtet werden.",
                .routes => "Die App ist falsch zusammengesetzt.",
            },
        };
    }

    pub fn failed(reason: Reason, language: Language) []const u8 {
        _ = reason;
        return switch (language) {
            .english => "Something went wrong inside the app.",
            .german => "In der App ist ein Fehler aufgetreten.",
        };
    }
};

/// Words that take the case alone, which a word may not.
const NoLanguage = struct {
    pub fn created(kind: Kind) []const u8 {
        return @tagName(kind);
    }
    pub fn failed(reason: Reason, language: Language) []const u8 {
        _ = language;
        return @tagName(reason);
    }
};

/// Words that miss one of the two.
const OneOnly = struct {
    pub fn created(kind: Kind, language: Language) []const u8 {
        _ = language;
        return @tagName(kind);
    }
};

/// The first problem of the words `W` in the languages `L`, or null, as the check of a machine
/// would find it: each of the two is declared, takes the case and the language, and is a text
/// with no zero byte for every case in every language.
fn problem(comptime W: type, comptime L: type) ?[]const u8 {
    inline for (.{ .{ "created", Kind }, .{ "failed", Reason } }) |pair| {
        const name, const E = pair;
        if (!@hasDecl(W, name)) return name ++ " is not declared";
        if (@TypeOf(@field(W, name)) != fn (E, L) []const u8)
            return name ++ " is not `fn (" ++ @typeName(E) ++ ", " ++ @typeName(L) ++ ") []const u8`";
        inline for (@typeInfo(E).@"enum".field_names) |case| inline for (@typeInfo(L).@"enum".field_names) |in| {
            const said = comptime @field(W, name)(@field(E, case), @field(L, in));
            if (said.len == 0 or std.mem.indexOfScalar(u8, said, 0) != null)
                return name ++ " of " ++ case ++ " in " ++ in ++ " is no text";
        };
    }
    return null;
}

/// Writes the C function `<p>_<function>(language, value)` of the word `name` of `W` for the cases of
/// `E`, `NULL` for a value that is no case and for no language, as the header writes an enum's words.
fn writeWord(
    comptime W: type,
    comptime L: type,
    comptime E: type,
    comptime name: []const u8,
    comptime function: []const u8,
    comptime c_enum: []const u8,
    comptime c_case: []const u8,
    w: *std.Io.Writer,
) std.Io.Writer.Error!void {
    try w.writeAll("static inline const char *app_" ++ function ++ "(app_Language language, app_" ++ c_enum ++
        " value) {\n    switch (language) {\n");
    inline for (@typeInfo(L).@"enum".field_names) |in| {
        try w.writeAll("    case APP_Language_" ++ in ++ ":\n        switch (value) {\n");
        inline for (@typeInfo(E).@"enum".field_names) |case| {
            try w.writeAll("        case APP_" ++ c_case ++ "_" ++ comptime upper(case) ++ ": return ");
            try literal(comptime @field(W, name)(@field(E, case), @field(L, in)), w);
            try w.writeAll(";\n");
        }
        try w.writeAll("        default: return NULL;\n        }\n");
    }
    try w.writeAll("    default: return NULL;\n    }\n}\n");
}

fn upper(comptime s: []const u8) []const u8 {
    comptime {
        var out: [s.len]u8 = undefined;
        for (&out, s) |*o, c| o.* = std.ascii.toUpper(c);
        const done = out;
        return &done;
    }
}

/// A C string literal: printable ASCII as it is, `"`, `\` and `?` escaped, any other byte octal.
fn literal(text: []const u8, w: *std.Io.Writer) std.Io.Writer.Error!void {
    try w.writeByte('"');
    for (text) |ch| switch (ch) {
        '"', '\\', '?' => try w.print("\\{c}", .{ch}),
        ' '...'!', '#'...'>', '@'...'[', ']'...'~' => try w.writeByte(ch),
        else => try w.print("\\{o:0>3}", .{ch}),
    };
    try w.writeByte('"');
}

test "a type beside the machine words every case of the library's enums in every language" {
    try std.testing.expectEqual(null, comptime problem(CoreFailures, Language));
    try std.testing.expectEqualStrings(
        "created is not `fn (abi.CreateFailureKind, core_failures_spike_test.Language) []const u8`",
        comptime problem(NoLanguage, Language).?,
    );
    try std.testing.expectEqualStrings("failed is not declared", comptime problem(OneOnly, Language).?);
}

test "the header's function of a word is written from the project's words at compile time" {
    var out: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer out.deinit();
    try writeWord(CoreFailures, Language, Kind, "created", "create_failure_text", "create_failure_kind", //
        "CREATE_FAILURE", &out.writer);
    try writeWord(CoreFailures, Language, Reason, "failed", "failed_text", "failed_reason", "FAILED", &out.writer);
    const c = out.written();
    // Every case of the library's enum, in each language, the German one escaped byte by byte.
    inline for (@typeInfo(Kind).@"enum".field_names) |case| {
        const line = "case APP_CREATE_FAILURE_" ++ comptime upper(case) ++ ":";
        try std.testing.expect(std.mem.indexOf(u8, c, line) != null);
    }
    try std.testing.expect(std.mem.indexOf(u8, c, "case APP_CREATE_FAILURE_SETTINGS: return " ++
        "\"The settings could not be read.\";") != null);
    try std.testing.expect(std.mem.indexOf(u8, c, "case APP_FAILED_NO_ERROR_ROUTE: return " ++
        "\"In der App ist ein Fehler aufgetreten.\";") != null);
    try std.testing.expect(std.mem.indexOf(u8, c, "\"Zum Starten fehlt Arbeitsspeicher.\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, c, "Die App ist falsch zusammengesetzt.") != null);
}
