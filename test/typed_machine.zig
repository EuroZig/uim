//! A machine whose types cross the C ABI, for typed_test.zig: every kind of
//! field, ints of several widths, a list of structs, types that hold
//! themselves, an enum with a text, a tagged union as a field, as the items of
//! a list and as a whole value, the machine's texts and every word in two
//! languages, a form with a label per field and a secret field, progress as a
//! struct that two effects report and as an enum, a view model type that three
//! views have and one that a fourth has, two sources of the shell's, one that
//! posts and one that starts a task, and two conditions that name their
//! reasons, whose ids follow one another.

const std = @import("std");
const uim = @import("uim");

pub const State = struct {
    lock: Lock = .open,
};

/// What keeps `count` and `copy` from being offered.
pub const Lock = enum { open, locked, empty };

/// Why `count` is not offered; and `copy`, whose reasons give the ids after them.
pub const CountWithheld = enum { locked, empty };
pub const CopyWithheld = enum { locked };

pub const conditions = struct {
    pub fn canCount(lock: Lock) uim.Holds(CountWithheld) {
        return switch (lock) {
            .open => .yes,
            .locked => .{ .no = .locked },
            .empty => .{ .no = .empty },
        };
    }

    pub fn canCopy(lock: Lock) uim.Holds(CopyWithheld) {
        return if (lock == .locked) .{ .no = .locked } else .yes;
    }
};

pub const Path = struct {
    path: []const u8,
};

pub const Item = struct {
    name: []const u8,
    tags: []const []const u8,
    size: ?u32 = null,
};

pub const Pick = struct {
    count: i64,
    ratio: ?f64 = null,
    flag: ?bool = null,
    mode: ?Speed = null,
    note: ?[]const u8 = null,
    items: ?[]const Item = null,
    where: ?Where = null,
    sizes: ?[]const i16 = null,
    modes: ?[]const Letter = null,
    shape: ?Shape = null,
    shapes: ?[]const Shape = null,
};

/// One of several things, each with its own data: nothing, a string, a
/// number, an enum, a struct, and itself, through a pointer and through a
/// struct.
pub const Shape = union(enum) {
    none,
    label: []const u8,
    count: i64,
    speed: Speed,
    at: Where,
    inverse: *const Shape,
    group: Group,

    pub fn text(tag: std.meta.Tag(Shape), language: Language) []const u8 {
        return switch (language) {
            .english => switch (tag) {
                .none => "Nothing",
                .label => "A label",
                .count => "A number",
                .speed => "A speed",
                .at => "A place",
                .inverse => "The inverse",
                .group => "A group",
            },
            .german => switch (tag) {
                .none => "Nichts",
                .label => "Eine Beschriftung",
                .count => "Eine Zahl",
                .speed => "Ein Tempo",
                .at => "Ein Ort",
                .inverse => "Das Gegenteil",
                .group => "Eine Gruppe",
            },
        };
    }

    /// A second word of each case, which takes the tag as `text` does.
    pub fn plural(tag: std.meta.Tag(Shape), language: Language) []const u8 {
        return switch (language) {
            .english => switch (tag) {
                .none => "Nothings",
                .label => "Labels",
                .count => "Numbers",
                .speed => "Speeds",
                .at => "Places",
                .inverse => "Inverses",
                .group => "Groups",
            },
            .german => switch (tag) {
                .none => "Nichtse",
                .label => "Beschriftungen",
                .count => "Zahlen",
                .speed => "Tempi",
                .at => "Orte",
                .inverse => "Gegenteile",
                .group => "Gruppen",
            },
        };
    }
};

pub const Group = struct {
    shapes: []const Shape,
};

pub const Speed = enum {
    /// The fastest: a case's doc comment, which the header writes above its constant.
    fast,
    slow,
    very_slow,

    pub fn text(value: Speed, language: Language) []const u8 {
        return switch (language) {
            .english => switch (value) {
                .fast => "Fast",
                .slow => "Slow",
                .very_slow => "Very slow\u{2026}",
            },
            .german => switch (value) {
                .fast => "Schnell",
                .slow => "Langsam",
                .very_slow => "Sehr langsam\u{2026}",
            },
        };
    }

    /// A second word of each case: the header has `t_Speed_help` beside `t_Speed_text`.
    pub fn help(value: Speed, language: Language) []const u8 {
        return switch (language) {
            .english => switch (value) {
                .fast => "Goes fast",
                .slow => "Goes slow",
                .very_slow => "Hardly goes",
            },
            .german => switch (value) {
                .fast => "Geht schnell",
                .slow => "Geht langsam",
                .very_slow => "Geht kaum",
            },
        };
    }

    /// No word: it takes more than the case, so the header has no `t_Speed_times`.
    pub fn times(value: Speed, n: u32) []const u8 {
        _ = n;
        return @tagName(value);
    }

    /// No word: it returns no string.
    pub fn rank(value: Speed) u8 {
        return @backingInt(value);
    }
};

pub const Where = struct {
    x: i32,
    label: ?[]const u8 = null,
};

pub const Letter = enum { a, b };

/// What a shell creates a core with.
pub const Setup = struct {
    label: []const u8,
    limit: ?u32 = null,
};

pub const Found = struct {
    items: []const Item,
    total: u64,
    mode: ?Pace = null,
};

pub const Pace = enum { fast, slow };

pub const Model = struct {
    last: ?[]const u8 = null,
};

/// The view model of a view of its own: so not every view's model is a Model.
pub const Tally = struct {
    last: ?[]const u8 = null,
    count: u32 = 0,
};

pub const Sure = struct {
    sure: bool,
};

pub const Loose = struct {
    value: []const u8,
    labels: ?[]const Label = null,
};

pub const Tree = struct {
    children: ?[]const Tree = null,
};

pub const RenameFields = struct {
    name: ?[]const u8 = null,
    keep: ?bool = null,
    /// A secret field: the header has it as the library's `t_Secret`.
    password: ?uim.Secret = null,

    pub fn label(field: std.meta.FieldEnum(RenameFields), language: Language) []const u8 {
        return switch (language) {
            .english => switch (field) {
                .name => "New name",
                .keep => "Keep the old one \u{2026}",
                .password => "Password",
            },
            .german => switch (field) {
                .name => "Neuer Name",
                .keep => "Den alten behalten \u{2026}",
                .password => "Passwort",
            },
        };
    }

    /// A second word of each field, which the header has as `t_Rename_placeholder`.
    pub fn placeholder(field: std.meta.FieldEnum(RenameFields), language: Language) []const u8 {
        return switch (language) {
            .english => switch (field) {
                .name => "A name of letters",
                .keep => "",
                .password => "At least 8 characters",
            },
            .german => switch (field) {
                .name => "Ein Name aus Buchstaben",
                .keep => "",
                .password => "Mindestens 8 Zeichen",
            },
        };
    }

    /// No word: it takes more than the field.
    pub fn repeated(field: std.meta.FieldEnum(RenameFields), n: u32) []const u8 {
        _ = n;
        return @tagName(field);
    }

    /// No word: it returns no string.
    pub fn rank(field: std.meta.FieldEnum(RenameFields)) u8 {
        return @backingInt(field);
    }
};

pub const Chain = struct {
    name: []const u8,
    next: ?*const Chain = null,
};

pub const Oddity = enum { odd, odder };

/// How far an effect has come: what it reports progress with.
pub const Gauge = struct {
    /// How many are done: a comment that holds */, /* and ??= in the source,
    ///
    /// and an empty line, which the header writes so that the comment ends where it should.
    done: u32,
    phase: ?[]const u8 = null,
};

/// A label: a key and its value.
pub const Label = struct { key: []const u8, value: []const u8 };

/// The languages the app speaks, which no value that crosses holds.
pub const Language = enum { english, german };

/// What the app says, on every platform, in each language.
pub const Texts = struct {
    /// What picks: a text's doc comment, which the header writes above its id.
    pick: []const u8,
    /// Every byte C escapes: a quote, a backslash, a question mark (which
    /// could begin a trigraph), a newline, a tab and UTF-8.
    tricky: []const u8,
    empty: []const u8,

    pub fn of(language: Language) Texts {
        return switch (language) {
            .english => .{ .pick = "Pick", .tricky = "\"Say \\what\"??=\n\tnext \u{2026} \u{1F600}", .empty = "" },
            .german => .{ .pick = "W\u{e4}hlen", .tricky = "\u{201E}Sag \\was\u{201C}??=", .empty = "" },
        };
    }
};

/// Why the core could not be made, and why the session failed, in each language.
pub const Failures = struct {
    pub fn created(kind: uim.abi.CreateFailureKind, language: Language) []const u8 {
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

    pub fn failed(reason: uim.runtime.Failed.Reason, language: Language) []const u8 {
        const loop = reason == .loop;
        return switch (language) {
            .english => if (loop) "The app went round in circles." else "Something went wrong inside the app.",
            .german => if (loop) "Die App drehte sich im Kreis." else "In der App ist ein Fehler aufgetreten.",
        };
    }
};

pub const machine: uim.Machine = .{
    .start = .to(.Home),
    .languages = Language,
    .core_failures = Failures,
    .texts = Texts,
    .state = State,
    .conditions = &.{
        .{ .name = .canCount, .reads = &.{.state(.lock)}, .why = CountWithheld },
        .{ .name = .canCopy, .reads = &.{.state(.lock)}, .why = CopyWithheld },
    },
    .holds = conditions,
    .other_errors = &.{ .@"Pick.Gone", .@"Pick.Failed" },
    .errors = &.{.{ .name = .any, .do = .to(.Err) }},
    .error_data = &.{ .{ .name = .@"Pick.Conflict", .type = Path }, .{ .name = .@"Pick.Odd", .type = Oddity } },
    .notifications = &.{
        .{ .name = .moved, .type = Path },
        .{ .name = .linked, .type = Chain },
        .{ .name = .drawn, .type = Shape },
        .{ .name = .changed, .type = Path },
    },
    // The shell's: a folder it watches per request, and an interval that starts a task.
    .sources = &.{
        .{ .name = .Watch, .posts = &.{.changed}, .request = Path },
        .{ .name = .Tick, .starts = &.{.Refresh}, .request = uim.Every },
    },
    .tasks = &.{.{ .name = .Refresh, .op = .@"Op.Plain" }},
    .forms = &.{.{ .name = .Rename, .type = RenameFields }},
    .views = &.{
        .{
            .name = .Home,
            .kind = .main,
            .view_model = Model,
            .lists = &.{.{ .name = .items, .type = Item }},
            .actions = &.{
                .{ .name = .open, .do = .to(.Detail), .payload = Path },
                .{ .name = .pick, .do = .to(.@"Op.Pick"), .payload = Pick },
                .{ .name = .loose, .do = .to(.@"Op.Loose"), .payload = Loose },
                .{ .name = .plain, .do = .to(.@"Op.Plain") },
                .{ .name = .run, .do = .to(.@"Op.Run"), .payload = Pick },
                .{ .name = .draw, .do = .to(.@"Op.Draw") },
                .{ .name = .quit, .do = .quit },
                .{ .name = .copy, .do = .to(.@"Op.Copy"), .when = .canCopy },
                .{ .name = .count, .do = .to(.Count), .when = .canCount },
            },
        },
        .{
            .name = .Detail,
            .kind = .dialog,
            .form = .Rename,
            .params = Path,
            .view_model = Model,
            .actions = &.{
                .{ .name = .close, .do = .back },
                .{ .name = .confirm, .do = .back, .payload = Sure },
            },
        },
        .{
            .name = .Err,
            .kind = .dialog,
            .view_model = Model,
            .actions = &.{
                .{ .name = .close, .do = .back },
            },
        },
        .{
            .name = .Count,
            .kind = .popover,
            .view_model = Tally,
            .actions = &.{
                .{ .name = .close, .do = .back },
            },
        },
    },
    .subject = Path,
    .settings = Setup,
    // Each operation asks for the effects it lists in their order, with its own request where the
    // effect takes one: Op.Loose takes two steps.
    .operations = &.{
        .{ .name = .@"Op.Pick", .then = .stay, .request = Pick, .subject = true, .effects = &.{.@"Fs.Pick"} },
        .{ .name = .@"Op.Loose", .then = .stay, .request = Loose, .effects = &.{ .@"Fs.Plain", .@"Fs.Loose" } },
        .{ .name = .@"Op.Plain", .then = .stay, .effects = &.{.@"Fs.Plain"} },
        .{ .name = .@"Op.Run", .then = .stay, .request = Pick, .effects = &.{.@"Fs.Run"} },
        .{ .name = .@"Op.Draw", .then = .stay, .effects = &.{.@"Fs.Draw"} },
        .{ .name = .@"Op.Copy", .then = .stay, .cancellable = true, .effects = &.{.@"Fs.Copy"} },
    },
    .effects = &.{
        .{ .name = .@"Fs.Pick", .request = Pick, .result = Found, .progress = Speed },
        .{ .name = .@"Fs.Loose", .request = Loose, .result = Tree },
        .{ .name = .@"Fs.Plain" },
        .{ .name = .@"Fs.Run", .request = Pick, .result = Pick, .progress = Gauge },
        .{ .name = .@"Fs.Draw", .result = Shape },
        // A second effect that reports Gauge, so one progress type has two effects.
        .{ .name = .@"Fs.Copy", .progress = Gauge },
    },
};

pub const M = uim.Compiled(machine);
