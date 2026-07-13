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

// System-call numbers, matching include/unistd.h in Linux 0.11.
pub const NR_exit = 1;
pub const NR_fork = 2;
pub const NR_read = 3;
pub const NR_write = 4;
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
        NR_getpid => @bitCast(sched.current.pid),
        NR_time => @intCast(sched.jiffies / sched.HZ),
        NR_pause => sys_pause(),
        NR_fork => @bitCast(fork.sys_fork()),
        NR_exit => sys_exit(regs.ebx),
        else => ENOSYS,
    };
}

/// sys_write(fd, buf, count): write to the console (fd 1/2).  buf is a kernel
/// pointer here since tasks share the kernel address space for now.
fn sys_write(fd: u32, buf: u32, count: u32) u32 {
    if (fd != 1 and fd != 2) return ENOSYS;
    const p: [*]const u8 = @ptrFromInt(buf);
    console.write(p[0..count]);
    return count;
}

fn sys_read(_: u32, _: u32, _: u32) u32 {
    // The tty read queue is not ported yet.
    return 0;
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
    traps.setHandler(0x80, sys_call);
    traps.initSyscallGate();
}
