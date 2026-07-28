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
const sched = @import("sched.zig");
const keyboard = @import("chr_drv/keyboard.zig");
const memory = @import("../mm/memory.zig");
const sys = @import("sys.zig");
const unistd = @import("../include/unistd.zig");
const buffer = @import("../fs/buffer.zig");
const super = @import("../fs/super.zig");
const namei = @import("../fs/namei.zig");
const inode = @import("../fs/inode.zig");
const file = @import("../fs/file.zig");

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

    memory.mem_init();
    printk("Paging enabled; page pool has {d} free pages ({d} MiB).\n", .{ memory.freePageCount(), memory.freePageCount() * 4 / 1024 });

    // Exercise the page allocator: grab two pages, free one, grab it back.
    const p1 = memory.get_free_page();
    const p2 = memory.get_free_page();
    printk("get_free_page -> 0x{x:0>8}, 0x{x:0>8} ({d} free)\n", .{ p1, p2, memory.freePageCount() });
    memory.free_page(p1);
    const p3 = memory.get_free_page();
    printk("after free/realloc -> 0x{x:0>8} ({d} free)\n", .{ p3, memory.freePageCount() });
    memory.free_page(p2);
    memory.free_page(p3);

    sched.sched_init();
    printk("Scheduler and 100 Hz timer initialised.\n", .{});

    sys.init();
    printk("System-call gate (int 0x80) installed.\n", .{});

    keyboard.init();
    printk("Keyboard initialised.\n", .{});

    // Interrupts must be on before we can trap into the syscall gate.
    io.sti();

    // Exercise the system-call path through the real int 0x80 gate.
    const msg = "syscall write() via int 0x80 works!\n";
    _ = unistd.write(1, msg);
    printk("getpid() -> {d}, time() -> {d}s\n", .{ unistd.getpid(), unistd.time() });

    // Bring up the MINIX v1 filesystem on the RAM disk and exercise it.
    buffer.buffer_init();
    super.mount_root() catch |e| {
        printk("VFS: mount_root failed: {s}\n", .{@errorName(e)});
        return;
    };
    fs_demo();

    // Spawn a couple of in-kernel tasks to demonstrate multitasking, then let
    // interrupts (and thus the timer) run.
    _ = sched.kernel_thread(taskA, "taskA", 10);
    _ = sched.kernel_thread(taskB, "taskB", 10);
    printk("Spawned taskA and taskB.\n", .{});
    printk("Type on the keyboard; timer is ticking.\n\n", .{});

    // Task 0 (swapper): idle, yielding to the runnable tasks and reporting the
    // passage of time so a headless boot shows the timer and scheduler alive.
    var last: u64 = 0;
    while (true) {
        sched.yield();
        const secs = sched.jiffies / sched.HZ;
        if (secs != last) {
            last = secs;
            if (secs <= 3) printk("[swapper] {d}s: jiffies={d}\n", .{ secs, sched.jiffies });
        }
        io.hlt();
    }
}

/// Print one directory entry (callback for namei.iterate).
fn printEntry(_: void, e: namei.Dirent) void {
    // MINIX names are NUL-padded to 14 bytes; trim at the first NUL.
    var n: usize = 0;
    while (n < e.name.len and e.name[n] != 0) n += 1;
    const ino = inode.iget(super.root_super.dev, e.ino);
    const kind: u8 = if (ino.isDir()) 'd' else '-';
    printk("  {c} inode {d:>3}  {s}\n", .{ kind, e.ino, e.name[0..n] });
}

/// cat: resolve a path and stream its contents to the console via file_read().
fn cat(path: []const u8) void {
    const ino = namei.namei(path) orelse {
        printk("cat: {s}: no such file or directory\n", .{path});
        return;
    };
    if (!ino.isReg()) {
        printk("cat: {s}: not a regular file\n", .{path});
        return;
    }
    printk("--- {s} ({d} bytes) ---\n", .{ path, ino.size });
    var buf: [256]u8 = undefined;
    var pos: u32 = 0;
    while (true) {
        const n = file.file_read(&ino, pos, &buf);
        if (n == 0) break;
        console.write(buf[0..n]);
        pos += n;
    }
}

/// fs_demo(): list the root directory and read a few files, end to end through
/// the buffer cache, inode layer, namei and file_read.
fn fs_demo() void {
    const root = namei.namei("/") orelse return;
    printk("Contents of / :\n", .{});
    namei.iterate(&root, {}, printEntry);

    cat("/hello.txt");
    cat("/README");
    cat("/etc/motd");

    // The same read, but through the real system-call interface: open() and
    // read() via int 0x80, exactly as a user program would.
    printk("--- /etc/motd via open()/read() syscalls ---\n", .{});
    const fd = unistd.open("/etc/motd");
    if (fd >= 0) {
        var buf: [256]u8 = undefined;
        const n = unistd.read(fd, &buf);
        if (n > 0) _ = unistd.write(1, buf[0..@intCast(n)]);
        _ = unistd.close(fd);
    } else {
        printk("open() failed: {d}\n", .{fd});
    }
    printk("\n", .{});
}

fn taskA() void {
    var i: u32 = 0;
    while (i < 3) : (i += 1) {
        printk("[taskA] iteration {d} (jiffies={d})\n", .{ i, sched.jiffies });
        busy_wait();
        sched.yield();
    }
    printk("[taskA] done, exiting.\n", .{});
}

fn taskB() void {
    var i: u32 = 0;
    while (i < 3) : (i += 1) {
        printk("[taskB] iteration {d} (jiffies={d})\n", .{ i, sched.jiffies });
        busy_wait();
        sched.yield();
    }
    printk("[taskB] done, exiting.\n", .{});
}

fn busy_wait() void {
    var n: u32 = 0;
    while (n < 4_000_000) : (n += 1) asm volatile ("" ::: "memory");
}
