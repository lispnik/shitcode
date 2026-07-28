//! buffer.zig - The buffer cache.
//!
//! Port of fs/buffer.c.  Every disk access in Linux 0.11 went through a cache
//! of block-sized buffers keyed by (device, block).  bread() returned a buffer,
//! reading it from the device only on a cache miss; brelse() dropped a
//! reference.  Dirty buffers were written back later.  The cache is what
//! decoupled the filesystem code from the block drivers.
//!
//! This port keeps a small fixed pool with the same bread/brelse contract and
//! simple reference-count reuse.  Write-back is a no-op for now (the RAM disk is
//! read-only), but the structure and the request path match the original.

const fs = @import("fs.zig");
const ramdisk = @import("../kernel/blk_drv/ramdisk.zig");
const panic = @import("../kernel/panic.zig").panic;

const NR_BUFFERS = 64;

pub const BufferHead = struct {
    data: [fs.BLOCK_SIZE]u8 = undefined,
    dev: u16 = 0,
    block: u32 = 0,
    uptodate: bool = false,
    dirt: bool = false,
    count: u32 = 0, // reference count
    valid: bool = false, // this slot holds a (dev,block)
};

var buffers: [NR_BUFFERS]BufferHead = undefined;

pub fn buffer_init() void {
    for (&buffers) |*b| b.* = .{};
}

/// Low-level fill of a buffer from its device.  Stands in for ll_rw_block()
/// with a completed read.
fn readInto(b: *BufferHead) void {
    if (!ramdisk.read_block(b.block, &b.data)) {
        panic("buffer: read past end of device");
    }
    b.uptodate = true;
}

/// getblk(): find the buffer for (dev, block), reusing an existing one or
/// claiming a free/unreferenced slot.  Does not read the contents.
fn getblk(dev: u16, block: u32) *BufferHead {
    // Already cached?
    for (&buffers) |*b| {
        if (b.valid and b.dev == dev and b.block == block) {
            b.count += 1;
            return b;
        }
    }
    // Claim a free or unreferenced slot (simple reuse, not full LRU).
    for (&buffers) |*b| {
        if (!b.valid or b.count == 0) {
            b.* = .{ .dev = dev, .block = block, .valid = true, .count = 1 };
            return b;
        }
    }
    panic("buffer: no free buffers");
}

/// bread(): return an up-to-date buffer for (dev, block).
pub fn bread(dev: u16, block: u32) *BufferHead {
    const b = getblk(dev, block);
    if (!b.uptodate) readInto(b);
    return b;
}

/// brelse(): release a reference obtained from bread().
pub fn brelse(b: *BufferHead) void {
    if (b.count == 0) panic("buffer: releasing free buffer");
    b.count -= 1;
}
