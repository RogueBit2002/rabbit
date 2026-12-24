const std = @import("std");

pub fn build(b: *std.Build) void {

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const toml_mod = b.dependency("toml", .{ }).module("toml");
    const clap_mod = b.dependency("clap", .{ }).module("clap");
    const vaxis_mod = b.dependency("vaxis", .{ }).module("vaxis");

    const rabbit_tui_mod = b.createModule(.{
        .root_source_file = b.path("src/tui/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "vaxis", .module = vaxis_mod }
        }
    });

    const exe = b.addExecutable(.{
        .name = "rabbit",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/app/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "toml", .module = toml_mod },
                .{ .name = "clap", .module = clap_mod },
                .{ .name = "rabbit_tui", .module = rabbit_tui_mod },
            },
        }),
    });

    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
