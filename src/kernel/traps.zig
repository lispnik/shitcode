//! traps.zig - Interrupt Descriptor Table and CPU exception handling.
//!
//! Port of kernel/traps.c together with the low-level entry stubs that lived in
//! kernel/asm.s and kernel/system_call.s.  trap_init() fills the IDT with gates
//! for the 32 CPU exceptions; each gate points at a short naked stub that
//! normalises the stack (pushing a dummy error code where the CPU does not),
//! records the vector number, saves the full register set and calls the common
//! Zig dispatcher.  IRQ vectors (0x20-0x2F) and the system-call gate (0x80) are
//! installed here too and dispatched through the same path.

const std = @import("std");
const sys = @import("../include/system.zig");
const io = @import("../include/io.zig");
const printk = @import("printk.zig").printk;
const panic = @import("panic.zig").panic;

/// The register frame the common stub builds on the stack, in memory order
/// (lowest address first).  A pointer to it is handed to isr_dispatch().
pub const Regs = extern struct {
    ds: u32,
    es: u32,
    fs: u32,
    gs: u32,
    edi: u32,
    esi: u32,
    ebp: u32,
    esp_dummy: u32,
    ebx: u32,
    edx: u32,
    ecx: u32,
    eax: u32,
    int_no: u32,
    err_code: u32,
    eip: u32,
    cs: u32,
    eflags: u32,
    // useresp, ss follow only on a privilege-level change (user -> kernel).
};

/// A handler registered for a given vector (e.g. the timer or keyboard IRQ,
/// or the system-call dispatcher).
pub const Handler = *const fn (*Regs) void;

var idt: [256]sys.GateDesc = undefined;
var idt_ptr: sys.DescPtr = undefined;
var handlers: [256]?Handler = [_]?Handler{null} ** 256;

// Programmable Interrupt Controller ports.
const PIC1_CMD = 0x20;
const PIC1_DATA = 0x21;
const PIC2_CMD = 0xA0;
const PIC2_DATA = 0xA1;
const PIC_EOI = 0x20;

/// The first IRQ vector after remapping the PICs away from the CPU exception
/// range (0x08-0x0F would collide with double-fault etc.).
pub const IRQ_BASE = 0x20;

const exception_msgs = [_][]const u8{
    "divide error", // 0
    "debug", // 1
    "nmi", // 2
    "int3", // 3
    "overflow", // 4
    "bounds", // 5
    "invalid operand", // 6
    "device not available", // 7
    "double fault", // 8
    "coprocessor segment overrun", // 9
    "invalid TSS", // 10
    "segment not present", // 11
    "stack segment", // 12
    "general protection", // 13
    "page fault", // 14
    "reserved", // 15
    "coprocessor error", // 16
    "alignment check", // 17
};

// Vectors where the CPU itself pushes an error code onto the stack.
fn hasErrorCode(comptime vec: u8) bool {
    return switch (vec) {
        8, 10, 11, 12, 13, 14, 17 => true,
        else => false,
    };
}

/// Build a naked entry stub for one vector: push a dummy error code where the
/// CPU does not supply one, push the vector number, then jump to the shared
/// register-saving path in isr_common.
fn makeStub(comptime vec: u8) fn () callconv(.naked) void {
    // Assemble the whole stub as one comptime-known string so nothing runtime
    // is evaluated inside the naked function.  Vectors without a CPU-supplied
    // error code get a dummy 0 pushed to keep the frame layout uniform.
    const body = comptime (if (hasErrorCode(vec)) "" else "pushl $0\n") ++
        std.fmt.comptimePrint("pushl ${d}\njmp isr_common", .{vec});
    return struct {
        fn stub() callconv(.naked) void {
            asm volatile (body);
        }
    }.stub;
}

/// The common tail shared by every stub: save segment + general registers,
/// load the kernel data segment, call isr_dispatch(&regs), then unwind and
/// iret.  Corresponds to the shared body of the trap stubs in system_call.s.
export fn isr_common() callconv(.naked) void {
    asm volatile (
        \\ pusha
        \\ pushl %%gs
        \\ pushl %%fs
        \\ pushl %%es
        \\ pushl %%ds
        \\ movw $0x10, %%ax
        \\ movw %%ax, %%ds
        \\ movw %%ax, %%es
        \\ movw %%ax, %%fs
        \\ movw %%ax, %%gs
        \\ movl %%esp, %%eax
        \\ pushl %%eax
        \\ call isr_dispatch
        \\ addl $4, %%esp
        \\ popl %%ds
        \\ popl %%es
        \\ popl %%fs
        \\ popl %%gs
        \\ popa
        \\ addl $8, %%esp
        \\ iret
    );
}

/// isr_dispatch(): the common C-ABI handler the stub calls.  Routes to a
/// registered handler if one exists, sends an EOI for IRQs, and otherwise falls
/// back to the default CPU-exception report.
export fn isr_dispatch(regs: *Regs) callconv(.c) void {
    const vec = regs.int_no;

    if (handlers[vec]) |h| {
        h(regs);
    } else if (vec < 32) {
        defaultTrap(regs);
    }

    // Acknowledge hardware interrupts at the PIC(s).
    if (vec >= IRQ_BASE and vec < IRQ_BASE + 16) {
        if (vec >= IRQ_BASE + 8) io.outb(PIC2_CMD, PIC_EOI);
        io.outb(PIC1_CMD, PIC_EOI);
    }
}

fn defaultTrap(regs: *Regs) void {
    const vec = regs.int_no;
    const name = if (vec < exception_msgs.len) exception_msgs[vec] else "unknown";
    printk("\nEXCEPTION: {s} (vector {d}), error code 0x{x}\n", .{ name, vec, regs.err_code });
    printk("  EIP=0x{x:0>8} CS=0x{x} EFLAGS=0x{x:0>8}\n", .{ regs.eip, regs.cs, regs.eflags });
    printk("  EAX=0x{x:0>8} EBX=0x{x:0>8} ECX=0x{x:0>8} EDX=0x{x:0>8}\n", .{ regs.eax, regs.ebx, regs.ecx, regs.edx });
    if (vec == 14) {
        const cr2 = asm volatile ("movl %%cr2, %[out]"
            : [out] "=r" (-> u32),
        );
        printk("  page fault at linear address 0x{x:0>8}\n", .{cr2});
    }
    panic(name);
}

/// Register a handler for a vector.  Used by sched (timer), keyboard, and the
/// system-call gate to hook their vectors into the shared dispatcher.
pub fn setHandler(vec: usize, h: Handler) void {
    handlers[vec] = h;
}

/// Remap the 8259 PICs so IRQ 0-15 arrive as vectors 0x20-0x2F, then mask all
/// lines.  Drivers unmask their own line as they initialise.
fn remapPic() void {
    // ICW1: begin init, expect ICW4.
    io.outb_p(PIC1_CMD, 0x11);
    io.outb_p(PIC2_CMD, 0x11);
    // ICW2: vector offsets.
    io.outb_p(PIC1_DATA, IRQ_BASE); // master -> 0x20
    io.outb_p(PIC2_DATA, IRQ_BASE + 8); // slave  -> 0x28
    // ICW3: master/slave wiring (slave on IRQ2).
    io.outb_p(PIC1_DATA, 0x04);
    io.outb_p(PIC2_DATA, 0x02);
    // ICW4: 8086 mode.
    io.outb_p(PIC1_DATA, 0x01);
    io.outb_p(PIC2_DATA, 0x01);
    // Mask every line for now.
    io.outb_p(PIC1_DATA, 0xFF);
    io.outb_p(PIC2_DATA, 0xFF);
}

/// Unmask (enable) a single IRQ line at the PIC.
pub fn enableIrq(irq: u4) void {
    if (irq < 8) {
        const sh: u3 = @intCast(irq);
        const mask = io.inb(PIC1_DATA) & ~(@as(u8, 1) << sh);
        io.outb(PIC1_DATA, mask);
    } else {
        const bit: u3 = @intCast(irq - 8);
        const mask = io.inb(PIC2_DATA) & ~(@as(u8, 1) << bit);
        io.outb(PIC2_DATA, mask);
        // Ensure the cascade line (IRQ2) is open.
        const m1 = io.inb(PIC1_DATA) & ~(@as(u8, 1) << 2);
        io.outb(PIC1_DATA, m1);
    }
}

// The table of per-vector stub function pointers, generated at comptime.
const stubs = blk: {
    var s: [48]*const fn () callconv(.naked) void = undefined;
    var i: u8 = 0;
    while (i < 48) : (i += 1) {
        s[i] = makeStub(i);
    }
    break :blk s;
};

/// trap_init(): install exception + IRQ gates, remap the PIC, load the IDT.
/// Corresponds to trap_init() in traps.c.
pub fn trap_init() void {
    // CPU exceptions 0..31 and IRQ stubs 32..47 as interrupt gates.
    var i: usize = 0;
    while (i < 48) : (i += 1) {
        sys.setIntrGate(&idt, i, @intFromPtr(stubs[i]));
    }
    // int3, overflow and bound are reachable from user mode.
    sys.setSystemGate(&idt, 3, @intFromPtr(stubs[3]));
    sys.setSystemGate(&idt, 4, @intFromPtr(stubs[4]));
    sys.setSystemGate(&idt, 5, @intFromPtr(stubs[5]));

    remapPic();

    idt_ptr = .{
        .limit = @sizeOf(@TypeOf(idt)) - 1,
        .base = @intFromPtr(&idt),
    };
    sys.lidt(&idt_ptr);
}

// Entry stub for the system call vector 0x80.  Like every other stub it pushes
// a dummy error code and the vector, then funnels through isr_common so the
// registered handler sees the full register frame (eax = call number, ebx/ecx/
// edx = arguments; the return value is written back into regs.eax).
const syscall_stub = makeStub(0x80);

/// Install the DPL-3 system-call gate (int 0x80).  Reachable from user mode so
/// eventual ring-3 tasks can trap into the kernel.  Called once the syscall
/// dispatcher has been registered via setHandler(0x80, ...).
pub fn initSyscallGate() void {
    sys.setSystemGate(&idt, 0x80, @intFromPtr(&syscall_stub));
    sys.lidt(&idt_ptr);
}
