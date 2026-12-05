const std = @import("std");

/// Values are integer nanoseconds. Quantiles use nearest rank, without trimming.
pub const Summary = struct {
    count: usize,
    min_ns: u64,
    p50_ns: u64,
    p95_ns: u64,
    p99_ns: u64,
    max_ns: u64,
    mean_ns: u64,

    /// Borrows and sorts caller-owned samples in place; performs no allocation.
    pub fn calculate(samples: []u64) error{NoSamples}!Summary {
        if (samples.len == 0) return error.NoSamples;
        std.mem.sort(u64, samples, {}, std.sort.asc(u64));
        var sum: u128 = 0;
        for (samples) |value| sum += value;
        return .{
            .count = samples.len,
            .min_ns = samples[0],
            .p50_ns = rank(samples, 50),
            .p95_ns = rank(samples, 95),
            .p99_ns = rank(samples, 99),
            .max_ns = samples[samples.len - 1],
            .mean_ns = @intCast(sum / samples.len),
        };
    }

    fn rank(sorted: []const u64, percentile: usize) u64 {
        const count = sorted.len / 100 * percentile +
            (std.math.divCeil(usize, sorted.len % 100 * percentile, 100) catch unreachable);
        return sorted[count - 1];
    }
};

test "nearest-rank tail quantiles preserve outliers and do not interpolate" {
    var values: [21]u64 = undefined;
    for (&values, 0..) |*value, i| value.* = 21 - i;
    const summary = try Summary.calculate(&values);
    try std.testing.expectEqual(@as(usize, 21), summary.count);
    try std.testing.expectEqual(@as(u64, 1), summary.min_ns);
    try std.testing.expectEqual(@as(u64, 11), summary.p50_ns);
    try std.testing.expectEqual(@as(u64, 20), summary.p95_ns);
    try std.testing.expectEqual(@as(u64, 21), summary.p99_ns);
    try std.testing.expectEqual(@as(u64, 11), summary.mean_ns);
    var outlier = [_]u64{ 1, 1, 1, 1, 100_000 };
    try std.testing.expectEqual(@as(u64, 100_000), (try Summary.calculate(&outlier)).p95_ns);
}

test "timing summaries reject empty samples and avoid sum overflow" {
    var empty: [0]u64 = .{};
    try std.testing.expectError(error.NoSamples, Summary.calculate(&empty));
    var extremes = [_]u64{ std.math.maxInt(u64), std.math.maxInt(u64) };
    const summary = try Summary.calculate(&extremes);
    try std.testing.expectEqual(std.math.maxInt(u64), summary.mean_ns);
    var one = [_]u64{0};
    try std.testing.expectEqual(@as(u64, 0), (try Summary.calculate(&one)).p99_ns);
}
