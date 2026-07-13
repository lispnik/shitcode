//! main.zig - Kernel initialisation.
//!
//! Port of init/main.c.  The original main() ran once at boot: it read the
//! machine parameters left by setup.s, carved up memory, and initialised each
//! subsystem (mem_init, trap_init, blk_dev_init, chr_dev_init, tty_init,
//! time_init, sched_init, buffer_init, hd_init, floppy_init) before moving to
//! user mode and exec()ing /bin/sh as process 1.
//!
//! This port initialises the subsystems that have been brought over so far and
//! then idles.  It is called from boot.zig with the Multiboot magic and info
//! pointer that setup.s' machine-parameter block used to provide.

const console = @import("chr_drv/console.zig");
const serial = @import("chr_drv/serial.zig");
const printk = @import("printk.zig").printk;
const io = @import("../include/io.zig");
const head = @import("../boot/head.zig");
const traps = @import("traps.zig");

const MULTIBOOT_BOOTLOADER_MAGIC: u32 = 0x2BADB002;

pub fn main(magic: u32, info: u32) void {
    serial.init();
    console.init();
    printk("Linux 0.11 (Zig port) starting...\n", .{});
    printk("\n", .{});

    if (magic != MULTIBOOT_BOOTLOADER_MAGIC) {
        printk("warning: not booted by a Multiboot loader (magic={x})\n", .{magic});
    } else {
        printk("Multiboot info block at 0x{x:0>8}\n", .{info});
    }

    printk("Console initialised.\n", .{});

    head.gdt_init();
    printk("GDT loaded ({d} entries).\n", .{head.GDT_ENTRIES});

    traps.trap_init();
    printk("IDT loaded, exceptions and PIC initialised.\n", .{});

    // Idle.  Later stages will mem_init(), sched_init() and eventually move to
    // user mode here.
    while (true) io.hlt();
}
