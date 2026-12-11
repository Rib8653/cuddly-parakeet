#!/usr/bin/env python3
"""logo.py OUTDIR: draw the plain boot logo (an orange disc with a white ring) as
   OUTDIR/logo.rgba  the 256 px and 128 px RGBA pictures m1n1 shows while starting
   OUTDIR/os.icns    the icon Gravity's installer shows next to the OS name
Only the standard library is used, so it runs anywhere."""
import math, os, struct, sys, zlib

ORANGE, WHITE = (0xE9, 0x54, 0x20), (0xFF, 0xFF, 0xFF)

def draw(n):
    px = bytearray(4 * n * n); c = (n - 1) / 2; s = n / 256
    for y in range(n):
        for x in range(n):
            r = math.hypot(x - c, y - c) / s
            def cover(edge): return max(0.0, min(1.0, edge - r + 0.5))  # 1 px anti-aliasing
            disc = cover(120)
            ring = cover(78) - cover(56)
            col = [round(o + (w - o) * ring) for o, w in zip(ORANGE, WHITE)]
            i = 4 * (y * n + x); px[i:i + 4] = bytes(col + [round(255 * disc)])
    return bytes(px)

def png(n, rgba):
    rows = b"".join(b"\0" + rgba[4 * n * y:4 * n * (y + 1)] for y in range(n))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 6, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b"")

out = sys.argv[1]; os.makedirs(out, exist_ok=True)
big, small = draw(256), draw(128)
open(f"{out}/logo.rgba", "wb").write(big + small)
entries = b"".join(t + struct.pack(">I", 8 + len(d)) + d for t, d in ((b"ic07", png(128, small)), (b"ic08", png(256, big))))
open(f"{out}/os.icns", "wb").write(b"icns" + struct.pack(">I", 8 + len(entries)) + entries)
