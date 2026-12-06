#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""hide-window 应用图标生成器。

纯代码绘制（Pillow + numpy），零外部素材。所有几何都在 1024 设计坐标里表达，
内部按 SS 倍超采样（4096）渲染后按目标尺寸 LANCZOS 降采样，因此边界天然抗锯齿。

用法：
    python3 Tools/IconGen/main.py --mode compare           # 三方向对比图（自评用）
    python3 Tools/IconGen/main.py --mode look --concepts final   # 文本化自查
    python3 Tools/IconGen/main.py --mode all --outdir Resources  # 全部交付产物

设计语义（两层）：
    1. 窗口：冰蓝面板 + 标题栏分隔 + 三枚交通灯 + 两行内容
    2. 屏幕边缘 / 收纳：贴右缘的一条青薄荷细条，窗口右侧被它切掉（正被推入）
方向感来自构图：主体左重右轻、窗口向右被「吞」，收纳条贴边且比窗口更长。
"""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

# --------------------------------------------------------------------------- 常量
BASE = 1024          # 设计画布
SS = 4               # 超采样倍数
S = BASE * SS

SQUIRCLE_INSET = 100  # 主体 824x824 居中
SQ_N = 5.0            # 超椭圆指数（Big Sur 连续曲率近似）
MIN_STROKE = 14       # 1024 下的最小设计线宽

# 背景：深海军蓝 → 靛蓝紫
NAVY = (0x14, 0x16, 0x2B)
NAVY_MID = (0x23, 0x24, 0x55)
INDIGO = (0x4B, 0x3F, 0xA7)

# 前景：冰蓝窗口面板
PANEL_TOP = (0xFA, 0xFC, 0xFF)
PANEL_BOT = (0xD4, 0xDE, 0xF6)
PANEL_SEAM = (0x14, 0x1A, 0x33)
PANEL_DOT = (0x92, 0xA6, 0xCC)
PANEL_TEXT = (0xB4, 0xC4, 0xE4)

# 强调：青薄荷
MINT_LIGHT = (0x8E, 0xF6, 0xDB)
MINT = (0x5E, 0xE2, 0xC0)
MINT_DEEP = (0x24, 0xB0, 0x90)

CONTACT = (0x12, 0x14, 0x2E)   # 收纳条压住窗口时的接触暗部

CONCEPT_META = {
    "a": ("A · 右缘收纳条", "窗口被推到右缘，右侧被一条薄荷色收纳条切掉"),
    "b": ("B · 贴边收纳带", "薄荷色屏幕边缘带占满右侧，窗口被吞掉右半截"),
    "c": ("C · 底缘压条", "窗口向下压进屏幕底边的薄荷色细条"),
    "final": ("A 精修 · 收纳条 + 滑入", "收纳条贴右缘更长、窗口带标题栏与内容，接触处有暗部"),
}


# --------------------------------------------------------------------------- 基础工具
def px(v: float) -> int:
    return int(round(v * SS))


def _grad_rgb(w: int, h: int, stops, p0=(0.0, 0.0), p1=(1.0, 1.0)) -> Image.Image:
    """多段线性渐变（sRGB 内插）。"""
    xs = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    dx, dy = p1[0] - p0[0], p1[1] - p0[1]
    denom = dx * dx + dy * dy
    t = np.clip(((xs - p0[0]) * dx + (ys - p0[1]) * dy) / max(denom, 1e-9), 0.0, 1.0)
    pos = np.array([s[0] for s in stops], dtype=np.float32)
    cols = np.array([s[1] for s in stops], dtype=np.float32)
    out = np.empty((h, w, 3), dtype=np.float32)
    for c in range(3):
        out[..., c] = np.interp(t, pos, cols[:, c])
    return Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8), "RGB")


def _vgrad(w: int, h: int, c0, c1) -> Image.Image:
    return _grad_rgb(w, h, [(0.0, tuple(map(float, c0))), (1.0, tuple(map(float, c1)))],
                     (0.5, 0.0), (0.5, 1.0))


def _radial_rgba(size: int, center, radius: float, color, max_alpha: float,
                 power: float = 2.0) -> Image.Image:
    xs = np.linspace(0.0, 1.0, size, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    d = np.sqrt((xs - center[0]) ** 2 + (ys - center[1]) ** 2) / max(radius, 1e-6)
    fall = np.clip(1.0 - d, 0.0, 1.0) ** power
    alpha = fall * fall * (3.0 - 2.0 * fall) * max_alpha * 255.0
    out = np.empty((size, size, 4), dtype=np.float32)
    out[..., 0], out[..., 1], out[..., 2] = color
    out[..., 3] = alpha
    return Image.fromarray(np.clip(out + 0.5, 0, 255).astype(np.uint8), "RGBA")


def squircle_polygon(box, n: float = SQ_N, steps: int = 2600):
    """超椭圆 |x/a|^n + |y/b|^n = 1 的顶点（渲染像素坐标）。"""
    x0, y0, x1, y1 = box
    cx, cy = (x0 + x1) / 2.0, (y0 + y1) / 2.0
    a, b = (x1 - x0) / 2.0, (y1 - y0) / 2.0
    e = 2.0 / n
    pts = []
    for i in range(steps):
        t = 2.0 * math.pi * i / steps
        ct, st = math.cos(t), math.sin(t)
        pts.append((cx + a * math.copysign(abs(ct) ** e, ct),
                    cy + b * math.copysign(abs(st) ** e, st)))
    return pts


def squircle_mask(box, size: int = S, n: float = SQ_N) -> Image.Image:
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).polygon(squircle_polygon(box, n), fill=255)
    return m


def rr_mask(w: int, h: int, radii) -> Image.Image:
    """圆角矩形蒙版；radii 为单值或 (左上, 右上, 右下, 左下)。"""
    if not isinstance(radii, (tuple, list)):
        radii = (radii,) * 4
    lim = max(0.0, (min(w, h) - 1) / 2.0)
    tl, tr, br, bl = (int(max(0, min(lim, r))) for r in radii)
    m = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(m)
    d.rectangle([tl, 0, w - 1 - tr, h - 1], fill=255)
    d.rectangle([0, tl, w - 1, h - 1 - bl], fill=255)
    if tl:
        d.pieslice([0, 0, 2 * tl - 1, 2 * tl - 1], 180, 270, fill=255)
    if tr:
        d.pieslice([w - 2 * tr, 0, w - 1, 2 * tr - 1], 270, 360, fill=255)
    if br:
        d.pieslice([w - 2 * br, h - 2 * br, w - 1, h - 1], 0, 90, fill=255)
    if bl:
        d.pieslice([0, h - 2 * bl, 2 * bl - 1, h - 1], 90, 180, fill=255)
    return m


def _radii_px(radius) -> tuple:
    if isinstance(radius, (tuple, list)):
        return tuple(px(r) for r in radius)
    return px(radius)


def round_rect_layer(box, radius, color, alpha=1.0):
    """单色圆角矩形 overlay → (overlay, 左上坐标)。"""
    x0, y0, x1, y1 = (px(v) for v in box)
    w, h = max(x1 - x0, 1), max(y1 - y0, 1)
    ov = Image.new("RGBA", (w, h), color + (0,))
    ov.putalpha(rr_mask(w, h, _radii_px(radius)).point(lambda v: int(round(v * alpha))))
    return ov, (x0, y0)


def paste_round_gradient(layer, box, radius, top, bottom, alpha=1.0):
    x0, y0, x1, y1 = (px(v) for v in box)
    w, h = max(x1 - x0, 1), max(y1 - y0, 1)
    mask = rr_mask(w, h, _radii_px(radius))
    if alpha < 1.0:
        mask = mask.point(lambda v: int(round(v * alpha)))
    layer.paste(_vgrad(w, h, top, bottom), (x0, y0), mask)


def dither(img: Image.Image, amount: float = 0.55, seed: int = 20261206) -> Image.Image:
    """极轻抖动噪声，消除大面积渐变的色带。"""
    arr = np.asarray(img).astype(np.float32)
    rng = np.random.default_rng(seed)
    noise = rng.uniform(-amount, amount, size=arr.shape[:2]).astype(np.float32)
    visible = arr[..., 3] > 0
    rgb = np.clip(arr[..., :3] + noise[..., None], 0, 255)
    rgb[~visible] = 0            # 完全透明处保持 RGB=0，避免导出毛边
    arr[..., :3] = rgb
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), img.mode)


# --------------------------------------------------------------------------- 背景
def _subject_mask() -> Image.Image:
    return squircle_mask((px(SQUIRCLE_INSET), px(SQUIRCLE_INSET),
                          px(BASE - SQUIRCLE_INSET), px(BASE - SQUIRCLE_INSET)))


def paint_background() -> Image.Image:
    """squircle 内：对角渐变 + 左上柔光 + 右下提亮 + 顶部柔和高光。无外部投影。"""
    small = _grad_rgb(320, 320,
                      [(0.00, NAVY), (0.44, NAVY_MID), (0.84, INDIGO), (1.00, INDIGO)],
                      (0.04, 0.00), (0.96, 1.00))
    bg = small.resize((S, S), Image.BICUBIC).convert("RGBA")
    bg.alpha_composite(_radial_rgba(320, (0.28, 0.08), 0.98, (0xB9, 0xC8, 0xFF), 0.12, 1.7)
                       .resize((S, S), Image.BICUBIC))
    bg.alpha_composite(_radial_rgba(320, (0.88, 1.04), 0.78, (0x8B, 0x7A, 0xFF), 0.20, 2.2)
                       .resize((S, S), Image.BICUBIC))

    mask = _subject_mask()
    inner = squircle_mask((px(SQUIRCLE_INSET + 18), px(SQUIRCLE_INSET + 18),
                           px(BASE - SQUIRCLE_INSET - 18), px(BASE - SQUIRCLE_INSET - 18)))
    ring = Image.fromarray(np.clip(np.asarray(mask, dtype=np.int16)
                                   - np.asarray(inner, dtype=np.int16), 0, 255).astype(np.uint8),
                           "L").filter(ImageFilter.GaussianBlur(px(8)))
    y = np.arange(S, dtype=np.float32)[:, None] / S
    fade = np.clip(1.0 - (y - 0.015) / 0.42, 0.0, 1.0) ** 1.5
    hi = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    hi.putalpha(Image.fromarray(np.clip(np.asarray(ring, dtype=np.float32) * fade * 0.5,
                                       0, 255).astype(np.uint8), "L"))
    bg.alpha_composite(hi)

    bg.putalpha(Image.composite(Image.new("L", (S, S), 255), Image.new("L", (S, S), 0), mask))
    # 完全透明的像素把 RGB 也归零：导出后不会被某些工具当成“有颜色的毛边”
    arr = np.asarray(bg).copy()
    transparent = arr[..., 3] == 0
    arr[transparent, :3] = 0
    return Image.fromarray(arr, "RGBA")


# --------------------------------------------------------------------------- 前景零件
def draw_window_panel(layer, box, radius=46, seam=True, dots=True, lines=True,
                      top=PANEL_TOP, bottom=PANEL_BOT):
    """冰蓝窗口面板：竖向渐变 + 标题栏分隔 + 三枚交通灯 + 两行内容。"""
    x0, y0, x1, y1 = box
    paste_round_gradient(layer, box, radius, top, bottom)
    rad = radius if isinstance(radius, (int, float)) else radius[0]

    if seam:
        inset = rad * 0.95 + 12
        sy = y0 + 86
        ov, xy = round_rect_layer((x0 + inset, sy, x1 - inset, sy + MIN_STROKE),
                                  MIN_STROKE / 2, PANEL_SEAM, alpha=0.16)
        layer.alpha_composite(ov, xy)

    if dots:
        r, cy = 12.0, y0 + 44
        for i in range(3):
            cx = x0 + 42 + i * 42
            ov, xy = round_rect_layer((cx - r, cy - r, cx + r, cy + r), r, PANEL_DOT, alpha=0.92)
            layer.alpha_composite(ov, xy)

    if lines:
        # 两行「内容」：20px 高的胶囊，读作窗口里的文字块
        bar_h = 20.0
        for (lx0, lx1, ly) in ((x0 + 46, x0 + 430, y0 + 176), (x0 + 46, x0 + 296, y0 + 232)):
            ov, xy = round_rect_layer((lx0, ly, lx1, ly + bar_h), bar_h / 2,
                                      PANEL_TEXT, alpha=0.95)
            layer.alpha_composite(ov, xy)


def paste_mint_bar(layer, box, radius, sheen=True):
    """青薄荷「屏幕边缘 / 收纳条」：对角渐变 + 极薄亮带。"""
    x0, y0, x1, y1 = (px(v) for v in box)
    w, h = max(x1 - x0, 1), max(y1 - y0, 1)
    g = _grad_rgb(w, h,
                  [(0.0, (0x79, 0xF0, 0xD4)), (0.42, MINT), (1.0, (0x1E, 0x9C, 0x82))],
                  (0.12, 0.0), (0.88, 1.0))
    mask = rr_mask(w, h, _radii_px(radius))
    layer.paste(g, (x0, y0), mask)

    if sheen:
        a = np.asarray(mask, dtype=np.float32) / 255.0
        xs = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
        band = np.clip(1.0 - np.abs(xs - 0.44) / 0.34, 0.0, 1.0) ** 2.0
        arr = np.zeros((h, w, 4), dtype=np.uint8)
        arr[..., :3] = 255
        arr[..., 3] = np.clip(a * band * 30, 0, 255).astype(np.uint8)
        layer.alpha_composite(Image.fromarray(arr, "RGBA"), (x0, y0))


def paste_contact_shade(layer, box, radius, side="left", spread=34, alpha=0.20):
    """收纳条压住窗口的一侧：极柔的接触暗部（只做一层，不做内阴影堆叠）。"""
    x0, y0, x1, y1 = (px(v) for v in box)
    w, h = max(x1 - x0, 1), max(y1 - y0, 1)
    mask = rr_mask(w, h, _radii_px(radius))
    pad = px(spread)
    big = Image.new("L", (w + pad, h), 0)
    big.paste(mask, (pad if side == "left" else 0, 0))
    big = big.filter(ImageFilter.GaussianBlur(pad / 2.2))
    arr = np.zeros((h, w + pad, 4), dtype=np.uint8)
    arr[..., 0], arr[..., 1], arr[..., 2] = CONTACT
    arr[..., 3] = np.clip(np.asarray(big, dtype=np.float32) * alpha, 0, 255).astype(np.uint8)
    layer.alpha_composite(Image.fromarray(arr, "RGBA"), (x0 - (pad if side == "left" else 0), y0))


# --------------------------------------------------------------------------- 方案
def concept_a() -> Image.Image:
    """A · 右缘收纳条：窗口被推到右缘，右侧被一条薄荷色收纳条切掉。"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_window_panel(layer, (168, 316, 796, 656), radius=46)
    paste_mint_bar(layer, (744, 232, 868, 744), radius=62)
    return layer


def concept_b() -> Image.Image:
    """B · 贴边收纳带：薄荷色边缘带占满右侧（贴到 squircle 边），窗口被吞掉右半截。"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_window_panel(layer, (146, 320, 860, 652), radius=46)
    paste_mint_bar(layer, (704, 20, 1060, 1004), radius=0)
    ov, xy = round_rect_layer((704, 20, 722, 1004), 0, MINT_LIGHT, alpha=0.5)
    layer.alpha_composite(ov, xy)
    return layer


def concept_c() -> Image.Image:
    """C · 底缘压条：窗口向下压进屏幕底边的薄荷色细条。"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_window_panel(layer, (228, 250, 798, 776), radius=46)
    paste_mint_bar(layer, (152, 700, 872, 790), radius=45)
    return layer


def concept_final() -> Image.Image:
    """A 精修版：收纳条贴到右缘（比窗口更长），窗口带完整 chrome，接触处有暗部。"""
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # 窗口：右侧（含圆角）被收纳条吃掉，看起来正被推入边缘
    draw_window_panel(layer, (160, 316, 790, 660), radius=46, seam=True, dots=True, lines=True)

    # 收纳条：贴右缘的细条，比窗口上下各长出 84px，读作「屏幕边缘」
    paste_contact_shade(layer, (736, 232, 872, 744), radius=44, side="left",
                        spread=18, alpha=0.22)
    paste_mint_bar(layer, (736, 232, 872, 744), radius=44, sheen=False)

    # 收纳条左缘一道竖向亮边（16px）：交代边缘受光，同时与白色窗口拉开层次
    ov, xy = round_rect_layer((736, 232 + 46, 752, 744 - 46), 8, MINT_LIGHT, alpha=0.34)
    layer.alpha_composite(ov, xy)
    return layer


CONCEPTS = {"a": concept_a, "b": concept_b, "c": concept_c, "final": concept_final}


# --------------------------------------------------------------------------- 组装
def render_master(concept: str) -> Image.Image:
    """返回 4096 RGBA 主图（已按 squircle 裁剪）。"""
    bg = paint_background()
    layer = CONCEPTS[concept]()
    mask = _subject_mask()
    layer.putalpha(Image.composite(layer.getchannel("A"), Image.new("L", (S, S), 0), mask))
    bg.alpha_composite(layer)
    out = dither(bg)
    arr = np.asarray(out).copy()
    arr[arr[..., 3] == 0, :3] = 0
    return Image.fromarray(arr, "RGBA")


def downscale(master: Image.Image, n: int) -> Image.Image:
    return master.resize((n, n), Image.LANCZOS)


def render_icon(concept: str, n: int) -> Image.Image:
    return downscale(render_master(concept), n)


# --------------------------------------------------------------------------- 文本化自查
# 本会话的模型不支持图像输入（read_image 不可用），因此提供两种「用眼睛看」的替代：
# 角色映射图（分类字符）、ANSI 真彩块、以及关键指标探针。
ROLE_LEGEND = ("图例：'.' 透明   'n' 深海军蓝   'p' 靛蓝紫   'W' 冰蓝窗口   "
               "'M' 青薄荷收纳条   'm' 薄荷深色端")


def _classify(rgb):
    r, g, b = rgb
    if g > 130 and g > r + 22 and b < g and b > 80:
        return "M" if g > 200 else "m"
    lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
    if lum > 196:
        return "W"
    if lum < 62:
        return "n"
    return "p"


def role_map(img: Image.Image, cols: int = 40, box=None):
    if box is None:
        box = (SQUIRCLE_INSET, SQUIRCLE_INSET, BASE - SQUIRCLE_INSET, BASE - SQUIRCLE_INSET)
    crop = img.crop(box).resize((cols, cols), Image.LANCZOS)
    rows = []
    for y in range(cols):
        rows.append("".join("." if crop.getpixel((x, y))[3] < 40 else _classify(crop.getpixel((x, y))[:3])
                            for x in range(cols)))
    return rows


def ansi_view(img: Image.Image, cols: int = 40, box=None):
    if box is None:
        box = (SQUIRCLE_INSET, SQUIRCLE_INSET, BASE - SQUIRCLE_INSET, BASE - SQUIRCLE_INSET)
    crop = img.crop(box).resize((cols, cols), Image.LANCZOS)
    out = []
    for y in range(cols):
        row = []
        for x in range(cols):
            r, g, b, a = crop.getpixel((x, y))
            row.append(f"\x1b[48;2;{r};{g};{b}m\x1b[38;2;{r};{g};{b}m  ")
        out.append("".join(row) + "\x1b[0m")
    return "\n".join(out)


def _lum(p):
    def f(c):
        c /= 255.0
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(p[0]) + 0.7152 * f(p[1]) + 0.0722 * f(p[2])


def contrast(c1, c2):
    l1, l2 = _lum(c1), _lum(c2)
    hi, lo = max(l1, l2), min(l1, l2)
    return (hi + 0.05) / (lo + 0.05)


def probe(img: Image.Image, name: str):
    a = img.getchannel("A")
    print(f"[{name}] {img.size[0]}x{img.size[1]} 不透明范围={a.getbbox()} 角像素alpha={img.getpixel((1, 1))[3]}")
    print(f"  对比度 窗口/深色底 {contrast(PANEL_TOP, NAVY):.2f}:1 · "
          f"薄荷/靛蓝 {contrast(MINT, INDIGO):.2f}:1 · 窗口/薄荷 {contrast(PANEL_TOP, MINT):.2f}:1")
    print("  16px 角色图：")
    small = img.resize((16, 16), Image.LANCZOS)
    for line in role_map(small, 16, box=(0, 0, 16, 16)):
        print("    " + line)


def concept_sheet(imgs: dict, out: Path, cols: int = 340):
    keys = list(imgs)
    W = 40 + cols * len(keys) + 16 * (len(keys) - 1)
    H = cols + 108
    sheet = Image.new("RGB", (W, H), (11, 12, 18))
    d = ImageDraw.Draw(sheet)
    _text(d, (40, 26), "hide-window · 图标概念对比（512 缩览）", 24, (0xEE, 0xF1, 0xFA))
    x = 40
    for key in keys:
        ic = imgs[key]
        card = Image.new("RGB", (cols, cols), (22, 24, 33))
        card.paste(ic.resize((cols, cols), Image.LANCZOS), (0, 0), ic.resize((cols, cols), Image.LANCZOS))
        sheet.paste(card, (x, 62))
        _text(d, (x, 62 + cols + 8), CONCEPT_META[key][0], 14, (0xB8, 0xBE, 0xD4))
        x += cols + 16
    out.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out, optimize=True)


# --------------------------------------------------------------------------- 预览图
def _font(size: int):
    for p in ("/System/Library/Fonts/Hiragino Sans GB.ttc",
              "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
              "/System/Library/Fonts/Helvetica.ttc"):
        try:
            return ImageFont.truetype(p, size)
        except Exception:
            continue
    return ImageFont.load_default()


def _text(d, xy, s, size, fill, anchor="la"):
    d.text(xy, s, font=_font(size), fill=fill, anchor=anchor)


def preview_sheet(imgs: dict, out: Path):
    """最终预览：概念对比 + 深/浅桌面多尺寸 + 16/32px 像素级放大。"""
    W, H = 1460, 1330
    sheet = Image.new("RGB", (W, H), (11, 12, 18))
    d = ImageDraw.Draw(sheet)
    fg, dim, accent = (0xEE, 0xF1, 0xFA), (0x8A, 0x90, 0xA8), MINT

    _text(d, (56, 40), "hide-window · 应用图标", 34, fg)
    _text(d, (56, 88),
          "Tools/IconGen/main.py 生成 · 纯 Pillow 绘制 · squircle n=5 · 主体 824/1024 ·"
          " 透明背景 · 无自带投影", 15, dim)
    d.line([(56, 126), (W - 56, 126)], fill=(38, 41, 56), width=1)

    # ---------------- 1 · 概念对比
    _text(d, (56, 146), "1 · 三个概念方向（512）+ 选定精修版", 17, accent)
    tile, x = 300, 56
    for key in ("a", "b", "c", "final"):
        card = Image.new("RGB", (tile, tile + 104), (18, 20, 29))
        cd = ImageDraw.Draw(card)
        cd.rounded_rectangle([10, 10, tile - 10, tile - 10], radius=10, fill=(26, 28, 38))
        ic = imgs[key].resize((tile - 24, tile - 24), Image.LANCZOS)
        card.paste(ic, (12, 12), ic)
        _text(cd, (14, tile + 4), CONCEPT_META[key][0], 14, fg if key == "final" else dim)
        desc = CONCEPT_META[key][1]
        for i in range(0, len(desc), 20):
            _text(cd, (14, tile + 26 + (i // 20) * 20), desc[i:i + 20], 11, dim)
        if key == "final":
            cd.rounded_rectangle([tile - 68, tile - 2, tile - 12, tile + 20], radius=11, fill=accent)
            _text(cd, (tile - 40, tile + 9), "选定", 12, (8, 26, 21), anchor="mm")
        sheet.paste(card, (x, 174))
        x += tile + 6

    # ---------------- 2 / 3 · 深 / 浅桌面
    _text(d, (56, 604), "2 · 多尺寸在深色 / 浅色桌面下的可辨性（右侧为 32/16px 最近邻放大）", 17, accent)
    y = 640
    for label, base in (("深色桌面 #1C1D22", (28, 29, 34)),
                        ("浅色桌面 #F2F3F6", (242, 243, 246))):
        ph = 300
        panel = Image.new("RGB", (W - 112, ph), base)
        pd = ImageDraw.Draw(panel)
        dark = base[0] < 100
        _text(pd, (20, ph // 2), label, 14, (150, 155, 172) if dark else (108, 113, 128),
              anchor="lm")
        x = 190
        for size in (256, 128, 64, 32, 16):
            ic = imgs["s%d" % size]
            panel.paste(ic, (x, ph - 34 - size), ic)
            _text(pd, (x, ph - 26), f"{size}px", 12,
                  (188, 193, 208) if dark else (104, 109, 124))
            x += size + 30
        x += 40
        for size, zoom in ((32, 3), (16, 6)):
            ic = imgs["s%d" % size]
            big = ic.resize((size * zoom, size * zoom), Image.NEAREST)
            oy = (ph - 34 - big.height) // 2 + 6
            panel.paste(big, (x, oy), big)
            pd.rectangle([x - 1, oy - 1, x + big.width, oy + big.height],
                         outline=(74, 78, 96) if dark else (198, 201, 210))
            _text(pd, (x, ph - 26), f"{size}px ×{zoom}", 12,
                  (188, 193, 208) if dark else (104, 109, 124))
            x += big.width + 34
        sheet.paste(panel, (56, y))
        y += ph + 12

    _text(d, (56, H - 36),
          "1024 主图 Resources/AppIcon.png　·　图标集 Resources/Assets.xcassets/AppIcon.appiconset　·　"
          "icns Resources/AppIcon.icns", 13, dim)
    out.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out, optimize=True)


# --------------------------------------------------------------------------- 输出
ICON_SIZES = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

CONTENTS_IMAGES = [
    ("icon_16x16.png", "16x16", "1x"), ("icon_16x16@2x.png", "16x16", "2x"),
    ("icon_32x32.png", "32x32", "1x"), ("icon_32x32@2x.png", "32x32", "2x"),
    ("icon_128x128.png", "128x128", "1x"), ("icon_128x128@2x.png", "128x128", "2x"),
    ("icon_256x256.png", "256x256", "1x"), ("icon_256x256@2x.png", "256x256", "2x"),
    ("icon_512x512.png", "512x512", "1x"), ("icon_512x512@2x.png", "512x512", "2x"),
]


def write_assets(outdir: Path, final_concept: str):
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    master = render_master(final_concept)
    downscale(master, 1024).save(outdir / "AppIcon.png", optimize=True)

    iconset = outdir / "Assets.xcassets" / "AppIcon.appiconset"
    iconset.mkdir(parents=True, exist_ok=True)
    for name, size in ICON_SIZES:
        downscale(master, size).save(iconset / name, optimize=True)

    (iconset / "Contents.json").write_text(json.dumps({
        "images": [{"filename": fn, "idiom": "mac", "scale": sc, "size": sz}
                   for fn, sz, sc in CONTENTS_IMAGES],
        "info": {"author": "xcode", "version": 1},
    }, indent=2) + "\n", encoding="utf-8")

    (outdir / "Assets.xcassets" / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8")

    imgs = {k: render_icon(k, 512) for k in ("a", "b", "c")}
    imgs["final"] = downscale(master, 512)
    for size in (256, 128, 64, 32, 16):
        imgs["s%d" % size] = downscale(master, size)
    preview_sheet(imgs, outdir / "icon-preview.png")
    return master


def main():
    ap = argparse.ArgumentParser(description="hide-window 图标生成器")
    ap.add_argument("--mode", choices=("all", "compare", "single", "look"), default="all")
    ap.add_argument("--concept", default="final", choices=tuple(CONCEPTS))
    ap.add_argument("--outdir", default="Resources")
    ap.add_argument("--out", default=".tmp/icongen/concepts.png")
    ap.add_argument("--size", type=int, default=512)
    ap.add_argument("--concepts", default="a,b,c,final")
    args = ap.parse_args()

    root = Path(__file__).resolve().parents[2]
    args.outdir = Path(args.outdir) if Path(args.outdir).is_absolute() else root / args.outdir
    args.out = Path(args.out) if Path(args.out).is_absolute() else root / args.out

    if args.mode == "compare":
        concept_sheet({k: render_icon(k, 512) for k in ("a", "b", "c", "final")}, Path(args.out))
        print(f"概念对比图：{args.out}")
        return

    if args.mode == "look":
        for key in args.concepts.split(","):
            icon = render_icon(key, 1024)
            print(f"===== {key}：{CONCEPT_META[key][0]} =====")
            print(ansi_view(icon, 40))
            print(ROLE_LEGEND)
            for line in role_map(icon, 40):
                print("  " + line)
            print("  32px 角色图：")
            for line in role_map(icon.resize((32, 32), Image.LANCZOS), 32, box=(0, 0, 32, 32)):
                print("    " + line)
            probe(icon, key)
            print()
        return

    if args.mode == "single":
        render_icon(args.concept, args.size).save(args.out)
        print(f"单图：{args.out}")
        return

    write_assets(Path(args.outdir), args.concept)
    print(f"图标资产已生成：{args.outdir}")


if __name__ == "__main__":
    main()