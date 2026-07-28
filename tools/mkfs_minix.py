#!/usr/bin/env python3
"""mkfs_minix.py - build a small, populated MINIX v1 filesystem image.

The Zig port of Linux 0.11 embeds the resulting image and serves it from a RAM
disk, so we need a valid MINIX v1 (14-char name, magic 0x137F) image with a few
files and a subdirectory to exercise the fs read path.  The on-disk layout
(1024-byte blocks) matches what `mkfs.minix -1` produces:

    block 0  boot (unused)
    block 1  superblock
    block 2  inode bitmap        (imap_blocks = 1)
    block 3  zone bitmap         (zmap_blocks = 1)
    block 4  inode table         (32 inodes * 32 bytes = 1 block)
    block 5+ data zones          (first_data_zone = 5)

This writes it by hand rather than shelling out to mkfs.minix + mount (which
needs loop devices and the minix kernel module), so it is fully self-contained.
"""
import struct
import sys

BLOCK = 1024
NINODES = 32
NZONES = 64
IMAP_BLOCKS = 1
ZMAP_BLOCKS = 1
INODE_TABLE_BLOCK = 2 + IMAP_BLOCKS + ZMAP_BLOCKS  # block 4
FIRST_DATA_ZONE = INODE_TABLE_BLOCK + 1            # block/zone 5
MAGIC = 0x137F

S_IFDIR = 0o40000
S_IFREG = 0o100000

image = bytearray(NZONES * BLOCK)


def wblock(n, data):
    assert len(data) <= BLOCK
    image[n * BLOCK:n * BLOCK + len(data)] = data


# --- inode table -----------------------------------------------------------
# inode number -> dict(mode, size, zone, nlinks). Inodes are 1-indexed.
inodes = {}


def set_inode(num, mode, size, zone, nlinks):
    inodes[num] = dict(mode=mode, size=size, zone=zone, nlinks=nlinks)


def dir_bytes(entries):
    """entries: list of (inode, name) -> packed directory data."""
    out = bytearray()
    for ino, name in entries:
        nb = name.encode()[:14]
        out += struct.pack('<H', ino) + nb + b'\x00' * (14 - len(nb))
    return bytes(out)


# Files and directories.  (inode, zone) assignments:
#   1 /            dir   zone 5
#   2 /hello.txt   file  zone 6
#   3 /README      file  zone 7
#   4 /etc         dir   zone 8
#   5 /etc/motd    file  zone 9
hello = (b"Hello from the MINIX v1 filesystem!\n"
         b"This file was read by the Zig port of Linux 0.11.\n")
readme = (b"shitcode: a Zig port of Linux 0.11.\n"
          b"The filesystem you are reading is MINIX v1, just like the original.\n"
          b"See /etc/motd.\n")
motd = b"Welcome to Linux 0.11 (Zig port).\n"

root_dir = dir_bytes([(1, '.'), (1, '..'), (2, 'hello.txt'),
                      (3, 'README'), (4, 'etc')])
etc_dir = dir_bytes([(4, '.'), (1, '..'), (5, 'motd')])

set_inode(1, S_IFDIR | 0o755, len(root_dir), 5, 2)
set_inode(2, S_IFREG | 0o644, len(hello), 6, 1)
set_inode(3, S_IFREG | 0o644, len(readme), 7, 1)
set_inode(4, S_IFDIR | 0o755, len(etc_dir), 8, 2)
set_inode(5, S_IFREG | 0o644, len(motd), 9, 1)

# Write data zones.
wblock(5, root_dir)
wblock(6, hello)
wblock(7, readme)
wblock(8, etc_dir)
wblock(9, motd)

# --- superblock ------------------------------------------------------------
# The 0.11 max_size for v1: (7 + 512 + 512*512) zones * 1024, but we just copy
# the value mkfs.minix uses for this geometry.
max_size = (7 + 512 + 512 * 512) * BLOCK
sb = struct.pack('<6H', NINODES, NZONES, IMAP_BLOCKS, ZMAP_BLOCKS,
                 FIRST_DATA_ZONE, 0)
sb += struct.pack('<I', max_size)
sb += struct.pack('<H', MAGIC)
wblock(1, sb)

# --- bitmaps ---------------------------------------------------------------
# Bit 0 of each map is reserved (always set).  Inode bits 1..5 are used; zone
# map bit i corresponds to zone FIRST_DATA_ZONE-1+i, so zones 5..9 are bits 1..5.
imap = bytearray(BLOCK)
zmap = bytearray(BLOCK)


def setbit(buf, i):
    buf[i >> 3] |= (1 << (i & 7))


for i in range(0, 6):   # reserved + inodes 1..5
    setbit(imap, i)
for i in range(0, 6):   # reserved + zones 5..9 (bits 1..5)
    setbit(zmap, i)
wblock(2, bytes(imap))
wblock(3, bytes(zmap))

# --- inode table -----------------------------------------------------------
itbl = bytearray(BLOCK)
for num, ino in inodes.items():
    off = (num - 1) * 32
    itbl[off:off + 4] = struct.pack('<HH', ino['mode'], 0)          # mode, uid
    itbl[off + 4:off + 8] = struct.pack('<I', ino['size'])          # size
    itbl[off + 8:off + 12] = struct.pack('<I', 0)                   # time
    itbl[off + 12] = 0                                              # gid
    itbl[off + 13] = ino['nlinks']                                  # nlinks
    zones = [0] * 9
    zones[0] = ino['zone']
    itbl[off + 14:off + 32] = struct.pack('<9H', *zones)
wblock(INODE_TABLE_BLOCK, bytes(itbl))

out = sys.argv[1] if len(sys.argv) > 1 else 'disk.img'
with open(out, 'wb') as f:
    f.write(image)
print(f"wrote {out}: {len(image)} bytes, {NZONES} blocks, "
      f"{len(inodes)} inodes used")
