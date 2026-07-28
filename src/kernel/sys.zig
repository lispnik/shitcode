//! sys.zig - System-call dispatch and implementations.
//!
//! Port of kernel/system_call.s (the int 0x80 entry) and kernel/sys.c (the
//! individual calls).  The entry stub for vector 0x80 lives in traps.zig and
//! funnels through the shared isr_common path, so by the time sys_call() runs
//! the full register frame is available: eax holds the call number and
//! ebx/ecx/edx the first three arguments, exactly as in 0.11.  The return value
//! is written back into regs.eax, which the stub restores before iret.

const traps = @import("traps.zig");
const sched = @import("sched.zig");
const console = @import("chr_drv/console.zig");
const fork = @import("fork.zig");
const openf = @import("../fs/open.zig");

// System-call numbers, matching include/unistd.h in Linux 0.11.
pub const NR_exit = 1;
pub const NR_fork = 2;
pub const NR_read = 3;
pub const NR_write = 4;
pub const NR_open = 5;
pub const NR_close = 6;
pub const NR_getpid = 20;
pub const NR_pause = 29;
pub const NR_time = 13;

const ENOSYS: u32 = @bitCast(@as(i32, -38));

/// sys_call(): the dispatcher registered for vector 0x80.
fn sys_call(regs: *traps.Regs) void {
    const nr = regs.eax;
    regs.eax = switch (nr) {
        NR_write => sys_write(regs.ebx, regs.ecx, regs.edx),
        NR_read => sys_read(regs.ebx, regs.ecx, regs.edx),
        NR_open => @bitCast(sys_open(regs.ebx)),
        NR_close => @bitCast(openf.close(@bitCast(regs.ebx))),
        NR_getpid => @bitCast(sched.current.pid),
        NR_time => @intCast(sched.jiffies / sched.HZ),
        NR_pause => sys_pause(),
        NR_fork => @bitCast(fork.sys_fork()),
        NR_exit => sys_exit(regs.ebx),
        else => ENOSYS,
    };
}

/// Read a NUL-terminated path from a user pointer (kernel-addressable for now).
fn cstr(ptr: u32) []const u8 {
    const p: [*]const u8 = @ptrFromInt(ptr);
    var len: usize = 0;
    while (len < 255 and p[len] != 0) len += 1;
    return p[0..len];
}

fn sys_open(path_ptr: u32) i32 {
    return openf.open(cstr(path_ptr));
}

/// sys_write(fd, buf, count): write to the console (fd 1/2).  buf is a kernel
/// pointer here since tasks share the kernel address space for now.
fn sys_write(fd: u32, buf: u32, count: u32) u32 {
    if (fd != 1 and fd != 2) return ENOSYS;
    const p: [*]const u8 = @ptrFromInt(buf);
    console.write(p[0..count]);
    return count;
}

fn sys_read(fd: u32, buf: u32, count: u32) u32 {
    // fd 0 (stdin/tty) is not ported; file descriptors from open() are.
    if (fd < 3) return 0;
    const p: [*]u8 = @ptrFromInt(buf);
    return @bitCast(openf.read(@bitCast(fd), p[0..count]));
}

/// sys_pause(): mark the task interruptible and reschedule.  The full version
/// slept until a signal; here it simply yields once.
fn sys_pause() u32 {
    sched.current.state = @intFromEnum(sched.TaskState.interruptible);
    sched.current.state = @intFromEnum(sched.TaskState.running);
    sched.yield();
    return 0;
}

fn sys_exit(code: u32) u32 {
    _ = code;
    sched.current.state = @intFromEnum(sched.TaskState.zombie);
    sched.current.used = false;
    sched.yield();
    return 0;
}

/// sched_syscall_init(): register the dispatcher and open the int 0x80 gate.
pub fn init() void {
    openf.init();
    traps.setHandler(0x80, sys_call);
    traps.initSyscallGate();
}
