//! head.zig - Global Descriptor Table setup.
//!
//! Port of the GDT construction in boot/head.s (and the set_tss_desc /
//! set_ldt_desc helpers from include/asm/system.h).  A Multiboot loader leaves
//! us on its own flat GDT; here we install our own with the exact selector
//! layout Linux 0.11 relied on:
//!
//!   0x00  null
//!   0x08  kernel code   (base 0, 4 GiB, ring 0, execute/read)
//!   0x10  kernel data   (base 0, 4 GiB, ring 0, read/write)
//!   0x18  reserved (the original put a temporary user stack / syscall here)
//!   0x20  TSS  of task 0     (FIRST_TSS_ENTRY = 4)
//!   0x28  LDT  of task 0     (FIRST_LDT_ENTRY = 5)
//!   ...   TSS/LDT pair per task, two entries each
//!
//! set_tss_desc()/set_ldt_desc() let sched.zig fill the per-task slots later.

const sys = @import("../include/system.zig");

pub const NR_TASKS = 64;
pub const FIRST_TSS_ENTRY = 4;
pub const FIRST_LDT_ENTRY = FIRST_TSS_ENTRY + 1;

/// Total GDT entries: three fixed segments, one reserved, then a TSS+LDT pair
/// for every task.
pub const GDT_ENTRIES = FIRST_TSS_ENTRY + 2 * NR_TASKS;

pub var gdt: [GDT_ENTRIES]sys.SegDesc align(8) = undefined;
var gdt_ptr: sys.DescPtr = undefined;

/// Selector for task n's TSS: _TSS(n) = 0x20 + n*0x10.
pub fn tssSelector(n: usize) u16 {
    return @intCast((FIRST_TSS_ENTRY + 2 * n) << 3);
}

/// Selector for task n's LDT: _LDT(n) = 0x28 + n*0x10.
pub fn ldtSelector(n: usize) u16 {
    return @intCast((FIRST_LDT_ENTRY + 2 * n) << 3);
}

/// Build a normal memory-segment descriptor.
fn segment(base: u32, limit_pages: u20, access: u8, gran_flags: u8) sys.SegDesc {
    return .{
        .limit_low = @truncate(limit_pages),
        .base_low = @truncate(base),
        .base_mid = @truncate(base >> 16),
        .access = access,
        .granularity = gran_flags | @as(u8, @truncate(limit_pages >> 16)),
        .base_high = @truncate(base >> 24),
    };
}

/// Build a system-segment (TSS or LDT) descriptor of the given byte length.
/// type_byte is 0x89 for an available 32-bit TSS, 0x82 for an LDT.
fn systemDesc(base: u32, limit: u32, type_byte: u8) sys.SegDesc {
    return .{
        .limit_low = @truncate(limit),
        .base_low = @truncate(base),
        .base_mid = @truncate(base >> 16),
        .access = type_byte,
        .granularity = @truncate((limit >> 16) & 0x0F), // byte granularity, 16-bit
        .base_high = @truncate(base >> 24),
    };
}

/// set_tss_desc(): place task n's TSS descriptor into the GDT.
pub fn setTssDesc(n: usize, base: u32, limit: u32) void {
    gdt[FIRST_TSS_ENTRY + 2 * n] = systemDesc(base, limit, 0x89);
}

/// set_ldt_desc(): place task n's LDT descriptor into the GDT.
pub fn setLdtDesc(n: usize, base: u32, limit: u32) void {
    gdt[FIRST_LDT_ENTRY + 2 * n] = systemDesc(base, limit, 0x82);
}

/// gdt_init(): construct the GDT and load it, then reload the segment
/// registers so they refer to our descriptors.  Mirrors the setup_gdt path in
/// head.s.
pub fn gdt_init() void {
    // 0x00 null
    gdt[0] = segment(0, 0, 0, 0);
    // 0x08 kernel code: present, ring0, exec/read; 4 KiB gran, 32-bit, 4 GiB.
    gdt[1] = segment(0, 0xFFFFF, 0x9A, 0xC0);
    // 0x10 kernel data: present, ring0, read/write; 4 KiB gran, 32-bit, 4 GiB.
    gdt[2] = segment(0, 0xFFFFF, 0x92, 0xC0);
    // 0x18 reserved (user segments / TSS/LDT slots filled in later).
    gdt[3] = segment(0, 0, 0, 0);

    var i: usize = FIRST_TSS_ENTRY;
    while (i < GDT_ENTRIES) : (i += 1) gdt[i] = segment(0, 0, 0, 0);

    gdt_ptr = .{
        .limit = @sizeOf(@TypeOf(gdt)) - 1,
        .base = @intFromPtr(&gdt),
    };
    sys.lgdt(&gdt_ptr);

    // Reload segment registers: far-jump to reload CS, mov the rest.
    asm volatile (
        \\ ljmp $0x08, $1f
        \\1:
        \\ movw $0x10, %%ax
        \\ movw %%ax, %%ds
        \\ movw %%ax, %%es
        \\ movw %%ax, %%fs
        \\ movw %%ax, %%gs
        \\ movw %%ax, %%ss
        ::: "ax", "memory");
}
