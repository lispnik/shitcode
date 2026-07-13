//! kernel.zig - Root compilation unit.
//!
//! The linker's entry point is _start (see linker.ld), which lives in
//! boot/boot.zig.  Zig only emits code that is reachable from the root module,
//! so this file exists solely to pull boot.zig (and, through it, the rest of
//! the kernel) into the compilation.  Making it the module root also sets the
//! module base directory to src/, so every other file can @import its siblings
//! with paths relative to src/.

comptime {
    _ = @import("boot/boot.zig");
}
