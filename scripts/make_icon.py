#!/usr/bin/env python3
"""生成 1024x1024 的 App 图标（纯 Python，无第三方依赖）。

用法: python3 scripts/make_icon.py
输出: RdpMan/Support/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png
"""
import os
import struct
import zlib

W = H = 1024
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                   "RdpMan", "Support", "Assets.xcassets",
                   "AppIcon.appiconset", "AppIcon-1024.png")


def write_png(path, width, height, rgb_rows):
    raw = b"".join(b"\x00" + bytes(row) for row in rgb_rows)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


def in_rounded_rect(x, y, x0, y0, x1, y1, r):
    if x < x0 or x >= x1 or y < y0 or y >= y1:
        return False
    cx = min(max(x, x0 + r), x1 - r)
    cy = min(max(y, y0 + r), y1 - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def main():
    rows = []
    for y in range(H):
        row = bytearray()
        t = y / (H - 1)
        # 背景渐变（深蓝 -> 亮蓝）
        br = int(28 + 30 * t)
        bg = int(92 + 70 * t)
        bb = int(220 + 25 * t)
        for x in range(W):
            r, g, b = br, bg, bb
            # 屏幕外框（白色圆角矩形）与内屏（蓝）
            if in_rounded_rect(x, y, 192, 236, 832, 660, 56):
                r, g, b = 245, 248, 255
            if in_rounded_rect(x, y, 232, 276, 792, 620, 28):
                r, g, b = 20, 40, 110
            # 屏幕里的"连接"折线
            if in_rounded_rect(x, y, 292, 400, 380, 440, 12) or \
               in_rounded_rect(x, y, 380, 400, 422, 540, 14) or \
               in_rounded_rect(x, y, 422, 500, 520, 540, 12) or \
               in_rounded_rect(x, y, 520, 420, 620, 540, 14) or \
               in_rounded_rect(x, y, 620, 380, 724, 420, 12):
                r, g, b = 80, 220, 140
            # 显示器支架
            if in_rounded_rect(x, y, 452, 660, 572, 736, 20):
                r, g, b = 245, 248, 255
            if in_rounded_rect(x, y, 360, 736, 664, 792, 26):
                r, g, b = 245, 248, 255
            row += bytes((r, g, b))
        rows.append(row)
    write_png(OUT, W, H, rows)
    print("wrote", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
