#!/usr/bin/env python3
"""Convert a PBM (P1 or P4) to a PNG in LCD-ish colours. Standard library only.

usage: pbm2png.py in.pbm out.png [scale]
"""
import struct
import sys
import zlib

LIGHT = bytes((0xC8, 0xD0, 0xC0))
DARK = bytes((0x1A, 0x1A, 0x1A))


def read_pbm(path):
    with open(path, "rb") as f:
        raw = f.read()
    pos, header = 0, []
    while len(header) < 3:
        while raw[pos:pos + 1].isspace():
            pos += 1
        if raw[pos:pos + 1] == b"#":
            pos = raw.index(b"\n", pos)
            continue
        start = pos
        while pos < len(raw) and not raw[pos:pos + 1].isspace():
            pos += 1
        if start == pos:
            sys.exit("%s: truncated header" % path)
        header.append(raw[start:pos])
    magic, width, height = header[0], int(header[1]), int(header[2])

    if magic == b"P1":
        body = b"".join(line.split(b"#")[0] for line in raw[pos:].split(b"\n"))
        bits = [c == 0x31 for c in body if c in b"01"]
    elif magic == b"P4":
        body = raw[pos + 1:]
        stride = (width + 7) // 8
        if len(body) < stride * height:
            sys.exit("%s: truncated" % path)
        bits = [bool(body[y * stride + x // 8] >> (7 - x % 8) & 1)
                for y in range(height) for x in range(width)]
    else:
        sys.exit("%s: not a P1 or P4 PBM" % path)
    if len(bits) < width * height:
        sys.exit("%s: truncated" % path)
    return width, height, bits


def chunk(kind, data):
    return (struct.pack(">I", len(data)) + kind + data
            + struct.pack(">I", zlib.crc32(kind + data)))


def write_png(path, width, height, bits, scale):
    rows = []
    for y in range(height):
        row = b"".join(bytes([bits[y * width + x]]) * scale for x in range(width))
        rows.append((b"\0" + row) * scale)
    ihdr = struct.pack(">IIBBBBB", width * scale, height * scale, 8, 3, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
                + chunk(b"PLTE", LIGHT + DARK)
                + chunk(b"IDAT", zlib.compress(b"".join(rows), 9))
                + chunk(b"IEND", b""))


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4):
        sys.exit(__doc__)
    write_png(sys.argv[2], *read_pbm(sys.argv[1]),
              int(sys.argv[3]) if len(sys.argv) == 4 else 4)
