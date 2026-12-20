const std = @import("std");

pub const Options = struct {
    ignore_case: bool = false,
};

pub const Match = struct {
    index: usize,
    score: f32,
};

pub const Matcher = struct {
    allocator: std.mem.Allocator,
    needle: []u8,
    rows: []usize,
    ignore_case: bool,

    pub fn init(allocator: std.mem.Allocator, query: []const u8, options: Options) !Matcher {
        const needle = try allocator.alloc(u8, query.len);
        errdefer allocator.free(needle);

        for (query, needle) |q, *n| {
            n.* = if (options.ignore_case)
                std.ascii.toLower(q)
            else
                q;
        }

        const rows = try allocator.alloc(usize, 2 * (query.len + 1));
        return .{
            .allocator = allocator,
            .needle = needle,
            .rows = rows,
            .ignore_case = options.ignore_case,
        };
    }

    pub fn deinit(self: *Matcher) void {
        self.allocator.free(self.needle);
        self.allocator.free(self.rows);
        self.* = undefined;
    }

    pub fn score(self: *Matcher, candidate: []const u8) f32 {
        return self.scoreAtLeast(candidate, 0.0) orelse 0.0;
    }

    pub fn scoreAtLeast(self: *Matcher, candidate: []const u8, min_score: f32) ?f32 {
        const n = self.needle.len;
        const m = candidate.len;
        const longest = @max(n, m);
        if (longest == 0) return 1.0;

        const min = std.math.clamp(min_score, 0.0, 1.0);
        const budget_f = (1.0 - min) * @as(f32, @floatFromInt(longest));
        const max_dist: usize = @intFromFloat(@floor(budget_f + 1e-4));

        const len_diff = if (n > m) n - m else m - n;
        if (len_diff > max_dist) return null;

        if (n == 0 or m == 0) return 0.0;

        var prev = self.rows[0 .. n + 1];
        var curr = self.rows[n + 1 .. 2 * (n + 1)];
        for (prev, 0..) |*p, j| p.* = j;

        for (candidate, 1..) |raw, i| {
            const c = if (self.ignore_case) std.ascii.toLower(raw) else raw;
            curr[0] = i;
            var row_min = curr[0];

            for (self.needle, 1..) |q, j| {
                const cost: usize = if (q == c) 0 else 1;
                const v = @min(
                    @min(prev[j] + 1, curr[j - 1] + 1),
                    prev[j - 1] + cost,
                );
                curr[j] = v;
                row_min = @min(row_min, v);
            }

            if (row_min > max_dist) return null;
            std.mem.swap([]usize, &prev, &curr);
        }
        const dist = prev[n];
        if (dist > max_dist) return null;
        return 1.0 - @as(f32, @floatFromInt(dist)) / @as(f32, @floatFromInt(longest));
    }
};

pub fn similarity(allocator: std.mem.Allocator, a: []const u8, b: []const u8, options: Options) !f32 {
    var m: Matcher = try .init(allocator, a, options);
    defer m.deinit();
    return m.score(b);
}

const testing = std.testing;

test "identical, empty and disjoint" {
    var m = try Matcher.init(testing.allocator, "hello", .{});
    defer m.deinit();
    try testing.expectEqual(@as(f32, 1.0), m.score("hello"));
    try testing.expectEqual(@as(f32, 0.0), m.score(""));
    try testing.expectEqual(@as(f32, 0.0), m.score("zzzzz"));

    var e = try Matcher.init(testing.allocator, "", .{});
    defer e.deinit();
    try testing.expectEqual(@as(f32, 1.0), e.score(""));
    try testing.expectEqual(@as(f32, 0.0), e.score("abc"));
}

test "known distances" {
    // kitten -> sitting = 3 edits, longest = 7
    const s = try similarity(testing.allocator, "kitten", "sitting", .{});
    try testing.expectApproxEqAbs(1.0 - 3.0 / 7.0, s, 1e-6);
}

test "ignore_case" {
    var m = try Matcher.init(testing.allocator, "Hello", .{ .ignore_case = true });
    defer m.deinit();
    try testing.expectEqual(@as(f32, 1.0), m.score("hELLO"));

    var strict = try Matcher.init(testing.allocator, "Hello", .{});
    defer strict.deinit();
    try testing.expect(strict.score("hELLO") < 1.0);
}

test "scoreAtLeast agrees with score" {
    var m = try Matcher.init(testing.allocator, "configuration", .{});
    defer m.deinit();
    const words = [_][]const u8{ "configuraton", "config", "conifguration", "xyz", "configurations", "" };
    for (words) |w| {
        const full = m.score(w);
        for ([_]f32{ 0.0, 0.5, 0.8, 0.95, 1.0 }) |min| {
            const fast = m.scoreAtLeast(w, min);
            if (full >= min - 1e-4) {
                try testing.expect(fast != null);
                try testing.expectApproxEqAbs(full, fast.?, 1e-6);
            } else {
                try testing.expect(fast == null);
            }
        }
    }
}

test "filter" {
    var m = try Matcher.init(testing.allocator, "apple", .{});
    defer m.deinit();
    const list = [_][]const u8{ "apple", "appel", "apply", "banana", "ape", "pineapple" };
    var buf: [list.len]Match = undefined;
    const hits = m.filter(&list, 0.6, &buf);
    // apple (1.0), appel (0.6), apply (0.8), ape (0.6); banana and pineapple are out
    try testing.expectEqual(@as(usize, 4), hits.len);
    try testing.expectEqual(@as(usize, 0), hits[0].index);
    try testing.expectEqual(@as(usize, 1), hits[1].index);
    try testing.expectEqual(@as(usize, 2), hits[2].index);
    try testing.expectEqual(@as(usize, 4), hits[3].index);
}
