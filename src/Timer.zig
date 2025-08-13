const std = @import("std");

const Self = @This();

t0: i64,
tf: i64,

pub fn start() Self {
    const t = std.time.microTimestamp();
    return .{ .t0 = t, .tf = t };
}

pub const Unit = enum { seconds, millis, micros };

pub fn report(self: *Self, name: []const u8, unit: Unit) void {
    const this = self.lap(unit);
    const mark = switch (unit) {
        .seconds => "s",
        .millis => "ms",
        .micros => "us",
    };
    std.debug.print("{s} @ {d}{s} (total {d}{s})\n", .{ name, this.lap, mark, this.total, mark });
}

pub const Lap = struct { total: f32, lap: f32 };

pub fn lap(self: *Self, unit: Unit) Lap {
    const now = std.time.microTimestamp();
    const this = delta(unit, self.tf, now);
    self.tf = now;
    return .{ .lap = this, .total = self.totalTime(unit) };
}

fn delta(unit: Unit, time_0: i64, time_f: i64) f32 {
    const us_per: f32 = switch (unit) {
        .seconds => @floatFromInt(std.time.us_per_s),
        .millis => @floatFromInt(std.time.us_per_ms),
        .micros => 1.0,
    };

    const us: f32 = @floatFromInt(time_f - time_0);
    return us / us_per;
}

pub fn totalTime(self: Self, unit: Unit) f32 {
    return delta(unit, self.t0, self.tf);
}
