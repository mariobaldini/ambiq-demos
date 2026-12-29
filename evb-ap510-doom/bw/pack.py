"""Package a BWDM v1 application for manual installation as /demos/doom.bin."""
import struct
import sys
import zlib
from pathlib import Path


def pack(code, wad, revision):
    if not 0 < len(code) <= 0x80000 - 256:
        raise ValueError("invalid code length")
    if not 28 <= len(wad) <= 0x380000:
        raise ValueError("invalid WAD length")
    if wad[:16] != struct.pack("<4sIII", b"DWAD", len(wad) - 16, zlib.crc32(wad[16:]), 0):
        raise ValueError("invalid prepared WAD")
    body = code.ljust(0x80000 - 256, b"\0")
    header = struct.pack("<4s5I32s196x", b"BWDM", 1, 0x25310001, len(code), len(wad),
                         zlib.crc32(body), revision.encode("ascii")[:31])
    return header + struct.pack("<I", zlib.crc32(header)) + body + wad


if __name__ == "__main__":
    base = Path(sys.argv[1])
    image = pack((base / "code.bin").read_bytes(), (base / "wad.bin").read_bytes(), sys.argv[2])
    (base / "doom.bin").write_bytes(image)
    print(f"BWDM v1: {len(image)} bytes, {sys.argv[2]}")
