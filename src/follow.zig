//! `Follow(M)`: a log of a session of the compiled machine `M` replayed as it grows, a message at
//! a time, with what each message led to kept, for a tool that shows a running app beside it,
//! such as a window that follows the file its shell writes (message_log.zig).
//!
//! It is handed the text of the log each time more of it is there (`more`): the same start, with
//! more after it. Once the first line is whole it makes a runtime of its own on an app core, with
//! the function the project hands it (`Maker`), from the log's settings, as a replay makes one,
//! and sets its probe and its recorder on it. It replays each whole line after it on that runtime
//! (`MessageLog(M).Replay`), and keeps a `Step`: the message, the ways the probe told
//! (`Runtime.Way`), the windows with their stacks after it, the effects it handed out, each with
//! its request, the runs of sources it turned on and off, the live state after it, and the part
//! whose check differs, if one does. A line still being written is left for the next `more`. A
//! result, a failure and a progress report are put beside the effect they report on, by the
//! call's id and the step: an effect holds its outcome once it arrives.
//!
//! What a step keeps outlives the message: a value as JSON, as the log writes it
//! (`message_log.writeValue`), a name as the machine's enum, and a way at the node and the edge of
//! the machine's outline it went through (`Outline(M)`).
//!
//! A replay that differs stops: no line after it is read, and `differed` says at which message
//! and in which part; the reader names the build that recorded the log. `at(k)` replays the log
//! up to the message `k` on a second runtime, for the state as it was then.
//!
//!     var follow: uim.Follow(M) = .init(gpa, .of(&maker));
//!     defer follow.deinit();
//!     // … each time the file grew …
//!     try follow.more(text);
//!     for (follow.steps.items) |step| … ;

const std = @import("std");
const Allocator = std.mem.Allocator;
const ArenaAllocator = std.heap.ArenaAllocator;
const Stringify = std.json.Stringify;
const m = @import("machine.zig");
const runtime = @import("runtime.zig");
const message_log = @import("message_log.zig");
const outline = @import("outline.zig");
const must = @import("must.zig").must;

/// A replay of a growing log of the compiled machine `M`.
pub fn Follow(comptime M: type) type {
    return struct {
        const Self = @This();
        pub const Rt = runtime.Runtime(M);
        pub const Log = message_log.MessageLog(M);
        pub const Outline = outline.Outline(M);
        const has_operations = M.machine.operations.len != 0;
        const has_sources = M.machine.sources.len != 0;

        /// A runtime on an app core, as a `Maker` made them.
        pub const Made = struct { rt: *Rt, core: *anyopaque };

        /// What makes the runtime a log is replayed on: the project's app core, made from the
        /// log's settings, and a fresh runtime on it, with no probe and no recorder; and what
        /// destroys both.
        pub const Maker = struct {
            ptr: *anyopaque,
            make: *const fn (ptr: *anyopaque, settings: M.Settings) Made,
            destroy: *const fn (ptr: *anyopaque, made: Made) void,

            /// The maker of `impl`, a pointer to a value whose type declares
            /// `pub fn make(impl, settings: M.Settings) Made` and `pub fn destroy(impl, made: Made) void`.
            pub fn of(impl: anytype) Maker {
                const T = @typeInfo(@TypeOf(impl)).pointer.child;
                const wrap = struct {
                    fn make(ptr: *anyopaque, settings: M.Settings) Made {
                        const self: *T = @ptrCast(@alignCast(ptr));
                        return self.make(settings);
                    }
                    fn destroy(ptr: *anyopaque, made: Made) void {
                        const self: *T = @ptrCast(@alignCast(ptr));
                        self.destroy(made);
                    }
                };
                return .{ .ptr = impl, .make = wrap.make, .destroy = wrap.destroy };
            }
        };

        /// A way the probe told.
        pub const Took = struct {
            way: std.meta.Tag(Rt.Way),
            /// The node of the outline it is at, by its place in `Outline.nodes`: the route of a
            /// case, the operation of a call, the source of a run, the task, the kind of window,
            /// the view a call asks with. Null for a way at none: a call stopped, a quit, a turn
            /// waited for, a name stated.
            node: ?m.Index,
            /// The edge of the outline it took, by its place in `Outline.edges`: for a case of a
            /// route, its `otherwise` and an error route. Null for another way.
            edge: ?m.Index,
            /// The way with its data, as JSON: a call as its id, its operation, its step and the
            /// effect it waits for.
            json: []const u8,
        };

        /// An open view of a window.
        pub const View = struct {
            view: M.View,
            /// Its params, as JSON.
            params: []const u8,
        };

        /// An open window after a message.
        pub const Window = struct {
            id: u64,
            kind: M.WindowKind,
            /// Its params, as JSON.
            params: []const u8,
            /// Its open views, the bottom one first.
            stack: []const View,
            /// Its live state, as JSON.
            state: []const u8,
        };

        /// An effect a message handed out.
        pub const Effect = struct {
            /// The id of its call and its step among the call's effects: what its result, its
            /// failure and its progress name.
            id: u64,
            step: u32,
            op: M.Operation,
            effect: M.Effect,
            /// The window of its call, null for a call in no window.
            window: ?u64,
            /// Its request, as JSON.
            request: []const u8,
            /// Was it told to stop as it was handed out?
            stopping: bool,
            /// The message that handed it out.
            at: usize,
            /// How it ended, null while it is in flight.
            ended: ?Ended = null,
            /// The messages of its progress reports, in their order.
            progress: std.ArrayList(usize) = .empty,
        };

        /// How an effect ended.
        pub const Ended = struct {
            /// The message of its result or its failure.
            at: usize,
            /// The error of a failure, null for a result.
            failure: ?M.Error,
            /// The outcome, as JSON.
            outcome: []const u8,
        };

        /// A run of a source a message turned on or off.
        pub const Ran = struct {
            on: bool,
            id: u64,
            source: M.Source,
            /// The window it is on in, null for a source of the app.
            window: ?u64,
            /// Its request, as JSON.
            request: []const u8,
        };

        /// What a message of the log led to on the replay.
        pub const Step = struct {
            /// Its place in the log, from 0.
            index: usize,
            kind: std.meta.Tag(Rt.Input),
            /// The window it names, or that of the call whose effect it reports on; null for
            /// one of the app.
            window: ?u64,
            /// The message, as JSON.
            message: []const u8,
            event: std.meta.Tag(Rt.Event),
            /// Why it was refused, for a `rejected` event.
            rejected: ?runtime.RejectedReason,
            ways: []const Took,
            /// The open windows after it, in the order they opened.
            windows: []const Window,
            /// The effects it handed out, by their place in `effects`.
            effects: []const usize,
            runs: []const Ran,
            /// The live state after it, as JSON.
            state: []const u8,
            /// The effect a result, a failure or a progress report reports on, by its place in
            /// `effects`; null for another message, and for one of an effect no step handed out.
            reports: ?usize,
            /// The first part of its check that differs from what it led to on the replay.
            differs: ?message_log.Part,
        };

        /// The message whose check differed, and in which part.
        pub const Differed = struct { index: usize, part: message_log.Part };

        const Call = struct { id: u64, step: u32 };

        /// A second runtime, replayed up to a message (`at`).
        const Then = struct { reader: Log.Reader, made: Made };

        gpa: Allocator,
        maker: Maker,
        /// Holds what the steps keep.
        arena: ArenaAllocator,
        /// The text as `more` was last handed it.
        text: []const u8 = "",
        /// Reads the log once its first line is whole: its digest, its build and its settings.
        reader: ?Log.Reader = null,
        made: ?Made = null,
        steps: std.ArrayList(Step) = .empty,
        /// Every effect the steps handed out, in their order. A machine without operations hands
        /// out none, and its list holds no value of a type it has none of.
        effects: std.ArrayList(if (has_operations) Effect else void) = .empty,
        differed: ?Differed = null,
        /// The place of the line that could not be read: no line after it is read.
        unread: ?usize = null,
        /// The effects by their call and step.
        by_call: std.AutoHashMapUnmanaged(Call, usize) = .empty,
        /// What the probe and the recorder were told of the message at hand.
        ways: std.ArrayList(Took) = .empty,
        runs: std.ArrayList(if (has_sources) Ran else void) = .empty,
        handed: std.ArrayList(usize) = .empty,
        then: ?Then = null,

        pub fn init(gpa: Allocator, maker: Maker) Self {
            return .{ .gpa = gpa, .maker = maker, .arena = .init(gpa) };
        }

        pub fn deinit(f: *Self) void {
            f.dropThen();
            if (f.made) |made| f.maker.destroy(f.maker.ptr, made);
            if (f.reader) |*r| r.deinit();
            f.steps.deinit(f.gpa);
            f.effects.deinit(f.gpa);
            f.by_call.deinit(f.gpa);
            f.ways.deinit(f.gpa);
            f.runs.deinit(f.gpa);
            f.handed.deinit(f.gpa);
            f.arena.deinit();
            f.* = undefined;
        }

        /// Replays each whole line of `text` not yet replayed: the text of the log grown, the
        /// same start with more after it, which must stay valid until the next `more`. A text
        /// without a whole first line waits. `error.OtherMachine` for a log of another machine,
        /// before any message. Once a message differed or a line could not be read, it reads
        /// nothing more.
        pub fn more(f: *Self, text: []const u8) (message_log.ReadError || error{OtherMachine})!void {
            f.text = text;
            if (f.differed != null or f.unread != null) return;
            const reader = if (f.reader) |*r| r else made: {
                f.reader = Log.Reader.init(f.gpa, text) catch |err| switch (err) {
                    error.NoFirstLine => return,
                    else => |e| return e,
                };
                break :made &f.reader.?;
            };
            reader.more(text);
            if (!reader.ofThisMachine()) return error.OtherMachine;
            const rt = f.replaying();
            var replay: Log.Replay = .{ .reader = reader, .rt = rt };
            while (true) {
                const index = reader.index;
                const replayed = replay.next() catch |err| {
                    f.unread = index;
                    return err;
                } orelse return;
                f.keep(rt, replayed);
                if (replayed.differs) |part| {
                    f.differed = .{ .index = replayed.index, .part = part };
                    return;
                }
            }
        }

        /// The runtime the log is replayed on, made once with the probe and the recorder set.
        fn replaying(f: *Self) *Rt {
            if (f.made) |made| return made.rt;
            const made = f.maker.make(f.maker.ptr, f.reader.?.settings.?);
            made.rt.probe = .{ .ptr = f, .took = took };
            made.rt.recorder = .{ .ptr = f, .heard = heard, .led = led };
            f.made = made;
            return made.rt;
        }

        /// The runtime as it was after the message `k`: a second one, made as the first, on which
        /// the log is replayed up to `k`. Valid until the next `at`, `more` or `deinit`. Null for
        /// a message no step is kept of.
        pub fn at(f: *Self, k: usize) message_log.ReadError!?*Rt {
            if (k >= f.steps.items.len) return null;
            if (f.then) |*then| if (then.reader.index > k + 1) f.dropThen();
            if (f.then == null) {
                var reader = try Log.Reader.init(f.gpa, f.text);
                errdefer reader.deinit();
                f.then = .{ .reader = reader, .made = f.maker.make(f.maker.ptr, reader.settings.?) };
            }
            const then = &f.then.?;
            then.reader.more(f.text);
            var replay: Log.Replay = .{ .reader = &then.reader, .rt = then.made.rt };
            while (then.reader.index <= k) _ = try replay.next() orelse break;
            return then.made.rt;
        }

        fn dropThen(f: *Self) void {
            const then = &(f.then orelse return);
            f.maker.destroy(f.maker.ptr, then.made);
            then.reader.deinit();
            f.then = null;
        }

        /// Keeps the step of the message just replayed on `rt`.
        fn keep(f: *Self, rt: *Rt, replayed: Log.Replayed) void {
            const a = f.arena.allocator();
            const input = replayed.input;
            var window = windowOf(input);
            const reports: ?usize = switch (input) {
                .resolve => |r| f.by_call.get(.{ .id = r.id, .step = r.step }),
                .progress => |p| f.by_call.get(.{ .id = p.id, .step = p.step }),
                else => null,
            };
            if (comptime has_operations) if (reports) |e| {
                const effect = &f.effects.items[e];
                window = effect.window;
                switch (input) {
                    .resolve => |r| if (effect.ended == null) {
                        effect.ended = .{
                            .at = replayed.index,
                            .failure = switch (r.outcome) {
                                .result => null,
                                .failure => |err| err.name,
                            },
                            .outcome = json(a, r.outcome),
                        };
                    },
                    .progress => must(effect.progress.append(a, replayed.index)),
                    else => unreachable,
                }
            };
            must(f.steps.append(f.gpa, .{
                .index = replayed.index,
                .kind = std.meta.activeTag(input),
                .window = window,
                .message = json(a, input),
                .event = std.meta.activeTag(replayed.event),
                .rejected = switch (replayed.event) {
                    .rejected => |r| r.reason,
                    else => null,
                },
                .ways = must(a.dupe(Took, f.ways.items)),
                .windows = windowsOf(a, rt),
                .effects = must(a.dupe(usize, f.handed.items)),
                .runs = if (comptime has_sources) must(a.dupe(Ran, f.runs.items)) else &.{},
                .state = json(a, rt.state().*),
                .reports = reports,
                .differs = replayed.differs,
            }));
            f.ways.clearRetainingCapacity();
            f.runs.clearRetainingCapacity();
            f.handed.clearRetainingCapacity();
        }

        fn windowOf(input: Rt.Input) ?u64 {
            return switch (input) {
                .send => |s| s.window,
                .edit => |e| e.window,
                .start_task => |t| t.window,
                .refuse => |r| r.window,
                else => null,
            };
        }

        /// The open windows of `rt` with their stacks and their states.
        fn windowsOf(a: Allocator, rt: *Rt) []const Window {
            var scratch: ArenaAllocator = .init(a);
            defer scratch.deinit();
            const refs = rt.windows(scratch.allocator());
            const out = must(a.alloc(Window, refs.len));
            for (out, refs) |*w, ref| {
                const stack = must(a.alloc(View, rt.depth(ref.id)));
                for (stack, 0..) |*v, i| {
                    const frame = rt.frameAt(ref.id, i);
                    v.* = .{ .view = frame.view, .params = json(a, frame.params) };
                }
                w.* = .{
                    .id = ref.id,
                    .kind = std.meta.activeTag(ref.window),
                    .params = json(a, ref.window),
                    .stack = stack,
                    .state = json(a, rt.stateOfWindow(ref.id).*),
                };
            }
            return out;
        }

        fn took(ptr: *anyopaque, way: Rt.Way) void {
            const f: *Self = @ptrCast(@alignCast(ptr));
            const a = f.arena.allocator();
            const where = whereOf(way);
            must(f.ways.append(f.gpa, .{
                .way = std.meta.activeTag(way),
                .node = where.node,
                .edge = if (where.place) |place| edgeAt(place) else null,
                .json = wayJson(a, way),
            }));
        }

        fn heard(_: *anyopaque, _: Rt.Input) void {}

        fn led(ptr: *anyopaque, to: Rt.Led) void {
            const f: *Self = @ptrCast(@alignCast(ptr));
            const a = f.arena.allocator();
            const index = f.steps.items.len;
            if (comptime has_operations) for (to.started) |r| {
                const effect = r.effect orelse continue;
                const place = f.effects.items.len;
                must(f.effects.append(f.gpa, .{
                    .id = r.call.id,
                    .step = r.step,
                    .op = r.call.op,
                    .effect = std.meta.activeTag(effect),
                    .window = if (r.call.window) |w| w.id else null,
                    .request = json(a, effect),
                    .stopping = r.stopping,
                    .at = index,
                }));
                must(f.by_call.put(f.gpa, .{ .id = r.call.id, .step = r.step }, place));
                must(f.handed.append(f.gpa, place));
            };
            if (comptime has_sources) for (to.switched) |s| {
                const on, const run = switch (s) {
                    .on => |run| .{ true, run },
                    .off => |run| .{ false, run },
                };
                must(f.runs.append(f.gpa, .{
                    .on = on,
                    .id = run.id,
                    .source = run.source,
                    .window = run.window,
                    .request = json(a, run.request),
                }));
            };
        }

        const Where = struct { node: ?m.Index = null, place: ?m.Place = null };

        /// The node of the outline `way` is at, and the place of the edge it took.
        fn whereOf(way: Rt.Way) Where {
            return switch (way) {
                .case => |c| .{
                    .node = Outline.nodeOf(.route, m.indexOf(c.route)),
                    .place = .{ .route = .{ .route = m.indexOf(c.route), .case = c.case } },
                },
                .otherwise => |r| .{
                    .node = Outline.nodeOf(.route, m.indexOf(r)),
                    .place = .{ .route = .{ .route = m.indexOf(r), .case = null } },
                },
                .op_error => |e| .{
                    .node = Outline.nodeOf(.operation, m.indexOf(e.op)),
                    .place = .{ .operation_error = .{ .of = m.indexOf(e.op), .place = e.route } },
                },
                .kind_error => |e| .{
                    .node = Outline.nodeOf(.operation, m.indexOf(e.op)),
                    .place = .{ .kind_error = .{ .of = m.indexOf(e.kind), .place = e.route } },
                },
                .machine_error => |e| .{
                    .node = Outline.nodeOf(.operation, m.indexOf(e.op)),
                    .place = .{ .machine_error = e.route },
                },
                .unrouted_error => |e| .{ .node = Outline.nodeOf(.operation, m.indexOf(e.op)) },
                .ended => |op| .{ .node = Outline.nodeOf(.operation, m.indexOf(op)) },
                .made, .stepping, .released => |r| .{ .node = Outline.nodeOf(.operation, m.indexOf(r.call.op)) },
                .source_on, .source_off, .source_twice => |s| .{ .node = Outline.nodeOf(.source, m.indexOf(s)) },
                .started, .while_running, .once_more => |t| .{ .node = Outline.nodeOf(.task, m.indexOf(t)) },
                .marked => |x| .{ .node = Outline.nodeOf(.task, m.indexOf(x.task)) },
                .window_opened, .window_closed, .window_reopened, .closing => |k| .{
                    .node = Outline.nodeOf(.window, m.indexOf(k)),
                },
                .question, .answered, .question_cancelled => |q| .{ .node = Outline.nodeOf(.view, m.indexOf(q.view)) },
                .stopped, .quitting, .quit_called, .quit_withdrawn, .turn_waited, .sometimes => .{},
            };
        }

        /// The edge of the outline at `place`, by its place in `Outline.edges`.
        fn edgeAt(place: m.Place) ?m.Index {
            for (Outline.edges, 0..) |e, i| if (std.meta.eql(e.place, place)) return @intCast(i);
            return null;
        }

        /// `way` as JSON: an object of one member named for it, a call as what names it.
        fn wayJson(a: Allocator, way: Rt.Way) []const u8 {
            var out: std.Io.Writer.Allocating = .init(a);
            var jw: Stringify = .{ .writer = &out.writer };
            written(switch (way) {
                .made, .stepping, .released => |r| member(&jw, @tagName(way), .{
                    .id = r.call.id,
                    .op = r.call.op,
                    .step = r.step,
                    .effect = r.waitsFor(),
                }),
                inline else => |data, tag| member(&jw, @tagName(tag), data),
            });
            return out.written();
        }

        fn member(jw: *Stringify, name: []const u8, value: anytype) Stringify.Error!void {
            try jw.beginObject();
            try jw.objectField(name);
            try message_log.writeValue(jw, value);
            try jw.endObject();
        }

        /// `value` as JSON, as a log writes it, in `a`.
        fn json(a: Allocator, value: anytype) []const u8 {
            var out: std.Io.Writer.Allocating = .init(a);
            var jw: Stringify = .{ .writer = &out.writer };
            written(message_log.writeValue(&jw, value));
            return out.written();
        }

        /// A write into memory fails only where memory ran out.
        fn written(result: Stringify.Error!void) void {
            result catch @panic("out of memory");
        }
    };
}
