"""Small original GIF fixtures; no image library or external media required."""
from pathlib import Path
import struct
import sys


def word(value):
    return struct.pack("<H", value)


def frame(pixels, width=1, height=1, left=0, top=0, delay=1,
          disposal=1, transparent=None, local=False, interlace=False):
    flags = (disposal << 2) | (transparent is not None)
    data = b"\x21\xf9\x04" + bytes([flags]) + word(delay)
    data += bytes([transparent or 0, 0])
    data += b"," + word(left) + word(top) + word(width) + word(height)
    data += bytes([(0x81 if local else 0) | (0x40 if interlace else 0)])
    if local:
        data += bytes([0, 0, 0, 0, 0, 255, 0, 255, 0, 255, 0, 0])
    # Clear before every pixel, keeping every LZW code at three bits.
    codes = [code for pixel in pixels for code in (4, pixel)] + [5]
    packed = sum(code << (3 * i) for i, code in enumerate(codes))
    raster = packed.to_bytes((len(codes) * 3 + 7) // 8, "little")
    data += b"\x02"
    for offset in range(0, len(raster), 255):
        block = raster[offset:offset + 255]
        data += bytes([len(block)]) + block
    return data + b"\x00"


def gif(frames, width=1, height=1, loop=False):
    data = b"GIF89a" + word(width) + word(height) + b"\x81\x00\x00"
    data += bytes([0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255])
    if loop:
        data += b"\x21\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00"
    return data + b"".join(frames) + b";"


root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
fixtures = {
    "repeat.gif": gif([frame([c], delay=i + 1) for i, c in enumerate([1, 1, 3])]),
    "return.GIF": gif([frame([c]) for c in [1, 3, 1, 2]], loop=True),
    "single.data": gif([frame([1], delay=0)]),
    "legacy.gif": gif([frame([1])]).replace(b"GIF89a", b"GIF87a", 1),
    "control-reset.gif": gif([
        frame([1], delay=4, transparent=0), frame([0])[8:],
    ]),
    "limit.gif": gif([frame([1]) for _ in range(256)], loop=True),
    "composition.gif": gif([
        frame([1] * 6, 3, 2),
        frame([2], left=1, disposal=3),
        frame([3], top=1, disposal=2),
        frame([0], left=1, top=1, transparent=0),
    ], 3, 2),
    "transparent.gif": gif([frame([0, 1], 2, 1, transparent=0)], 2, 1),
    "interlace.gif": gif([
        frame([1, 1, 3, 3, 2, 2, 1, 1], 2, 4, local=True, interlace=True)
    ], 2, 4),
    "bounds.gif": gif([frame([1], left=1)]),
    "large.gif": gif([], 8193, 1),
    "pixels.gif": gif([], 8192, 8192),
    "empty.gif": gif([]),
    "truncated.gif": gif([frame([1])])[:-1],
    "damaged.gif": gif([frame([1])])[:-5],
}
bad_palette = bytearray(gif([frame([3])]))
bad_palette[10] = 0x80  # Two-entry table, but the pixel requests entry three.
del bad_palette[19:25]
fixtures["palette.gif"] = bytes(bad_palette)
fixtures["no-palette.gif"] = b"GIF89a" + word(1) + word(1) + b"\x00\x00\x00" + frame([1]) + b";"
for name, data in fixtures.items():
    (root / name).write_bytes(data)
