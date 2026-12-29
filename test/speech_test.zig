//! The header of a machine whose words vary by the platform beside the language: each word takes
//! the language and the platform, in the order of the speech, and gives what the machine's word
//! gives in that speech, made into a table for each speech when the header is written.

const std = @import("std");
const uim = @import("uim");
const h = @import("speech_h");
const machine = @import("speech_machine");

const Speech = machine.Speech;

/// The C values of a speech.
fn c(speech: Speech) struct { c_uint, c_uint } {
    return .{ @backingInt(speech.language), @backingInt(speech.platform) };
}

test "each word of the header takes the language and the platform, and gives the word of that speech" {
    inline for (comptime uim.check.speeches(Speech), 0..) |speech, i| {
        const language, const platform = c(speech);
        try std.testing.expectEqual(@as(c_int, i), h.sp_speech(language, platform));
        const texts = machine.Texts.of(speech);
        try std.testing.expectEqualStrings(texts.open, std.mem.span(h.sp_text(language, platform, h.SP_TEXT_open)));
        try std.testing.expectEqualStrings(texts.quit, std.mem.span(h.sp_text(language, platform, h.SP_TEXT_quit)));
        try std.testing.expectEqualStrings(
            machine.Turn.text(.previous, speech),
            std.mem.span(h.sp_Turn_text(language, platform, h.SP_Turn_previous)),
        );
        try std.testing.expectEqualStrings(
            machine.M.labelOf(.Find, .query, speech).?,
            std.mem.span(h.sp_Find_label(language, platform, h.SP_Find_query)),
        );
        try std.testing.expectEqualStrings(
            machine.FindFields.placeholder(.query, speech),
            std.mem.span(h.sp_Find_placeholder(language, platform, h.SP_Find_query)),
        );
        try std.testing.expectEqualStrings(
            machine.Failures.failed(.loop, speech),
            std.mem.span(h.sp_failed_text(language, platform, h.SP_FAILED_LOOP)),
        );
        try std.testing.expectEqualStrings(
            machine.Failures.created(.memory, speech),
            std.mem.span(h.sp_create_failure_text(language, platform, h.SP_CREATE_FAILURE_MEMORY)),
        );
    }
    // The words differ by the platform in one language.
    try std.testing.expectEqualStrings(
        "Swipe left",
        std.mem.span(h.sp_Turn_text(h.SP_Language_english, h.SP_Platform_phone, h.SP_Turn_next)),
    );
    try std.testing.expectEqualStrings(
        "N\u{e4}chste Seite",
        std.mem.span(h.sp_Turn_text(h.SP_Language_german, h.SP_Platform_desktop, h.SP_Turn_next)),
    );
}

test "a value of the speech that is no case gives no word" {
    try std.testing.expectEqual(-1, h.sp_speech(h.SP_Language_english, 7));
    try std.testing.expectEqual(-1, h.sp_speech(7, h.SP_Platform_phone));
    try std.testing.expectEqual(null, h.sp_text(h.SP_Language_german, 7, h.SP_TEXT_open));
    try std.testing.expectEqual(null, h.sp_text(7, h.SP_Platform_desktop, h.SP_TEXT_open));
    try std.testing.expectEqual(null, h.sp_text(h.SP_Language_german, h.SP_Platform_desktop, 9));
    try std.testing.expectEqual(null, h.sp_Turn_text(h.SP_Language_german, 7, h.SP_Turn_next));
    try std.testing.expectEqual(null, h.sp_Find_label(7, h.SP_Platform_phone, h.SP_Find_query));
    try std.testing.expectEqual(null, h.sp_failed_text(h.SP_Language_english, 7, h.SP_FAILED_LOOP));
}
