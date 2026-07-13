//! printk.zig - Formatted kernel output.
//!
//! Port of kernel/printk.c together with the vsprintf.c it depended on.  The
//! original printk() ran a printf-style format string through vsprintf() into
//! a buffer and then handed it to the console via tty_write().  Zig gives us a
//! comptime-checked formatter, so printk() here takes a format string and a
//! tuple of arguments and routes the result to the console driver, while
//! remaining API-compatible in spirit with the C original.

const console = @import("chr_drv/console.zig");
const std = @import("std");

/// A std.io.Writer that forwards bytes to the VGA console.  This is the plumbing
/// that lets us reuse std.fmt for the vsprintf() behaviour.
const ConsoleWriter = struct {
    pub const Error = error{};
    pub fn writeAll(_: ConsoleWriter, bytes: []const u8) Error!void {
        console.write(bytes);
    }
    pub fn writeByteNTimes(self: ConsoleWriter, byte: u8, n: usize) Error!void {
        var i: usize = 0;
        while (i < n) : (i += 1) console.putchar(byte);
        _ = self;
    }
    pub fn writeBytesNTimes(self: ConsoleWriter, bytes: []const u8, n: usize) Error!void {
        var i: usize = 0;
        while (i < n) : (i += 1) console.write(bytes);
        _ = self;
    }
    pub fn print(self: ConsoleWriter, comptime fmt: []const u8, args: anytype) Error!void {
        try std.fmt.format(self, fmt, args);
    }
    pub fn writeByte(_: ConsoleWriter, byte: u8) Error!void {
        console.putchar(byte);
    }
};

/// printk(): the kernel's printf.  Format placeholders use Zig's std.fmt
/// syntax ("{d}", "{x}", "{s}", ...) rather than C's "%d".
pub fn printk(comptime fmt: []const u8, args: anytype) void {
    const w = ConsoleWriter{};
    std.fmt.format(w, fmt, args) catch unreachable;
}

/// Convenience: write a plain string with no formatting.
pub fn puts(s: []const u8) void {
    console.write(s);
}
