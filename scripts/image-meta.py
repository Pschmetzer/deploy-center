#!/usr/bin/env python3
"""The text an image carries besides its pixels, one item per line (for scripts/check-public.sh).

    python3 -I scripts/image-meta.py <image>

PNG text and EXIF chunks, JPEG APP1 (EXIF, XMP) and comment segments, WebP EXIF and XMP chunks, GIF comments.
A line "EXIF GPS position" says the picture knows where it was taken. Standard library only.
"""
import re
import struct
import sys
import zlib


def blocks(data):
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        i = 8
        while i + 8 <= len(data):
            n, kind = struct.unpack(">I4s", data[i:i + 8])
            body = data[i + 8:i + 8 + n]
            i += 12 + n
            if kind == b"zTXt":
                key, _, packed = body.partition(b"\0")
                body = key + b" " + inflate(packed[1:])
            elif kind == b"iTXt":
                key, _, rest = body.partition(b"\0")
                parts = rest[2:].split(b"\0", 2)
                if len(parts) == 3:
                    body = key + b" " + (inflate(parts[2]) if rest[:1] == b"\x01" else parts[2])
            if kind in (b"tEXt", b"zTXt", b"iTXt", b"eXIf"):
                yield body
    elif data.startswith(b"\xff\xd8"):
        i = 2
        while i + 4 <= len(data) and data[i] == 0xFF and data[i + 1] != 0xDA:
            n = struct.unpack(">H", data[i + 2:i + 4])[0]
            if data[i + 1] in (0xE1, 0xED, 0xFE):
                yield data[i + 4:i + 2 + n]
            i += 2 + n
    elif data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        i = 12
        while i + 8 <= len(data):
            kind, n = struct.unpack("<4sI", data[i:i + 8])
            if kind in (b"EXIF", b"XMP "):
                yield data[i + 8:i + 8 + n]
            i += 8 + n + (n & 1)
    elif data[:3] == b"GIF":
        for m in re.finditer(rb"\x21\xfe(.)", data, re.S):
            yield data[m.end():m.end() + m.group(1)[0]]


def inflate(b):
    try:
        return zlib.decompressobj().decompress(b, 1 << 20)
    except zlib.error:
        return b""


def has_gps(block):
    tiff = block[6:] if block.startswith(b"Exif\0\0") else block
    order = {b"II": "<", b"MM": ">"}.get(tiff[:2])
    if not order or len(tiff) < 8:
        return False
    at = struct.unpack(order + "I", tiff[4:8])[0]
    if at + 2 > len(tiff):
        return False
    for k in range(struct.unpack(order + "H", tiff[at:at + 2])[0]):
        entry = tiff[at + 2 + 12 * k:at + 14 + 12 * k]
        if len(entry) == 12 and struct.unpack(order + "H", entry[:2])[0] == 0x8825:
            return True
    return False


with open(sys.argv[1], "rb") as f:
    for block in blocks(f.read()):
        if has_gps(block):
            print("EXIF GPS position")
        for run in re.findall(rb"[\x20-\x7e\x80-\xff]{4,}", block):
            print(run.decode("utf-8", "replace"))
