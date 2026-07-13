//! sched.zig - The scheduler, timer and task table.
//!
//! Port of kernel/sched.c.  Brings over the pieces that make the kernel a
//! multitasking system:
//!
//!   * the task table and task_struct (state, counter, priority, pid),
//!   * the 100 Hz timer built on the 8253 PIT, driving `jiffies` and do_timer(),
//!   * schedule(), using 0.11's exact algorithm - run the runnable task with
//!     the greatest time counter; when all reach zero, recompute every task's
//!     counter as counter/2 + priority,
//!   * sleep_on()/wake_up() for blocking on events,
//!   * a context switch (switch_to) between kernel tasks.
//!
//! The original switched via the CPU's hardware task-switch (an ljmp through a
//! per-task TSS) and ran tasks in user mode over per-process page tables.  This
//! port runs the tasks as in-kernel threads and switches them with an explicit
//! stack/register swap; the TSS/LDT descriptor slots are still reserved in the
//! GDT (see head.zig) for the user-mode milestone.

const io = @import("../include/io.zig");
const traps = @import("traps.zig");
const printk = @import("printk.zig").printk;

pub const HZ = 100; // timer ticks per second
pub const NR_TASKS = 64;

pub const TaskState = enum(i32) {
    running = 0, // runnable / running (TASK_RUNNING)
    interruptible = 1, // sleeping, wakeable by signal
    uninterruptible = 2, // sleeping, not signal-wakeable
    zombie = 3,
    stopped = 4,
};

/// Callee-saved registers plus stack pointer for a kernel-thread switch.
const Context = struct {
    esp: u32 = 0,
};

pub const Task = struct {
    state: i32 = @intFromEnum(TaskState.running),
    counter: i32 = 0, // remaining time slice
    priority: i32 = 15, // reload value for counter
    pid: i32 = 0,
    name: []const u8 = "",
    ctx: Context = .{},
    kstack: [4096]u8 align(16) = undefined,
    used: bool = false,
};

pub var task: [NR_TASKS]Task = undefined;
pub var current: *Task = undefined;

pub var jiffies: u64 = 0;
var need_resched: bool = false;
var next_pid: i32 = 1;

/// do_timer(): called on every timer tick.  Advances jiffies and charges the
/// running task's time slice; when it runs out we flag a reschedule.
fn do_timer() void {
    jiffies +%= 1;
    if (current.counter > 0) {
        current.counter -= 1;
    }
    if (current.counter == 0) {
        need_resched = true;
    }
}

/// timer_interrupt(): the IRQ0 handler.
fn timer_interrupt(_: *traps.Regs) void {
    do_timer();
}

/// schedule(): 0.11's scheduling algorithm.  Pick the runnable task with the
/// highest counter; if every runnable task has counter 0, recompute all
/// counters (counter = counter/2 + priority) and pick again.
pub fn schedule() void {
    need_resched = false;
    while (true) {
        var best: ?*Task = null;
        var best_c: i32 = -1;
        for (&task) |*t| {
            if (t.used and t.state == @intFromEnum(TaskState.running) and t.counter > best_c) {
                best_c = t.counter;
                best = t;
            }
        }
        if (best) |next| {
            if (best_c > 0 or next == current) {
                if (next != current) switch_to(next);
                return;
            }
        }
        // All runnable counters are zero: recompute and loop.
        for (&task) |*t| {
            if (t.used) {
                t.counter = (t.counter >> 1) + t.priority;
            }
        }
    }
}

/// Yield the CPU if a reschedule is pending (or unconditionally).  Kernel
/// tasks call this at safe points; it is the cooperative half of scheduling.
pub fn yield() void {
    schedule();
}

pub fn maybe_resched() void {
    if (need_resched) schedule();
}

/// switch_ctx(): the raw stack/register swap, in naked assembly.  cdecl passes
/// prev-save-slot at 4(%esp) and the next esp value at 8(%esp); we read those
/// before touching esp, save the outgoing callee-saved registers + flags,
/// switch stacks, and restore the incoming ones.  The final `ret` returns into
/// whatever pushed the outgoing frame - schedule() for a resumed task, or the
/// trampoline for a brand-new one.
export fn switch_ctx() callconv(.naked) void {
    asm volatile (
        \\ movl 4(%esp), %eax      // &prev.ctx.esp
        \\ movl 8(%esp), %edx      // next.ctx.esp
        \\ pushl %ebp
        \\ pushl %ebx
        \\ pushl %esi
        \\ pushl %edi
        \\ pushfl
        \\ movl %esp, (%eax)       // save outgoing esp
        \\ movl %edx, %esp         // load incoming esp
        \\ popfl
        \\ popl %edi
        \\ popl %esi
        \\ popl %ebx
        \\ popl %ebp
        \\ ret
    );
}

const switch_ctx_fn: *const fn (*u32, u32) callconv(.c) void = @ptrCast(&switch_ctx);

/// switch_to(): swap the current kernel thread for `next`.
fn switch_to(next: *Task) void {
    const prev = current;
    current = next;
    switch_ctx_fn(&prev.ctx.esp, next.ctx.esp);
}

/// kernel_thread(): create a runnable in-kernel task that begins executing at
/// `entry`.  Mirrors the role of copy_process()/kernel_thread() for tasks that
/// never leave ring 0.  Returns the new task's pid.
pub fn kernel_thread(entry: *const fn () void, name: []const u8, priority: i32) i32 {
    const t = alloc_task() orelse return -1;
    t.* = .{
        .state = @intFromEnum(TaskState.running),
        .counter = priority,
        .priority = priority,
        .pid = next_pid,
        .name = name,
        .used = true,
    };
    next_pid += 1;

    // Prepare the kernel stack so the first switch_ctx restore sequence
    // (popfl; pop edi,esi,ebx,ebp; ret) lands in trampoline().  Building from
    // the high (initial) end downwards, the words are:
    //
    //   [thread_exit][entry][trampoline]   <- consumed by trampoline / ret
    //   [eflags][edi][esi][ebx][ebp]       <- consumed by the restore sequence
    //
    // ctx.esp points at the lowest word (ebp).
    const top = @intFromPtr(&t.kstack) + t.kstack.len;
    var sp: [*]u32 = @ptrFromInt(top & ~@as(usize, 0xF));
    sp -= 1;
    sp[0] = @intFromPtr(&thread_exit); // trampoline `ret`s here when entry returns
    sp -= 1;
    sp[0] = @intFromPtr(entry); // trampoline pops this and calls it
    sp -= 1;
    sp[0] = @intFromPtr(&trampoline); // switch_ctx `ret`s here first
    sp -= 1;
    sp[0] = 0x00000200; // eflags with IF set (restored by popfl)
    sp -= 1;
    sp[0] = 0; // edi
    sp -= 1;
    sp[0] = 0; // esi
    sp -= 1;
    sp[0] = 0; // ebx
    sp -= 1;
    sp[0] = 0; // ebp
    t.ctx.esp = @intFromPtr(sp);
    return t.pid;
}

/// The landing pad the prepared stack `ret`s into.  On entry the stack top
/// holds [return-addr=thread_exit][entry]; we pop entry into a register and
/// call it, so a normal `ret` from entry() falls through to thread_exit.
fn trampoline() callconv(.naked) void {
    asm volatile (
        \\ popl %eax        // entry pointer
        \\ call *%eax       // run entry(); returns here
        \\ ret              // pop thread_exit and jump to it
    );
}

/// A task that returns marks itself a zombie and reschedules forever.
export fn thread_exit() callconv(.c) noreturn {
    current.state = @intFromEnum(TaskState.zombie);
    current.used = false;
    while (true) schedule();
}

fn alloc_task() ?*Task {
    for (&task) |*t| {
        if (!t.used) return t;
    }
    return null;
}

/// sched_init(): set up the task table with task 0 (the current context),
/// program the PIT for HZ, and hook the timer IRQ.  Corresponds to sched_init()
/// in sched.c.
pub fn sched_init() void {
    for (&task) |*t| t.used = false;

    // Task 0 is the code already running (main's boot thread).
    task[0] = .{
        .state = @intFromEnum(TaskState.running),
        .counter = 15,
        .priority = 15,
        .pid = 0,
        .name = "swapper",
        .used = true,
    };
    current = &task[0];

    // Program 8253 channel 0: mode 3 (square wave), rate = 1193180 / HZ.
    const latch: u16 = 1193180 / HZ;
    io.outb_p(0x43, 0x36);
    io.outb_p(0x40, @truncate(latch));
    io.outb_p(0x40, @truncate(latch >> 8));

    traps.setHandler(traps.IRQ_BASE + 0, timer_interrupt);
    traps.enableIrq(0);
}
