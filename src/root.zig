//! By convention, root.zig is the root source file when making a library. If
//! you are making an executable, the convention is to delete this file and
//! start with main.zig instead.
const std = @import("std");

pub const Timer = @import("Timer.zig");
pub const RngConfig = @import("RngConfig.zig");
pub const ReservoirSampler = @import("ReservoirSampler.zig").Make;
pub const GrayscaleRaster = @import("GrayscaleRaster.zig");
pub const StdGrayscalePostProcessor = @import("StdGrayscalePostProcessor.zig");

pub const Extent2 = @import("Extent2.zig");
pub const Rect2 = @import("Rect2.zig");
pub const Extent2i = @import("Extent2i.zig");
pub const Rect2i = @import("Rect2i.zig");

// A 2D point or vector in UV space, i.e. [0,1) x [0,1).
pub const Uv2 = @Vector(2, f32);

// A 2D point or vector in Normalized Device Coordinates space, i.e. (-1,1) x (-1,1).
pub const Ndc2 = @Vector(2, f32);

/// A 2D point in a floating point coordinate system.
pub const Pt2 = @Vector(2, f32);

/// A 2D vector in a floating point coordinate system.
pub const Vc2 = @Vector(2, f32);

/// A 2D point in an integral coordinate system.
pub const Pt2i = @Vector(2, i32);

/// A 2D "vector" in an integral coordinate system.
/// Note these aren't true vectors for a lot of reasons, but they're still
/// convenient to think of as the difference between two `Pt2i`s.
pub const Vc2i = @Vector(2, i32);

pub fn Context(comptime Cfg: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        node: std.Progress.Node,
        config: *const Cfg,
        timer: *Timer,
        rng: std.Random,
        out_dir: []const u8,

        pub const Body = *const fn (Self) anyerror!void;
    };
}


pub fn runSketch(comptime sketch_module: type, sketch_name: []const u8) !void {
    // Compile-time validation that the sketch module has required declarations
    comptime {
        if (!@hasDecl(sketch_module, "Config")) {
            @compileError("Sketch module must have a 'Config' declaration");
        }
        if (!@hasDecl(sketch_module, "sequence")) {
            @compileError("Sketch module must have a 'sequence' function");
        }
    }
    
    // Extract Config and sequence function from the sketch module
    const Config = sketch_module.Config;
    const sequence_fn = sketch_module.sequence;
    
    // Run the sketch with the convention-based approach
    var gpa = std.heap.GeneralPurposeAllocator(.{}).init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var config_path = std.ArrayList(u8).init(allocator);
    defer config_path.deinit();

    try std.fmt.format(config_path.writer(), "src/sequences/{s}.zon", .{sketch_name});

    const zp = std.zon.parse;
    const log = std.log.scoped(.runSketch);

    const source = std.fs.cwd().readFileAllocOptions(allocator, config_path.items, 1024 * 1024, null, 8, 0) catch |err| {
        log.err("Failed to read config file '{s}': {}", .{ config_path.items, err });
        return err;
    };
    defer allocator.free(source);

    var status = zp.Status{};
    defer status.deinit(allocator);

    const config = zp.fromSlice(Config, allocator, source, &status, .{}) catch |e| {
        if (e == error.ParseZon) {
            var errors = status.iterateErrors();
            while (errors.next()) |err| {
                switch (err) {
                    .zoir => |compile_error| {
                        const zoir = status.zoir.?;
                        for (compile_error.getNotes(zoir)) |note| {
                            log.err("config zoir note: {s}", .{note.msg.get(zoir)});
                        }
                    },
                    .type_check => |tc| log.err("config type check note: {s}", .{tc.message}),
                }
            }
        }
        return e;
    };
    defer zp.free(allocator, config);

    // Create output directory for this sketch
    var out_dir_path = std.ArrayList(u8).init(allocator);
    defer out_dir_path.deinit();
    try std.fmt.format(out_dir_path.writer(), "out/{s}", .{sketch_name});
    
    std.fs.cwd().makePath(out_dir_path.items) catch |err| switch (err) {
        error.PathAlreadyExists => {}, // Directory already exists, that's fine
        else => return err,
    };

    const root_node = std.Progress.start(.{ .root_name = "sketch" });
    defer root_node.end();

    var timer = Timer.start();

    const seed: u64 = if (@hasField(Config, "seed") and config.seed != null) config.seed.? else std.crypto.random.int(u64);
    std.debug.print("seed = {d}\n", .{seed});
    var prng = std.Random.DefaultPrng.init(seed);
    const rng = prng.random();

    const context = Context(Config){
        .allocator = allocator,
        .node = root_node,
        .config = &config,
        .timer = &timer,
        .rng = rng,
        .out_dir = out_dir_path.items,
    };

    try sequence_fn(context);
}

test "types" {
    std.testing.refAllDeclsRecursive(Timer);
    std.testing.refAllDeclsRecursive(RngConfig);

    std.testing.refAllDeclsRecursive(Extent2);
    std.testing.refAllDeclsRecursive(Rect2);
    std.testing.refAllDeclsRecursive(Extent2i);
    std.testing.refAllDeclsRecursive(Rect2i);
}
