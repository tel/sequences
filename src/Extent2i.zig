const std = @import("std");

const fz = @import("root.zig");

width: u32,
height: u32,

const Self = @This();

pub fn area(self: *const Self) u32 {
    return self.width * self.height;
}

test area {
    const ex = Self{ .width = 100, .height = 23 };
    try std.testing.expectEqual(2300, ex.area());
}

/// A vector that points from the lower-left corner to the upper-right corner.
pub fn asVector(self: *const Self) fz.Vc2i {
    return .{ @intCast(self.width), @intCast(self.height) };
}

test asVector {
    const ex = Self{ .width = 100, .height = 23 };
    try std.testing.expectEqual(fz.Vc2i{ 100, 23 }, ex.asVector());
}

pub fn flipped(self: *const Self) Self {
    return .{ .width = self.height, .height = self.width };
}

test flipped {
    const ex = Self{ .width = 100, .height = 23 };
    const ex_f = ex.flipped();
    try std.testing.expectEqual(ex.area(), ex_f.area());
    try std.testing.expectEqual(fz.Pt2i{ 23, 100 }, ex_f.asVector());
}

/// Convert UV coordinates [0,1)×[0,1) to continuous pixel coordinates
pub fn atUv(self: *const Self, uv: fz.Uv2) fz.Pt2 {
    return fz.Pt2{
        uv[0] * @as(f32, @floatFromInt(self.width)),
        uv[1] * @as(f32, @floatFromInt(self.height)),
    };
}

/// Convert continuous pixel coordinates to UV coordinates [0,1)×[0,1)
pub fn toUv(self: *const Self, pixel: fz.Pt2) fz.Uv2 {
    return fz.Uv2{
        pixel[0] / @as(f32, @floatFromInt(self.width)),
        pixel[1] / @as(f32, @floatFromInt(self.height)),
    };
}

test "UV coordinate conversions" {
    const ex = Self{ .width = 100, .height = 50 };
    
    // Test UV to pixel
    const uv1 = fz.Uv2{ 0.0, 0.0 };
    const px1 = ex.atUv(uv1);
    try std.testing.expectEqual(fz.Pt2{ 0.0, 0.0 }, px1);
    
    const uv2 = fz.Uv2{ 0.5, 0.5 };
    const px2 = ex.atUv(uv2);
    try std.testing.expectEqual(fz.Pt2{ 50.0, 25.0 }, px2);
    
    const uv3 = fz.Uv2{ 1.0, 1.0 };
    const px3 = ex.atUv(uv3);
    try std.testing.expectEqual(fz.Pt2{ 100.0, 50.0 }, px3);
    
    // Test pixel to UV (inverse)
    const px4 = fz.Pt2{ 25.0, 12.5 };
    const uv4 = ex.toUv(px4);
    try std.testing.expectEqual(fz.Uv2{ 0.25, 0.25 }, uv4);
    
    // Test round-trip
    const uv5 = fz.Uv2{ 0.7, 0.3 };
    const px5 = ex.atUv(uv5);
    const uv5_back = ex.toUv(px5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), uv5_back[0], 0.0001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), uv5_back[1], 0.0001);
}
