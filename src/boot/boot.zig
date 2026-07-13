//! boot.zig - Kernel entry point and Multiboot header.
//!
//! This file replaces the three assembly files that started the original
//! Linux 0.11:
//!
//!   * boot/bootsect.s - the 512-byte boot sector the BIOS loaded, which in
//!     turn loaded setup and the system image off the floppy.
//!   * boot/setup.s    - gathered machine parameters, enabled the A20 gate and
//!     switched the CPU into 32-bit protected mode.
//!   * boot/head.s     - set up the initial GDT/IDT and page tables and jumped
//!     to main().
//!
//! Rather than reimplement 16-bit real-mode BIOS loading (which Zig cannot
//! comfortably emit), we present a Multiboot header so a Multiboot loader
//! (QEMU's -kernel, or GRUB) drops us straight into 32-bit protected mode with
//! A20 already enabled.  Our job here is only to establish a stack and call
//! kmain(); the GDT, IDT and paging that head.s built are set up later from
//! Zig in main().

const main = @import("../kernel/main.zig");

/// Multiboot v1 header, matched by the loader in the first 8 KiB of the image.
const MAGIC: u32 = 0x1BADB002;
const FLAGS: u32 = 0x00000003; // bit0: align modules, bit1: provide mem info
const CHECKSUM: u32 = ~(MAGIC +% FLAGS) +% 1;

const MultibootHeader = extern struct {
    magic: u32,
    flags: u32,
    checksum: u32,
};

export const multiboot_header linksection(".multiboot") = MultibootHeader{
    .magic = MAGIC,
    .flags = FLAGS,
    .checksum = CHECKSUM,
};

/// Initial kernel stack (16 KiB).  head.s set esp to a fixed address; we let
/// the linker place a BSS array instead.
export var stack_bytes: [16 * 1024]u8 align(16) linksection(".bss") = undefined;

/// _start: the ELF entry point named in linker.ld.
///
/// The Multiboot loader enters here with interrupts disabled, the CPU in
/// 32-bit protected mode with a flat GDT, eax = Multiboot magic and ebx = the
/// address of the Multiboot information structure.  We set up esp and hand off
/// to kmain(magic, info).
export fn _start() callconv(.naked) noreturn {
    // The stack and kmain are referenced by their (exported) symbol names so
    // the assembler emits link-time relocations rather than requiring
    // compile-time-constant operands.  esp is set to the top of the 16 KiB
    // stack array.
    asm volatile (
        \\ movl $stack_bytes + 16384, %%esp
        \\ movl %%esp, %%ebp
        \\ pushl %%ebx        // multiboot info pointer  (2nd arg)
        \\ pushl %%eax        // multiboot magic         (1st arg)
        \\ call kmain
        \\ cli
        \\1:
        \\ hlt
        \\ jmp 1b
        ::: "memory");
}

/// Thin C-ABI trampoline so the naked _start can `call` into Zig.
export fn kmain(magic: u32, info: u32) callconv(.c) noreturn {
    main.main(magic, info);
    while (true) asm volatile ("hlt");
}
