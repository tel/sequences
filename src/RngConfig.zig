const std = @import("std");

seed: ?u64 = null,

const Self = @This();

/// Must outlive all `std.Random` based on it
pub const Seeded = struct {
    seed: u64,
    prng: std.Random.DefaultPrng,

    pub fn rng(self: *Seeded) std.Random {
        return self.prng.random();
    }
};

pub fn getSeeded(self: *const Self) Seeded {
    const seed = if (self.seed) |seed| seed else std.crypto.random.int(u64);
    const prng = std.Random.DefaultPrng.init(seed);
    return .{ .seed = seed, .prng = prng };
}
