const std = @import("std");

pub const Error = error{
    InvalidLine,
    IdTooLarge,
    TooManyNeighbours,
    NoMiddle,
    NotAGrid,
    MissingAnchor,
    NoOrientation,
    AmbiguousOrientation,
} || std.mem.Allocator.Error;

pub const Point = struct { x: i64, y: i64 };
pub const Anchor = struct { id: u64, at: Point };

/// Undirected light graph. Lights are stored by index; `ids` maps an index back to its ID
/// and `slot` maps an ID to its index.
pub const Grid = struct {
    ids: std.ArrayList(u64) = .empty,
    adj: std.ArrayList([4]u32) = .empty,
    degree: std.ArrayList(u8) = .empty,
    slot: []u32 = &.{},

    const none = std.math.maxInt(u32);
    /// Largest ID accepted, so `slot` stays a reasonable size.
    pub const max_id = 1 << 24;

    pub fn deinit(self: *Grid, gpa: std.mem.Allocator) void {
        self.ids.deinit(gpa);
        self.adj.deinit(gpa);
        self.degree.deinit(gpa);
        gpa.free(self.slot);
    }

    pub fn indexOf(self: *const Grid, light_id: u64) ?u32 {
        if (light_id >= self.slot.len) return null;
        const i = self.slot[light_id];
        return if (i == none) null else i;
    }

    /// Lines like `5-7,6,2`; blank lines are skipped.
    pub fn parse(gpa: std.mem.Allocator, text: []const u8) Error!Grid {
        // First pass: how many numbers and the largest, to size everything once.
        var numbers: usize = 0;
        var largest: u64 = 0;
        var cur: u64 = 0;
        var in_num = false;
        for (text) |c| {
            if (c >= '0' and c <= '9') {
                cur = @min(cur * 10 + (c - '0'), max_id + 1);
                in_num = true;
            } else if (in_num) {
                numbers += 1;
                largest = @max(largest, cur);
                cur = 0;
                in_num = false;
            }
        }
        if (in_num) {
            numbers += 1;
            largest = @max(largest, cur);
        }
        if (largest > max_id) return error.IdTooLarge;

        var g: Grid = .{};
        errdefer g.deinit(gpa);
        g.slot = try gpa.alloc(u32, largest + 1);
        @memset(g.slot, none);
        try g.ids.ensureTotalCapacity(gpa, numbers);
        try g.adj.ensureTotalCapacity(gpa, numbers);
        try g.degree.ensureTotalCapacity(gpa, numbers);

        var i: usize = 0;
        while (true) {
            skip(text, &i, " \t\r\n");
            if (i == text.len) break;
            const a = g.light(try readId(text, &i));
            skip(text, &i, " \t");
            if (i == text.len or text[i] != '-') return error.InvalidLine;
            i += 1;
            while (true) {
                skip(text, &i, " \t");
                try g.connect(a, g.light(try readId(text, &i)));
                skip(text, &i, " \t\r");
                if (i < text.len and text[i] == ',') {
                    i += 1;
                    continue;
                }
                if (i < text.len and text[i] != '\n') return error.InvalidLine;
                break;
            }
        }
        return g;
    }

    fn light(self: *Grid, light_id: u64) u32 {
        const s = &self.slot[light_id];
        if (s.* == none) {
            s.* = @intCast(self.ids.items.len);
            self.ids.appendAssumeCapacity(light_id);
            self.adj.appendAssumeCapacity(undefined);
            self.degree.appendAssumeCapacity(0);
        }
        return s.*;
    }

    fn connect(self: *Grid, a: u32, b: u32) Error!void {
        if (a == b or self.linked(a, b)) return;
        try self.addHalf(a, b);
        try self.addHalf(b, a);
    }

    fn linked(self: *const Grid, a: u32, b: u32) bool {
        const d = self.degree.items[a];
        return std.mem.indexOfScalar(u32, self.adj.items[a][0..d], b) != null;
    }

    fn addHalf(self: *Grid, a: u32, b: u32) Error!void {
        const d = &self.degree.items[a];
        if (d.* == 4) return error.TooManyNeighbours;
        self.adj.items[a][d.*] = b;
        d.* += 1;
    }

    pub fn neighbours(self: *const Grid, i: u32) []const u32 {
        return self.adj.items[i][0..self.degree.items[i]];
    }

    /// Steps from `from` to every light, written into `dist`.
    fn bfs(self: *const Grid, from: u32, dist: []u32, queue: []u32) void {
        @memset(dist, std.math.maxInt(u32));
        dist[from] = 0;
        queue[0] = from;
        var head: usize = 0;
        var tail: usize = 1;
        while (head < tail) : (head += 1) {
            const v = queue[head];
            for (self.neighbours(v)) |n| {
                if (dist[n] != std.math.maxInt(u32)) continue;
                dist[n] = dist[v] + 1;
                queue[tail] = n;
                tail += 1;
            }
        }
    }

    /// ID of the light in the middle of the grid. Corners are the lights with the fewest
    /// connections; on a grid, steps between lights equal rows plus columns apart, so the
    /// middle is the only light the same number of steps from every corner.
    pub fn middle(self: *const Grid, gpa: std.mem.Allocator) Error!u64 {
        const n = self.ids.items.len;
        if (n == 0) return error.NoMiddle;
        if (n == 1) return self.ids.items[0];

        const min_degree = std.mem.min(u8, self.degree.items);
        var corners: [4]u32 = undefined;
        var corner_count: usize = 0;
        for (self.degree.items, 0..) |d, i| {
            if (d != min_degree) continue;
            if (corner_count == corners.len) return error.NoMiddle;
            corners[corner_count] = @intCast(i);
            corner_count += 1;
        }

        const dist = try gpa.alloc(u32, n * (corner_count + 1));
        defer gpa.free(dist);
        const queue = dist[n * corner_count ..];
        for (corners[0..corner_count], 0..) |c, k| self.bfs(c, dist[k * n ..][0..n], queue);

        var found: ?u32 = null;
        for (0..n) |i| {
            const d0 = dist[i];
            if (d0 == std.math.maxInt(u32)) continue;
            const equal = for (1..corner_count) |k| {
                if (dist[k * n + i] != d0) break false;
            } else true;
            if (!equal) continue;
            if (found != null) return error.NoMiddle;
            found = @intCast(i);
        }
        return self.ids.items[found orelse return error.NoMiddle];
    }
};

pub const Placement = struct {
    /// Coordinates of each light, by index (see `Grid.ids`).
    at: []Point,
    min: Point,
    max: Point,

    pub fn deinit(self: Placement, gpa: std.mem.Allocator) void {
        gpa.free(self.at);
    }
};

/// Row/column of every light, from two adjacent corners c0 and c1:
/// steps(c0) = r + c and steps(c1) = r + (w - 1 - c).
fn layout(g: *const Grid, gpa: std.mem.Allocator) Error![][2]i64 {
    const n = g.ids.items.len;
    const local = try gpa.alloc([2]i64, n);
    errdefer gpa.free(local);
    if (n == 1) {
        local[0] = .{ 0, 0 };
        return local;
    }

    const min_degree = std.mem.min(u8, g.degree.items);
    var corners: [4]u32 = undefined;
    var corner_count: usize = 0;
    for (g.degree.items, 0..) |d, i| {
        if (d != min_degree) continue;
        if (corner_count == corners.len) return error.NotAGrid;
        corners[corner_count] = @intCast(i);
        corner_count += 1;
    }
    if (corner_count < 2) return error.NotAGrid;

    const buf = try gpa.alloc(u32, 3 * n);
    defer gpa.free(buf);
    const d0 = buf[0..n];
    const d1 = buf[n .. 2 * n];
    const queue = buf[2 * n ..];
    g.bfs(corners[0], d0, queue);
    var c1 = corners[1];
    for (corners[2..corner_count]) |c| {
        if (d0[c] < d0[c1]) c1 = c;
    }
    g.bfs(c1, d1, queue);

    const w: i64 = @as(i64, d0[c1]) + 1;
    if (@mod(@as(i64, @intCast(n)), w) != 0) return error.NotAGrid;
    const h: i64 = @divExact(@as(i64, @intCast(n)), w);

    const taken = try gpa.alloc(bool, n);
    defer gpa.free(taken);
    @memset(taken, false);
    for (local, d0, d1) |*rc, a, b| {
        if (a == std.math.maxInt(u32) or b == std.math.maxInt(u32)) return error.NotAGrid;
        const twice_c = @as(i64, a) - @as(i64, b) + w - 1;
        if (@mod(twice_c, 2) != 0) return error.NotAGrid;
        const c = @divExact(twice_c, 2);
        const r = @as(i64, a) - c;
        if (r < 0 or r >= h or c < 0 or c >= w) return error.NotAGrid;
        const cell: usize = @intCast(r * w + c);
        if (taken[cell]) return error.NotAGrid;
        taken[cell] = true;
        rc.* = .{ r, c };
    }
    for (0..n) |i| {
        for (g.neighbours(@intCast(i))) |j| {
            const dr = @abs(local[i][0] - local[j][0]);
            const dc = @abs(local[i][1] - local[j][1]);
            if (dr + dc != 1) return error.NotAGrid;
        }
    }
    return local;
}

/// One of the 8 rotations/flips: optionally swap row and column, then flip either axis.
fn orient(t: u3, rc: [2]i64) Point {
    const u = if (t & 1 != 0) rc[1] else rc[0];
    const v = if (t & 1 != 0) rc[0] else rc[1];
    return .{
        .x = if (t & 2 != 0) -u else u,
        .y = if (t & 4 != 0) -v else v,
    };
}

/// Coordinates of every light, in the one orientation that puts each anchor where it belongs.
pub fn place(g: *const Grid, gpa: std.mem.Allocator, anchors: []const Anchor) Error!Placement {
    if (anchors.len == 0) return error.MissingAnchor;
    const local = try layout(g, gpa);
    defer gpa.free(local);

    var anchor_idx: [8]u32 = undefined;
    if (anchors.len > anchor_idx.len) return error.AmbiguousOrientation;
    for (anchors, 0..) |a, k| anchor_idx[k] = g.indexOf(a.id) orelse return error.MissingAnchor;

    var chosen: ?struct { t: u3, off: Point } = null;
    for (0..8) |ti| {
        const t: u3 = @intCast(ti);
        const p0 = orient(t, local[anchor_idx[0]]);
        const off: Point = .{ .x = anchors[0].at.x - p0.x, .y = anchors[0].at.y - p0.y };
        const fits = for (anchors[1..], anchor_idx[1..anchors.len]) |a, idx| {
            const p = orient(t, local[idx]);
            if (p.x + off.x != a.at.x or p.y + off.y != a.at.y) break false;
        } else true;
        if (!fits) continue;
        if (chosen != null) return error.AmbiguousOrientation;
        chosen = .{ .t = t, .off = off };
    }
    const pick = chosen orelse return error.NoOrientation;

    const at = try gpa.alloc(Point, local.len);
    var min: Point = .{ .x = std.math.maxInt(i64), .y = std.math.maxInt(i64) };
    var max: Point = .{ .x = std.math.minInt(i64), .y = std.math.minInt(i64) };
    for (at, local) |*p, rc| {
        const o = orient(pick.t, rc);
        p.* = .{ .x = o.x + pick.off.x, .y = o.y + pick.off.y };
        min = .{ .x = @min(min.x, p.x), .y = @min(min.y, p.y) };
        max = .{ .x = @max(max.x, p.x), .y = @max(max.y, p.y) };
    }
    return .{ .at = at, .min = min, .max = max };
}

fn skip(text: []const u8, i: *usize, set: []const u8) void {
    while (i.* < text.len and std.mem.indexOfScalar(u8, set, text[i.*]) != null) i.* += 1;
}

/// Digits at text[i..]; the first pass has already checked every number is <= max_id.
fn readId(text: []const u8, i: *usize) Error!u64 {
    const start = i.*;
    var v: u64 = 0;
    while (i.* < text.len and text[i.*] >= '0' and text[i.*] <= '9') : (i.* += 1) {
        v = v * 10 + (text[i.*] - '0');
    }
    if (i.* == start) return error.InvalidLine;
    return v;
}

const testing = std.testing;

const example =
    \\7-8
    \\6-9,8
    \\1-4,6
    \\5-7,6,2
    \\9-2,4
    \\3-1
    \\8-3
;

test "example middle is 6" {
    var g = try Grid.parse(testing.allocator, example);
    defer g.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 9), g.ids.items.len);
    try testing.expectEqual(@as(u64, 6), try g.middle(testing.allocator));
}

test "middle of random odd grids" {
    const gpa = testing.allocator;
    var prng = std.Random.DefaultPrng.init(6);
    const rnd = prng.random();
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    for (0..200) |_| {
        const h = rnd.intRangeAtMost(usize, 0, 10) * 2 + 1;
        const w = rnd.intRangeAtMost(usize, 0, 10) * 2 + 1;
        if (h * w == 1) continue;
        // shuffled IDs so the answer can't come from position in the file
        const ids = try gpa.alloc(u64, h * w);
        defer gpa.free(ids);
        for (ids, 0..) |*v, i| v.* = i * 7 + 100;
        rnd.shuffle(u64, ids);
        text.clearRetainingCapacity();
        for (0..h) |r| for (0..w) |c| {
            const here = ids[r * w + c];
            // each edge listed from a random end
            if (c + 1 < w) try writeEdge(gpa, &text, rnd, here, ids[r * w + c + 1]);
            if (r + 1 < h) try writeEdge(gpa, &text, rnd, here, ids[(r + 1) * w + c]);
        };
        var g = try Grid.parse(gpa, text.items);
        defer g.deinit(gpa);
        try testing.expectEqual(ids[(h / 2) * w + w / 2], try g.middle(gpa));
    }
}

test "place: example and random grids" {
    const gpa = testing.allocator;
    {
        // Example drawn as 4 9 2 / 1 6 5 / 3 8 7 with x to the right and y down.
        var g = try Grid.parse(gpa, example);
        defer g.deinit(gpa);
        const anchors = [_]Anchor{
            .{ .id = 4, .at = .{ .x = 10, .y = 20 } },
            .{ .id = 2, .at = .{ .x = 12, .y = 20 } },
            .{ .id = 3, .at = .{ .x = 10, .y = 22 } },
        };
        const pl = try place(&g, gpa, &anchors);
        defer pl.deinit(gpa);
        const drawn = [3][3]u64{ .{ 4, 9, 2 }, .{ 1, 6, 5 }, .{ 3, 8, 7 } };
        for (drawn, 0..) |row, y| for (row, 0..) |light_id, x| {
            const p = pl.at[g.indexOf(light_id).?];
            try testing.expectEqual(Point{ .x = 10 + @as(i64, @intCast(x)), .y = 20 + @as(i64, @intCast(y)) }, p);
        };
    }

    var prng = std.Random.DefaultPrng.init(61);
    const rnd = prng.random();
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var checked: usize = 0;
    for (0..300) |_| {
        const h = rnd.intRangeAtMost(usize, 2, 15);
        const w = rnd.intRangeAtMost(usize, 2, 15);
        const ids = try gpa.alloc(u64, h * w);
        defer gpa.free(ids);
        for (ids, 0..) |*v, i| v.* = i + 1;
        rnd.shuffle(u64, ids);
        text.clearRetainingCapacity();
        for (0..h) |r| for (0..w) |c| {
            if (c + 1 < w) try writeEdge(gpa, &text, rnd, ids[r * w + c], ids[r * w + c + 1]);
            if (r + 1 < h) try writeEdge(gpa, &text, rnd, ids[r * w + c], ids[(r + 1) * w + c]);
        };
        const t: u3 = rnd.int(u3);
        const off: Point = .{ .x = rnd.intRangeAtMost(i64, -50, 50), .y = rnd.intRangeAtMost(i64, -50, 50) };
        const truth = struct {
            fn at(tt: u3, o: Point, ww: usize, cell: usize) Point {
                const p = orient(tt, .{ @intCast(cell / ww), @intCast(cell % ww) });
                return .{ .x = p.x + o.x, .y = p.y + o.y };
            }
        };
        var anchors: [3]Anchor = undefined;
        for (&anchors) |*a| {
            const cell = rnd.uintLessThan(usize, h * w);
            a.* = .{ .id = ids[cell], .at = truth.at(t, off, w, cell) };
        }
        var g = try Grid.parse(gpa, text.items);
        defer g.deinit(gpa);
        const pl = place(&g, gpa, &anchors) catch |e| switch (e) {
            error.AmbiguousOrientation => continue, // e.g. all anchors on one line
            else => return e,
        };
        defer pl.deinit(gpa);
        for (ids, 0..) |light_id, cell| {
            try testing.expectEqual(truth.at(t, off, w, cell), pl.at[g.indexOf(light_id).?]);
        }
        checked += 1;
    }
    try testing.expect(checked > 200);
}

fn writeEdge(gpa: std.mem.Allocator, text: *std.ArrayList(u8), rnd: std.Random, a: u64, b: u64) !void {
    if (rnd.boolean()) try text.print(gpa, "{d}-{d}\n", .{ a, b }) else try text.print(gpa, "{d}-{d}\n", .{ b, a });
}

test "even grid has no single middle" {
    var g = try Grid.parse(testing.allocator, "1-2,3\n4-2,3\n");
    defer g.deinit(testing.allocator);
    try testing.expectError(error.NoMiddle, g.middle(testing.allocator));
}

test "parse: formatting and errors" {
    const gpa = testing.allocator;
    var g = try Grid.parse(gpa, "\r\n 1 - 2 , 3\r\n\n2-1\n3-1");
    defer g.deinit(gpa);
    try testing.expectEqual(@as(usize, 3), g.ids.items.len);
    try testing.expectEqual(@as(usize, 2), g.neighbours(g.indexOf(1).?).len);
    try testing.expectEqual(@as(?u32, null), g.indexOf(4));
    try testing.expectEqual(@as(?u32, null), g.indexOf(1 << 40));

    for ([_][]const u8{ "1", "1-", "-2", "1-2,", "1-2 3", "1x2", "1-2\n3" }) |bad| {
        try testing.expectError(error.InvalidLine, Grid.parse(gpa, bad));
    }
    try testing.expectError(error.IdTooLarge, Grid.parse(gpa, "1-99999999999"));
    try testing.expectError(error.TooManyNeighbours, Grid.parse(gpa, "1-2,3,4,5,6"));
}
