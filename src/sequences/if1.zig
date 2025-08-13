const std = @import("std");

const sq = @import("sequences");
const im = @import("zigimg");
const Aff = @import("if/Aff.zig");

pub const Config = struct {
    frame: sq.Extent2 = .{ .width = 5.0, .height = 5.0 },
    dpu: u32 = 300,

    seed: ?u64 = null,

    n_maps: u32 = 5,
    std_dev: f32 = 0.6,
    n_iters: u32 = 28,
    n_seeds: u32 = 3,
};

pub fn sequence(cx: sq.Context(Config)) !void {
    // IFS Generation
    var affs = try std.ArrayList(Aff).initCapacity(cx.allocator, cx.config.n_maps);
    defer affs.deinit();

    // Generate IFS
    for (0..cx.config.n_maps) |_| {
        const proposed = Aff.randomGaussian(cx.rng, cx.config.std_dev);
        try affs.append(proposed);
    }

    if (affs.items.len != cx.config.n_maps) return error.CouldNotGenerateIFS;
    cx.timer.report("ifs generation", .millis);

    // Simulation "Chaos Game"
    //
    // Sort of? I'm actually applying random transformations to all of the as-of-yet known points.
    const sim_rect = sq.Rect2.ofExtentCentered(cx.config.frame);

    // total space needed for the simulation
    const max_pt_count = cx.config.n_seeds * std.math.pow(usize, 2, cx.config.n_iters);
    var pts = try std.ArrayList(sq.Vc2).initCapacity(cx.allocator, max_pt_count);
    defer pts.deinit();

    // Seed with a few points distributed around the X-axis
    for (0..cx.config.n_seeds) |_| {
        const random_x = (cx.rng.float(f32) - 0.5) * sim_rect.extent.width * 0.8;
        try pts.append(.{ random_x, 0 });
    }

    const sim_node = cx.node.start("simulation", cx.config.n_iters);
    for (0..cx.config.n_iters) |_| {
        const iter_node = sim_node.start("iter", pts.items.len);
        defer iter_node.end();

        const i_aff = cx.rng.uintLessThan(usize, affs.items.len);
        const aff = affs.items[i_aff];

        for (pts.items) |pt| {
            const pt_new = aff.apply(pt);
            try pts.append(pt_new);
            iter_node.completeOne();
        }
    }
    sim_node.end();

    cx.timer.report("simulation", .seconds);

    // Histogram and image creation
    const pixel_extent = cx.config.frame.toPixels(cx.config.dpu);

    var raster = try sq.GrayscaleRaster.init(cx.allocator, pixel_extent);
    defer raster.deinit();

    const raster_node = cx.node.start("rasterizing", pts.items.len);
    for (pts.items) |pt| {
        if (sim_rect.contains(pt)) {
            const uv = sim_rect.getUv(pt);
            raster.splat(uv, 0.1, .point);
        }
        raster_node.completeOne();
    }
    raster_node.end();
    cx.timer.report("rasterizing", .seconds);

    const processor = sq.StdGrayscalePostProcessor{
        .tone_map = .log,
        .normalize = .max,
        .invert = true,
    };
    try processor.processInPlace(raster.buffer);
    cx.timer.report("color-mapping", .seconds);

    const out_path = try std.fs.path.join(cx.allocator, &.{ cx.out_dir, "render.png" });
    defer cx.allocator.free(out_path);
    try raster.writeToFile(cx.allocator, out_path, .{});
    cx.timer.report("save", .seconds);
}

