//! build.zig - Build script for the Zig port of Linux 0.11.
//!
//! Produces a freestanding 32-bit x86 (i386) ELF kernel, linked at 1 MiB with
//! a Multiboot header, plus convenience `run` and `debug` steps that launch it
//! under QEMU.

const std = @import("std");

pub fn build(b: *std.Build) void {
    // Target: bare-metal i386, the architecture Linux 0.11 ran on.  We disable
    // the FPU/MMX/SSE feature set (a kernel must not use them before saving
    // FPU state) and add soft-float so the compiler never emits SSE.
    const features = std.Target.x86.Feature;
    var disabled = std.Target.Cpu.Feature.Set.empty;
    disabled.addFeature(@intFromEnum(features.mmx));
    disabled.addFeature(@intFromEnum(features.sse));
    disabled.addFeature(@intFromEnum(features.sse2));
    disabled.addFeature(@intFromEnum(features.sse3));
    disabled.addFeature(@intFromEnum(features.ssse3));
    disabled.addFeature(@intFromEnum(features.sse4_1));
    disabled.addFeature(@intFromEnum(features.sse4_2));
    disabled.addFeature(@intFromEnum(features.avx));
    disabled.addFeature(@intFromEnum(features.avx2));
    disabled.addFeature(@intFromEnum(features.x87));
    var enabled = std.Target.Cpu.Feature.Set.empty;
    enabled.addFeature(@intFromEnum(features.soft_float));

    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_features_sub = disabled,
        .cpu_features_add = enabled,
    });

    const optimize = b.standardOptimizeOption(.{
        .preferred_optimize_mode = .ReleaseSmall,
    });

    const kernel = b.addExecutable(.{
        .name = "system", // the 0.11 build called the linked kernel "system"
        .root_source_file = b.path("src/kernel.zig"),
        .target = target,
        .optimize = optimize,
        .code_model = .kernel,
    });
    kernel.setLinkerScript(b.path("linker.ld"));
    // A freestanding kernel has no red zone and must not assume a stack
    // protector runtime.
    kernel.root_module.stack_check = false;
    kernel.root_module.stack_protector = false;
    kernel.want_lto = false;

    b.installArtifact(kernel);

    // `zig build run` - boot the kernel under QEMU with a serial console.
    const run_qemu = b.addSystemCommand(&.{
        "qemu-system-i386",
        "-kernel",
    });
    run_qemu.addArtifactArg(kernel);
    run_qemu.addArgs(&.{
        "-serial", "stdio",
        "-display", "none",
        "-no-reboot",
    });
    const run_step = b.step("run", "Boot the kernel under QEMU");
    run_step.dependOn(&run_qemu.step);

    // `zig build debug` - same, but wait for a GDB connection on :1234.
    const debug_qemu = b.addSystemCommand(&.{
        "qemu-system-i386",
        "-kernel",
    });
    debug_qemu.addArtifactArg(kernel);
    debug_qemu.addArgs(&.{
        "-serial", "stdio",
        "-display", "none",
        "-no-reboot",
        "-s",      "-S",
    });
    const debug_step = b.step("debug", "Boot under QEMU and wait for GDB on :1234");
    debug_step.dependOn(&debug_qemu.step);
}
