//! super.zig - Super block and mount.
//!
//! Port of fs/super.c.  Reads the MINIX super block (block 1) of a device,
//! validates the magic, and records the geometry the rest of the fs needs: the
//! bitmap sizes, the first data zone, and - derived from those - where the
//! inode table starts.  mount_root() brings up the root filesystem at boot,
//! exactly as the original did from ROOT_DEV.

const fs = @import("fs.zig");
const buffer = @import("buffer.zig");
const ramdisk = @import("../kernel/blk_drv/ramdisk.zig");
const printk = @import("../kernel/printk.zig").printk;

pub const SuperBlock = struct {
    ninodes: u16 = 0,
    nzones: u16 = 0,
    imap_blocks: u16 = 0,
    zmap_blocks: u16 = 0,
    first_data_zone: u16 = 0,
    log_zone_size: u16 = 0,
    max_size: u32 = 0,
    magic: u16 = 0,
    dev: u16 = 0,
    mounted: bool = false,

    /// Block number where the inode table begins:
    /// 2 (boot + super) + inode bitmap + zone bitmap.
    pub fn inodeTableStart(self: *const SuperBlock) u32 {
        return 2 + self.imap_blocks + self.zmap_blocks;
    }
};

/// The single mounted super block (0.11 kept an NR_SUPER table; the root mount
/// is all we need here).
pub var root_super: SuperBlock = .{};

pub const MountError = error{ BadMagic, ReadFailed };

/// read_super(): parse the super block of a device into `root_super`.
pub fn read_super(dev: u16) MountError!void {
    const bh = buffer.bread(dev, 1);
    defer buffer.brelse(bh);
    const d = bh.data[0..];

    var sb = SuperBlock{
        .ninodes = fs.rd16(d, 0),
        .nzones = fs.rd16(d, 2),
        .imap_blocks = fs.rd16(d, 4),
        .zmap_blocks = fs.rd16(d, 6),
        .first_data_zone = fs.rd16(d, 8),
        .log_zone_size = fs.rd16(d, 10),
        .max_size = fs.rd32(d, 12),
        .magic = fs.rd16(d, 16),
        .dev = dev,
    };
    if (sb.magic != fs.MINIX_MAGIC) return MountError.BadMagic;
    sb.mounted = true;
    root_super = sb;
}

/// mount_root(): mount the root filesystem from the RAM disk.
pub fn mount_root() MountError!void {
    try read_super(ramdisk.ROOT_DEV);
    printk("VFS: mounted root (minix filesystem) on dev 0x{x:0>4}\n", .{ramdisk.ROOT_DEV});
    printk("  {d} inodes, {d} zones, inode table at block {d}, first data zone {d}\n", .{
        root_super.ninodes,
        root_super.nzones,
        root_super.inodeTableStart(),
        root_super.first_data_zone,
    });
}
