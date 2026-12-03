#!/usr/bin/env python3
"""Read a PNG produced by psdlite and report its pixels.

Only filter type 0 (None) is supported, which is what psdlite writes.

    python tools/dump_png.py out.png [--pixel X,Y]
"""

import argparse
import hashlib
import struct
import sys
import zlib

sys.stdout.reconfigure(encoding="utf-8")


def read_png(path):
    with open(path, "rb") as fp:
        data = fp.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG file")
    pos = 8
    width = height = None
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        kind = data[pos + 4 : pos + 8]
        body = data[pos + 8 : pos + 8 + length]
        crc = struct.unpack(">I", data[pos + 8 + length : pos + 12 + length])[0]
        if zlib.crc32(kind + body) & 0xFFFFFFFF != crc:
            raise ValueError("bad CRC in chunk %r" % kind)
        if kind == b"IHDR":
            width, height, depth, color_type, comp, filt, interlace = struct.unpack(
                ">IIBBBBB", body
            )
            if depth != 8 or color_type != 6 or comp or filt or interlace:
                raise ValueError("unsupported IHDR: %r" % (body,))
        elif kind == b"IDAT":
            idat.extend(body)
        elif kind == b"IEND":
            break
        pos += 12 + length
    raw = zlib.decompress(bytes(idat))
    stride = width * 4
    if len(raw) != (stride + 1) * height:
        raise ValueError("unexpected raw size")
    pixels = bytearray()
    for y in range(height):
        base = y * (stride + 1)
        if raw[base] != 0:
            raise ValueError("unsupported filter %d" % raw[base])
        pixels.extend(raw[base + 1 : base + 1 + stride])
    return width, height, bytes(pixels)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("path")
    parser.add_argument("--pixel", action="append", default=[])
    parser.add_argument("--hash", action="store_true")
    args = parser.parse_args()
    width, height, pixels = read_png(args.path)
    print("width=%d" % width)
    print("height=%d" % height)
    if args.hash:
        print("sha256=%s" % hashlib.sha256(pixels).hexdigest())
    for spec in args.pixel:
        x, y = (int(v) for v in spec.split(","))
        off = (y * width + x) * 4
        print("pixel(%d,%d)=%s" % (x, y, pixels[off : off + 4].hex()))


if __name__ == "__main__":
    main()
