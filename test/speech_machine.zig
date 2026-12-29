//! A machine whose words vary by the platform beside the language, for speech_test.zig and the
//! shells of test/header/speech.c and speech.cpp: its speech is a struct of both, and its texts,
//! the words of an enum and of a form's fields and the core's failures each take it.

const std = @import("std");
const uim = @import("uim");

pub const Language = enum { english, german };

/// What the app runs on, which some of its words name.
pub const Platform = enum { desktop, phone };

/// What a word is said in.
pub const Speech = struct { language: Language, platform: Platform };

/// What the app says.
pub const Texts = struct {
    open: []const u8,
    quit: []const u8,

    pub fn of(speech: Speech) Texts {
        return switch (speech.language) {
            .english => .{
                .open = if (speech.platform == .phone) "Tap to open" else "Click to open",
                .quit = "Quit",
            },
            .german => .{
                .open = if (speech.platform == .phone) "Zum \u{d6}ffnen tippen" else "Zum \u{d6}ffnen klicken",
                .quit = "Beenden",
            },
        };
    }
};

/// How a page is turned.
pub const Turn = enum {
    next,
    previous,

    pub fn text(turn: Turn, speech: Speech) []const u8 {
        return switch (speech.platform) {
            .desktop => switch (turn) {
                .next => if (speech.language == .german) "N\u{e4}chste Seite" else "Next page",
                .previous => if (speech.language == .german) "Vorige Seite" else "Previous page",
            },
            .phone => switch (turn) {
                .next => if (speech.language == .german) "Nach links wischen" else "Swipe left",
                .previous => if (speech.language == .german) "Nach rechts wischen" else "Swipe right",
            },
        };
    }
};

pub const Model = struct {
    turns: ?[]const Turn = null,
};

pub const FindFields = struct {
    query: ?[]const u8 = null,

    pub fn label(_: std.meta.FieldEnum(FindFields), speech: Speech) []const u8 {
        return if (speech.language == .german) "Suchen" else "Find";
    }
    pub fn placeholder(_: std.meta.FieldEnum(FindFields), speech: Speech) []const u8 {
        return switch (speech.platform) {
            .desktop => if (speech.language == .german) "Text eingeben" else "Type a text",
            .phone => if (speech.language == .german) "Text antippen" else "Tap for a text",
        };
    }
};

/// Why the app can't start, and why it stopped.
pub const Failures = struct {
    pub fn created(_: uim.abi.CreateFailureKind, speech: Speech) []const u8 {
        return if (speech.language == .german) "Die App startet nicht." else "The app can't start.";
    }
    pub fn failed(_: uim.runtime.Failed.Reason, speech: Speech) []const u8 {
        return switch (speech.platform) {
            .desktop => if (speech.language == .german) "Die App reagiert nicht." else "The app stopped working.",
            .phone => if (speech.language == .german) "Die App wurde beendet." else "The app was closed.",
        };
    }
};

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .languages = Language,
    .speech = Speech,
    .core_failures = Failures,
    .texts = Texts,
    .state = struct {},
    .forms = &.{.{ .name = .Find, .type = FindFields }},
    .views = &.{
        .{ .name = .Home, .kind = .main, .view_model = Model, .form = .Find, .actions = &.{} },
    },
};

pub const M = uim.Compiled(machine);
