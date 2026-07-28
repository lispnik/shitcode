//! open.zig - Open files, the file table and descriptors.
//!
//! Port of the descriptor machinery from fs/open.c, fs/file_table.c and the
//! dispatch in fs/read_write.c.  Linux 0.11 kept a global file_table[NR_FILE]
//! of `struct file` (each with a mode, a reference count, an inode and a file
//! position) and gave every task a filp[NR_OPEN] array of pointers into it; a
//! file descriptor was an index into filp[].
//!
//! Since the ported tasks currently share the kernel address space, this keeps
//! one descriptor table (the equivalent of task 0's filp[]) plus the shared
//! file_table.  sys_open/sys_read/sys_close build on namei() and file_read().

const fs = @import("fs.zig");
const inode = @import("inode.zig");
const namei = @import("namei.zig");
const fileio = @import("file.zig");

const NR_FILE = 64; // system-wide open files
const NR_OPEN = 20; // descriptors per task (0.11's limit)

const File = struct {
    ino: inode.Inode = .{},
    pos: u32 = 0,
    count: u32 = 0,
    used: bool = false,
};

var file_table: [NR_FILE]File = undefined;
var filp: [NR_OPEN]?*File = undefined;

const EBADF: i32 = -9;
const ENOENT: i32 = -2;
const EMFILE: i32 = -24;
const EISDIR: i32 = -21;

pub fn init() void {
    for (&file_table) |*f| f.* = .{};
    for (&filp) |*p| p.* = null;
}

fn allocFile() ?*File {
    for (&file_table) |*f| {
        if (!f.used) return f;
    }
    return null;
}

fn allocFd() ?usize {
    // Descriptors 0/1/2 are left for the console (stdio) in spirit; start at 3.
    var i: usize = 3;
    while (i < NR_OPEN) : (i += 1) {
        if (filp[i] == null) return i;
    }
    return null;
}

/// sys_open(path): resolve the path and return a new descriptor.  Only read
/// access is supported for now (the RAM disk is read-only).
pub fn open(path: []const u8) i32 {
    const ino = namei.namei(path) orelse return ENOENT;
    if (ino.isDir()) return EISDIR;

    const fd = allocFd() orelse return EMFILE;
    const f = allocFile() orelse return EMFILE;
    f.* = .{ .ino = ino, .pos = 0, .count = 1, .used = true };
    filp[fd] = f;
    return @intCast(fd);
}

/// sys_read(fd, buf): read from the descriptor, advancing its position.
pub fn read(fd: i32, buf: []u8) i32 {
    if (fd < 0 or fd >= NR_OPEN) return EBADF;
    const f = filp[@intCast(fd)] orelse return EBADF;
    const n = fileio.file_read(&f.ino, f.pos, buf);
    f.pos += n;
    return @intCast(n);
}

/// sys_close(fd): drop the descriptor and, on the last reference, the file.
pub fn close(fd: i32) i32 {
    if (fd < 0 or fd >= NR_OPEN) return EBADF;
    const f = filp[@intCast(fd)] orelse return EBADF;
    filp[@intCast(fd)] = null;
    if (f.count > 0) f.count -= 1;
    if (f.count == 0) f.used = false;
    return 0;
}
