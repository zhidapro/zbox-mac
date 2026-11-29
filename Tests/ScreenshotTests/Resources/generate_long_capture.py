#!/usr/bin/env python3
"""Generate deterministic scroll fixtures without external assets."""
import argparse
from pathlib import Path
from random import Random
import struct
import zlib


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))


def write_png(path, width, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    height = len(rows)
    payload = b"\x89PNG\r\n\x1a\n"
    payload += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0))
    payload += chunk(b"IDAT", zlib.compress(b"".join(b"\0" + row for row in rows), level=9))
    path.write_bytes(payload + chunk(b"IEND", b""))


def page(width, height, interval, seed, lines):
    rows = [bytearray([250]) * width for _ in range(height)]

    def rect(x, y, w, h, gray):
        x = min(x, width)
        w = min(w, width - x)
        for row in rows[y:y + h]:
            row[x:x + w] = bytes([gray]) * w

    random = Random(seed)
    for top in range(0, height, interval):
        rect(20, top + 5, width - 40, 1, 200)
        for line in lines:
            x = 38 + (line % 3) * 12
            y = top + line
            gray = random.choice([48, 78, 105, 130])
            for _ in range(random.randrange(13, 35)):
                length = random.randrange(6, 27)
                rect(x, y + random.randrange(3), length, random.randrange(3, 9), gray)
                x += length + random.randrange(4, 10)
    return rows


def generate(output):
    releases = output / "long-capture-releases"
    rows = page(1000, 2200, 455, 81, (26, 58, 92, 119, 146, 191, 219, 255, 284, 325, 352, 377, 410, 436))
    for prefix, offset in [("", 0), ("second-", 143)]:
        write_png(releases / f"{prefix}before.png", 1000, rows[offset:offset + 1100])
        write_png(releases / f"{prefix}after.png", 1000, rows[offset + 65:offset + 1165])

    rows = page(2443, 2300, 920, 98, (30, 90, 179, 201, 229, 267, 304, 397, 465, 490, 570, 735, 840, 885))
    write_png(releases / "retina-stationary.png", 2443, rows)

    rows = page(1000, 2633, 455, 121, (10, 47, 78, 109, 147, 183, 212, 260, 301, 344, 378, 405, 440))
    write_png(releases / "retina-fast-before.png", 1000, rows[:1400])
    write_png(releases / "retina-fast-after.png", 1000, rows[1233:])

    rows = page(800, 815, 191, 41, (26, 53, 98, 130))
    header = [bytearray([232]) * 800 for _ in range(42)]
    for row in header[12:21]:
        for x in [50, 119, 181, 256]:
            row[x:x + 38] = bytes([69]) * 38
    for name, offset in [("before", 0), ("after", 146)]:
        write_png(output / "long-capture-footer" / f"{name}.png", 800, header + rows[offset + 42:offset + 650])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    generate(parser.parse_args().output)
