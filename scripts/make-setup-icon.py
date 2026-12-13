#!/usr/bin/env python3
"""
生成安装器图标，风格对齐参考图：
  实心深灰盒子（顶部中间有 V 形缺口）+ 亮蓝向下箭头 + 右上浅灰小方块

颜色取自参考图标采样：
  盒子  #4e4e4e
  箭头  #20a0e0
  方块  #d8d8d8
"""

import argparse
import io
import os
import struct

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SS = 8                      # 超采样倍数（32 * 8 = 256 画布）

C_BOX = (78, 78, 78)        # #4e4e4e
C_ARROW = (32, 160, 224)    # #20a0e0  安装：蓝
C_ARROW_UNINSTALL = (236, 60, 58)   # #ec3c3a  卸载：红
C_DECO = (216, 216, 216)    # #d8d8d8


def draw_icon(uninstall=False):
    W = 32 * SS
    img = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def s(v):
        return v * SS

    # ---- 盒子：顶部中间 V 形缺口，箭头从这里插进去 ----
    box = [
        (s(2.5), s(20)),
        (s(12), s(20)),
        (s(16), s(24.5)),
        (s(20), s(20)),
        (s(29.5), s(20)),
        (s(29.5), s(30)),
        (s(2.5), s(30)),
    ]
    d.polygon(box, fill=C_BOX + (255,), outline=C_DECO + (255,), width=max(1, int(s(0.8))))

    # ---- 箭头：竖线 + 两条斜线组成箭头头部 ----
    lw = int(s(1.15))
    arrow = (C_ARROW_UNINSTALL if uninstall else C_ARROW) + (255,)

    if uninstall:
        # 卸载：箭头朝上，从盒子里伸出去
        d.line([(s(16), s(22)), (s(16), s(2))], fill=arrow, width=lw)
        d.line([(s(16), s(2)), (s(12.2), s(6.2))], fill=arrow, width=lw)
        d.line([(s(16), s(2)), (s(19.8), s(6.2))], fill=arrow, width=lw)
        tips = [(16, 2), (12.2, 6.2), (19.8, 6.2)]
    else:
        # 安装：箭头朝下，插进缺口
        d.line([(s(16), s(2)), (s(16), s(22))], fill=arrow, width=lw)
        d.line([(s(16), s(22)), (s(12.2), s(17.8))], fill=arrow, width=lw)
        d.line([(s(16), s(22)), (s(19.8), s(17.8))], fill=arrow, width=lw)
        tips = [(16, 22), (12.2, 17.8), (19.8, 17.8)]

    # 箭头尖角补圆
    r = lw / 2.0
    for cx, cy in tips:
        d.ellipse([s(cx) - r, s(cy) - r, s(cx) + r, s(cy) + r], fill=arrow)

    # ---- 右上小方块 ----
    d.rectangle([s(23.5), s(21), s(27), s(23)], fill=C_DECO + (255,))

    return img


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
    parser = argparse.ArgumentParser()
    parser.add_argument('--uninstall', action='store_true', help='生成红色卸载图标')
    args = parser.parse_args()

    uninstall = args.uninstall
    master = draw_icon(uninstall)   # 256x256

    preview_dir = os.path.join(ROOT, 'build', 'tmp')
    os.makedirs(preview_dir, exist_ok=True)
    tag = 'uninstall' if uninstall else 'install'
    master.resize((256, 256), Image.LANCZOS).save(
        os.path.join(preview_dir, f'setup-icon-{tag}-preview.png'))

    sizes = [16, 24, 32, 48, 64, 128, 256]
    pngs = []
    for s in sizes:
        im = master.resize((s, s), Image.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format='PNG')
        pngs.append((s, buf.getvalue()))
        im.save(os.path.join(preview_dir, f'setup-icon-{tag}-{s}.png'))

    ico = build_ico(pngs)
    ico_name = 'setup-uninstall.ico' if uninstall else 'setup.ico'
    out = os.path.join(ROOT, 'installer', 'csharp', ico_name)
    with open(out, 'wb') as f:
        f.write(ico)

    print(f'  {out}  ({len(ico)} 字节, {len(sizes)} 个尺寸)')


if __name__ == '__main__':
    main()
