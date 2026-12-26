//! The library's own layers (docs/architecture.md, section 1): what a
//! machine is written in and compiled into, and the runtime on it, do no
//! IO; the simulator runs the seeds of an exploration on threads, and a session through a host, on
//! threads or on its scheduler, an `Io` of fibers for threading and the time, and what names its
//! sessions as the process ends handles a signal and writes to the standard error, and the file a
//! session keeps its history in writes to a directory, and the page that guards a task's stack is
//! protected; the host
//! runs threads and timers and no IO of an app's own; the C ABI sits on the host, and records a session in a
//! message log when a shell asks it to. The build copies `src/` beside
//! this file, so `@embedFile` reads it, and gives the copy's path as
//! `sources`, so that a test reads its folder and finds a file with no layer.

const std = @import("std");
const uim = @import("uim");

const Layer = enum {
    /// What a program's root file declares of the library. The check is given the root file of
    /// no program, so the layer refuses nothing: it holds one file, which reads a constant.
    program,
    /// What an app core states is sometimes so, and the record a runtime installs on the thread.
    assertions,
    /// What a machine is written in, what it is compiled into and checked by,
    /// and the store of its forms.
    machine,
    /// The C structs of Zig values.
    c_layout,
    runtime,
    simulator,
    /// What names the sessions that run as the process ends: it handles the signal of an abort
    /// and writes to the standard error; the file a session keeps its history in, which
    /// the process leaves as it ends; and the page that guards a task's stack on the scheduler,
    /// which ends the process where the stack overflows.
    crash,
    /// The log that records the messages of a session and replays them.
    message_log,
    /// The replay of a log that grows, with what each message led to kept.
    follow,
    host,
    /// The functions a shell calls, around the host.
    c_abi,
    /// The doc comments of a machine's source, which the header and the page carry.
    docs,
    /// What writes the C header of a machine.
    header,
    /// What writes the page of a machine's outline.
    page,
    /// What a project imports: everything.
    library,
    /// `uim-gen` and `uim-page`, programs run at build time, and the files they read.
    tool,
    /// What a test of a project checks its layers and its machine's stacks with; it prints what
    /// it finds.
    testing,
};

const check = uim.layers.Layering(Layer);

fn file(comptime path: []const u8, layer: Layer) check.File {
    return .of(path, layer, @embedFile("src/" ++ path));
}

const files = [_]check.File{
    file("options.zig", .program),
    file("assertions.zig", .assertions),
    file("def.zig", .machine),
    file("machine.zig", .machine),
    file("check.zig", .machine),
    file("stacks.zig", .machine),
    file("compile.zig", .machine),
    file("digest.zig", .machine),
    file("typed.zig", .machine),
    file("must.zig", .machine),
    file("form_store.zig", .machine),
    file("outline.zig", .machine),
    file("cabi.zig", .c_layout),
    file("runtime.zig", .runtime),
    file("sim.zig", .simulator),
    file("scheduled.zig", .simulator),
    file("sanitizer.zig", .simulator),
    file("sessions.zig", .crash),
    file("kept.zig", .crash),
    file("guard.zig", .crash),
    file("message_log.zig", .message_log),
    file("follow.zig", .follow),
    file("host.zig", .host),
    file("abi.zig", .c_abi),
    file("header.zig", .header),
    file("docs.zig", .docs),
    file("page.zig", .page),
    file("layers.zig", .testing),
    file("stacks_expect.zig", .testing),
    .ofModule("uim", "root.zig", .library, @embedFile("src/root.zig")),
    file("gen_main.zig", .tool),
    file("page_main.zig", .tool),
    file("doc_files.zig", .tool),
};

const rules: std.enums.EnumFieldStruct(Layer, check.Rules, null) = .{
    .program = .{ .imports = &.{}, .modules = &.{"root"}, .io = .any, .reads_process = true },
    .assertions = .{ .imports = &.{.program}, .io = .none },
    .machine = .{ .imports = &.{ .assertions, .machine }, .io = .none },
    .c_layout = .{ .imports = &.{}, .io = .none },
    .runtime = .{ .imports = &.{ .assertions, .machine }, .io = .none },
    .simulator = .{
        .imports = &.{ .assertions, .machine, .runtime, .message_log, .host, .simulator, .crash },
        .io = .threads,
    },
    .crash = .{ .imports = &.{.assertions}, .io = .any },
    .message_log = .{ .imports = &.{ .machine, .runtime }, .io = .none },
    .follow = .{ .imports = &.{ .machine, .runtime, .message_log }, .io = .none },
    .host = .{ .imports = &.{ .assertions, .machine, .runtime }, .io = .threads },
    .c_abi = .{ .imports = &.{ .machine, .c_layout, .runtime, .message_log, .host }, .io = .threads },
    .docs = .{ .imports = &.{}, .io = .none },
    .header = .{ .imports = &.{ .assertions, .machine, .c_layout, .runtime, .c_abi, .docs, .header }, .io = .none },
    .page = .{ .imports = &.{ .machine, .docs }, .io = .none },
    .library = .{
        .imports = &.{
            .program, .assertions, .machine, .c_layout, .runtime, .simulator, .crash,   .message_log,
            .follow,  .host,       .c_abi,   .docs,     .header,  .page,      .testing,
        },
        .io = .none,
    },
    .tool = .{ .imports = &.{.tool}, .modules = &.{ "uim", "machine" }, .io = .any, .reads_process = true },
    .testing = .{ .imports = &.{.machine}, .io = .any },
};

test "each layer of the library keeps to its imports and its IO" {
    try check.expectNone(&files, rules);
}

test "every file of the library has its layer" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const sources = @import("layers_paths").sources;
    const folder = try std.fs.path.join(arena.allocator(), &.{ sources, "src" });
    const read = try check.readFolder(arena.allocator(), std.testing.io, .cwd(), .{
        .dir = folder,
        .path = "src",
        .layer = .library,
    });
    for (read) |found| {
        for (files) |f| {
            if (std.mem.eql(u8, found.path["src/".len..], f.path)) break;
        } else {
            std.debug.print("{s} has no layer\n", .{found.path});
            return error.LayerViolated;
        }
    }
    try std.testing.expectEqual(files.len, read.len);
}

test "an import of a `.zon` file is data of the file's own layer" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const found = try check.violations(arena.allocator(), &.{
        .of("defaults.zig", .c_layout,
            \\const data = @import("data.zon");
            \\const sizes = @import("../sizes.zon").sizes;
            \\pub const count = data.count + @import("data.zon").extra.len + sizes.len;
        ),
    }, rules);
    for (found) |v| std.debug.print("{f}\n", .{v});
    try std.testing.expectEqual(0, found.len);
}

/// The rules, with a module `lib` that the layer `machine` may import.
const with_lib = with_lib: {
    var r = rules;
    r.machine.modules = &.{"lib"};
    break :with_lib r;
};

test "a constant that names a container of its file leads to that container's declarations" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const found = try check.violations(arena.allocator(), &.{
        .of("pure.zig", .machine,
            \\const lib = @import("lib");
            \\const Local = struct {
            \\    const Io = @import("std").Io;
            \\    const Deeper = struct { const File = Io.File; };
            \\};
            \\const local = Local;
            \\const deeper = local.Deeper;
            \\fn f() void { _ = lib.fs.Dir.cwd(); _ = lib.nested.Dir; _ = local.Io.Clock; _ = deeper.File; }
        ),
        .ofModule("lib", "lib/root.zig", .crash,
            \\const std = @import("std");
            \\const inner = struct { pub const Dir = std.Io.Dir; };
            \\pub const fs = inner;
            \\pub const Outer = struct { pub const again = fs; };
            \\pub const nested = Outer.again;
            \\const A = struct { const b = B; const Io = std.Io; };
            \\const B = struct { const a = A; const c = a; };
            \\pub const C = A.b.a.b.c.b;
        ),
        .of("cycle.zig", .machine,
            \\const lib = @import("lib");
            \\fn f() void { _ = lib.C.a.Io; _ = lib.C.c.b.a.Io.Dir; }
        ),
    }, with_lib);
    var got: std.ArrayList([]const u8) = .empty;
    for (found) |v| try got.append(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "{f}", .{v}));
    const expected: []const []const u8 = &.{
        "pure.zig:3: pure.zig uses std.Io, which its layer machine may not",
        "pure.zig:4: pure.zig uses std.Io.File, which its layer machine may not",
        "pure.zig:8: pure.zig uses std.Io.Dir.cwd, which its layer machine may not",
        "pure.zig:8: pure.zig uses std.Io.Dir, which its layer machine may not",
        "pure.zig:8: pure.zig uses std.Io.Clock, which its layer machine may not",
        "pure.zig:8: pure.zig uses std.Io.File, which its layer machine may not",
        "cycle.zig:2: cycle.zig uses std.Io, which its layer machine may not",
        "cycle.zig:2: cycle.zig uses std.Io.Dir, which its layer machine may not",
    };
    if (got.items.len != expected.len) for (got.items) |g| std.debug.print("{s}\n", .{g});
    try std.testing.expectEqual(expected.len, got.items.len);
    for (expected, got.items) |e, g| try std.testing.expectEqualStrings(e, g);
}

fn expectFound(given: []const check.File, with: anytype, expected: []const []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const found = try check.violations(arena.allocator(), given, with);
    var got: std.ArrayList([]const u8) = .empty;
    for (found) |v| try got.append(arena.allocator(), try std.fmt.allocPrint(arena.allocator(), "{f}", .{v}));
    if (got.items.len != expected.len) for (got.items) |g| std.debug.print("{s}\n", .{g});
    try std.testing.expectEqual(expected.len, got.items.len);
    for (expected, got.items) |e, g| try std.testing.expectEqualStrings(e, g);
}

test "a path written with a quoted name, in parentheses or through @field is the plain path" {
    try expectFound(&.{
        .of("forms.zig", .machine,
            \\const std = @import("std");
            \\const @"st" = @import("std");
            \\fn f() void {
            \\    _ = std.@"Io";
            \\    _ = (std).Io.Dir;
            \\    _ = ((@import("std").Io)).File;
            \\    _ = @field(@import("std"), "Io");
            \\    _ = @field(@field(std, "Thread"), "Mutex");
            \\    _ = @"st".process; _ = st.process.Child;
            \\    _ = std.@"\x49o".Dir;
            \\    _ = g(std).Io; _ = (std).mem;
            \\}
            \\fn g(s: type) type { return s; }
        ),
        .of("via.zig", .machine,
            \\const lib = @import("lib");
            \\const Made = @field(@import("lib"), "Io");
            \\fn h() void { _ = (lib).Dir; _ = Made.File; _ = @"lib".Io.Clock; }
        ),
        .ofModule("lib", "lib/root.zig", .crash,
            \\pub const Io = @field(@import("std"), "Io");
            \\pub const Dir = (@import("std").Io).Dir;
        ),
    }, with_lib, &.{
        "forms.zig:4: forms.zig uses std.Io, which its layer machine may not",
        "forms.zig:5: forms.zig uses std.Io.Dir, which its layer machine may not",
        "forms.zig:6: forms.zig uses std.Io.File, which its layer machine may not",
        "forms.zig:7: forms.zig uses std.Io, which its layer machine may not",
        "forms.zig:8: forms.zig uses std.Thread, which its layer machine may not",
        "forms.zig:8: forms.zig uses std.Thread.Mutex, which its layer machine may not",
        "forms.zig:9: forms.zig uses std.process, which its layer machine may not",
        "forms.zig:9: forms.zig uses std.process.Child, which its layer machine may not",
        "forms.zig:10: forms.zig uses std.Io.Dir, which its layer machine may not",
        "via.zig:2: via.zig uses std.Io, which its layer machine may not",
        "via.zig:3: via.zig uses std.Io.Dir, which its layer machine may not",
        "via.zig:3: via.zig uses std.Io.File, which its layer machine may not",
        "via.zig:3: via.zig uses std.Io.Clock, which its layer machine may not",
    });
}

test "a constant is known within the container that declares it, and one of a block within the block" {
    try expectFound(&.{
        .of("scoped.zig", .machine,
            \\const std = @import("std");
            \\const builtin = @import("builtin");
            \\const Count = u8;
            \\fn Made() type { return struct { const Count = std.Io.Clock; }; }
            \\fn g(c: Count) void { _ = c; }
            \\const A = struct { const Io = std.Io; fn f() void { _ = Io.File; } };
            \\const B = struct { const Io = u8; fn f() void { _ = Io.File; } };
            \\fn h() void { const x = std.Thread; _ = x.Mutex; }
            \\fn k() void { const x = u8; _ = x.Mutex; }
            \\const pick = if (builtin.is_test) B else A;
            \\const mixed = if (builtin.is_test) B else std.process;
            \\fn m() void { _ = pick.Io.Dir; _ = mixed.Child; }
        ),
        .of("other.zig", .machine,
            \\const scoped = @import("scoped.zig");
            \\fn n() void { _ = scoped.Io; _ = scoped.x; _ = scoped.B.Io; _ = scoped.A.Io.Dir; }
        ),
    }, rules, &.{
        "scoped.zig:4: scoped.zig uses std.Io.Clock, which its layer machine may not",
        "scoped.zig:6: scoped.zig uses std.Io, which its layer machine may not",
        "scoped.zig:6: scoped.zig uses std.Io.File, which its layer machine may not",
        "scoped.zig:8: scoped.zig uses std.Thread, which its layer machine may not",
        "scoped.zig:8: scoped.zig uses std.Thread.Mutex, which its layer machine may not",
        "scoped.zig:11: scoped.zig uses std.process, which its layer machine may not",
        "scoped.zig:12: scoped.zig uses std.Io.Dir, which its layer machine may not",
        "scoped.zig:12: scoped.zig uses std.process.Child, which its layer machine may not",
        "other.zig:2: other.zig uses std.Io.Dir, which its layer machine may not",
    });
}

/// A namespace of a project that holds a type of the library's simulator.
const HoldsSimulator = struct {
    pub const Settings = struct { sim: uim.sim.Options };
};

test "a type of the library is known by its path when a project names the module" {
    const refuses_sim: check.Rules = .{ .imports = &.{}, .io = .none, .refused = &.{"uim.sim"} };
    const found = comptime check.typeViolationsKnowing(refuses_sim, &.{.{ .name = "uim", .root = uim }}, &.{
        HoldsSimulator,
    });
    try std.testing.expectEqual(1, found.len);
    try std.testing.expectEqualStrings(@typeName(HoldsSimulator) ++ ".Settings.sim holds uim.sim.Options", found[0]);
    try std.testing.expectEqual(0, comptime check.typeViolations(refuses_sim, &.{HoldsSimulator}).len);
}

/// A chain of types made in a loop at compile time, each holding a pointer to the one before
/// and taking it in a public function that returns an array. The first holds IO.
const chain_length = 2000;
const chain = chain: {
    @setEvalBranchQuota(20 * chain_length);
    var links: [chain_length]type = undefined;
    links[0] = struct { io: std.Io };
    for (1..chain_length) |i| {
        const Before = links[i - 1];
        links[i] = struct {
            before: ?*const Before,
            pub fn take(link: Before) [i % 7 + 1]u8 {
                _ = link;
                return @splat(0);
            }
        };
    }
    break :chain links;
};

test "the check by type walks a chain of types as long as a project makes, and raises its own limit" {
    const Last = chain[chain_length - 1];
    const found = comptime check.typeViolations(rules.machine, &.{Last});
    try std.testing.expectEqual(1, found.len);
    const gpa = std.testing.allocator;
    var words: std.ArrayList(u8) = .empty;
    defer words.deinit(gpa);
    try words.appendSlice(gpa, @typeName(Last));
    for (1..chain_length) |_| try words.appendSlice(gpa, ".before");
    try words.appendSlice(gpa, ".io holds std.Io");
    try std.testing.expectEqualStrings(words.items, found[0]);
}

test "the types of each layer hold no IO it may not do" {
    try check.expectTypes(rules.machine, &.{
        uim.def,     uim.machine, uim.check,      uim.stacks,
        uim.compile, uim.typed,   uim.form_store, uim.outline,
    });
    try check.expectTypes(rules.c_layout, &.{uim.cabi});
    try check.expectTypes(rules.runtime, &.{uim.runtime});
    try check.expectTypes(rules.simulator, &.{uim.sim});
    try check.expectTypes(rules.message_log, &.{uim.message_log});
    try check.expectTypes(rules.follow, &.{uim.follow});
    try check.expectTypes(rules.host, &.{uim.host});
    try check.expectTypes(rules.c_abi, &.{uim.abi});
    try check.expectTypes(rules.docs, &.{uim.docs});
    try check.expectTypes(rules.header, &.{uim.header});
    try check.expectTypes(rules.page, &.{uim.page});
}
