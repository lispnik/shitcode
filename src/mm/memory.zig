//! memory.zig - Paging and physical page allocation.
//!
//! Port of mm/memory.c together with the page-table setup head.s performed.
//! The original identity-mapped the low physical memory in head.s, then
//! mem_init() built the mem_map[] array that tracked a use-count per page, and
//! get_free_page()/free_page() handed those pages out.  do_no_page()/
//! do_wp_page() implemented demand paging and copy-on-write on top.
//!
//! This port keeps the same model at the physical layer: it builds a page
//! directory + page tables that identity-map the low 16 MiB, enables paging,
//! and manages a page pool with a mem_map[] use-count array.  Demand paging and
//! copy-on-write belong to the per-process address-space milestone and are not
//! yet wired up; the page-fault vector currently reports and panics (traps.zig).

const printk = @import("../kernel/printk.zig").printk;
const panic = @import("../kernel/panic.zig").panic;

pub const PAGE_SIZE = 4096;

// Page table / directory entry flags.
const PAGE_PRESENT: u32 = 0x1;
const PAGE_RW: u32 = 0x2;
const PAGE_USER: u32 = 0x4;

// We identity-map the low 16 MiB (four 4 MiB page tables).
const MAPPED_MB = 16;
const NUM_PT = MAPPED_MB / 4;

var page_directory: [1024]u32 align(PAGE_SIZE) = undefined;
var page_tables: [NUM_PT][1024]u32 align(PAGE_SIZE) = undefined;

// The allocatable page pool: [LOW_MEM, HIGH_MEM) within the identity map.
pub const LOW_MEM: usize = 0x400000; // 4 MiB - kernel + tables live below this
pub const HIGH_MEM: usize = MAPPED_MB * 0x100000; // 16 MiB
const NR_PAGES = (HIGH_MEM - LOW_MEM) / PAGE_SIZE;

// mem_map[]: 0 == free, >0 == in use with that reference count.  A value of
// USED marks a page that must never be handed out.
const USED: u8 = 100;
var mem_map: [NR_PAGES]u8 = undefined;

var nr_free_pages: usize = 0;

/// setup_paging(): build the identity map and turn paging on.  Mirrors the
/// page-table construction and the CR0.PG enable in head.s.
fn setup_paging() void {
    for (0..1024) |i| page_directory[i] = 0;

    for (0..NUM_PT) |i| {
        const pt = &page_tables[i];
        for (0..1024) |j| {
            const phys: u32 = @intCast((i * 0x400000) + (j * PAGE_SIZE));
            pt[j] = phys | PAGE_PRESENT | PAGE_RW;
        }
        page_directory[i] = @as(u32, @intCast(@intFromPtr(pt))) | PAGE_PRESENT | PAGE_RW;
    }

    const pd_addr: u32 = @intCast(@intFromPtr(&page_directory));
    asm volatile (
        \\ movl %[pd], %%cr3
        \\ movl %%cr0, %%eax
        \\ orl  $0x80000000, %%eax
        \\ movl %%eax, %%cr0
        :
        : [pd] "r" (pd_addr),
        : "eax", "memory"
    );
}

/// mem_init(): mark every pool page free.  In 0.11 this also reserved pages
/// below main_memory_start; here the whole [LOW_MEM, HIGH_MEM) range is free.
pub fn mem_init() void {
    setup_paging();
    for (&mem_map) |*m| m.* = 0;
    nr_free_pages = NR_PAGES;
}

fn indexOf(addr: usize) usize {
    return (addr - LOW_MEM) / PAGE_SIZE;
}

/// get_free_page(): return the physical address of a zeroed free page, or 0 if
/// none remain.  Scans mem_map from the top like the original (which ran a
/// `std` scan from high memory downward).
pub fn get_free_page() usize {
    var i: usize = NR_PAGES;
    while (i > 0) {
        i -= 1;
        if (mem_map[i] == 0) {
            mem_map[i] = 1;
            nr_free_pages -= 1;
            const addr = LOW_MEM + i * PAGE_SIZE;
            const p: [*]volatile u32 = @ptrFromInt(addr);
            for (0..PAGE_SIZE / 4) |k| p[k] = 0;
            return addr;
        }
    }
    return 0;
}

/// free_page(): drop a reference to a page; the page becomes reusable when the
/// count reaches zero.  Mirrors free_page() in memory.c, including its sanity
/// checks against freeing reserved or already-free pages.
pub fn free_page(addr: usize) void {
    if (addr < LOW_MEM) return; // reserved kernel memory
    if (addr >= HIGH_MEM) panic("free_page: address out of range");
    const i = indexOf(addr);
    if (mem_map[i] == 0) panic("free_page: freeing free page");
    mem_map[i] -= 1;
    if (mem_map[i] == 0) nr_free_pages += 1;
}

pub fn freePageCount() usize {
    return nr_free_pages;
}
