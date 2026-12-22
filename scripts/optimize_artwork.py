"""Lossless compression of release artwork before code signing."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile


def verify_pixels(pairs):
    verifier = Path(__file__).with_name("verify_market_icons.swift")
    subprocess.run(["swift", verifier, "--pixels", *(p for pair in pairs for p in pair)], check=True)


def compress_pngs(files, folder):
    """Keep the original if pngcrush cannot reduce it."""
    folder.mkdir(parents=True)
    subprocess.run(["xcrun", "pngcrush", "-q", "-d", folder, *files], check=True, stdout=subprocess.DEVNULL)
    for file in files:
        candidate = folder / file.name
        if not candidate.exists() or candidate.stat().st_size >= file.stat().st_size:
            shutil.copy2(file, candidate)


def compress_icns(icon):
    # iconutil re-encodes PNGs. Compress its output while keeping every slot,
    # including identical PNGs used by different scale factors.
    data = icon.read_bytes()
    if data[:8] != struct.pack(">4sI", b"icns", len(data)):
        raise ValueError(f"Invalid ICNS header in {icon}")
    with tempfile.TemporaryDirectory(dir=icon.parent) as temp:
        root = Path(temp)
        pngs = {}
        chunks = []
        offset = 8
        while offset < len(data):
            kind, size = struct.unpack_from(">4sI", data, offset)
            if size < 8 or offset + size > len(data):
                raise ValueError(f"Invalid ICNS chunk in {icon}")
            if kind == b"TOC ":
                # An indexed file would need its table of chunk sizes rebuilt.
                return
            payload = data[offset + 8:offset + size]
            if payload.startswith(b"\x89PNG\r\n\x1a\n") and payload not in pngs:
                file = root / f"{len(pngs)}.png"
                file.write_bytes(payload)
                pngs[payload] = file
            chunks.append((kind, payload))
            offset += size
        if not pngs:
            return
        compress_pngs(pngs.values(), root / "compressed")
        optimized = {raw: (root / "compressed" / file.name).read_bytes() for raw, file in pngs.items()}
        body = bytearray()
        for kind, payload in chunks:
            payload = optimized.get(payload, payload)
            body.extend(struct.pack(">4sI", kind, len(payload) + 8))
            body.extend(payload)
        if len(body) + 8 < len(data):
            candidate = root / icon.name
            candidate.write_bytes(struct.pack(">4sI", b"icns", len(body) + 8) + body)
            verify_pixels([(icon, candidate)])
            candidate.replace(icon)
