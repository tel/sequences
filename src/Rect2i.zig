//! A positioned extent in pixel/raster space with coordinate mappings.
//!
//! Coordinate conventions:
//! - UV space: [0,1)×[0,1) with (0,0) at lower-left (Y-up)
//! - Pixel space: [0,width)×[0,height) with (0,0) at lower-left (Y-up)
//! - Buffer index: Row-major order, layout-dependent

const std = @import("std");
const fz = @import("root.zig");

/// The extent of the rectangle.
extent: fz.Extent2i,

/// A vector offsetting the lower-left of the rectangle in the ambient space.
offset: fz.Pt2i,

const Self = @This();

pub const BufferLayout = enum {
    top_down,    // Y=0 at top, typical image/framebuffer layout
    bottom_up,   // Y=0 at bottom, OpenGL/math convention
};

/// Creates a `Self` of the given extent with no offset,
/// i.e. it's lower-left corner is at zero.
pub fn ofExtent(ext: fz.Extent2i) Self {
    return .{
        .extent = ext,
        .offset = .{ 0, 0 },
    };
}

test ofExtent {
    const rect = ofExtent(.{ .width = 100, .height = 23 });
    try std.testing.expectEqual(fz.Pt2i{ 0, 0 }, rect.offset);
}

/// Creates a `Self` from two corners (lower-left and upper-right).
pub fn fromCorners(lower_left: fz.Pt2i, upper_right: fz.Pt2i) Self {
    const delta = upper_right - lower_left;
    return .{
        .extent = .{ 
            .width = @intCast(delta[0]), 
            .height = @intCast(delta[1]) 
        },
        .offset = lower_left,
    };
}

test fromCorners {
    const rect = fromCorners(.{ -10, -5 }, .{ 90, 18 });
    try std.testing.expectEqual(fz.Extent2i{ .width = 100, .height = 23 }, rect.extent);
    try std.testing.expectEqual(fz.Pt2i{ -10, -5 }, rect.offset);
}

/// Convert UV coordinates to pixel coordinates (Y-up).
/// UV (0,0) maps to pixel at lower-left corner of the rectangle.
pub fn getPixel(self: *const Self, uv: fz.Uv2) fz.Pt2i {
    const x: i32 = @intFromFloat(uv[0] * @as(f32, @floatFromInt(self.extent.width)));
    const y: i32 = @intFromFloat(uv[1] * @as(f32, @floatFromInt(self.extent.height)));
    return self.offset + fz.Pt2i{ x, y };
}

test getPixel {
    const rect = ofExtent(.{ .width = 100, .height = 50 });
    
    // UV (0,0) should map to offset (lower-left)
    try std.testing.expectEqual(fz.Pt2i{ 0, 0 }, rect.getPixel(.{ 0, 0 }));
    
    // UV (1,1) should map to upper-right corner (just outside bounds)
    try std.testing.expectEqual(fz.Pt2i{ 100, 50 }, rect.getPixel(.{ 1, 1 }));
    
    // Center
    try std.testing.expectEqual(fz.Pt2i{ 50, 25 }, rect.getPixel(.{ 0.5, 0.5 }));
}

/// Convert pixel coordinates to UV coordinates.
pub fn getUv(self: *const Self, pixel: fz.Pt2i) fz.Uv2 {
    const relative = pixel - self.offset;
    const x = @as(f32, @floatFromInt(relative[0])) / @as(f32, @floatFromInt(self.extent.width));
    const y = @as(f32, @floatFromInt(relative[1])) / @as(f32, @floatFromInt(self.extent.height));
    return .{ x, y };
}

test getUv {
    const rect = ofExtent(.{ .width = 100, .height = 50 });
    
    try std.testing.expectEqual(fz.Uv2{ 0, 0 }, rect.getUv(.{ 0, 0 }));
    try std.testing.expectEqual(fz.Uv2{ 1, 1 }, rect.getUv(.{ 100, 50 }));
    try std.testing.expectEqual(fz.Uv2{ 0.5, 0.5 }, rect.getUv(.{ 50, 25 }));
}

/// Convert pixel coordinates to buffer index with explicit layout.
pub fn getBufferIndex(self: *const Self, pixel: fz.Pt2i, comptime layout: BufferLayout) usize {
    const relative = pixel - self.offset;
    const x: u32 = @intCast(relative[0]);
    const y: u32 = @intCast(relative[1]);
    
    const buffer_y = switch (layout) {
        .top_down => y,
        .bottom_up => self.extent.height - 1 - y,
    };
    
    return buffer_y * self.extent.width + x;
}

/// Convert buffer index to pixel coordinates with explicit layout.
pub fn bufferIndexToPixel(self: *const Self, index: usize, comptime layout: BufferLayout) fz.Pt2i {
    const x: i32 = @intCast(index % self.extent.width);
    const buffer_y: i32 = @intCast(index / self.extent.width);
    
    const y = switch (layout) {
        .top_down => buffer_y,
        .bottom_up => @as(i32, @intCast(self.extent.height)) - 1 - buffer_y,
    };
    
    return self.offset + fz.Pt2i{ x, y };
}

test "buffer conversions" {
    const rect = ofExtent(.{ .width = 100, .height = 50 });
    
    // Test top_down layout
    {
        // Lower-left (0,0) maps to last row in top_down buffer
        const idx = rect.getBufferIndex(.{ 0, 0 }, .top_down);
        try std.testing.expectEqual(@as(usize, 0), idx);
        
        // Round-trip
        const pixel = rect.bufferIndexToPixel(idx, .top_down);
        try std.testing.expectEqual(fz.Pt2i{ 0, 0 }, pixel);
    }
    
    // Test bottom_up layout
    {
        // Lower-left (0,0) maps to last row in bottom_up buffer
        const idx = rect.getBufferIndex(.{ 0, 0 }, .bottom_up);
        try std.testing.expectEqual(@as(usize, 4900), idx); // (49 * 100 + 0)
        
        // Round-trip
        const pixel = rect.bufferIndexToPixel(idx, .bottom_up);
        try std.testing.expectEqual(fz.Pt2i{ 0, 0 }, pixel);
    }
}

/// Returns true if the pixel is within the rectangle bounds.
pub fn contains(self: *const Self, pixel: fz.Pt2i) bool {
    const relative = pixel - self.offset;
    return relative[0] >= 0 and relative[0] < self.extent.width and
           relative[1] >= 0 and relative[1] < self.extent.height;
}

test contains {
    const rect = ofExtent(.{ .width = 100, .height = 50 });
    
    // Inside bounds
    try std.testing.expect(rect.contains(.{ 0, 0 }));      // Lower-left
    try std.testing.expect(rect.contains(.{ 99, 49 }));    // Upper-right (inclusive)
    try std.testing.expect(rect.contains(.{ 50, 25 }));    // Center
    
    // Outside bounds
    try std.testing.expect(!rect.contains(.{ -1, 25 }));   // Left
    try std.testing.expect(!rect.contains(.{ 100, 25 }));  // Right
    try std.testing.expect(!rect.contains(.{ 50, -1 }));   // Bottom
    try std.testing.expect(!rect.contains(.{ 50, 50 }));   // Top
}

/// Direct UV to buffer index conversion.
pub fn uvToBufferIndex(self: *const Self, uv: fz.Uv2, comptime layout: BufferLayout) usize {
    return self.getBufferIndex(self.getPixel(uv), layout);
}

test uvToBufferIndex {
    const rect = ofExtent(.{ .width = 100, .height = 50 });
    
    // UV (0,0) at lower-left
    const idx = rect.uvToBufferIndex(.{ 0, 0 }, .bottom_up);
    try std.testing.expectEqual(@as(usize, 4900), idx);
}