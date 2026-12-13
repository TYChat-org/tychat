#!/usr/bin/env python3
"""
把 Inno 安装图标转成暗色版。

原图（亮色版）：
  - 盒子描边：深灰 #2b2d31
  - 箭头：深蓝 #1a56db
  - 装饰小方块：中灰

暗色版（用于深色任务栏 / 深色资源管理器）：
  - 盒子描边：浅灰 #d0d4da
  - 箭头：亮蓝 #4c8dff
  - 装饰小方块：中浅灰 #9aa0a8

思路：按像素归类——偏蓝的走蓝色映射，其余按亮度反相并压到浅灰区间，
      保留原图的抗锯齿边缘（用 alpha 加权）。
"""

import io
import os
import struct

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'build', 'tmp', 'inno-icon-0.png')
OUT_ICO = os.path.join(ROOT, 'installer', 'csharp', 'setup-dark.ico')
PREVIEW = os.path.join(ROOT, 'build', 'tmp', 'inno7-dark-256.png')

# 暗色配色
C_LINE = (154, 160, 168)     # #9aa0a8
C_ARROW = (76, 141, 255)     # #4c8dff
C_DECO = (107, 114, 128)     # #6b7280


def classify(r, g, b):
    """判断像素属于哪一类：0=线条灰，1=蓝色箭头，2=装饰方块"""
    if b > r + 25 and b > g + 15:
        return 1
    # 装饰小方块：原图里是中等灰，和描边的深灰区分
    lum = (r + g + b) / 3.0
    if 60 < lum < 140:
        return 2
    return 0


def remap(img):
    w, h = img.size
    out = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    src = img.load()
    dst = out.load()

    for y in range(h):
        for x in range(w):
            r, g, b, a = src[x, y]
            if a == 0:
                continue

            kind = classify(r, g, b)
            lum = (r + g + b) / 3.0

            # 盒子内部原本是白色填充，暗色版应保持透明，只留描边
            if kind == 0 and lum > 215:
                continue

            if kind == 1:
                # 蓝色：保留原亮度比例，映射到亮蓝
                t = min(1.0, max(0.35, lum / 160.0))
                col = tuple(int(c * t + 255 * (1 - t) * 0.15) for c in C_ARROW)
                dst[x, y] = (col[0], col[1], col[2], a)
            elif kind == 2:
                dst[x, y] = (C_DECO[0], C_DECO[1], C_DECO[2], a)
            else:
                # 灰阶：按反相后压到 [0.72, 1.0] 区间，避免纯白刺眼
                inv = 1.0 - min(1.0, lum / 255.0)
                k = 0.62 + 0.38 * inv
                col = tuple(int(c * k) for c in C_LINE)
                dst[x, y] = (col[0], col[1], col[2], a)

    return out


def build_ico(pngs):
    count = len(pngs)
    header = struct.pack('<HHH', 0, 1, count)
    entries = b''
    data = b''
    offset = 6 + 16 * count
    for size, png in pngs:
        dim = 0 if size >= 256 else size
        entries += struct.pack('<BBBBHHII', dim, dim, 0, 0, 1, 32, len(png), offset + len(data))
        data += png
    return header + entries + data


def main():
    if not os.path.exists(SRC):
        raise SystemExit(f'找不到源图: {SRC}（先运行提取步骤）')

    base = Image.open(SRC).convert('RGBA')
    dark32 = remap(base)

    # 放大到 256 做更平滑的多尺寸（先 8 倍超采样再降采样）
    big = dark32.resize((256, 256), Image.LANCZOS)
    big.save(PREVIEW)

    sizes = [16, 24, 32, 48, 64, 128, 256]
    pngs = []
    for s in sizes:
        im = big.resize((s, s), Image.LANCZOS) if s > 32 else dark32.resize((s, s), Image.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format='PNG')
        pngs.append((s, buf.getvalue()))
        im.save(os.path.join(ROOT, 'build', 'tmp', f'inno7-dark-{s}.png'))

    ico = build_ico(pngs)
    with open(OUT_ICO, 'wb') as f:
        f.write(ico)

    print(f'  {OUT_ICO}  ({len(ico)} 字节, {len(sizes)} 个尺寸)')
    print(f'  预览 {PREVIEW}')


if __name__ == '__main__':
    main()
