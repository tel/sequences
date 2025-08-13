//! Standard post-processing pipeline for grayscale raster data.
//! Applies tone mapping, normalization, and inversion in sequence.

const std = @import("std");

const Self = @This();

pub const ToneMap = enum {
    linear, // No transformation
    sqrt, // Square root (gamma ~2.0)
    log, // Logarithmic compression

    pub fn apply(self: ToneMap, value: f32) f32 {
        return switch (self) {
            .linear => value,
            .sqrt => @sqrt(@max(0, value)),
            .log => @log10(@max(1e-10, value)),
        };
    }
};

pub const Normalize = union(enum) {
    none,
    max,
};

tone_map: ToneMap = .linear,
normalize: Normalize = .max,
invert: bool = false,

/// Process buffer in-place: tone mapping → normalization → inversion
pub fn processInPlace(self: Self, buffer: []f32) !void {
    // Pass 1: tone mapping + compute normalization factor
    var max_val: f32 = 0;

    for (buffer) |*val| {
        val.* = self.tone_map.apply(val.*);
        if (self.normalize == .max) {
            max_val = @max(max_val, val.*);
        }
    }

    // Compute normalization factor
    const norm_factor = switch (self.normalize) {
        .none => 1.0,
        .max => if (max_val == 0) 1.0 else max_val,
    };

    // Pass 2: normalize + invert (fused)
    for (buffer) |*val| {
        val.* /= norm_factor;
        if (self.invert) {
            val.* = 1.0 - val.*;
        }
    }
}

// Tests
test "tone mapping" {
    // Test linear (no change)
    try std.testing.expectEqual(@as(f32, 0.5), ToneMap.linear.apply(0.5));
    try std.testing.expectEqual(@as(f32, 1.0), ToneMap.linear.apply(1.0));
    
    // Test sqrt
    try std.testing.expectApproxEqAbs(@as(f32, 0.707107), ToneMap.sqrt.apply(0.5), 0.0001);
    try std.testing.expectEqual(@as(f32, 1.0), ToneMap.sqrt.apply(1.0));
    try std.testing.expectEqual(@as(f32, 0.0), ToneMap.sqrt.apply(0.0));
    
    // Test log
    const log_val = ToneMap.log.apply(1.0);
    try std.testing.expectEqual(@as(f32, 0.0), log_val); // log10(1) = 0
    
    // Log of very small value should not crash
    _ = ToneMap.log.apply(0.0);
    _ = ToneMap.log.apply(1e-20);
}

test "processInPlace - linear, no normalize, no invert" {
    var buffer = [_]f32{ 0.0, 0.25, 0.5, 0.75, 1.0 };
    
    const processor = Self{
        .tone_map = .linear,
        .normalize = .none,
        .invert = false,
    };
    
    try processor.processInPlace(&buffer);
    
    // Values should be unchanged
    try std.testing.expectEqual(@as(f32, 0.0), buffer[0]);
    try std.testing.expectEqual(@as(f32, 0.25), buffer[1]);
    try std.testing.expectEqual(@as(f32, 0.5), buffer[2]);
    try std.testing.expectEqual(@as(f32, 0.75), buffer[3]);
    try std.testing.expectEqual(@as(f32, 1.0), buffer[4]);
}

test "processInPlace - max normalization" {
    var buffer = [_]f32{ 0.0, 0.5, 1.0, 1.5, 2.0 };
    
    const processor = Self{
        .tone_map = .linear,
        .normalize = .max,
        .invert = false,
    };
    
    try processor.processInPlace(&buffer);
    
    // Should be normalized by max value (2.0)
    try std.testing.expectEqual(@as(f32, 0.0), buffer[0]);
    try std.testing.expectEqual(@as(f32, 0.25), buffer[1]);
    try std.testing.expectEqual(@as(f32, 0.5), buffer[2]);
    try std.testing.expectEqual(@as(f32, 0.75), buffer[3]);
    try std.testing.expectEqual(@as(f32, 1.0), buffer[4]);
}

test "processInPlace - inversion" {
    var buffer = [_]f32{ 0.0, 0.25, 0.5, 0.75, 1.0 };
    
    const processor = Self{
        .tone_map = .linear,
        .normalize = .none,
        .invert = true,
    };
    
    try processor.processInPlace(&buffer);
    
    // Values should be inverted
    try std.testing.expectEqual(@as(f32, 1.0), buffer[0]);
    try std.testing.expectEqual(@as(f32, 0.75), buffer[1]);
    try std.testing.expectEqual(@as(f32, 0.5), buffer[2]);
    try std.testing.expectEqual(@as(f32, 0.25), buffer[3]);
    try std.testing.expectEqual(@as(f32, 0.0), buffer[4]);
}

test "processInPlace - combined operations" {
    var buffer = [_]f32{ 0.0, 1.0, 4.0, 9.0, 16.0 };
    
    const processor = Self{
        .tone_map = .sqrt,
        .normalize = .max,
        .invert = true,
    };
    
    try processor.processInPlace(&buffer);
    
    // After sqrt: [0, 1, 2, 3, 4]
    // After max norm (by 4): [0, 0.25, 0.5, 0.75, 1.0]
    // After invert: [1.0, 0.75, 0.5, 0.25, 0.0]
    try std.testing.expectEqual(@as(f32, 1.0), buffer[0]);
    try std.testing.expectEqual(@as(f32, 0.75), buffer[1]);
    try std.testing.expectEqual(@as(f32, 0.5), buffer[2]);
    try std.testing.expectEqual(@as(f32, 0.25), buffer[3]);
    try std.testing.expectEqual(@as(f32, 0.0), buffer[4]);
}

test "processInPlace - empty buffer" {
    var buffer = [_]f32{};
    
    const processor = Self{
        .tone_map = .sqrt,
        .normalize = .max,
        .invert = true,
    };
    
    // Should not crash on empty buffer
    try processor.processInPlace(&buffer);
}

test "processInPlace - all zeros" {
    var buffer = [_]f32{ 0.0, 0.0, 0.0 };
    
    const processor = Self{
        .tone_map = .sqrt,
        .normalize = .max,
        .invert = true,
    };
    
    try processor.processInPlace(&buffer);
    
    // When max is 0, norm_factor becomes 1, so zeros stay zeros
    // After invert: all ones
    try std.testing.expectEqual(@as(f32, 1.0), buffer[0]);
    try std.testing.expectEqual(@as(f32, 1.0), buffer[1]);
    try std.testing.expectEqual(@as(f32, 1.0), buffer[2]);
}


