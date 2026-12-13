#!/usr/bin/env python3
"""
生成 TYChat 图标（多尺寸 ICO，每个尺寸独立渲染）。

设计：
  - 圆角方形底，蓝色竖向渐变（#1a56db -> #4c8dff）
  - 白色对话气泡 + 左下尾巴
  - 气泡内三条消息线（深蓝）

尺寸策略：
  - 32px 及以上：完整版（三条线）
  - 24px 及以下：简化版（只保留气泡轮廓，避免线条糊成一片）
"""

import os
import struct

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SS = 4                      # 超采样倍数

C_TOP = (26, 86, 219)       # #1a56db
C_BOTTOM = (76, 141, 255)   # #4c8dff
C_LINE = (26, 86, 219)
C_WHITE = (255, 255, 255)


def make_base(W):
    grad = Image.new('RGBA', (W, W))
    gd = ImageDraw.Draw(grad)
    for y in range(W):
        t = y / (W - 1)
        r = int(C_TOP[0] + (C_BOTTOM[0] - C_TOP[0]) * t)
        g = int(C_TOP[1] + (C_BOTTOM[1] - C_TOP[1]) * t)
        b = int(C_TOP[2] + (C_BOTTOM[2] - C_TOP[2]) * t)
        gd.line([(0, y), (W, y)], fill=(r, g, b, 255))

    mask = Image.new('L', (W, W), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([0, 0, W - 1, W - 1], radius=int(W * 0.23), fill=255)

    out = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    out.paste(grad, (0, 0), mask)
    return out


def make_bubble(W, detailed=True):
    layer = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    bx0, by0 = int(W * 0.17), int(W * 0.22)
    bx1, by1 = int(W * 0.83), int(W * 0.63)
    radius = int(W * 0.105)

    d.rounded_rectangle([bx0, by0, bx1, by1], radius=radius, fill=C_WHITE + (255,))

    # 左下尾巴
    tail = [
        (int(W * 0.27), by1 - int(W * 0.02)),
        (int(W * 0.235), int(W * 0.745)),
        (int(W * 0.44), by1 - int(W * 0.02)),
    ]
    d.polygon(tail, fill=C_WHITE + (255,))

    if not detailed:
        return layer

    # 三条消息线
    line_h = int(W * 0.042)
    rows = [
        (0.26, 0.72),
        (0.26, 0.62),
        (0.26, 0.53),
    ]
    for i, (x0f, x1f) in enumerate(rows):
        y = int(W * (0.33 + i * 0.095))
        d.rounded_rectangle(
            [int(W * x0f), y, int(W * x1f), y + line_h],
            radius=line_h // 2,
            fill=C_LINE + (255,),
        )

    return layer


def render(size):
    """按目标尺寸渲染，小尺寸用简化版"""
    W = size * SS
    detailed = size >= 32

    img = make_base(W)
    img.alpha_composite(make_bubble(W, detailed))
    return img.resize((size, size), Image.LANCZOS)


def build_ico(pngs):
    """pngs: [(size, bytes)] -> ICO 字节流（Vista+ 的 PNG 压缩格式）"""
    count = len(pngs)
    header = struct.pack('<HHH', 0, 1, count)

    entries = b''
    data = b''
    offset = 6 + 16 * count

    for size, png in pngs:
        # 256 及以上在 ICO 里用 0 表示
        dim = 0 if size >= 256 else size
        entries += struct.pack(
            '<BBBBHHII',
            dim, dim, 0, 0, 1, 32,
            len(png),
            offset + len(data),
        )
        data += png

    return header + entries + data


def main():
    sizes = [16, 24, 32, 48, 64, 128, 256]

    preview_dir = os.path.join(ROOT, 'build', 'tmp')
    os.makedirs(preview_dir, exist_ok=True)

    pngs = []
    for s in sizes:
        img = render(s)
        path = os.path.join(preview_dir, f'icon-{s}.png')
        img.save(path)
        with open(path, 'rb') as f:
            pngs.append((s, f.read()))

    # 大图预览
    render(512).save(os.path.join(preview_dir, 'icon-preview.png'))

    ico_bytes = build_ico(pngs)

    targets = [
        os.path.join(ROOT, 'installer', 'csharp', 'app.ico'),
        os.path.join(ROOT, 'client', 'resources', 'app.ico'),
    ]
    for path in targets:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'wb') as f:
            f.write(ico_bytes)
        print(f'  {path}  ({len(ico_bytes)} 字节, {len(sizes)} 个尺寸)')


if __name__ == '__main__':
    main()
