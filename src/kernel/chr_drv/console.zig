//! console.zig - VGA text-mode console driver.
//!
//! Port of kernel/chr_drv/console.c.  The original drove an EGA/CGA/MDA text
//! adapter, tracking the cursor through the CRT controller registers and
//! interpreting a subset of the VT100 escape sequences.  We keep the same
//! shape: a memory-mapped character buffer at 0xB8000, an 80x25 grid, a
//! hardware cursor updated through ports 0x3D4/0x3D5, and scrolling.

const io = @import("../../include/io.zig");
const serial = @import("serial.zig");

pub const VIDEO_MEM: usize = 0xB8000;
pub const COLS: usize = 80;
pub const ROWS: usize = 25;

/// Attribute byte: high nibble background, low nibble foreground.
/// 0x07 == light grey on black, the classic console colour.
pub var attr: u8 = 0x07;

var video: [*]volatile u16 = @ptrFromInt(VIDEO_MEM);
var x: usize = 0;
var y: usize = 0;

fn cell(c: u8) u16 {
    return @as(u16, c) | (@as(u16, attr) << 8);
}

/// Initialise the console: clear the screen and home the cursor.
/// Corresponds to con_init() in console.c.
pub fn init() void {
    attr = 0x07;
    x = 0;
    y = 0;
    cls();
    set_cursor();
}

pub fn cls() void {
    var i: usize = 0;
    while (i < COLS * ROWS) : (i += 1) {
        video[i] = cell(' ');
    }
}

/// Scroll the whole screen up one line (the original SCROLL path in con_write).
fn scroll() void {
    var i: usize = 0;
    while (i < COLS * (ROWS - 1)) : (i += 1) {
        video[i] = video[i + COLS];
    }
    // Blank the freshly exposed bottom line.
    while (i < COLS * ROWS) : (i += 1) {
        video[i] = cell(' ');
    }
}

fn newline() void {
    x = 0;
    if (y + 1 == ROWS) {
        scroll();
    } else {
        y += 1;
    }
}

/// Write a single character, interpreting \n, \r, \b and \t.
pub fn putchar(c: u8) void {
    // Mirror everything to COM1 so headless boots (QEMU -serial) are visible.
    if (c == '\n') serial.putchar('\r');
    serial.putchar(c);

    switch (c) {
        '\n' => newline(),
        '\r' => x = 0,
        8 => { // backspace
            if (x > 0) {
                x -= 1;
                video[y * COLS + x] = cell(' ');
            }
        },
        '\t' => {
            const nx = (x + 8) & ~@as(usize, 7);
            while (x < nx and x < COLS) : (x += 1) {
                video[y * COLS + x] = cell(' ');
            }
            if (x >= COLS) newline();
        },
        else => {
            video[y * COLS + x] = cell(c);
            x += 1;
            if (x == COLS) newline();
        },
    }
    set_cursor();
}

/// con_write(): emit a run of bytes.
pub fn write(s: []const u8) void {
    for (s) |c| putchar(c);
}

/// Program the CRTC cursor-location registers (ports 0x3D4/0x3D5, indices
/// 14 and 15) to the current (x, y).  Mirrors set_cursor() in console.c.
fn set_cursor() void {
    const pos: u16 = @intCast(y * COLS + x);
    io.outb(0x3D4, 14);
    io.outb(0x3D5, @intCast(pos >> 8));
    io.outb(0x3D4, 15);
    io.outb(0x3D5, @intCast(pos & 0xFF));
}
