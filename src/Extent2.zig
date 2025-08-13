const std = @import("std");

const fz = @import("root.zig");

width: f32,
height: f32,

const Self = @This();

/// A vector that points from the lower-left corner to the upper-right corner.
pub fn ofVector(v: fz.Vc2) Self {
    return .{ .width = v[0], .height = v[1] };
}

pub fn area(self: *const Self) f32 {
    return self.width * self.height;
}

test area {
    const ex = Self{ .width = 100, .height = 23 };
    try std.testing.expectEqual(2300, ex.area());
}

/// A vector that points from the lower-left corner to the upper-right corner.
pub fn asVector(self: *const Self) fz.Vc2 {
    return .{ self.width, self.height };
}

test asVector {
    const ex = Self{ .width = 100, .height = 23 };
    try std.testing.expectEqual(fz.Vc2{ 100, 23 }, ex.asVector());
}

pub fn flipped(self: *const Self) Self {
    return .{ .width = self.height, .height = self.width };
}

test flipped {
    const ex = Self{ .width = 100, .height = 23 };
    const ex_f = ex.flipped();
    try std.testing.expectEqual(ex.area(), ex_f.area());
    try std.testing.expectEqual(fz.Pt2{ 23, 100 }, ex_f.asVector());
}

/// A `Self` is positive if both of its dimensions are.
/// Note that non-positive `Self`s can still have positive `area`.
pub fn isPositive(self: *const Self) bool {
    return self.width > 0 and self.height > 0;
}

/// Convert to pixel extent using dots per unit.
pub fn toPixels(self: *const Self, dpu: u32) fz.Extent2i {
    const w = @as(u32, @intFromFloat(self.width * @as(f32, @floatFromInt(dpu))));
    const h = @as(u32, @intFromFloat(self.height * @as(f32, @floatFromInt(dpu))));
    return .{ .width = w, .height = h };
}

test toPixels {
    const ext = Self{ .width = 11.0, .height = 8.5 };
    
    // 300 DPU (print quality)
    const pixels = ext.toPixels(300);
    try std.testing.expectEqual(@as(u32, 3300), pixels.width);
    try std.testing.expectEqual(@as(u32, 2550), pixels.height);
    
    // 96 DPU (common screen resolution)
    const screen = ext.toPixels(96);
    try std.testing.expectEqual(@as(u32, 1056), screen.width);
    try std.testing.expectEqual(@as(u32, 816), screen.height);
    
    // Edge case: 1 DPU
    const unit = ext.toPixels(1);
    try std.testing.expectEqual(@as(u32, 11), unit.width);
    try std.testing.expectEqual(@as(u32, 8), unit.height);
}

test isPositive {
    try std.testing.expect((Self{ .width = 100, .height = 23 }).isPositive());
    try std.testing.expect((Self{ .width = 0.1, .height = 0.1 }).isPositive());

    // Negative dimensions
    try std.testing.expect(!(Self{ .width = -100, .height = 23 }).isPositive());
    try std.testing.expect(!(Self{ .width = 100, .height = -23 }).isPositive());
    try std.testing.expect(!(Self{ .width = -100, .height = -23 }).isPositive());

    // Zero dimensions
    try std.testing.expect(!(Self{ .width = 0, .height = 23 }).isPositive());
    try std.testing.expect(!(Self{ .width = 100, .height = 0 }).isPositive());
}
