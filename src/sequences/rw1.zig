const std = @import("std");

const sq = @import("sequences");
const im = @import("zigimg");

pub const Config = struct {
    frame: sq.Extent2 = .{ .width = 11.0, .height = 8.5 },
    dpu: u32 = 300,

    seed: ?u64,

    niter: usize = 1000,
    out_of_bounds_limit: usize = 1000,
    scale: f32 = 0.01,
    start_width: f32 = 0.8,
};

pub fn sequence(cx: sq.Context(Config)) !void {
    const sim_rect = sq.Rect2.ofExtentCentered(cx.config.frame);
    const pixel_extent = cx.config.frame.toPixels(cx.config.dpu);

    var raster = try sq.GrayscaleRaster.init(cx.allocator, pixel_extent);
    defer raster.deinit();

    var state = newState(cx.config, cx.rng);

    const sim_node = cx.node.start("simulation", cx.config.niter);

    var out_of_bounds: usize = 0;
    for (0..cx.config.niter) |i| {
        const perturb = sq.Pt2{ cx.rng.floatNorm(f32), cx.rng.floatNorm(f32) } * @as(sq.Pt2, @splat(cx.config.scale));

        state = state + perturb;

        if (sim_rect.contains(state)) {
            out_of_bounds = 0;
            const uv = sim_rect.getUv(state);
            raster.splat(uv, 0.1, .point);
        } else {
            out_of_bounds += 1;
        }

        if (out_of_bounds > cx.config.out_of_bounds_limit) {
            state = newState(cx.config, cx.rng);
        }

        if (i % 10000 == 0) sim_node.setCompletedItems(i);
    }

    sim_node.end();

    cx.timer.report("simulation", .seconds);

    const postpro_node = cx.node.start("post-process", raster.buffer.len);
    const processor = sq.StdGrayscalePostProcessor{
        .tone_map = .sqrt,
        .normalize = .max,
        .invert = true,
    };
    try processor.processInPlace(raster.buffer);
    postpro_node.end();
    cx.timer.report("post-process", .seconds);

    const out_path = try std.fs.path.join(cx.allocator, &.{ cx.out_dir, "render.png" });
    defer cx.allocator.free(out_path);
    try raster.writeToFile(cx.allocator, out_path, .{});
    cx.timer.report("save", .seconds);
}

fn newState(config: *const Config, rng: std.Random) sq.Pt2 {
    const w = config.frame.width * config.start_width;
    const x = rng.float(f32) * w - w / 2;
    return sq.Pt2{ x, 0 };
}

fn studentT(rng: std.Random, nu: f32) f32 {
    // Draw standard normal
    const z = rng.floatNorm(f32);

    // Draw chi-squared with nu degrees of freedom
    var v: f32 = 0;
    for (0..@intFromFloat(nu)) |_| {
        const n = rng.floatNorm(f32);
        v += n * n;
    }

    // Student's t = Z / sqrt(V/nu)
    return z / @sqrt(v / nu);
}

const eps = std.math.floatEps(f32);
