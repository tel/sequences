//! An extent positioned in an ambient space. A representation of an AABB.

const std = @import("std");

const fz = @import("root.zig");

/// The extent of the rectangle.
extent: fz.Extent2,

/// A vector offsetting the lower-left of the rectangle in the ambient space.
offset: fz.Vc2,

/// Cached reciprocal of extent for fast UV calculations.
inv_extent: fz.Vc2,

const Self = @This();

/// Creates a `Self` of the given extent with no offset,
/// i.e. it's lower-left corner is at zero.
pub fn ofExtent(ext: fz.Extent2) Self {
    const vec = ext.asVector();
    return .{
        .extent = ext,
        .offset = .{ 0, 0 },
        .inv_extent = fz.Vc2{ 1, 1 } / vec,
    };
}

test ofExtent {
    const rect = ofExtent(.{ .width = 100, .height = 23 });
    try std.testing.expectEqual(fz.Pt2{ 0, 0 }, rect.offset);
}

/// Creates a `Self` of the given extent with an offset to center the rectangle at zero.
pub fn ofExtentCentered(ext: fz.Extent2) Self {
    const vec = ext.asVector();
    return .{
        .extent = ext,
        .offset = -vec / fz.Vc2{ 2, 2 },
        .inv_extent = fz.Vc2{ 1, 1 } / vec,
    };
}

test ofExtentCentered {
    const rect = ofExtentCentered(.{ .width = 100, .height = 23 });
    try std.testing.expectEqual(fz.Pt2{ 0, 0 }, rect.getLandmark(.center));
    try std.testing.expectEqual(fz.Pt2{ -50, -11.5 }, rect.getLandmark(.lower_left));
    try std.testing.expectEqual(fz.Pt2{ 50, 11.5 }, rect.getLandmark(.upper_right));
}

/// Creates a `Self` from two corners (lower-left and upper-right).
pub fn fromCorners(lower_left: fz.Pt2, upper_right: fz.Pt2) Self {
    const delta = upper_right - lower_left;
    return .{
        .extent = .{ .width = delta[0], .height = delta[1] },
        .offset = lower_left,
        .inv_extent = fz.Vc2{ 1, 1 } / delta,
    };
}

test fromCorners {
    const rect = fromCorners(.{ -10, -5 }, .{ 90, 18 });
    try std.testing.expectEqual(fz.Extent2{ .width = 100, .height = 23 }, rect.extent);
    try std.testing.expectEqual(fz.Pt2{ -10, -5 }, rect.offset);
    try std.testing.expectEqual(fz.Pt2{ -10, -5 }, rect.getLandmark(.lower_left));
    try std.testing.expectEqual(fz.Pt2{ 90, 18 }, rect.getLandmark(.upper_right));
}

pub const Landmark = enum {
    center,
    lower_left,
    lower_right,
    upper_left,
    upper_right,
    mid_left,
    mid_right,
    mid_bottom,
    mid_top,
};

/// The point in the ambient space corresponding to the landmark of the rectangle.
pub fn getLandmark(self: *const Self, landmark: Landmark) fz.Pt2 {
    const vec = self.extent.asVector();
    const half_vec = vec / fz.Pt2{ 2, 2 };
    return switch (landmark) {
        .center => self.offset + half_vec,
        .lower_left => self.offset,
        .lower_right => self.offset + fz.Pt2{ vec[0], 0 },
        .upper_left => self.offset + fz.Pt2{ 0, vec[1] },
        .upper_right => self.offset + vec,
        .mid_left => self.offset + fz.Pt2{ 0, half_vec[1] },
        .mid_right => self.offset + fz.Pt2{ vec[0], half_vec[1] },
        .mid_bottom => self.offset + fz.Pt2{ half_vec[0], 0 },
        .mid_top => self.offset + fz.Pt2{ half_vec[0], vec[1] },
    };
}

test getLandmark {
    {
        const rect = ofExtent(.{ .width = 100, .height = 23 });
        try std.testing.expectEqual(fz.Pt2{ 50, 11.5 }, rect.getLandmark(.center));
        try std.testing.expectEqual(fz.Pt2{ 0, 0 }, rect.getLandmark(.lower_left));
        try std.testing.expectEqual(fz.Pt2{ 100, 23 }, rect.getLandmark(.upper_right));
    }

    {
        var rect = ofExtent(.{ .width = 100, .height = 23 });
        rect.offset = fz.Vc2{ 30, 30 };
        try std.testing.expectEqual(fz.Pt2{ 80, 41.5 }, rect.getLandmark(.center));
        try std.testing.expectEqual(fz.Pt2{ 30, 30 }, rect.getLandmark(.lower_left));
        try std.testing.expectEqual(fz.Pt2{ 130, 53 }, rect.getLandmark(.upper_right));
    }
}

/// Get the UV coordinates corresponding to a point in the rectangle.
/// Within the rectangle, the UV coordinate (0, 0) is the lower-left corner,
/// (1, 1) is the upper right. Therefore, if the given point is within the
/// rectangle then the resulting UV point will be within [0,1)×[0,1).
pub fn getUv(self: *const Self, pt: fz.Pt2) fz.Uv2 {
    return (pt - self.offset) * self.inv_extent;
}

test getUv {
    const rect = ofExtent(.{ .width = 100, .height = 23 });
    try std.testing.expectEqual(fz.Uv2{ 0.5, 0.5 }, rect.getUv(rect.getLandmark(.center)));
    try std.testing.expectEqual(fz.Uv2{ 0, 0 }, rect.getUv(rect.getLandmark(.lower_left)));
    try std.testing.expectEqual(fz.Uv2{ 1, 1 }, rect.getUv(rect.getLandmark(.upper_right)));
}

/// Get the NDC coordinates corresponding to a point in the rectangle.
/// Within the rectangle, the NDC coordinate (-1, -1) is the lower-left corner,
/// (1, 1) is the upper right. Therefore, if the given point is within the
/// rectangle then the resulting NDC point will be within [-1,1)×[-1,1).
pub fn getNdc(self: *const Self, pt: fz.Pt2) fz.Ndc2 {
    return self.getUv(pt) * fz.Ndc2{ 2, 2 } - fz.Ndc2{ 1, 1 };
}

test getNdc {
    const rect = ofExtent(.{ .width = 100, .height = 23 });
    try std.testing.expectEqual(fz.Ndc2{ 0, 0 }, rect.getNdc(rect.getLandmark(.center)));
    try std.testing.expectEqual(fz.Ndc2{ -1, -1 }, rect.getNdc(rect.getLandmark(.lower_left)));
    try std.testing.expectEqual(fz.Ndc2{ 1, 1 }, rect.getNdc(rect.getLandmark(.upper_right)));
}

/// Returns true if the point is within the rectangle bounds.
pub fn contains(self: *const Self, pt: fz.Pt2) bool {
    const uv = self.getUv(pt);
    return uv[0] >= 0 and uv[0] < 1 and uv[1] >= 0 and uv[1] < 1;
}

test contains {
    const rect = ofExtent(.{ .width = 100, .height = 23 });

    // Test corners and center
    try std.testing.expect(rect.contains(rect.getLandmark(.center)));
    try std.testing.expect(rect.contains(rect.getLandmark(.lower_left)));
    try std.testing.expect(!rect.contains(rect.getLandmark(.upper_right))); // Upper right is excluded

    // Test points outside
    try std.testing.expect(!rect.contains(.{ -1, 11.5 }));
    try std.testing.expect(!rect.contains(.{ 50, -1 }));
    try std.testing.expect(!rect.contains(.{ 101, 11.5 }));
    try std.testing.expect(!rect.contains(.{ 50, 24 }));

    // Test edge cases - half-open interval
    try std.testing.expect(rect.contains(.{ 0, 0 })); // Lower-left included
    try std.testing.expect(!rect.contains(.{ 100, 23 })); // Upper-right excluded
    try std.testing.expect(rect.contains(.{ 50, 11.5 })); // Center included
    try std.testing.expect(rect.contains(.{ 99.999, 22.999 })); // Just inside
    try std.testing.expect(!rect.contains(.{ 100, 0 })); // Right edge excluded
    try std.testing.expect(!rect.contains(.{ 0, 23 })); // Top edge excluded
}

/// `Self`s in normal form have non-negative extents. Any `Self` with a
/// negative extent can be normalized into one with a positive extent by
/// adjusting the offset.
pub fn normalize(self: *const Self) Self {
    const vec = self.extent.asVector();
    const abs = @abs(vec);
    return .{
        .extent = fz.Extent2.ofVector(abs),
        .offset = self.offset + @min(vec, fz.Vc2{ 0, 0 }),
        .inv_extent = fz.Vc2{ 1, 1 } / abs,
    };
}

test normalize {
    // Already normalized rect stays the same
    {
        const rect = ofExtent(.{ .width = 100, .height = 23 });
        const norm = rect.normalize();

        try std.testing.expectEqual(rect.extent, norm.extent);
        try std.testing.expectEqual(rect.offset, norm.offset);
    }

    // Negative width gets flipped
    {
        const rect = fromCorners(.{ 90, 5 }, .{ -10, 18 });
        const norm = rect.normalize();

        try std.testing.expectEqual(@as(f32, 100), norm.extent.width);
        try std.testing.expectEqual(@as(f32, 13), norm.extent.height);
        try std.testing.expectEqual(fz.Pt2{ -10, 5 }, norm.offset);

        try std.testing.expectEqual(rect.getLandmark(.center), norm.getLandmark(.center));
    }

    // Negative height gets flipped
    {
        const rect = fromCorners(.{ 10, 18 }, .{ 90, 5 });
        const norm = rect.normalize();

        try std.testing.expectEqual(@as(f32, 80), norm.extent.width);
        try std.testing.expectEqual(@as(f32, 13), norm.extent.height);
        try std.testing.expectEqual(fz.Pt2{ 10, 5 }, norm.offset);
    }

    // Both negative
    {
        const rect = fromCorners(.{ 90, 18 }, .{ -10, 5 });
        const norm = rect.normalize();

        try std.testing.expectEqual(@as(f32, 100), norm.extent.width);
        try std.testing.expectEqual(@as(f32, 13), norm.extent.height);
        try std.testing.expectEqual(fz.Pt2{ -10, 5 }, norm.offset);

        try std.testing.expectApproxEqAbs(@as(f32, 40), norm.getLandmark(.center)[0], 0.01);
        try std.testing.expectApproxEqAbs(@as(f32, 11.5), norm.getLandmark(.center)[1], 0.01);
    }
}
