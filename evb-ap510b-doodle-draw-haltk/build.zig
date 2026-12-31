const std = @import("std");
const haltk = @import("haltk");

pub fn build(b: *std.Build) void {
    const options = b.addOptions();
    options.addOption(bool, "self_check", b.option(bool, "self-check", "Guess the stored drawings at each start and print the report") orelse false);
    options.addOption(bool, "print_ink", b.option(bool, "print-ink", "Print the strokes of each drawing on the console after its guess") orelse false);
    // haltk and the app are built without the vector instructions of the processor. The sums of the network use them, so they are
    // a library with a target of its own, and its function takes only a pointer to numbers and pointers. The library is always
    // optimized, because the compiler makes no vector loops for the Debug image.
    const sums = b.addLibrary(.{ .name = "doodle_kernels", .linkage = .static, .root_module = b.createModule(.{
        .root_source_file = b.path("app/vector/kernels.zig"),
        .optimize = .safe,
        .target = b.resolveTargetQuery(.{
            .cpu_arch = .thumb,
            .os_tag = .freestanding,
            .abi = .none,
            .cpu_model = .{ .explicit = &std.Target.arm.cpu.cortex_m55 },
            .cpu_features_add = std.Target.arm.featureSet(&.{ .@"8msecext", .fp_armv8d16, .mve }),
            .cpu_features_sub = std.Target.arm.featureSet(&.{.mve_fp}),
        }),
    }) });
    const kernels = b.createModule(.{ .root_source_file = b.path("app/vector/linked.zig") });
    kernels.linkLibrary(sums);
    haltk.product(b, .{
        .app_root = b.path("app/main.zig"),
        .app_imports = &.{ .{ .name = "settings", .module = options.createModule() }, .{ .name = "kernels", .module = kernels } },
    });

    const sdk = b.dependency("haltk", .{ .sdk = true }).builder;
    const tests = b.top_level_steps.get("test").?;
    const engine_tests = b.addTest(.{ .name = "doodle", .root_module = engine(b, sdk, .debug) });
    tests.step.dependOn(&b.addRunArtifact(engine_tests).step);
    const tool_tests = b.addTest(.{ .name = "doodle-tool", .root_module = tool(b, sdk, .debug) });
    tests.step.dependOn(&b.addRunArtifact(tool_tests).step);

    const program = b.addExecutable(.{ .name = "doodle", .root_module = tool(b, sdk, .safe) });
    const run = b.addRunArtifact(program);
    run.setCwd(b.path("."));
    run.addPassthruArgs();
    b.step("doodle", "Check the network on this PC: zig build doodle -- <command>").dependOn(&run.step);
}

fn engine(b: *std.Build, sdk: *std.Build, optimize: std.lang.Optimize) *std.Build.Module {
    const root = host(b, b.path("app/doodle/root.zig"), optimize);
    root.addImport("kernels", host(b, b.path("app/vector/kernels.zig"), optimize));
    const names = host(b, b.path("tools/haltk.zig"), optimize);
    names.addImport("graphics", host(b, sdk.path("core/graphics/native/native.zig"), optimize));
    root.addImport("haltk", names);
    return root;
}

fn tool(b: *std.Build, sdk: *std.Build, optimize: std.lang.Optimize) *std.Build.Module {
    const root = host(b, b.path("tools/main.zig"), optimize);
    const doodle = engine(b, sdk, optimize);
    root.addImport("doodle", doodle);
    root.addImport("graphics", doodle.import_table.get("haltk").?.import_table.get("graphics").?);
    return root;
}

fn host(b: *std.Build, file: std.Build.LazyPath, optimize: std.lang.Optimize) *std.Build.Module {
    return b.createModule(.{ .root_source_file = file, .target = b.graph.host, .optimize = optimize });
}
