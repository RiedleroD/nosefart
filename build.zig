const std = @import("std");

const Translator = @import("translate_c").Translator;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const translate_c = b.dependency("translate_c", .{});

    const libnosefart = buildLibnosefart(b, target, optimize);
    const trans_nosefart: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/linux/main_linux.c"),
        .target = target,
        .optimize = optimize,
        .extra_args = &.{
            "-DNSF_PLAYER",
        },
        .link_system_libs = &.{
            .{ .name = "SDL2" },
            .{ .name = "m" },
        },
        .default_init = true,
    });
    const trans_libnosefart: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/linux/libnosefart.c"),
        .target = target,
        .optimize = optimize,
        .pub_static = true,
        .extra_args = &.{
            "-DNSF_PLAYER",
        },
        .link_system_libs = &.{
            .{ .name = "SDL2" },
            .{ .name = "m" },
        },
        .default_init = true,
    });
    trans_nosefart.linkLibrary(libnosefart);
    trans_libnosefart.linkLibrary(libnosefart);

    // Here we define an executable. An executable needs to have a root module
    // which needs to expose a `main` function. While we could add a main function
    // to the module defined above, it's sometimes preferable to split business
    // logic and the CLI into two separate modules.
    //
    // If your goal is to create a Zig library for others to use, consider if
    // it might benefit from also exposing a CLI tool. A parser library for a
    // data serialization format could also bundle a CLI syntax checker, for example.
    //
    // If instead your goal is to create an executable, consider if users might
    // be interested in also being able to embed the core functionality of your
    // program in their own executable in order to avoid the overhead involved in
    // subprocessing your CLI tool.
    //
    // If neither case applies to you, feel free to delete the declaration you
    // don't need and to put everything under a single module.
    const exe = b.addExecutable(.{
        .name = "nosefart",
        .root_module = trans_nosefart.mod,
    });

    // This declares intent for the executable to be installed into the
    // install prefix when running `zig build` (i.e. when executing the default
    // step). By default the install prefix is `zig-out/` but can be overridden
    // by passing `--prefix` or `-p`.
    b.installArtifact(exe);

    // This creates a top level step. Top level steps have a name and can be
    // invoked by name when running `zig build` (e.g. `zig build run`).
    // This will evaluate the `run` step rather than the default step.
    // For a top level step to actually do something, it must depend on other
    // steps (e.g. a Run step, as we will see in a moment).
    const run_step = b.step("run", "Run the app");

    // This creates a RunArtifact step in the build graph. A RunArtifact step
    // invokes an executable compiled by Zig. Steps will only be executed by the
    // runner if invoked directly by the user (in the case of top level steps)
    // or if another step depends on it, so it's up to you to define when and
    // how this Run step will be executed. In our case we want to run it when
    // the user runs `zig build run`, so we create a dependency link.
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    // By making the run step depend on the default step, it will be run from the
    // installation directory rather than directly from within the cache directory.
    run_cmd.step.dependOn(b.getInstallStep());

    // This allows the user to pass arguments to the application in the build
    // command itself, like this: `zig build run -- arg1 arg2 etc`
    run_cmd.addPassthruArgs();

    const test_module = b.createModule(.{
        .root_source_file = b.path("test/test.zig"),
        .target = b.graph.host,
    });
    test_module.addImport("nosefart", trans_libnosefart.mod);

    const test_exe = b.addTest(.{
        .name = "unit_tests",
        .root_module = test_module,
    });
    const test_cmd = b.addRunArtifact(test_exe);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&test_cmd.step);
    test_cmd.enableProtocolMode();
}

fn buildLibnosefart(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Step.Compile {
    const mod = b.createModule(.{
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });

    const makeconf = b.addSystemCommand(&.{"make", "nsfobj/config.h"});

    mod.addCSourceFiles(.{
        .root = b.path("src"),
        .files = &.{
            "nsfinfo.c",
            "memguard.c",
            "log.c",

            "machine/nsf.c",
            "cpu/nes6502/nes6502.c",
            "sndhrdw/fds_snd.c",
            "sndhrdw/fmopl.c",
            "sndhrdw/mmc5_snd.c",
            "sndhrdw/nes_apu.c",
            "sndhrdw/vrc7_snd.c",
            "sndhrdw/vrcvisnd.c",
        },
        .flags = &.{
            "-Isrc",
            "-Isrc/sndhrdw",
            "-Isrc/machine",
            "-Isrc/cpu/nes6502",
            "-Insfobj",

            "-DNSF_PLAYER",
            "-std=c99",
        },
    });
    const lib = b.addLibrary(.{
        .name = "nosefart",
        .root_module = mod,
    });
    lib.installHeader(b.path("nsfobj/config.h"), "config.h");

    lib.installHeader(b.path("src/nsfinfo.h"), "nsfinfo.h");
    lib.installHeader(b.path("src/osd.h"), "osd.h");
    lib.installHeader(b.path("src/log.h"), "log.h");
    lib.installHeader(b.path("src/types.h"), "types.h");
    lib.installHeader(b.path("src/memguard.h"), "memguard.h");

    lib.installHeader(b.path("src/machine/nsf.h"), "nsf.h");
    lib.installHeader(b.path("src/cpu/nes6502/nes6502.h"), "nes6502.h");
    lib.installHeader(b.path("src/sndhrdw/nes_apu.h"), "nes_apu.h");

    lib.step.dependOn(&makeconf.step);
    return lib;
}
