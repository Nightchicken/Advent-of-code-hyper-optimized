const std = @import("std");

pub const Command = union(enum) {
    append: []const u8,
    multiply: u64,
    divide: u64,
    replace: Replace,
    oct,
    bksp,

    pub const Replace = struct { from: []const u8, to: []const u8 };

    pub fn format(self: Command, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .append => |d| try w.print("[{s}]", .{d}),
            .multiply => |n| try w.print("[*{d}]", .{n}),
            .divide => |n| try w.print("[/{d}]", .{n}),
            .replace => |r| try w.print("[{s}->{s}]", .{ r.from, r.to }),
            .oct => try w.writeAll("[oct]"),
            .bksp => try w.writeAll("[bksp]"),
        }
    }
};

pub const ParseError = error{
    UnterminatedBracket,
    EmptyCommand,
    InvalidCommand,
    InvalidNumber,
    DivideByZero,
    Overflow,
};

/// Parses the text between one pair of brackets.
pub fn parseCommand(raw: []const u8) ParseError!Command {
    const body = std.mem.trim(u8, raw, " \t");
    if (body.len == 0) return error.EmptyCommand;

    if (std.mem.eql(u8, body, "oct")) return .oct;
    if (std.mem.eql(u8, body, "bksp")) return .bksp;

    switch (body[0]) {
        '*' => return .{ .multiply = try number(body[1..]) },
        '/' => {
            const n = try number(body[1..]);
            if (n == 0) return error.DivideByZero;
            return .{ .divide = n };
        },
        else => {},
    }

    if (std.mem.indexOf(u8, body, "->")) |arrow| {
        return .{ .replace = .{
            .from = try digits(body[0..arrow]),
            .to = try digits(body[arrow + 2 ..]),
        } };
    }

    if (isDigits(body)) return .{ .append = body };
    return error.InvalidCommand;
}

/// Every `[...]` in the text, in order; anything outside brackets is ignored.
/// Slices in the result point into `text`.
pub fn parseAll(gpa: std.mem.Allocator, text: []const u8) (ParseError || std.mem.Allocator.Error)![]Command {
    var out: std.ArrayList(Command) = .empty;
    errdefer out.deinit(gpa);
    var i: usize = 0;
    while (std.mem.indexOfScalarPos(u8, text, i, '[')) |open| {
        const close = std.mem.indexOfScalarPos(u8, text, open + 1, ']') orelse return error.UnterminatedBracket;
        try out.append(gpa, try parseCommand(text[open + 1 .. close]));
        i = close + 1;
    }
    return out.toOwnedSlice(gpa);
}

pub const ApplyError = error{Overflow};

/// One button press on the displayed value.
pub fn apply(value: u64, cmd: Command) ApplyError!u64 {
    return switch (cmd) {
        .append => |d| blk: {
            const tail = try decimal(d);
            if (value == 0) break :blk tail;
            var shifted = value;
            for (d) |_| shifted = try std.math.mul(u64, shifted, 10);
            break :blk std.math.add(u64, shifted, tail);
        },
        .multiply => |n| std.math.mul(u64, value, n),
        .divide => |n| value / n,
        .replace => |r| if (r.from.len == 1 and r.to.len == 1)
            replaceDigit(value, r.from[0] - '0', r.to[0] - '0')
        else
            replaceText(value, r),
        .oct => toOctalDigits(value),
        .bksp => value / 10,
    };
}

fn replaceDigit(value: u64, from: u8, to: u8) ApplyError!u64 {
    if (value == 0) return if (from == 0) to else 0;
    var rest = value;
    var place: u64 = 1;
    var out: u64 = 0;
    while (rest != 0) : (rest /= 10) {
        const digit = rest % 10;
        out = try std.math.add(u64, out, try std.math.mul(u64, if (digit == from) to else digit, place));
        if (rest >= 10) place = try std.math.mul(u64, place, 10);
    }
    return out;
}

fn replaceText(value: u64, r: Command.Replace) ApplyError!u64 {
    var buf: [20]u8 = undefined;
    const shown = std.fmt.bufPrint(&buf, "{d}", .{value}) catch unreachable;
    var out: [128]u8 = undefined;
    const n = std.mem.replacementSize(u8, shown, r.from, r.to);
    if (n > out.len) return error.Overflow;
    _ = std.mem.replace(u8, shown, r.from, r.to, out[0..n]);
    return decimal(out[0..n]);
}

/// The octal digits of `value`, read as a decimal number.
fn toOctalDigits(value: u64) ApplyError!u64 {
    var rest = value;
    var place: u64 = 1;
    var out: u64 = 0;
    while (rest != 0) : (rest /= 8) {
        out = try std.math.add(u64, out, try std.math.mul(u64, rest % 8, place));
        if (rest >= 8) place = try std.math.mul(u64, place, 10);
    }
    return out;
}

/// Presses every button in order, starting from `start`.
pub fn run(start: u64, cmds: []const Command) ApplyError!u64 {
    var value = start;
    for (cmds) |cmd| value = try apply(value, cmd);
    return value;
}

/// Sum of the distinct values reachable from `start` in exactly `presses` presses,
/// any button any number of times.
pub const Reachable = struct { count: usize, sum: u64 };

/// Every value reachable from `start` with any number of presses on a screen that shows
/// at most `max` (e.g. 9999). A press that would go past `max` does nothing.
pub fn reachableCapped(comptime max: u32, start: u32, cmds: []const Command) error{TooManyButtons}!Reachable {
    comptime std.debug.assert(max < std.math.maxInt(u16));
    std.debug.assert(start <= max);
    var ops_buf: [64]Op = undefined;
    if (cmds.len > ops_buf.len) return error.TooManyButtons;
    const ops = ops_buf[0..cmds.len];
    for (ops, cmds) |*op, cmd| op.* = Op.compile(max, cmd);

    var seen: [max + 1]bool = @splat(false);
    var queue: [max + 1]u16 = undefined;
    queue[0] = @intCast(start);
    seen[start] = true;
    var sum: u64 = start;
    var level_start: usize = 0;
    var tail: usize = 1;
    // Level by level, one button at a time, so each inner loop is specialised to one op.
    while (level_start < tail) {
        const level_end = tail;
        for (ops) |op| switch (op) {
            inline else => |payload, tag| {
                const known = @unionInit(Op, @tagName(tag), payload);
                for (queue[level_start..level_end]) |v| {
                    const next = known.run(max, v);
                    if (next > max or seen[next]) continue;
                    seen[next] = true;
                    queue[tail] = @intCast(next);
                    tail += 1;
                    sum += next;
                }
            },
        };
        level_start = level_end;
    }
    return .{ .count = tail, .sum = sum };
}

/// A button pre-processed for a screen capped at `max`: operands are clamped to `max + 1`,
/// so with inputs <= max every result fits in a u32 and anything too big lands above `max`.
const Op = union(enum) {
    append: struct { scale: u32, tail: u32 },
    multiply: u32,
    divide: u32,
    oct,
    bksp,
    digit: [10]u8,
    generic: Command,

    fn compile(comptime max: u32, cmd: Command) Op {
        const cap = max + 1;
        return switch (cmd) {
            .append => |d| blk: {
                var scale: u32 = 1;
                for (d) |_| scale = @min(scale * 10, cap);
                const tail = std.fmt.parseInt(u32, d, 10) catch cap;
                break :blk .{ .append = .{ .scale = scale, .tail = @min(tail, cap) } };
            },
            .multiply => |n| .{ .multiply = @intCast(@min(n, cap)) },
            .divide => |n| .{ .divide = @intCast(@min(n, cap)) },
            .oct => .oct,
            .bksp => .bksp,
            .replace => |r| if (r.from.len == 1 and r.to.len == 1) blk: {
                var map: [10]u8 = .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9 };
                map[r.from[0] - '0'] = r.to[0] - '0';
                break :blk .{ .digit = map };
            } else .{ .generic = cmd },
        };
    }

    inline fn run(op: Op, comptime max: u32, v: u32) u32 {
        return switch (op) {
            .append => |a| if (v == 0) a.tail else v * a.scale + a.tail,
            .multiply => |n| v * n,
            .divide => |n| v / n,
            .bksp => v / 10,
            .oct => blk: {
                var rest = v;
                var place: u32 = 1;
                var out: u32 = 0;
                while (rest != 0) : (rest >>= 3) {
                    out += (rest & 7) * place;
                    place *= 10;
                }
                break :blk out;
            },
            .digit => |map| blk: {
                if (v == 0) break :blk map[0];
                var rest = v;
                var place: u32 = 1;
                var out: u32 = 0;
                while (rest != 0) : (rest /= 10) {
                    out += map[rest % 10] * place;
                    place *= 10;
                }
                break :blk out;
            },
            .generic => |cmd| @intCast(@min(apply(v, cmd) catch max + 1, max + 1)),
        };
    }
};

/// Straightforward version of reachableCapped, kept to check the fast one.
fn reachableCappedReference(comptime max: u64, start: u64, cmds: []const Command) Reachable {
    var seen: [max + 1]bool = @splat(false);
    var queue: [max + 1]u64 = undefined;
    queue[0] = start;
    seen[start] = true;
    var head: usize = 0;
    var tail: usize = 1;
    while (head < tail) : (head += 1) {
        for (cmds) |cmd| {
            const next = apply(queue[head], cmd) catch continue;
            if (next > max or seen[next]) continue;
            seen[next] = true;
            queue[tail] = next;
            tail += 1;
        }
    }
    var sum: u64 = 0;
    for (queue[0..tail]) |v| sum += v;
    return .{ .count = tail, .sum = sum };
}

pub fn sumReachable(gpa: std.mem.Allocator, start: u64, cmds: []const Command, presses: usize) !u64 {
    var current: std.AutoArrayHashMapUnmanaged(u64, void) = .empty;
    defer current.deinit(gpa);
    var next: std.AutoArrayHashMapUnmanaged(u64, void) = .empty;
    defer next.deinit(gpa);
    try current.put(gpa, start, {});

    for (0..presses) |_| {
        next.clearRetainingCapacity();
        for (current.keys()) |v| {
            for (cmds) |cmd| try next.put(gpa, try apply(v, cmd), {});
        }
        std.mem.swap(@TypeOf(current), &current, &next);
    }

    var total: u64 = 0;
    for (current.keys()) |v| total += v;
    return total;
}

fn decimal(s: []const u8) ApplyError!u64 {
    return std.fmt.parseInt(u64, s, 10) catch |e| switch (e) {
        error.Overflow => error.Overflow,
        error.InvalidCharacter => unreachable,
    };
}

fn isDigits(s: []const u8) bool {
    if (s.len == 0) return false;
    for (s) |c| if (!std.ascii.isDigit(c)) return false;
    return true;
}

fn digits(raw: []const u8) ParseError![]const u8 {
    const s = std.mem.trim(u8, raw, " \t");
    return if (isDigits(s)) s else error.InvalidNumber;
}

fn number(raw: []const u8) ParseError!u64 {
    return std.fmt.parseInt(u64, try digits(raw), 10) catch |e| switch (e) {
        error.Overflow => error.Overflow,
        error.InvalidCharacter => error.InvalidNumber,
    };
}

const testing = std.testing;

test "parseCommand: each rule" {
    try testing.expectEqualStrings("10", (try parseCommand("10")).append);
    try testing.expectEqual(@as(u64, 11), (try parseCommand("*11")).multiply);
    try testing.expectEqual(@as(u64, 7), (try parseCommand("/7")).divide);
    const r = (try parseCommand("1->8")).replace;
    try testing.expectEqualStrings("1", r.from);
    try testing.expectEqualStrings("8", r.to);
    try testing.expectEqual(Command.oct, try parseCommand("oct"));
    try testing.expectEqual(Command.bksp, try parseCommand("bksp"));
}

test "parseCommand: errors" {
    try testing.expectError(error.EmptyCommand, parseCommand(""));
    try testing.expectError(error.InvalidCommand, parseCommand("abc"));
    try testing.expectError(error.InvalidNumber, parseCommand("*"));
    try testing.expectError(error.InvalidNumber, parseCommand("1->"));
    try testing.expectError(error.DivideByZero, parseCommand("/0"));
    try testing.expectError(error.Overflow, parseCommand("*99999999999999999999999"));
}

test "parseAll: mixed text" {
    const gpa = testing.allocator;
    const cmds = try parseAll(gpa, "[3] [*11]\n[/7] [12->5] [oct] [bksp]");
    defer gpa.free(cmds);
    try testing.expectEqual(@as(usize, 6), cmds.len);
    try testing.expectEqualStrings("3", cmds[0].append);
    try testing.expectEqual(@as(u64, 11), cmds[1].multiply);
    try testing.expectEqual(@as(u64, 7), cmds[2].divide);
    try testing.expectEqualStrings("12", cmds[3].replace.from);
    try testing.expectEqualStrings("5", cmds[3].replace.to);
    try testing.expectEqual(Command.oct, cmds[4]);
    try testing.expectEqual(Command.bksp, cmds[5]);

    try testing.expectError(error.UnterminatedBracket, parseAll(gpa, "[3] [*1"));
}

test "apply: examples from the rules" {
    const P = struct {
        fn press(v: u64, src: []const u8) !u64 {
            return apply(v, try parseCommand(src));
        }
    };
    try testing.expectEqual(@as(u64, 3), try P.press(0, "3"));
    try testing.expectEqual(@as(u64, 33), try P.press(3, "3"));
    try testing.expectEqual(@as(u64, 0), try P.press(0, "*11"));
    try testing.expectEqual(@as(u64, 1353), try P.press(123, "*11"));
    try testing.expectEqual(@as(u64, 16), try P.press(118, "/7"));
    try testing.expectEqual(@as(u64, 2), try P.press(16, "/7"));
    try testing.expectEqual(@as(u64, 808), try P.press(101, "1->8"));
    try testing.expectEqual(@as(u64, 8), try P.press(0, "0->8"));
    try testing.expectEqual(@as(u64, 173), try P.press(123, "oct"));
    try testing.expectEqual(@as(u64, 255), try P.press(173, "oct"));
    try testing.expectEqual(@as(u64, 2), try P.press(26, "bksp"));
    try testing.expectEqual(@as(u64, 0), try P.press(2, "bksp"));
    try testing.expectEqual(@as(u64, 0), try P.press(0, "bksp"));
    try testing.expectError(error.Overflow, P.press(18446744073709551615, "9"));
}

test "sumReachable" {
    const gpa = testing.allocator;
    const cmds = try parseAll(gpa, "[1] [*2]");
    defer gpa.free(cmds);
    // 0 -> {1, 0} -> {11, 2, 1, 0}
    try testing.expectEqual(@as(u64, 14), try sumReachable(gpa, 0, cmds, 2));
}

test "apply: fast paths match text version" {
    var prng = std.Random.DefaultPrng.init(5);
    const rnd = prng.random();
    var buf: [40]u8 = undefined;
    for (0..20000) |_| {
        const v = rnd.uintLessThan(u64, 1_000_000_000_000);
        const from = rnd.uintLessThan(u8, 10);
        const to = rnd.uintLessThan(u8, 10);
        const r: Command.Replace = .{ .from = &.{'0' + from}, .to = &.{'0' + to} };
        try testing.expectEqual(try replaceText(v, r), try replaceDigit(v, from, to));

        const oct_text = try std.fmt.bufPrint(&buf, "{o}", .{v});
        try testing.expectEqual(try decimal(oct_text), try toOctalDigits(v));

        const d = try std.fmt.bufPrint(buf[20..], "{d}", .{rnd.uintLessThan(u64, 1000)});
        const joined = try std.fmt.bufPrint(&buf, "{d}{s}", .{ v, d });
        const want = if (v == 0) try decimal(d) else try decimal(joined);
        try testing.expectEqual(want, try apply(v, .{ .append = d }));
    }
    try testing.expectError(error.Overflow, apply(std.math.maxInt(u64), .oct));
    try testing.expectError(error.Overflow, apply(std.math.maxInt(u64), .{ .replace = .{ .from = "1", .to = "9" } }));
}

test "reachableCapped" {
    const gpa = testing.allocator;
    const cmds = try parseAll(gpa, "[1] [*2]");
    defer gpa.free(cmds);
    // 0, 1, 2, 11, 4, 12, 21, 22, 111, ... all values made of 1s and doublings up to 99
    var want_count: usize = 0;
    var want_sum: u64 = 0;
    var frontier: [100]bool = @splat(false);
    frontier[0] = true;
    var changed = true;
    while (changed) {
        changed = false;
        for (0..100) |v| if (frontier[v]) {
            for ([_]u64{ if (v == 0) 1 else v * 10 + 1, v * 2 }) |n| if (n <= 99 and !frontier[n]) {
                frontier[n] = true;
                changed = true;
            };
        };
    }
    for (frontier, 0..) |f, v| if (f) {
        want_count += 1;
        want_sum += v;
    };
    const got = try reachableCapped(99, 0, cmds);
    try testing.expectEqual(want_count, got.count);
    try testing.expectEqual(want_sum, got.sum);
}

test "reachableCapped matches reference" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(9);
    const rnd = prng.random();
    const pool = [_][]const u8{
        "bksp", "oct", "0", "7", "12", "00005", "123456", "*2", "*6", "*13", "*100000",
        "/2", "/3", "/10", "/99999", "1->9", "0->5", "9->0", "3->3", "12->4", "0->00", "5->123",
    };
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    for (0..300) |_| {
        text.clearRetainingCapacity();
        for (0..rnd.intRangeAtMost(usize, 1, 9)) |_| {
            try text.print(gpa, "[{s}] ", .{pool[rnd.uintLessThan(usize, pool.len)]});
        }
        const cmds = try parseAll(gpa, text.items);
        defer gpa.free(cmds);
        const want9999 = reachableCappedReference(9999, 0, cmds);
        const got9999 = try reachableCapped(9999, 0, cmds);
        try testing.expectEqual(want9999.count, got9999.count);
        try testing.expectEqual(want9999.sum, got9999.sum);
        const want99 = reachableCappedReference(99, 0, cmds);
        const got99 = try reachableCapped(99, 0, cmds);
        try testing.expectEqual(want99.count, got99.count);
        try testing.expectEqual(want99.sum, got99.sum);
    }
}

test "format round-trips" {
    var buf: [64]u8 = undefined;
    for ([_][]const u8{ "[10]", "[*11]", "[/7]", "[1->8]", "[oct]", "[bksp]" }) |src| {
        const s = try std.fmt.bufPrint(&buf, "{f}", .{try parseCommand(src[1 .. src.len - 1])});
        try testing.expectEqualStrings(src, s);
    }
}
