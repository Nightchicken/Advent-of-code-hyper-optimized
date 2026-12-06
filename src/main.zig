const std = @import("std");
const Io = std.Io;
const day5 = @import("day5.zig");
const day6 = @import("day6.zig");

const Entry = struct { val: u32, count: u32 };

pub fn dayOne(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    const content = try Io.Dir.cwd().readFileAlloc(io, "inputs/file.txt", gpa, .unlimited);
    defer gpa.free(content);

    var counts: [1000]u32 = @splat(0);
    var val: u32 = 0;
    var in_num = false;
    for (content) |c| {
        if (c >= '0' and c <= '9') {
            val = val * 10 + (c - '0');
            in_num = true;
        } else if (in_num) {
            counts[val] += 1;
            val = 0;
            in_num = false;
        }
    }
    if (in_num) counts[val] += 1;

    var top: [3]Entry = @splat(.{ .val = 0, .count = 0 });
    var bottom: [3]Entry = @splat(.{ .val = 0, .count = std.math.maxInt(u32) });
    for (counts, 0..) |count, v| {
        if (count == 0) continue;
        const entry: Entry = .{ .val = @intCast(v), .count = count };
        var e = entry;
        for (&top) |*slot| {
            if (e.count > slot.count) std.mem.swap(Entry, slot, &e);
        }
        e = entry;
        for (&bottom) |*slot| {
            if (e.count < slot.count) std.mem.swap(Entry, slot, &e);
        }
    }

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    const a1 = @as(u64, top[0].val) * top[1].val * top[2].val;
    const a2 = @as(u64, bottom[0].val) * bottom[1].val * bottom[2].val;
    try stdout.print("{d}\n", .{a1});
    try stdout.print("{d}\n", .{a2});
    try stdout.flush();
}

fn WheelDistance(text: []const u8) u32 {
    var previous: u8 = 0;
    var distance: u32 = 0;
    for (text) |c| {
        const a: u8 = switch (c) {
            'r' => 0,
            'o' => 1,
            'y' => 2,
            'g' => 3,
            'b' => 4,
            'v' => 5,
            else => continue,
        };
        const step = (a + 6 - previous) % 6;
        distance += if (step == 0) 6 else step;
        previous = a;
    }
    return distance;
}

pub fn dayTwo(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const content = try Io.Dir.cwd().readFileAlloc(io, "inputs/file2.txt", gpa, .unlimited);
    defer gpa.free(content);

    const original = WheelDistance(content);

    const order = "rvbgyo";
    var counts: [256]usize = @splat(0);
    for (content) |c| counts[c] += 1;
    var sorted: std.ArrayList(u8) = .empty;
    defer sorted.deinit(gpa);
    for (order) |colour| try sorted.appendNTimes(gpa, colour, counts[colour]);
    try sorted.append(gpa, '\n');
    try Io.Dir.cwd().writeFile(io, .{ .sub_path = "inputs/file3.txt", .data = sorted.items });

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    try stdout.print("file2 distance: {d}\n", .{original});
    try stdout.print("file3 (sorted) distance: {d}\n", .{WheelDistance(sorted.items)});
    try stdout.flush();
}

pub fn dayThree(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const content = try Io.Dir.cwd().readFileAlloc(io, "inputs/file4.txt", gpa, .unlimited);
    defer gpa.free(content);

    const axis_aligned_squares = try AxisAlignedCountSquares(gpa, content);
    const squares = try CountSquares(gpa, content);

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    try stdout.print("AA squares: {d}\n", .{axis_aligned_squares});
    try stdout.print("squares: {d}\n", .{squares});
    try stdout.flush();
}
noinline fn CountSquares(gpa: std.mem.Allocator, text: []const u8) !u64 {
    var rows: std.ArrayList([]const u8) = .empty;
    defer rows.deinit(gpa);
    var w: usize = 0;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        const row = std.mem.trimEnd(u8, line, "\r");
        if (row.len == 0) continue;
        try rows.append(gpa, row);
        w = @max(w, row.len);
    }
    const h = rows.items.len;
    if (h < 2 or w < 2) return 0;

    // 16 zero bytes after each bitset let an 8-byte window start anywhere in it.
    const row_stride = (w + 7) / 8 + 16;
    const col_stride = (h + 7) / 8 + 16;
    const n_diags = h + w - 1;
    // Diagonal j keeps row r at bit r + diag_shift - j/2. q' moves two diagonals and one row
    // per step, so its window then starts at the same bit of every diagonal it visits.
    const diag_shift = (h + w) / 2;
    const diag_stride = (h + diag_shift + 7) / 8 + 16;
    const buf = try gpa.alloc(u8, h * row_stride + w * col_stride + n_diags * diag_stride);
    defer gpa.free(buf);
    @memset(buf, 0);
    const row_bits = buf[0 .. h * row_stride];
    const col_bits = buf[h * row_stride ..][0 .. w * col_stride];
    const diag_bits = buf[h * row_stride + w * col_stride ..];

    for (rows.items, 0..) |row, r| {
        var start: usize = 0;
        while (start < row.len) : (start += 32) {
            var mask = hashMask(row[start..]);
            while (mask != 0) : (mask &= mask - 1) {
                const c = start + @ctz(mask);
                row_bits[r * row_stride + c / 8] |= @as(u8, 1) << @intCast(c % 8);
                col_bits[c * col_stride + r / 8] |= @as(u8, 1) << @intCast(r % 8);
                const j = r + w - 1 - c;
                const db = r + diag_shift - j / 2;
                diag_bits[j * diag_stride + db / 8] |= @as(u8, 1) << @intCast(db % 8);
            }
        }
    }

    var count: u64 = 0;
    for (0..h - 1) |r| {
        const row = row_bits[r * row_stride ..];
        var byte: usize = 0;
        while (byte * 8 < w) : (byte += 8) {
            var word = std.mem.readInt(u64, row[byte..][0..8], .little);
            while (word != 0) : (word &= word - 1) {
                const c = byte * 8 + @ctz(word);
                if (c >= w) break;
                const pa = (r * row_stride) * 8 + c + 1;
                const pb = (h * row_stride + c * col_stride) * 8 + r + 1;
                const j = r + w - 1 - c;
                const pd = (h * row_stride + w * col_stride + j * diag_stride) * 8 + r + 1 + diag_shift - j / 2;
                count += squaresFrom(.{
                    .a = buf.ptr + pa / 8,
                    .b = buf.ptr + pb / 8,
                    .d = buf.ptr + pd / 8,
                    .sa = @intCast(pa % 8),
                    .sb = @intCast(pb % 8),
                    .sd = @intCast(pd % 8),
                    .a_step = row_stride,
                    .b_step = col_stride,
                    .d_step = 2 * diag_stride,
                    .rows_left = h - 1 - r,
                    .wc = w - 1 - c,
                    .n = @min(r + c, h - 2) - r + 1,
                });
            }
        }
    }
    return count;
}

/// Bit i set when s[i] == '#', for the first 32 bytes of s.
fn hashMask(s: []const u8) u32 {
    if (s.len >= 32) {
        const v: @Vector(32, u8) = s[0..32].*;
        return @bitCast(v == @as(@Vector(32, u8), @splat('#')));
    }
    var m: u32 = 0;
    for (s, 0..) |ch, i| m |= @as(u32, @intFromBool(ch == '#')) << @intCast(i);
    return m;
}

const SquareScan = struct {
    a: [*]const u8,
    b: [*]const u8,
    d: [*]const u8,
    sa: u6,
    sb: u6,
    sd: u6,
    a_step: usize,
    b_step: usize,
    d_step: usize,
    rows_left: usize,
    wc: usize,
    n: usize,
};

/// All squares with corner p, one r2 per step. Each corner's window keeps its bit offset,
/// so a step only moves three pointers: q down a row, p' back a column, q' on two diagonals.
noinline fn squaresFrom(s: SquareScan) u64 {
    var a = s.a;
    var b = s.b;
    var d = s.d;
    const sd = s.sd;
    var rows_left = s.rows_left;
    var count: u64 = 0;
    for (0..s.n) |_| {
        const max_dc = @min(rows_left, s.wc);
        count += tri(a, s.sa, b, s.sb, d, sd, 0);
        if (max_dc > 56) {
            count += tri(a, s.sa, b, s.sb, d, sd, 7);
            if (max_dc > 112) count += tri(a, s.sa, b, s.sb, d, sd, 14);
        }
        a += s.a_step;
        b -= s.b_step;
        d += s.d_step;
        rows_left -= 1;
    }
    return count;
}

/// Squares among 56 values of dc: AND of the three corner windows, `off` bytes in.
inline fn tri(a: [*]const u8, sa: u6, b: [*]const u8, sb: u6, d: [*]const u8, sd: u6, comptime off: usize) u64 {
    const x = (load64(a + off) >> sa) & (load64(b + off) >> sb) & (load64(d + off) >> sd);
    return @popCount(x & ((1 << 56) - 1));
}

inline fn load64(p: [*]const u8) u64 {
    return std.mem.readInt(u64, p[0..8], .little);
}

noinline fn AxisAlignedCountSquares(gpa: std.mem.Allocator, text: []const u8) !u64 {
    var rows: std.ArrayList([]const u8) = .empty;
    defer rows.deinit(gpa);
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| {
        const row = std.mem.trimEnd(u8, line, "\r");
        if (row.len > 0) try rows.append(gpa, row);
    }

    var cols: std.ArrayList(usize) = .empty;
    defer cols.deinit(gpa);

    var count: u64 = 0;
    for (rows.items, 0..) |row, r| {
        cols.clearRetainingCapacity();
        for (row, 0..) |ch, c| {
            if (ch == '#') try cols.append(gpa, c);
        }
        for (cols.items, 0..) |c1, i| {
            for (cols.items[i + 1 ..]) |c2| {
                const r2 = r + (c2 - c1);
                if (r2 >= rows.items.len) break;
                const other = rows.items[r2];
                if (c2 < other.len and other[c1] == '#' and other[c2] == '#') count += 1;
            }
        }
    }
    return count;
}

const max_unit = 256;

/// Fewest instructions for a barcode: the printer repeats the instructions until the barcode
/// is full (the last copy may be cut short), so `p` works when each position `i % p` sees at
/// most one known colour. '?' matches anything. Each colour needs its own slot, so the search
/// starts at the number of distinct colours.
fn unitCost(s: []const u8) u64 {
    if (s.len == 0) return 0;
    var colours: u32 = 0;
    for (s) |ch| {
        if (ch != '?') colours |= @as(u32, 1) << @intCast((ch -% 'a') & 31);
    }
    var p: usize = @max(1, @popCount(colours));
    while (p < @min(s.len, max_unit)) : (p += 1) {
        if (fits(s, p)) return p;
    }
    return s.len;
}

fn fits(s: []const u8, p: usize) bool {
    var unit: [max_unit]u8 = undefined;
    @memset(unit[0..p], '?');
    var slot: usize = 0;
    for (s) |ch| {
        if (ch != '?') {
            if (unit[slot] == '?') {
                unit[slot] = ch;
            } else if (unit[slot] != ch) return false;
        }
        slot += 1;
        if (slot == p) slot = 0;
    }
    return true;
}

/// Memoises unitCost by colour pattern: colours are renamed in order of first appearance
/// (rgr? and byb? both become 010?), since the cost only depends on which colours match.
const PatternCache = struct {
    const bits = 11;
    keys: [1 << bits]u32 = @splat(0),
    vals: [1 << bits]u8 = undefined,
    used: usize = 0,

    /// 3 bits per character (colour index 0-5, '?' = 7) plus the length; 0 is never a key.
    fn key(s: []const u8) ?u32 {
        if (s.len > 8) return null;
        var names: [32]u8 = @splat(0xff);
        var next: u8 = 0;
        var k: u32 = @as(u32, @intCast(s.len)) << 24;
        for (s, 0..) |ch, i| {
            const sym: u32 = if (ch == '?') 7 else blk: {
                const slot = &names[(ch -% 'a') & 31];
                if (slot.* == 0xff) {
                    slot.* = next;
                    next += 1;
                }
                break :blk slot.*;
            };
            k |= sym << @intCast(3 * i);
        }
        return k;
    }

    fn cost(self: *PatternCache, s: []const u8) u64 {
        const k = key(s) orelse return unitCost(s);
        var i = (k *% 0x9E3779B1) >> (32 - bits);
        while (self.keys[i] != 0) : (i = (i + 1) & ((1 << bits) - 1)) {
            if (self.keys[i] == k) return self.vals[i];
        }
        const c = unitCost(s);
        if (self.used * 2 < self.keys.len) { // stay under half full so probes stay short
            self.keys[i] = k;
            self.vals[i] = @intCast(c);
            self.used += 1;
        }
        return c;
    }
};

/// Bitsets for one long barcode, built 64 bytes at a time: one row per colour plus `known`.
/// `keep` marks the bytes that belong to the barcode; the rest (newlines) are squeezed out
/// with pext, so a byte's bit lands at its position in the barcode, not in the file.
const Barcode = struct {
    const colour_names = "roygbv";
    bits: []u64,
    words: usize,
    len: usize = 0,
    present: u8 = 0,

    fn init(gpa: std.mem.Allocator, max_len: usize) !Barcode {
        const words = max_len / 64 + 2; // the extra zero words let a window start anywhere
        const bits = try gpa.alloc(u64, words * 7);
        @memset(bits, 0);
        return .{ .bits = bits, .words = words };
    }

    fn deinit(self: Barcode, gpa: std.mem.Allocator) void {
        gpa.free(self.bits);
    }

    fn add(self: *Barcode, chunk: @Vector(64, u8), keep: u64) void {
        var known: u64 = 0;
        inline for (colour_names, 0..) |name, c| {
            const m = pext(byteMask(chunk, name), keep);
            self.append(c, m);
            known |= m;
            self.present |= @as(u8, @intFromBool(m != 0)) << c;
        }
        self.append(6, known);
        self.len += @popCount(keep);
    }

    fn append(self: *Barcode, row: usize, m: u64) void {
        const r = self.bits[row * self.words ..];
        const w = self.len / 64;
        const sh: u6 = @intCast(self.len % 64);
        r[w] |= m << sh;
        r[w + 1] |= (m >> 1) >> (63 - sh);
    }

    /// unitCost for the whole barcode. `p` works when no shift d = p, 2p, 3p, ... lines up
    /// two different known colours (checking only d = p misses r?y, since '?' matches both
    /// ends). Each shift's result is kept because p = 2, 3, 6 all test d = 6.
    fn period(self: Barcode, gpa: std.mem.Allocator) !u64 {
        const n = self.len;
        if (n == 0) return 0;
        const State = enum(u8) { unknown, ok, clash };
        const shifts = try gpa.alloc(State, n);
        defer gpa.free(shifts);
        @memset(shifts, .unknown);

        var p: usize = @max(1, @popCount(self.present));
        outer: while (p < n) : (p += 1) {
            var d = p;
            while (d < n) : (d += p) {
                if (shifts[d] == .unknown) shifts[d] = if (shiftClashes(self.bits, self.words, n, d)) .clash else .ok;
                if (shifts[d] == .clash) continue :outer;
            }
            return p;
        }
        return n;
    }
};

/// Is there an i with s[i + d] of colour c and s[i] a known colour other than c?
/// Checks 64 positions per word and stops at the first clash.
fn shiftClashes(bits: []const u64, words: usize, n: usize, d: usize) bool {
    const known = bits[6 * words ..];
    const sh: u6 = @intCast(d % 64);
    var w: usize = 0;
    while (w * 64 < n - d) : (w += 1) {
        const j = w + d / 64;
        var bad: u64 = 0;
        inline for (0..6) |c| {
            const col = bits[c * words ..];
            const ahead = (col[j] >> sh) | ((col[j + 1] << 1) << (63 - sh));
            bad |= ahead & known[w] & ~col[w];
        }
        if (bad != 0) return true;
    }
    return false;
}

inline fn byteMask(chunk: @Vector(64, u8), ch: u8) u64 {
    return @bitCast(chunk == @as(@Vector(64, u8), @splat(ch)));
}

/// The first 64 bytes of `s`, zero-padded; `valid` marks the real ones.
inline fn loadChunk(s: []const u8, valid: *u64) @Vector(64, u8) {
    if (s.len >= 64) {
        valid.* = ~@as(u64, 0);
        return s[0..64].*;
    }
    var buf: [64]u8 = @splat(0);
    @memcpy(buf[0..s.len], s);
    valid.* = (@as(u64, 1) << @intCast(s.len)) - 1;
    return buf;
}

/// Gather the bits of x where mask is set into the low bits.
inline fn pext(x: u64, mask: u64) u64 {
    if (comptime std.Target.x86.featureSetHas(@import("builtin").cpu.features, .bmi2)) {
        return asm ("pext %[mask], %[x], %[out]"
            : [out] "=r" (-> u64),
            : [x] "r" (x),
              [mask] "r" (mask),
        );
    }
    var out: u64 = 0;
    var m = mask;
    var i: u6 = 0;
    while (m != 0) : (m &= m - 1) {
        out |= ((x >> @intCast(@ctz(m))) & 1) << i;
        i +%= 1;
    }
    return out;
}

/// unitCost for a long barcode with no line breaks.
fn wildPeriod(gpa: std.mem.Allocator, s: []const u8) !u64 {
    var code = try Barcode.init(gpa, s.len);
    defer code.deinit(gpa);
    var i: usize = 0;
    while (i < s.len) : (i += 64) {
        var valid: u64 = undefined;
        const chunk = loadChunk(s[i..], &valid);
        code.add(chunk, valid);
    }
    return code.period(gpa);
}

pub fn dayFour(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const content = try Io.Dir.cwd().readFileAlloc(io, "inputs/file5.txt", gpa, .unlimited);
    defer gpa.free(content);

    // One pass for both parts: each 64-byte chunk's newline mask gives part 1 its line ends,
    // and the other bytes go straight into the part 2 bitsets.
    var cache: PatternCache = .{};
    var total: u64 = 0;
    var code = try Barcode.init(gpa, content.len);
    defer code.deinit(gpa);
    var line_start: usize = 0;
    var i: usize = 0;
    while (i < content.len) : (i += 64) {
        var valid: u64 = undefined;
        const chunk = loadChunk(content[i..], &valid);
        var breaks = (byteMask(chunk, '\n') | byteMask(chunk, '\r')) & valid;
        code.add(chunk, valid & ~breaks);
        while (breaks != 0) : (breaks &= breaks - 1) {
            const end = i + @ctz(breaks);
            if (end > line_start) total += cache.cost(content[line_start..end]);
            line_start = end + 1;
        }
    }
    if (content.len > line_start) total += cache.cost(content[line_start..]);
    const whole = try code.period(gpa);

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    try stdout.print("unit cost: {d}\n", .{total});
    try stdout.print("whole file: {d}\n", .{whole});
    try stdout.flush();
}

test "unitCost" {
    const cases = [_]struct { []const u8, u64 }{
        .{ "?rv", 2 },
        .{ "o??v???y", 5 },
        .{ "??bg?v??", 4 },
        .{ "??b?????", 1 },
        .{ "???", 1 },
        .{ "vvvvv", 1 },
        .{ "rbcrbc", 3 },
        .{ "rbcrb", 3 }, // last copy cut short
        .{ "ovyvoovy", 5 }, // runs don't merge
        .{ "r?y", 3 },
    };
    for (cases) |c| try std.testing.expectEqual(c[1], unitCost(c[0]));
}

pub fn dayFive(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const content = try Io.Dir.cwd().readFileAlloc(io, "inputs/file6.txt", gpa, .unlimited);
    defer gpa.free(content);

    const cmds = try day5.parseAll(gpa, content);
    defer gpa.free(cmds);

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    const start: u64 = 0;
    try stdout.print("sum of values in 3 presses: {d}\n", .{try day5.sumReachable(gpa, start, cmds, 3)});
    const all = try day5.reachableCapped(9999, start, cmds);
    try stdout.print("4-digit screen: {d} values, sum {d}\n", .{ all.count, all.sum });
    try stdout.flush();
}

pub fn daySix(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;

    var buffer: [1024]u8 = undefined;
    var stdout_writer = Io.File.stdout().writerStreaming(io, &buffer);
    const stdout = &stdout_writer.interface;
    defer stdout.flush() catch {};

    const content = Io.Dir.cwd().readFileAlloc(io, "inputs/file7.txt", gpa, .unlimited) catch |e| switch (e) {
        error.FileNotFound => return stdout.writeAll("day 6: inputs/file7.txt not found\n"),
        else => return e,
    };
    defer gpa.free(content);

    var grid = try day6.Grid.parse(gpa, content);
    defer grid.deinit(gpa);
    const middle = try grid.middle(gpa);
    try stdout.print("middle light: {d}\n", .{middle});

    const anchors = [_]day6.Anchor{
        .{ .id = 1, .at = .{ .x = 47, .y = 30 } },
        .{ .id = 2, .at = .{ .x = 29, .y = 59 } },
        .{ .id = 3, .at = .{ .x = 56, .y = 35 } },
    };
    const placed = try day6.place(&grid, gpa, &anchors);
    defer placed.deinit(gpa);
    const mid = placed.at[grid.indexOf(middle).?];
    try stdout.print("grid spans {d},{d} to {d},{d}; middle light at {d},{d}\n", .{
        placed.min.x, placed.min.y, placed.max.x, placed.max.y, mid.x, mid.y,
    });
    const target: u64 = 2026;
    if (grid.indexOf(target)) |i| {
        try stdout.print("light {d} at {d},{d}\n", .{ target, placed.at[i].x, placed.at[i].y });
    } else try stdout.print("light {d} not in grid\n", .{target});
}

pub fn main(init: std.process.Init) !void {
    try dayOne(init);
    try dayTwo(init);
    try dayThree(init);
    try dayFour(init);
    try dayFive(init);
    try daySix(init);
}

test "PatternCache matches unitCost" {
    var prng = std.Random.DefaultPrng.init(3);
    const rnd = prng.random();
    var cache: PatternCache = .{};
    var buf: [10]u8 = undefined;
    for (0..20000) |_| {
        const line = buf[0..rnd.intRangeAtMost(usize, 1, buf.len)];
        for (line) |*ch| ch.* = "roygbv?"[rnd.uintLessThan(usize, 7)];
        try std.testing.expectEqual(unitCost(line), cache.cost(line));
    }
}

test "CountSquares matches brute force" {
    const gpa = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(7);
    const rnd = prng.random();
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    for (0..200) |_| {
        const h = rnd.intRangeAtMost(usize, 1, 70);
        const w = rnd.intRangeAtMost(usize, 1, 150);
        const density = rnd.intRangeAtMost(u8, 5, 60);
        text.clearRetainingCapacity();
        var grid: [70][150]bool = undefined;
        for (0..h) |r| {
            for (0..w) |c| {
                grid[r][c] = rnd.uintLessThan(u8, 100) < density;
                try text.append(gpa, if (grid[r][c]) '#' else '.');
            }
            try text.append(gpa, '\n');
        }
        var want: u64 = 0;
        for (0..h) |r| for (0..w) |c| {
            if (!grid[r][c]) continue;
            for (0..h - r) |dr| for (1..w - c) |dc| {
                const r3 = r + dc;
                const r4 = r + dr + dc;
                if (r4 >= h or c < dr) continue;
                if (grid[r + dr][c + dc] and grid[r3][c - dr] and grid[r4][c + dc - dr]) want += 1;
            };
        };
        try std.testing.expectEqual(want, try CountSquares(gpa, text.items));
    }
}

test "wildPeriod matches unitCost" {
    const gpa = std.testing.allocator;
    var prng = std.Random.DefaultPrng.init(11);
    const rnd = prng.random();
    var buf: [250]u8 = undefined;
    for (0..3000) |_| {
        const line = buf[0..rnd.intRangeAtMost(usize, 1, buf.len)];
        const unit_len = rnd.intRangeAtMost(usize, 1, line.len);
        const wild = rnd.uintLessThan(u8, 100);
        for (line, 0..) |*ch, i| {
            // mostly a repeated unit with '?' and some noise, so answers aren't all n
            ch.* = if (rnd.uintLessThan(u8, 100) < wild) '?' else "roygbv"[(i % unit_len * 7 + rnd.uintLessThan(usize, 2) * @intFromBool(rnd.uintLessThan(u8, 50) == 0)) % 6];
        }
        try std.testing.expectEqual(unitCost(line), try wildPeriod(gpa, line));
    }
    for ([_][]const u8{ "?rv", "o??v???y", "??bg?v??", "??b?????", "???", "r?y" }) |line| {
        try std.testing.expectEqual(unitCost(line), try wildPeriod(gpa, line));
    }
}

test {
    _ = @import("day5.zig");
    _ = @import("day6.zig");
}
