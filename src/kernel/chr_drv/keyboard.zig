//! keyboard.zig - PS/2 keyboard driver.
//!
//! Port of kernel/chr_drv/keyboard.S.  The original was hand-written assembly:
//! the IRQ1 handler read a scan code from port 0x60, indexed a set of
//! translation tables (plain / shift / alt), tracked the modifier and lock
//! state, and pushed the resulting characters into the tty read queue.  We keep
//! the same structure in Zig: a scan-code -> ASCII table, shift/ctrl/caps
//! tracking, and delivery of decoded characters to the console (standing in for
//! the tty layer that is not yet ported).

const io = @import("../../include/io.zig");
const traps = @import("../traps.zig");
const console = @import("console.zig");

const KBD_DATA = 0x60;

// US-QWERTY scan-code set 1, unshifted.  Index by make-code (bit 7 clear).
// Each table is padded out to a full 128 entries so any make-code indexes it.
const map_plain = ([_]u8{
    0,    27,  '1',  '2', '3', '4', '5', '6', '7', '8', // 0x00-0x09
    '9',  '0', '-',  '=', 8,   '\t', 'q', 'w', 'e', 'r', // 0x0A-0x13
    't',  'y', 'u',  'i', 'o', 'p', '[', ']', '\n', 0, // 0x14-0x1D (0x1D=lctrl)
    'a',  's', 'd',  'f', 'g', 'h', 'j', 'k', 'l', ';', // 0x1E-0x27
    '\'', '`', 0,    '\\', 'z', 'x', 'c', 'v', 'b', 'n', // 0x28-0x31 (0x2A=lshift)
    'm',  ',', '.',  '/', 0,   '*', 0,   ' ', // 0x32-0x39
} ++ [_]u8{0} ** 128)[0..128].*;

// Shifted variants for the printable keys.
const map_shift = ([_]u8{
    0,   27,  '!', '@', '#', '$', '%', '^', '&', '*',
    '(', ')', '_', '+', 8,   '\t', 'Q', 'W', 'E', 'R',
    'T', 'Y', 'U', 'I', 'O', 'P', '{', '}', '\n', 0,
    'A', 'S', 'D', 'F', 'G', 'H', 'J', 'K', 'L', ':',
    '"', '~', 0,   '|', 'Z', 'X', 'C', 'V', 'B', 'N',
    'M', '<', '>', '?', 0,   '*', 0,   ' ',
} ++ [_]u8{0} ** 128)[0..128].*;

const SC_LSHIFT = 0x2A;
const SC_RSHIFT = 0x36;
const SC_CTRL = 0x1D;
const SC_CAPS = 0x3A;

var shift = false;
var ctrl = false;
var caps = false;

/// A hook the tty/shell layer can install to receive decoded characters.
/// Until a tty is ported, the default simply echoes to the console.
pub var on_char: *const fn (u8) void = echo;

fn echo(c: u8) void {
    console.putchar(c);
}

/// keyboard_interrupt(): the IRQ1 handler.  Reads the scan code, updates
/// modifier state on make/break, decodes printable keys and hands them off.
fn keyboard_interrupt(_: *traps.Regs) void {
    const code = io.inb(KBD_DATA);
    const released = (code & 0x80) != 0;
    const make: u8 = code & 0x7F;

    switch (make) {
        SC_LSHIFT, SC_RSHIFT => {
            shift = !released;
            return;
        },
        SC_CTRL => {
            ctrl = !released;
            return;
        },
        SC_CAPS => {
            if (!released) caps = !caps;
            return;
        },
        else => {},
    }
    if (released) return;

    var ch = if (shift) map_shift[make] else map_plain[make];
    if (ch == 0) return;

    // Caps lock inverts the case of alphabetic keys.
    if (caps and ch >= 'a' and ch <= 'z') ch -= 32 else if (caps and shift and ch >= 'A' and ch <= 'Z') ch += 32;

    // Ctrl masks to a control character (Ctrl-A == 1, ...).
    if (ctrl and ((ch | 0x20) >= 'a' and (ch | 0x20) <= 'z')) ch = (ch | 0x20) - 'a' + 1;

    on_char(ch);
}

/// kbd_init(): register the IRQ1 handler and unmask the line.
pub fn init() void {
    traps.setHandler(traps.IRQ_BASE + 1, keyboard_interrupt);
    traps.enableIrq(1);
    // Drain any byte already latched in the controller.
    _ = io.inb(KBD_DATA);
}
