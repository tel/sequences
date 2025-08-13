const std = @import("std");

/// Reservoir sampling maintains a uniform random sample of fixed size from a stream of unknown length.
///
/// Algorithm:
/// 1. Fill reservoir with first K items
/// 2. For each subsequent item i (where i > K):
///    - Generate random j in [1, i]
///    - If j ≤ K, replace reservoir[j-1] with new item
///
/// This guarantees each item in the stream has equal probability of being in the final sample.
pub fn Make(comptime T: type) type {
    return struct {
        items: []T,
        count: usize = 0,
        capacity: usize,
        allocator: std.mem.Allocator,
        rng: std.Random,

        const Self = @This();

        /// Initialize with a random number generator and capacity
        pub fn init(allocator: std.mem.Allocator, rng: std.Random, capacity: usize) !Self {
            const items = try allocator.alloc(T, capacity);
            return .{ .items = items, .capacity = capacity, .allocator = allocator, .rng = rng };
        }

        /// Free the allocated memory
        pub fn deinit(self: *Self) void {
            self.allocator.free(self.items);
        }

        /// Add an item to the stream. May replace an existing item in the reservoir.
        pub fn add(self: *Self, item: T) void {
            if (self.count < self.capacity) {
                // Reservoir not full, just add
                self.items[self.count] = item;
            } else {
                // Reservoir full, maybe replace random item
                const j = self.rng.uintLessThan(usize, self.count + 1);
                if (j < self.capacity) {
                    self.items[j] = item;
                }
            }
            self.count += 1;
        }

        /// Get the current sample. Valid until next add() call.
        pub fn sample(self: *const Self) []const T {
            return self.items[0..@min(self.count, self.capacity)];
        }

        /// Get number of items seen (may be larger than sample size)
        pub fn totalCount(self: *const Self) usize {
            return self.count;
        }

        /// Get current sample size
        pub fn sampleSize(self: *const Self) usize {
            return @min(self.count, self.capacity);
        }
    };
}
