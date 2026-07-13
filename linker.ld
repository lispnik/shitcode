/*
 * linker.ld - Kernel link script for the Zig port of Linux 0.11
 *
 * The original Linux 0.11 was loaded by bootsect.s/setup.s into low memory
 * and head.s jumped to it.  We instead rely on a Multiboot-compliant loader
 * (QEMU -kernel, or GRUB), which loads our ELF image directly.  The kernel is
 * linked to run at physical == virtual 0x100000 (1 MiB), the conventional
 * load address for Multiboot kernels.
 */

ENTRY(_start)

SECTIONS
{
    . = 0x100000;

    /* The Multiboot header must appear early in the image. */
    .text ALIGN(4K) :
    {
        KEEP(*(.multiboot))
        *(.text)
        *(.text.*)
    }

    .rodata ALIGN(4K) :
    {
        *(.rodata)
        *(.rodata.*)
    }

    .data ALIGN(4K) :
    {
        *(.data)
        *(.data.*)
    }

    .bss ALIGN(4K) :
    {
        __bss_start = .;
        *(COMMON)
        *(.bss)
        *(.bss.*)
        __bss_end = .;
    }

    __kernel_end = .;

    /DISCARD/ :
    {
        *(.eh_frame)
        *(.comment)
        *(.note.*)
    }
}
