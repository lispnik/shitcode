//! file.zig - Reading file data.
//!
//! Port of the read side of fs/file_dev.c / fs/read_write.c.  file_read() walks
//! a file's data block by block through bmap(), pulls each block from the buffer
//! cache, and copies the requested range into the caller's buffer.  It is the
//! path sys_read() takes for a regular file.

const fs = @import("fs.zig");
const buffer = @import("buffer.zig");
const inode = @import("inode.zig");

/// file_read(): copy up to buf.len bytes starting at byte offset `pos` from the
/// file described by `ino` into `buf`.  Returns the number of bytes read (0 at
/// end of file).
pub fn file_read(ino: *const inode.Inode, pos: u32, buf: []u8) u32 {
    if (pos >= ino.size) return 0;
    var remaining = @min(@as(u32, @intCast(buf.len)), ino.size - pos);
    var offset = pos;
    var out: u32 = 0;

    while (remaining > 0) {
        const file_block = offset / fs.BLOCK_SIZE;
        const in_block = offset % fs.BLOCK_SIZE;
        const dev_block = inode.bmap(ino, file_block);

        const chunk = @min(remaining, fs.BLOCK_SIZE - in_block);
        if (dev_block == 0) {
            // Sparse hole: reads as zeros.
            for (0..chunk) |i| buf[out + i] = 0;
        } else {
            const bh = buffer.bread(ino.dev, dev_block);
            for (0..chunk) |i| buf[out + i] = bh.data[in_block + i];
            buffer.brelse(bh);
        }
        out += chunk;
        offset += chunk;
        remaining -= chunk;
    }
    return out;
}
