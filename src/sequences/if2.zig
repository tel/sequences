const std = @import("std");

const sq = @import("sequences");
const im = @import("zigimg");

const Aff = @import("if/Aff.zig");

pub const Config = struct {
    frame: sq.Extent2 = .{ .width = 5.0, .height = 5.0 },
    dpu: u32 = 300,

    seed: ?u64 = null,

    n_affs: u32 = 5,
    std_dev: f32 = 0.6,
    n_iters: usize = 28,
    n_seeds: u32 = 3,

    nonlins: []const Nonlin = &.{ .swirl, .spiral }, // Which nonlinearities to use
};

pub fn sequence(cx: sq.Context(Config)) !void {
    // IFS Generation
    var affs = try std.ArrayList(Aff).initCapacity(cx.allocator, cx.config.n_affs);
    defer affs.deinit();

    const nonlins = cx.config.nonlins;

    // Generate IFS
    for (0..cx.config.n_affs) |_| {
        const proposed = Aff.randomGaussian(cx.rng, cx.config.std_dev);
        try affs.append(proposed);
    }

    // Simulation "Chaos Game"
    //
    // Sort of? I'm actually applying random transformations to all of the as-of-yet known points.
    const sim_rect = sq.Rect2.ofExtentCentered(cx.config.frame);

    // total space needed for the simulation
    var pts = try std.ArrayList(sq.Vc2).initCapacity(cx.allocator, cx.config.n_iters + cx.config.n_seeds);
    defer pts.deinit();

    // Seed with initial points
    if (cx.config.n_seeds == 1) {
        try pts.append(.{ 0, 0 });
    } else {
        for (0..cx.config.n_seeds) |_| {
            const random_x = (cx.rng.float(f32) - 0.5) * sim_rect.extent.width * 0.8;
            try pts.append(.{ random_x, 0 });
        }
    }

    // Just-in-time generation and transformation with reservoir sampling for bounds
    var x_sampler = try sq.ReservoirSampler(f32).init(cx.allocator, cx.rng, 10000);
    defer x_sampler.deinit();
    var y_sampler = try sq.ReservoirSampler(f32).init(cx.allocator, cx.rng, 10000);
    defer y_sampler.deinit();

    const sim_node = cx.node.start("simulation", cx.config.n_iters);
    for (0..cx.config.n_iters) |i| {

        // Generate random choices on the fly
        const nonlin = nonlins[cx.rng.uintLessThan(usize, nonlins.len)];
        const aff = affs.items[cx.rng.uintLessThan(usize, affs.items.len)];
        const point_idx = cx.rng.uintLessThan(usize, pts.items.len);

        // Apply transformations and append
        const pt = pts.items[point_idx];
        const new_pt = aff.apply(nonlin.apply(pt));
        try pts.append(new_pt);

        // Sample coordinates for bounds calculation
        x_sampler.add(new_pt[0]);
        y_sampler.add(new_pt[1]);

        if (i % 1000000 == 0) sim_node.setCompletedItems(i);
    }
    sim_node.end();

    cx.timer.report("simulation", .seconds);

    // Compute 95% percentile bounds from sampled data
    const bounds_node = cx.node.start("computing bounds", 2);

    const x_coords = try cx.allocator.dupe(f32, x_sampler.sample());
    defer cx.allocator.free(x_coords);
    const y_coords = try cx.allocator.dupe(f32, y_sampler.sample());
    defer cx.allocator.free(y_coords);

    // Sort coordinates to find percentiles
    std.mem.sort(f32, x_coords, {}, std.sort.asc(f32));
    std.mem.sort(f32, y_coords, {}, std.sort.asc(f32));

    // Get 2.5th and 97.5th percentiles (95% of data)
    const p025_idx = x_coords.len * 25 / 1000; // 2.5%
    const p975_idx = x_coords.len * 975 / 1000; // 97.5%

    const x_min = x_coords[p025_idx];
    const x_max = x_coords[p975_idx];
    const y_min = y_coords[p025_idx];
    const y_max = y_coords[p975_idx];

    bounds_node.end();
    cx.timer.report("bounds computation", .seconds);

    // Create a rectangle that maintains aspect ratio but fits the 95% data
    const target_aspect = cx.config.frame.width / cx.config.frame.height;
    const data_center = sq.Pt2{ (x_min + x_max) / 2.0, (y_min + y_max) / 2.0 };

    // Add padding and maintain aspect ratio
    const padding = 1.1; // 10% padding
    var fitted_width = (x_max - x_min) * padding;
    var fitted_height = (y_max - y_min) * padding;

    // Adjust to maintain target aspect ratio
    const current_aspect = fitted_width / fitted_height;
    if (current_aspect > target_aspect) {
        // Too wide, increase height
        fitted_height = fitted_width / target_aspect;
    } else {
        // Too tall, increase width
        fitted_width = fitted_height * target_aspect;
    }

    // Create the fitted rectangle centered on the data
    var fitted_rect = sq.Rect2.ofExtent(.{ .width = fitted_width, .height = fitted_height });
    fitted_rect.offset = data_center - sq.Pt2{ fitted_width / 2.0, fitted_height / 2.0 };

    // ----------------------------
    // Histogram and image creation
    const pixel_extent = cx.config.frame.toPixels(cx.config.dpu);

    var raster = try sq.GrayscaleRaster.init(cx.allocator, pixel_extent);
    defer raster.deinit();

    const raster_node = cx.node.start("rasterizing", pts.items.len);
    for (pts.items) |pt| {
        if (fitted_rect.contains(pt)) {
            const uv = fitted_rect.getUv(pt);
            raster.splat(uv, 0.1, .bilinear);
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


const eps = std.math.floatEps(f32);

const Nonlin = enum {
    sin,
    circle,
    swirl,
    horseshoe,
    ex,
    waves,
    handkerchief,
    spiral,

    const Self = @This();

    pub fn apply(self: Self, pt: sq.Pt2) sq.Pt2 {
        const x = pt[0];
        const y = pt[1];
        const r2 = x * x + y * y;
        const r = @sqrt(r2);
        const theta = std.math.atan2(y, x);

        switch (self) {
            .sin => return @sin(pt),
            .circle => {
                if (r2 < eps) return pt;
                return pt / @as(sq.Vc2, @splat(r));
            },
            .swirl => {
                const s = @sin(r2);
                const c = @cos(r2);
                return .{ x * s - y * c, x * c + y * s };
            },
            .horseshoe => {
                if (r < eps) return pt;
                const inv_r = 1.0 / r;
                return .{ (x - y) * (x + y) * inv_r, 2.0 * x * y * inv_r };
            },
            .ex => {
                const p0 = std.math.pow(f32, r, 3);
                const p1 = std.math.pow(f32, r, 3);
                return .{ p0 * @sin(theta + r), p1 * @cos(theta - r) };
            },
            .waves => {
                return .{ x + 0.1 * @sin(y * 2.0), y + 0.1 * @sin(x * 2.0) };
            },
            .handkerchief => {
                if (r < eps) return pt;
                return .{ r * @sin(theta + r), r * @cos(theta - r) };
            },
            .spiral => {
                if (r < eps) return pt;
                const inv_r = 1.0 / r;
                return .{ inv_r * (@cos(theta) + @sin(r)), inv_r * (@sin(theta) - @cos(r)) };
            },
        }
    }
};
