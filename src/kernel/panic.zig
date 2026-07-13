//! panic.zig - Kernel panic.
//!
//! Port of kernel/panic.c.  The original panic() printed "Kernel panic: ..."
//! and, if it was process 0 or 1 that failed, spun forever (it also tried to
//! sync the disks).  We print the message and halt the CPU.

const printk = @import("printk.zig").printk;
const io = @import("../include/io.zig");

pub fn panic(msg: []const u8) noreturn {
    printk("\nKernel panic: {s}\n", .{msg});
    io.cli();
    while (true) io.hlt();
}
