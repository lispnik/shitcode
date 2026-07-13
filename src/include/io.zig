//! io.zig - Port I/O primitives.
//!
//! Port of the inline-assembly helpers scattered through the Linux 0.11
//! headers (include/asm/io.h): outb, inb, outb_p, inb_p and friends.

pub inline fn outb(port: u16, value: u8) void {
    asm volatile ("outb %[value], %[port]"
        :
        : [value] "{al}" (value),
          [port] "N{dx}" (port),
    );
}

pub inline fn inb(port: u16) u8 {
    return asm volatile ("inb %[port], %[result]"
        : [result] "={al}" (-> u8),
        : [port] "N{dx}" (port),
    );
}

pub inline fn outw(port: u16, value: u16) void {
    asm volatile ("outw %[value], %[port]"
        :
        : [value] "{ax}" (value),
          [port] "N{dx}" (port),
    );
}

pub inline fn inw(port: u16) u16 {
    return asm volatile ("inw %[port], %[result]"
        : [result] "={ax}" (-> u16),
        : [port] "N{dx}" (port),
    );
}

/// outb with a short delay - the original "outb_p" (p == pause).  On real
/// hardware slow devices (the PIC, the PIT) need a moment to latch a write.
/// A dummy write to the unused port 0x80 is the traditional delay.
pub inline fn outb_p(port: u16, value: u8) void {
    outb(port, value);
    io_delay();
}

pub inline fn inb_p(port: u16) u8 {
    const v = inb(port);
    io_delay();
    return v;
}

pub inline fn io_delay() void {
    outb(0x80, 0);
}

/// Disable interrupts (cli).  The 0.11 "cli()" macro.
pub inline fn cli() void {
    asm volatile ("cli");
}

/// Enable interrupts (sti).  The 0.11 "sti()" macro.
pub inline fn sti() void {
    asm volatile ("sti");
}

/// Halt the CPU until the next interrupt.
pub inline fn hlt() void {
    asm volatile ("hlt");
}
