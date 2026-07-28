//! fs.zig - Shared MINIX v1 filesystem definitions.
//!
//! Port of the on-disk structures from include/linux/fs.h and
//! include/linux/minix_fs.h.  Linux 0.11 supported exactly one filesystem, the
//! MINIX version 1 format (14-character names, magic 0x137F), so these
//! definitions are the whole "format" the kernel understood.
//!
//! On-disk layout (1024-byte blocks):
//!
//!   block 0   boot block (unused)
//!   block 1   super block
//!   block 2   inode bitmap        (s_imap_blocks blocks)
//!   ...       zone bitmap         (s_zmap_blocks blocks)
//!   ...       inode table         (s_ninodes inodes, 32 bytes each)
//!   ...       data zones          (from s_firstdatazone)
//!
//! Rather than pointer-casting packed structs out of a buffer, we parse the
//! little-endian fields explicitly; the code reads the same whether or not the
//! host and target agree on struct padding.

pub const BLOCK_SIZE: u32 = 1024;
pub const MINIX_MAGIC: u16 = 0x137F; // V1, 14-char names
pub const NAME_LEN: usize = 14;
pub const DIR_ENTRY_SIZE: u32 = 16; // 2-byte inode + 14-byte name
pub const INODE_SIZE: u32 = 32;
pub const INODES_PER_BLOCK: u32 = BLOCK_SIZE / INODE_SIZE; // 32
pub const DIR_ENTRIES_PER_BLOCK: u32 = BLOCK_SIZE / DIR_ENTRY_SIZE; // 64
pub const ZONES_PER_BLOCK: u32 = BLOCK_SIZE / 2; // 512 (2-byte zone numbers)

pub const ROOT_INODE: u16 = 1;

// st_mode bits (see include/sys/stat.h).
pub const S_IFMT: u16 = 0o170000;
pub const S_IFDIR: u16 = 0o040000;
pub const S_IFREG: u16 = 0o100000;
pub const S_IFCHR: u16 = 0o020000;
pub const S_IFBLK: u16 = 0o060000;

pub fn isDir(mode: u16) bool {
    return (mode & S_IFMT) == S_IFDIR;
}
pub fn isReg(mode: u16) bool {
    return (mode & S_IFMT) == S_IFREG;
}

/// Little-endian field readers over a block buffer.
pub fn rd16(buf: []const u8, off: usize) u16 {
    return @as(u16, buf[off]) | (@as(u16, buf[off + 1]) << 8);
}

pub fn rd32(buf: []const u8, off: usize) u32 {
    return @as(u32, buf[off]) |
        (@as(u32, buf[off + 1]) << 8) |
        (@as(u32, buf[off + 2]) << 16) |
        (@as(u32, buf[off + 3]) << 24);
}
