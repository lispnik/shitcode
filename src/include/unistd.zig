//! unistd.zig - User-side system-call wrappers.
//!
//! Port of the _syscall0/_syscall1/_syscall3 macros from include/unistd.h.  The
//! original expanded them into `int $0x80` with the call number in eax and
//! arguments in ebx/ecx/edx, then returned eax (mapping negatives to errno).
//! These wrappers do the same trap, so kernel code (and, later, ring-3 tasks)
//! reach the kernel through the real system-call gate rather than by calling
//! the handlers directly.

const NR_read = 3;
const NR_write = 4;
const NR_open = 5;
const NR_close = 6;
const NR_getpid = 20;
const NR_time = 13;
const NR_pause = 29;

inline fn syscall0(nr: u32) i32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> i32),
        : [nr] "{eax}" (nr),
        : "memory"
    );
}

inline fn syscall3(nr: u32, a: u32, b: u32, c: u32) i32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> i32),
        : [nr] "{eax}" (nr),
          [a] "{ebx}" (a),
          [b] "{ecx}" (b),
          [c] "{edx}" (c),
        : "memory"
    );
}

pub fn write(fd: u32, buf: []const u8) i32 {
    return syscall3(NR_write, fd, @intFromPtr(buf.ptr), buf.len);
}

/// open() takes a NUL-terminated path (Zig string literals qualify).
pub fn open(path: [:0]const u8) i32 {
    return syscall3(NR_open, @intFromPtr(path.ptr), 0, 0);
}

pub fn read(fd: i32, buf: []u8) i32 {
    return syscall3(NR_read, @bitCast(fd), @intFromPtr(buf.ptr), buf.len);
}

pub fn close(fd: i32) i32 {
    return syscall3(NR_close, @bitCast(fd), 0, 0);
}

pub fn getpid() i32 {
    return syscall0(NR_getpid);
}

pub fn time() i32 {
    return syscall0(NR_time);
}

pub fn pause() i32 {
    return syscall0(NR_pause);
}
