//! inode.zig - In-core inodes and block mapping.
//!
//! Port of fs/inode.c (iget/iput, read_inode) and the bmap() logic from
//! fs/inode.c that turned a file-relative block number into a device block by
//! walking the inode's zone pointers.  A MINIX v1 inode has nine zone numbers:
//! seven direct, one single-indirect and one double-indirect, so with 1024-byte
//! blocks and 2-byte zone numbers a single indirect block adds 512 blocks and a
//! double-indirect block adds 512*512.

const fs = @import("fs.zig");
const buffer = @import("buffer.zig");
const super = @import("super.zig");
const panic = @import("../kernel/panic.zig").panic;

pub const Inode = struct {
    nr: u16 = 0,
    dev: u16 = 0,
    mode: u16 = 0,
    uid: u16 = 0,
    size: u32 = 0,
    nlinks: u8 = 0,
    zone: [9]u16 = [_]u16{0} ** 9,

    pub fn isDir(self: *const Inode) bool {
        return fs.isDir(self.mode);
    }
    pub fn isReg(self: *const Inode) bool {
        return fs.isReg(self.mode);
    }
};

/// iget()/read_inode(): load inode number `nr` from `dev`.  Inodes are
/// 1-indexed; INODES_PER_BLOCK fit in each block of the inode table.
pub fn iget(dev: u16, nr: u16) Inode {
    if (nr == 0 or nr > super.root_super.ninodes) panic("iget: bad inode number");
    const idx = nr - 1;
    const block = super.root_super.inodeTableStart() + idx / fs.INODES_PER_BLOCK;
    const off: usize = (idx % fs.INODES_PER_BLOCK) * fs.INODE_SIZE;

    const bh = buffer.bread(dev, block);
    defer buffer.brelse(bh);
    const d = bh.data[0..];

    var ino = Inode{ .nr = nr, .dev = dev };
    ino.mode = fs.rd16(d, off + 0);
    ino.uid = fs.rd16(d, off + 2);
    ino.size = fs.rd32(d, off + 4);
    // off+8 time, off+12 gid
    ino.nlinks = d[off + 13];
    for (0..9) |z| ino.zone[z] = fs.rd16(d, off + 14 + z * 2);
    return ino;
}

/// iput(): drop an inode reference.  With no dirty in-core inode list yet this
/// is a no-op, kept for API parity with the callers.
pub fn iput(_: *const Inode) void {}

/// Read a single zone number out of an indirect block.
fn indirectZone(dev: u16, table_zone: u16, index: u32) u16 {
    if (table_zone == 0) return 0;
    const bh = buffer.bread(dev, table_zone);
    defer buffer.brelse(bh);
    return fs.rd16(bh.data[0..], index * 2);
}

/// bmap(): map a file-relative block number to a device block (zone), following
/// direct, single-indirect and double-indirect pointers.  Returns 0 for a hole
/// or out-of-range block.
pub fn bmap(inode: *const Inode, block: u32) u32 {
    // 7 direct zones: 0..6.
    if (block < 7) return inode.zone[block];

    // Single indirect: zone[7] points at a block of 512 zone numbers.
    var b = block - 7;
    if (b < fs.ZONES_PER_BLOCK) {
        return indirectZone(inode.dev, inode.zone[7], b);
    }

    // Double indirect: zone[8] -> block of 512 pointers, each -> block of 512.
    b -= fs.ZONES_PER_BLOCK;
    if (b < fs.ZONES_PER_BLOCK * fs.ZONES_PER_BLOCK) {
        const mid = indirectZone(inode.dev, inode.zone[8], b / fs.ZONES_PER_BLOCK);
        return indirectZone(inode.dev, mid, b % fs.ZONES_PER_BLOCK);
    }
    return 0;
}
