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

        /// The reservoir is full when we've accumulated at least `capacity` many observations.
        pub fn isFull(self: *Self) bool {
            return self.count >= self.capacity;
        }

        /// Add an item to the stream. When the reservoir is full, this may
        /// replace an existing item in the reservoir.
        ///
        /// Note, this branch should be fairly predictable. It switches exactly
        /// once, permanently.
        pub fn add(self: *Self, item: T) void {
            if (self.isFull()) {
                const j = self.rng.uintLessThan(usize, self.count + 1);
                if (j < self.capacity) {
                    self.items[j] = item;
                }
            } else {
                self.items[self.count] = item;
            }
            self.count += 1;
        }

        /// Get the current sample. Valid until next add() call.
        pub fn sample(self: *const Self) []const T {
            return self.items[0..self.sampleSize()];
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
