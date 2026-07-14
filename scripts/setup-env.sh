#!/usr/bin/env bash
# setup-env.sh - Ensure the toolchain for the Zig port of Linux 0.11 is present.
#
# Installs Zig 0.14.1 (to /opt/zig) and qemu-system-i386 if they are missing.
# Idempotent and quiet on the happy path, so it is safe to run from a
# Claude Code SessionStart hook.
set -euo pipefail

ZIG_VERSION=0.14.1
ZIG_DIR=/opt/zig/zig-x86_64-linux-${ZIG_VERSION}

need_zig=1
if command -v zig >/dev/null 2>&1; then need_zig=0; fi
if [ -x "${ZIG_DIR}/zig" ]; then need_zig=0; fi

if [ "${need_zig}" = "1" ]; then
    echo "setup-env: installing Zig ${ZIG_VERSION}..." >&2
    mkdir -p /opt/zig
    url="https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz"
    curl -sSL -o /tmp/zig.tar.xz "${url}"
    tar -C /opt/zig -xf /tmp/zig.tar.xz
    rm -f /tmp/zig.tar.xz
fi

# Put zig on PATH for this and future shells.
if [ -x "${ZIG_DIR}/zig" ] && ! command -v zig >/dev/null 2>&1; then
    ln -sf "${ZIG_DIR}/zig" /usr/local/bin/zig || true
fi

if ! command -v qemu-system-i386 >/dev/null 2>&1; then
    echo "setup-env: installing qemu-system-x86..." >&2
    (apt-get update -qq && apt-get install -y -qq qemu-system-x86) >/dev/null 2>&1 || \
        echo "setup-env: could not install qemu (build will still work; run needs it)" >&2
fi

echo "setup-env: toolchain ready ($(zig version 2>/dev/null || echo 'zig missing'))." >&2
