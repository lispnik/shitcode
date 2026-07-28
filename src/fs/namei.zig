//! namei.zig - Pathname resolution.
//!
//! Port of fs/namei.c.  namei() turns a path into an inode by walking it one
//! component at a time: starting from the root inode, find_entry() scans the
//! current directory's data blocks for the next name, loads that inode, and
//! repeats.  Directory entries are the fixed 16-byte MINIX form (2-byte inode
//! number + 14-byte name).
//!
//! This port handles absolute paths, "." and ".." (they are ordinary entries in
//! a MINIX directory), and empty components from doubled slashes.  Mount-point
//! crossing and symlinks (0.11 had neither for symlinks) are out of scope.

const fs = @import("fs.zig");
const buffer = @import("buffer.zig");
const inode = @import("inode.zig");
const super = @import("super.zig");

fn nameEql(entry_name: []const u8, want: []const u8) bool {
    if (want.len > fs.NAME_LEN) return false;
    // MINIX names are NUL-padded to 14 bytes; compare up to the NUL.
    var i: usize = 0;
    while (i < fs.NAME_LEN) : (i += 1) {
        const c = entry_name[i];
        if (i < want.len) {
            if (c != want[i]) return false;
        } else {
            return c == 0; // reached end of wanted name; entry must end too
        }
    }
    return want.len == fs.NAME_LEN;
}

/// A directory entry as seen by callers of iterate().
pub const Dirent = struct { ino: u16, name: []const u8 };

/// iterate(): call `f` for every non-empty entry in directory `dir`.  Used both
/// by find_entry() and by the demo directory listing.
pub fn iterate(dir: *const inode.Inode, ctx: anytype, comptime f: fn (@TypeOf(ctx), Dirent) void) void {
    if (!dir.isDir()) return;
    var pos: u32 = 0;
    while (pos < dir.size) {
        const file_block = pos / fs.BLOCK_SIZE;
        const dev_block = inode.bmap(dir, file_block);
        if (dev_block == 0) {
            pos += fs.BLOCK_SIZE;
            continue;
        }
        const bh = buffer.bread(dir.dev, dev_block);
        var off: u32 = 0;
        while (off < fs.BLOCK_SIZE and pos < dir.size) : ({
            off += fs.DIR_ENTRY_SIZE;
            pos += fs.DIR_ENTRY_SIZE;
        }) {
            const ino = fs.rd16(bh.data[0..], off);
            if (ino == 0) continue; // unused slot
            f(ctx, .{ .ino = ino, .name = bh.data[off + 2 .. off + 2 + fs.NAME_LEN] });
        }
        buffer.brelse(bh);
    }
}

const FindCtx = struct { want: []const u8, found: u16 };

fn matchEntry(ctx: *FindCtx, e: Dirent) void {
    if (ctx.found == 0 and nameEql(e.name, ctx.want)) ctx.found = e.ino;
}

/// find_entry(): return the inode number of `name` in directory `dir`, or 0.
pub fn find_entry(dir: *const inode.Inode, name: []const u8) u16 {
    var ctx = FindCtx{ .want = name, .found = 0 };
    iterate(dir, &ctx, matchEntry);
    return ctx.found;
}

/// namei(): resolve an absolute path to an inode, or null if any component is
/// missing or a non-final component is not a directory.
pub fn namei(path: []const u8) ?inode.Inode {
    if (path.len == 0 or path[0] != '/') return null;
    var cur = inode.iget(super.root_super.dev, fs.ROOT_INODE);

    var i: usize = 1;
    while (i < path.len) {
        // Skip slashes.
        while (i < path.len and path[i] == '/') i += 1;
        if (i >= path.len) break;
        const start = i;
        while (i < path.len and path[i] != '/') i += 1;
        const comp = path[start..i];

        if (!cur.isDir()) return null;
        const nr = find_entry(&cur, comp);
        if (nr == 0) return null;
        cur = inode.iget(cur.dev, nr);
    }
    return cur;
}
