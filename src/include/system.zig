//! system.zig - Descriptor tables and the low-level CPU-control macros.
//!
//! Port of include/asm/system.h.  The original provided set_trap_gate(),
//! set_intr_gate(), set_system_gate(), the GDT/IDT descriptor layout and the
//! lgdt/lidt/ltr/lldt wrappers as C macros wrapping inline assembly.  Here they
//! become small Zig helpers over the same 8-byte descriptor format.

/// One 8-byte GDT/IDT entry.  For a gate the fields carry the handler
/// selector/offset; for a segment they carry base/limit.
pub const GateDesc = packed struct {
    offset_low: u16,
    selector: u16,
    zero: u8,
    type_attr: u8,
    offset_high: u16,
};

pub const SegDesc = packed struct {
    limit_low: u16,
    base_low: u16,
    base_mid: u8,
    access: u8,
    granularity: u8, // high limit nibble + flags
    base_high: u8,
};

/// The operand for lgdt/lidt: 16-bit limit followed by a 32-bit base.
pub const DescPtr = packed struct {
    limit: u16,
    base: u32,
};

// Segment selectors, matching the 0.11 GDT layout in head.s.
pub const KERNEL_CS: u16 = 0x08;
pub const KERNEL_DS: u16 = 0x10;

// Gate type_attr bytes (present, DPL, gate kind).
const P: u8 = 0x80;
const DPL3: u8 = 0x60;
const INT_GATE: u8 = 0x0E; // 32-bit interrupt gate (clears IF on entry)
const TRAP_GATE: u8 = 0x0F; // 32-bit trap gate (leaves IF)

fn makeGate(handler: u32, selector: u16, type_attr: u8) GateDesc {
    return .{
        .offset_low = @truncate(handler),
        .selector = selector,
        .zero = 0,
        .type_attr = type_attr,
        .offset_high = @truncate(handler >> 16),
    };
}

/// set_intr_gate(): an interrupt gate, DPL 0.  Clears IF while the handler runs.
pub fn setIntrGate(idt: []GateDesc, n: usize, handler: u32) void {
    idt[n] = makeGate(handler, KERNEL_CS, P | INT_GATE);
}

/// set_trap_gate(): a trap gate, DPL 0.  Leaves IF as it was.
pub fn setTrapGate(idt: []GateDesc, n: usize, handler: u32) void {
    idt[n] = makeGate(handler, KERNEL_CS, P | TRAP_GATE);
}

/// set_system_gate(): a trap gate reachable from user mode (DPL 3), used for
/// int 0x80 (the system call) and int3/overflow/bound.
pub fn setSystemGate(idt: []GateDesc, n: usize, handler: u32) void {
    idt[n] = makeGate(handler, KERNEL_CS, P | DPL3 | TRAP_GATE);
}

pub inline fn lidt(ptr: *const DescPtr) void {
    asm volatile ("lidt (%[p])"
        :
        : [p] "r" (ptr),
    );
}

pub inline fn lgdt(ptr: *const DescPtr) void {
    asm volatile ("lgdt (%[p])"
        :
        : [p] "r" (ptr),
    );
}

pub inline fn ltr(sel: u16) void {
    asm volatile ("ltr %[s]"
        :
        : [s] "r" (sel),
    );
}

pub inline fn lldt(sel: u16) void {
    asm volatile ("lldt %[s]"
        :
        : [s] "r" (sel),
    );
}
