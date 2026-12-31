const std = @import("std");

pub fn build(b: *std.Build) void {
    const tests = b.step("test", "Run the tests of the engine and of the tools");
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "engine", .root_module = engine(b, .debug) })).step);
    tests.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "tools", .root_module = tool(b, .debug) })).step);

    // The trainer starts this program to draw its pictures, so it needs a file that stays.
    const program = b.addExecutable(.{ .name = "doodle", .root_module = tool(b, .safe) });
    b.installArtifact(program);
    const run = b.addRunArtifact(program);
    run.setCwd(b.path("."));
    run.addPassthruArgs();
    b.step("doodle", "Run the tool: zig build doodle -- <command>").dependOn(&run.step);
}

fn engine(b: *std.Build, optimize: std.lang.Optimize) *std.Build.Module {
    const root = host(b, "engine/root.zig", optimize);
    root.addImport("kernels", host(b, "engine/kernels.zig", optimize));
    return root;
}

fn tool(b: *std.Build, optimize: std.lang.Optimize) *std.Build.Module {
    const root = host(b, "src/main.zig", optimize);
    root.addImport("doodle", engine(b, optimize));
    return root;
}

fn host(b: *std.Build, file: []const u8, optimize: std.lang.Optimize) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path(file), .target = b.graph.host, .optimize = optimize });
}
