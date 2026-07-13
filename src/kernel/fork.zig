//! fork.zig - Process creation.
//!
//! Port of kernel/fork.c.  In Linux 0.11, sys_fork() called find_empty_process()
//! and then copy_process(), which allocated a task_struct + kernel stack,
//! duplicated the parent's registers (with eax forced to 0 so the child returns
//! 0 from fork), copied the LDT, and set up copy-on-write page tables via
//! copy_mem().  The child was then marked runnable and picked up by schedule().
//!
//! Full fork requires per-process address spaces (copy_mem / copy-on-write),
//! which are part of the user-mode milestone.  Here copy_process() creates the
//! child as a runnable in-kernel task that re-enters the shared child entry;
//! this exercises the task-table half of fork() (find a free slot, allocate a
//! task, assign a pid, make it runnable) while leaving address-space cloning
//! for later.  sys_fork() returns the child pid to the parent, matching the
//! kernel-side contract.

const sched = @import("sched.zig");

/// The entry a forked child begins at until real address-space cloning lands.
/// It records that the child ran and exits cleanly.
var last_child_pid: i32 = 0;

fn child_entry() void {
    // A real fork would resume the child at the instruction after the trap with
    // eax == 0.  For the kernel-thread model we just note that the child ran.
    last_child_pid = sched.current.pid;
}

/// copy_process(): the task-table half of fork - allocate a runnable child.
/// Returns the child pid, or -1 if the task table is full.
pub fn copy_process() i32 {
    return sched.kernel_thread(child_entry, "forked", sched.current.priority);
}

/// sys_fork(): the system-call entry, returning the child pid to the parent.
pub fn sys_fork() i32 {
    return copy_process();
}
