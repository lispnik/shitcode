//! serial.zig - 8250/16550 UART serial driver.
//!
//! Port of the COM-port support in kernel/chr_drv/serial.c and rs_io.s.  The
//! original set the line parameters (baud divisor, 8N1) through the UART
//! registers and drove interrupt-based tty queues.  We keep a simpler
//! polled-output path: it is enough to act as an early debug/console port
//! (COM1), which is invaluable when running headless under QEMU.

const io = @import("../../include/io.zig");

pub const COM1: u16 = 0x3F8;

// Register offsets from the port base.
const DATA = 0; // DLAB=0: data;      DLAB=1: divisor low
const IER = 1; // DLAB=0: int enable; DLAB=1: divisor high
const FCR = 2; // FIFO control (write)
const LCR = 3; // line control
const MCR = 4; // modem control
const LSR = 5; // line status

var enabled = false;

/// rs_init(): program COM1 for 38400 baud, 8N1, FIFOs on.
pub fn init() void {
    io.outb(COM1 + IER, 0x00); // disable interrupts (polled output)
    io.outb(COM1 + LCR, 0x80); // DLAB on
    io.outb(COM1 + DATA, 0x03); // divisor low  = 3 -> 38400 baud
    io.outb(COM1 + IER, 0x00); // divisor high = 0
    io.outb(COM1 + LCR, 0x03); // DLAB off, 8 bits, no parity, 1 stop
    io.outb(COM1 + FCR, 0xC7); // enable + clear FIFOs, 14-byte threshold
    io.outb(COM1 + MCR, 0x0B); // DTR, RTS, OUT2
    enabled = true;
}

fn tx_ready() bool {
    return (io.inb(COM1 + LSR) & 0x20) != 0;
}

pub fn putchar(c: u8) void {
    if (!enabled) return;
    while (!tx_ready()) {}
    io.outb(COM1 + DATA, c);
}

pub fn write(s: []const u8) void {
    for (s) |c| {
        if (c == '\n') putchar('\r');
        putchar(c);
    }
}
