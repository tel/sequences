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

    nonlins: []const Nonlin = &.{ .swirl, .spiral }, // Which nonlinearities to use
};

pub fn sequence(cx: sq.Context(Config)) !void {
    // IFS Generation
    var affs = try std.ArrayList(Aff).initCapacity(cx.allocator, cx.config.n_affs);
    defer affs.deinit();

    // Generate IFS
    for (0..cx.config.n_affs) |_| {
        const proposed = Aff.randomGaussian(cx.rng, cx.config.std_dev);
        try affs.append(proposed);
    }

    // Total space needed for the simulation
    var pts = try std.ArrayList(sq.Vc2).initCapacity(cx.allocator, 1 + cx.config.n_iters);
    defer pts.deinit();
    try pts.append(.{ 0, 0 });

    // Approximate percentile bounds calculation using reservoir sampling
    var x_sampler = try sq.ReservoirSampler(f32).init(cx.allocator, cx.rng, 10000);
    defer x_sampler.deinit();

    var y_sampler = try sq.ReservoirSampler(f32).init(cx.allocator, cx.rng, 10000);
    defer y_sampler.deinit();

    // Simulation "Chaos Game"
    {
        const sim_node = cx.node.start("simulation", cx.config.n_iters);
        defer sim_node.end();

        // This doesn't seem to have a significant impact.
        // 1024 or 2048 also work and achieve roughly the same effect.
        const window_size = 512;

        while (pts.items.len < cx.config.n_iters) {

            // Select the point
            //
            // This can be very painful! If we follow the chaos game literally,
            // we'd pick a random point each time and it's almost guaranteed to
            // be a cache eviction.
            //
            // Instead, we focus on a sliding window of recent points. This
            // seems to have a small "thinning" effect on the final image, but
            // otherwise doesn't impact it significantly.
            //
            // Since we're choosing from within this window, however, we're
            // much more likely to already have the point in cache.
            const pt_offset = cx.rng.uintLessThan(usize, @min(window_size, pts.items.len));
            const pt = pts.items[pts.items.len - pt_offset];

            // The normal chaos game would choose a random transformation to
            // apply, but that has significant performance implications.
            //
            // - This means we only use each randomly selected pt once, increasing the cost of the cache misses
            // - We also risk cache evicting for each choice of affine (though they're small so we might get lucky)
            // - We also basically always branch mispredict the nonlinearity to perform
            //
            // We improve upon all three by instead applying every function in
            // our IFS set to each point we select. This doesn't appear to harm
            // the quality of the output at all while it roughly doubled the
            // speed.
            for (affs.items) |aff| {
                for (cx.config.nonlins) |nonlin| {
                    const new_pt = aff.apply(nonlin.apply(pt));
                    try pts.append(new_pt);
                    x_sampler.add(new_pt[0]);
                    y_sampler.add(new_pt[1]);
                }
            }

            if (cx.rng.float(f32) > 0.9) sim_node.setCompletedItems(pts.items.len - 1);
        }

        cx.timer.report("simulation", .seconds);
    }

    // Compute 95% percentile bounds from sampled data
    const fitted_rect = it: {
        const bounds_node = cx.node.start("computing bounds", 2);
        defer bounds_node.end();

        const x_coords = x_sampler.sample();
        const y_coords = y_sampler.sample();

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

        const data_center = sq.Pt2{ (x_min + x_max) / 2.0, (y_min + y_max) / 2.0 };

        const target_aspect = cx.config.frame.width / cx.config.frame.height;

        const padding = 1.1;
        var fitted_width = (x_max - x_min) * padding;
        var fitted_height = (y_max - y_min) * padding;

        // Adjust to maintain target aspect ratio
        const current_aspect = fitted_width / fitted_height;
        if (current_aspect > target_aspect) {
            fitted_height = fitted_width / target_aspect;
        } else {
            fitted_width = fitted_height * target_aspect;
        }

        // Create the fitted rectangle centered on the data
        var fitted_rect = sq.Rect2.ofExtent(.{ .width = fitted_width, .height = fitted_height });
        fitted_rect.offset = data_center - sq.Pt2{ fitted_width / 2.0, fitted_height / 2.0 };

        cx.timer.report("bounds computation", .seconds);

        break :it fitted_rect;
    };

    // ----------------------------
    // Histogram and image creation

    var raster = try sq.GrayscaleRaster.init(cx.allocator, cx.config.frame.toPixels(cx.config.dpu));
    defer raster.deinit();

    {
        const raster_node = cx.node.start("rasterizing", pts.items.len);
        defer raster_node.end();
        for (pts.items) |pt| {
            if (fitted_rect.contains(pt)) {
                const uv = fitted_rect.getUv(pt);
                raster.splat(uv, 0.1, .bilinear);
            }
            raster_node.completeOne();
        }

        cx.timer.report("rasterizing", .seconds);
    }

    const processor = sq.StdGrayscalePostProcessor{ .tone_map = .log, .normalize = .max, .invert = true };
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
