const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ----------------------------------------------------------------------
    // Dependencies

    const zigimg = b.dependency("zigimg", .{}).module("zigimg");

    const vulkan = it: {
        const registry = b.dependency("vulkan_headers", .{}).path("registry/vk.xml");
        const gen = b.dependency("vulkan", .{}).artifact("vulkan-zig-generator");

        const gen_cmd = b.addRunArtifact(gen);
        gen_cmd.addFileArg(registry);
        const vk_out_file = gen_cmd.addOutputFileArg("vk.zig");

        break :it b.createModule(.{ .root_source_file = vk_out_file });
    };

    // zGLFW
    const glfw = b.dependency("zglfw", .{}).module("glfw");

    // ----------------------------------------------------------------------
    // Modules

    const lib_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "zigimg", .module = zigimg },
            .{ .name = "vulkan", .module = vulkan },
            .{ .name = "glfw", .module = glfw },
        },
    });

    const lib = b.addLibrary(.{ .linkage = .static, .name = "sequences", .root_module = lib_mod });
    b.installArtifact(lib);

    lib_mod.addLibraryPath(b.path("vendor/glfw-3.4.bin.MACOS/lib-arm64/"));
    lib_mod.linkSystemLibrary("glfw", .{});

    lib_mod.addLibraryPath(b.path("../../VulkanSDK/1.4.309.0/macOS/lib"));
    lib_mod.linkSystemLibrary("vulkan", .{});

    // ----------------------------------------------------------------------
    // Sequences

    var sequence_registry = SequenceRegistry.discoverOrEmpty(b, b.allocator, "src/sequences", &.{
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sequences", .module = lib_mod },
            .{ .name = "zigimg", .module = zigimg },
            .{ .name = "vulkan", .module = vulkan },
            .{ .name = "glfw", .module = glfw },
        },
    });

    defer sequence_registry.deinit();

    // ----------------------------------------------------------------------
    // Build commands

    { // zig build (default) - build and install all sequences
        const default_step = b.getInstallStep();
        sequence_registry.installAll(default_step);
    }

    { // zig build check
        const step = b.step("check", "Check the app");
        sequence_registry.addAllChecksToStep(step);
    }

    { // zig build sq -- <sequence name>
        const step = b.step("sq", "run a sequence");

        if (b.args) |args| {
            if (args.len >= 1) {
                const name = args[0];
                if (sequence_registry.map.get(name)) |module| {
                    // Create and install ONLY the requested sequence
                    const exe = b.addExecutable(.{ .name = name, .root_module = module });
                    const install = b.addInstallArtifact(exe, .{});

                    const cmd = b.addRunArtifact(exe);
                    cmd.addArgs(args[1..]);

                    step.dependOn(&install.step);
                    step.dependOn(&cmd.step);
                }
            }
        }
    }

    { // zig build test
        const step = b.step("test", "Run unit tests");
        const lib_tests = b.addRunArtifact(b.addTest(.{ .root_module = lib_mod }));
        step.dependOn(&lib_tests.step);

        // Also check that all sequences compile
        sequence_registry.addAllChecksToStep(step);
    }
}

const ModuleTemplate = struct {
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    imports: []const std.Build.Module.Import = &.{},

    const Self = @This();

    pub fn createModule(self: *const Self, b: *std.Build, root_source_file: ?std.Build.LazyPath) *std.Build.Module {
        return b.createModule(.{
            .root_source_file = root_source_file,
            .target = self.target,
            .optimize = self.optimize,
            .imports = self.imports,
        });
    }
};

const SequenceRegistry = struct {
    allocator: std.mem.Allocator,
    b: *std.Build,
    map: std.StringHashMap(*std.Build.Module),

    const Self = @This();

    fn discoverOrEmpty(
        b: *std.Build,
        allocator: std.mem.Allocator,
        local_path: []const u8,
        template: *const ModuleTemplate,
    ) Self {
        return discover(b, allocator, local_path, template) catch .{
            .allocator = allocator,
            .b = b,
            .map = std.StringHashMap(*std.Build.Module).init(allocator),
        };
    }

    fn discover(
        b: *std.Build,
        allocator: std.mem.Allocator,
        local_path: []const u8,
        template: *const ModuleTemplate,
    ) !Self {
        var map = std.StringHashMap(*std.Build.Module).init(allocator);
        errdefer map.deinit();

        const cwd = std.fs.cwd();
        const sequence_dir = try cwd.openDir(local_path, .{ .iterate = true });

        var sequence_entries = sequence_dir.iterate();

        while (try sequence_entries.next()) |entry| {
            const is_file = entry.kind == .file;
            const is_zig = std.mem.endsWith(u8, entry.name, ".zig");
            if (is_file and is_zig) {
                const sequence_name = try allocator.dupe(u8, entry.name[0..(entry.name.len - 4)]);

                // Generate wrapper main file content
                const wrapper_content = try std.fmt.allocPrint(allocator,
                    \\pub fn main() !void {{ try @import("sequences").runSketch(@import("{s}"), "{s}"); }}
                , .{ sequence_name, sequence_name });

                // Create a WriteFile step that generates this content
                const gen_step = b.addWriteFiles();
                const wrapper_file = gen_step.add(try std.fmt.allocPrint(allocator, "{s}_main.zig", .{sequence_name}), wrapper_content);

                // Create module using generated wrapper as root
                const module = template.createModule(b, wrapper_file);

                // Add the individual sketch file as a module import
                const sketch_path = b.path(try std.fmt.allocPrint(allocator, "{s}/{s}.zig", .{ local_path, sequence_name }));
                const sketch_module = template.createModule(b, sketch_path);
                module.addImport(sequence_name, sketch_module);

                try map.put(sequence_name, module);
            }
        }

        return .{ .allocator = allocator, .b = b, .map = map };
    }

    pub fn deinit(self: *Self) void {
        var keys = self.map.keyIterator();
        while (keys.next()) |key| self.allocator.free(key.*);
        self.map.deinit();
    }

    pub fn addAllChecksToStep(self: *const Self, step: *std.Build.Step) void {
        var entries = self.map.iterator();
        while (entries.next()) |entry| {
            const exe = self.b.addExecutable(.{ .name = entry.key_ptr.*, .root_module = entry.value_ptr.* });
            step.dependOn(&exe.step);
        }
    }

    pub fn installAll(self: *const Self, step: *std.Build.Step) void {
        var entries = self.map.iterator();
        while (entries.next()) |entry| {
            const exe = self.b.addExecutable(.{ .name = entry.key_ptr.*, .root_module = entry.value_ptr.* });
            self.b.installArtifact(exe);
            step.dependOn(&self.b.addInstallArtifact(exe, .{}).step);
        }
    }
};
