//! A grayscale raster (framebuffer) for accumulating point contributions.
//! Supports different sampling/filtering modes when rasterizing points.

const std = @import("std");
const fz = @import("root.zig");
const im = @import("zigimg");

const Self = @This();

allocator: std.mem.Allocator,
buffer: []f32,
extent: fz.Extent2i,

pub const Filter = enum {
    /// Nearest neighbor - point contributes only to closest pixel
    point,
    /// Bilinear filtering - point contributes to 2x2 pixel neighborhood
    bilinear,
    /// Box filter - uniform contribution to 2x2 neighborhood
    box,
};

pub fn init(allocator: std.mem.Allocator, extent: fz.Extent2i) !Self {
    const buffer = try allocator.alloc(f32, extent.area());
    @memset(buffer, 0.0);
    return .{ .buffer = buffer, .extent = extent, .allocator = allocator };
}

pub fn deinit(self: *Self) void {
    self.allocator.free(self.buffer);
}

pub fn clear(self: *Self, value: f32) void {
    @memset(self.buffer, value);
}

/// Splat a point onto the raster using UV coordinates [0,1)×[0,1)
pub fn splat(self: *Self, uv: fz.Uv2, intensity: f32, filter: Filter) void {
    const px = self.extent.atUv(uv);

    switch (filter) {
        .point => self.splatPoint(px, intensity),
        .bilinear => self.splatBilinear(px, intensity),
        .box => self.splatBox(px, intensity),
    }
}

/// Point sampling - contributes only to nearest pixel
fn splatPoint(self: *Self, pixel_f: fz.Pt2, intensity: f32) void {
    const x = @as(i32, @intFromFloat(pixel_f[0]));
    const y = @as(i32, @intFromFloat(pixel_f[1]));

    if (x >= 0 and x < self.extent.width and y >= 0 and y < self.extent.height) {
        const idx = @as(usize, @intCast(y)) * self.extent.width + @as(usize, @intCast(x));
        self.buffer[idx] += intensity;
    }
}

/// Bilinear filtering - weighted contribution to 2x2 neighborhood
fn splatBilinear(self: *Self, pixel_f: fz.Pt2, intensity: f32) void {
    // Get base pixel (bottom-left of 2x2 quad)
    const base_x = @as(i32, @intFromFloat(@floor(pixel_f[0])));
    const base_y = @as(i32, @intFromFloat(@floor(pixel_f[1])));

    // Fractional part for bilinear weights
    const frac_x = pixel_f[0] - @floor(pixel_f[0]);
    const frac_y = pixel_f[1] - @floor(pixel_f[1]);

    // Bilinear weights for each corner
    const weights = [4]f32{
        (1.0 - frac_x) * (1.0 - frac_y), // (0,0) bottom-left
        frac_x * (1.0 - frac_y), // (1,0) bottom-right
        (1.0 - frac_x) * frac_y, // (0,1) top-left
        frac_x * frac_y, // (1,1) top-right
    };

    const offsets = [4][2]i32{
        .{ 0, 0 }, .{ 1, 0 }, .{ 0, 1 }, .{ 1, 1 },
    };

    // Accumulate weighted contributions
    for (weights, offsets) |weight, offset| {
        const x = base_x + offset[0];
        const y = base_y + offset[1];

        if (x >= 0 and x < self.extent.width and y >= 0 and y < self.extent.height) {
            const idx = @as(usize, @intCast(y)) * self.extent.width + @as(usize, @intCast(x));
            self.buffer[idx] += intensity * weight;
        }
    }
}

/// Box filter - uniform contribution to 2x2 neighborhood
fn splatBox(self: *Self, pixel_f: fz.Pt2, intensity: f32) void {
    const base_x = @as(i32, @intFromFloat(pixel_f[0]));
    const base_y = @as(i32, @intFromFloat(pixel_f[1]));

    const quarter_intensity = intensity * 0.25;

    for (0..2) |dy| {
        for (0..2) |dx| {
            const x = base_x + @as(i32, @intCast(dx));
            const y = base_y + @as(i32, @intCast(dy));

            if (x >= 0 and x < self.extent.width and y >= 0 and y < self.extent.height) {
                const idx = @as(usize, @intCast(y)) * self.extent.width + @as(usize, @intCast(x));
                self.buffer[idx] += quarter_intensity;
            }
        }
    }
}


/// Get buffer index from pixel coordinates (for direct access if needed)
pub fn getIndex(self: *const Self, x: i32, y: i32) ?usize {
    if (x < 0 or x >= self.extent.width or y < 0 or y >= self.extent.height) {
        return null;
    }
    return @as(usize, @intCast(y)) * self.extent.width + @as(usize, @intCast(x));
}

pub const WriteOptions = struct {
    format: enum { grayscale8, grayscale16 } = .grayscale16,
    min: f32 = 0.0,
    max: f32 = 1.0,
};

/// Write raster to an image file, mapping [min, max] to the output format's range
pub fn writeToFile(
    self: *const Self,
    allocator: std.mem.Allocator,
    filename: []const u8,
    options: WriteOptions,
) !void {
    const range = options.max - options.min;
    const inv_range = if (range == 0) 1.0 else 1.0 / range;
    
    // Create image with appropriate format
    var image = switch (options.format) {
        .grayscale8 => try im.Image.create(allocator, self.extent.width, self.extent.height, .grayscale8),
        .grayscale16 => try im.Image.create(allocator, self.extent.width, self.extent.height, .grayscale16),
    };
    defer image.deinit();
    
    // Convert buffer values to image pixels
    for (self.buffer, 0..) |val, i| {
        // Clamp to [min, max], then map to [0, 1]
        const clamped = @max(options.min, @min(options.max, val));
        const normalized = (clamped - options.min) * inv_range;
        
        switch (options.format) {
            .grayscale8 => {
                image.pixels.grayscale8[i].value = @intFromFloat(normalized * std.math.maxInt(u8));
            },
            .grayscale16 => {
                image.pixels.grayscale16[i].value = @intFromFloat(normalized * std.math.maxInt(u16));
            },
        }
    }
    
    try image.writeToFilePath(filename, .{ .png = .{} });
}

// Tests
test "init and deinit" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 100, .height = 50 });
    defer raster.deinit();
    
    try std.testing.expectEqual(@as(usize, 100), raster.extent.width);
    try std.testing.expectEqual(@as(usize, 50), raster.extent.height);
    try std.testing.expectEqual(@as(usize, 5000), raster.buffer.len);
    
    // Buffer should be initialized to zero
    for (raster.buffer) |val| {
        try std.testing.expectEqual(@as(f32, 0.0), val);
    }
}

test "clear" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    raster.clear(0.5);
    for (raster.buffer) |val| {
        try std.testing.expectEqual(@as(f32, 0.5), val);
    }
}

test "splat point filter" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    // Splat at center
    raster.splat(.{ 0.5, 0.5 }, 1.0, .point);
    
    // Check that only one pixel was affected
    var nonzero_count: usize = 0;
    for (raster.buffer) |val| {
        if (val != 0) nonzero_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 1), nonzero_count);
    
    // The center pixel should have the value
    const center_idx = raster.getIndex(5, 5).?;
    try std.testing.expectEqual(@as(f32, 1.0), raster.buffer[center_idx]);
}

test "splat bilinear filter" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    // Splat at exact pixel boundary (5.0, 5.0)
    raster.splat(.{ 0.5, 0.5 }, 1.0, .bilinear);
    
    // Should affect 4 pixels with bilinear weights
    var nonzero_count: usize = 0;
    var total: f32 = 0;
    for (raster.buffer) |val| {
        if (val != 0) nonzero_count += 1;
        total += val;
    }
    
    // In this case, we're exactly at pixel center, so might only affect 1 pixel
    // or 4 pixels depending on rounding. Total should sum to 1.0
    try std.testing.expect(nonzero_count >= 1 and nonzero_count <= 4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), total, 0.001);
}

test "splat accumulation" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    // Splat multiple times at same location
    raster.splat(.{ 0.5, 0.5 }, 0.5, .point);
    raster.splat(.{ 0.5, 0.5 }, 0.3, .point);
    raster.splat(.{ 0.5, 0.5 }, 0.2, .point);
    
    const center_idx = raster.getIndex(5, 5).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), raster.buffer[center_idx], 0.001);
}

test "splat boundary conditions" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    // Splat at corners - should not crash
    raster.splat(.{ 0.0, 0.0 }, 1.0, .bilinear);
    raster.splat(.{ 1.0, 1.0 }, 1.0, .bilinear);
    raster.splat(.{ 0.0, 1.0 }, 1.0, .point);
    raster.splat(.{ 1.0, 0.0 }, 1.0, .point);
    
    // Splat outside bounds - should be ignored
    raster.splat(.{ -0.1, 0.5 }, 1.0, .point);
    raster.splat(.{ 1.1, 0.5 }, 1.0, .point);
    raster.splat(.{ 0.5, -0.1 }, 1.0, .point);
    raster.splat(.{ 0.5, 1.1 }, 1.0, .point);
}

test "getIndex" {
    const allocator = std.testing.allocator;
    var raster = try init(allocator, .{ .width = 10, .height = 10 });
    defer raster.deinit();
    
    // Valid indices
    try std.testing.expectEqual(@as(?usize, 0), raster.getIndex(0, 0));
    try std.testing.expectEqual(@as(?usize, 99), raster.getIndex(9, 9));
    try std.testing.expectEqual(@as(?usize, 55), raster.getIndex(5, 5));
    
    // Out of bounds
    try std.testing.expectEqual(@as(?usize, null), raster.getIndex(-1, 0));
    try std.testing.expectEqual(@as(?usize, null), raster.getIndex(10, 0));
    try std.testing.expectEqual(@as(?usize, null), raster.getIndex(0, -1));
    try std.testing.expectEqual(@as(?usize, null), raster.getIndex(0, 10));
}
