//! Affine transformations.
//! Each one is specified as 6 numbers, (a, b, c, d, e, f) with
//!
//!   x' = a x + b y + c   [ a b c
//!   y' = d x + e y + f     d e f ]
//!
//! Or in more SIMD-friendly terms
//!
//!   p' = AB * p + DE * p + CF
//!
//! The cf part doesn't impact contractivity, it's determined by having the
//! absolute value of the determinant |AB;CD| be on (0, 1).

const std = @import("std");

const sq = @import("sequences");

ab: sq.Vc2,
cd: sq.Vc2,
ef: sq.Vc2,

const Self = @This();

pub fn apply(self: *const Self, pt: sq.Vc2) sq.Vc2 {
    return self.ab * pt + self.cd * pt + self.ef;
}

pub fn linearDeterminant(self: *const Self) f32 {
    return self.ab[0] * self.cd[1] - self.ab[1] * self.cd[0];
}

pub fn isContractive(self: *const Self) bool {
    const abs = @abs(self.linearDeterminant());
    return abs > 0 and abs < 1;
}

fn randomVc(rng: std.Random, std_dev: f32) sq.Vc2 {
    return .{ rng.floatNorm(f32) * std_dev, rng.floatNorm(f32) * std_dev };
}

pub fn randomGaussian(rng: std.Random, std_dev: f32) Self {
    return .{
        .ab = randomVc(rng, std_dev),
        .cd = randomVc(rng, std_dev),
        .ef = randomVc(rng, std_dev),
    };
}
