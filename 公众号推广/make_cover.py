#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
生成公众号推文封面图（本地绘制，无需联网、无需额外积分）。

用法：
    python 公众号推广/make_cover.py

输出：
    公众号推广/封面-900x383.png   主封面（公众号首图标准 2.35:1）
    公众号推广/封面-方图-600.png   朋友圈/分享卡片备用（1:1）

只依赖 Pillow；中文字体取 Windows 自带微软雅黑。
"""
from __future__ import annotations

import os
from PIL import Image, ImageDraw, ImageFont

BASE = os.path.dirname(os.path.abspath(__file__))
FONT_BD = "C:/Windows/Fonts/msyhbd.ttc"   # 微软雅黑 Bold
FONT_RG = "C:/Windows/Fonts/msyh.ttc"     # 微软雅黑 Regular
FONT_MONO = "C:/Windows/Fonts/consola.ttf"

WHITE = "#f2f6fa"
MUTED = "#8fa3b8"
ACCENT = "#5eead4"
BLUE = "#60a5fa"
BG_TOP = (15, 23, 34)
BG_BOTTOM = (22, 42, 62)
CARD = "#0b1220"
CARD_BORDER = "#2b3b50"


def font(path: str, size: int):
    return ImageFont.truetype(path, size)


def gradient(w: int, h: int) -> Image.Image:
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        t = y / max(h - 1, 1)
        for x in range(w):
            # 轻微对角渐变，避免纯色发闷
            k = min(1.0, 0.65 * t + 0.35 * (x / max(w - 1, 1)))
            px[x, y] = tuple(int(BG_TOP[c] + (BG_BOTTOM[c] - BG_TOP[c]) * k) for c in range(3))
    return im


def grid(draw: ImageDraw.ImageDraw, w: int, h: int, step: int = 44):
    line = (255, 255, 255, 10)
    for x in range(0, w, step):
        draw.line([(x, 0), (x, h)], fill=(30, 48, 66), width=1)
    for y in range(0, h, step):
        draw.line([(0, y), (w, y)], fill=(30, 48, 66), width=1)


def rounded(draw, box, radius, fill, outline=None, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def terminal_card(im: Image.Image, box, compact=False):
    """右侧终端小窗，展示真实体检输出的关键行。"""
    d = ImageDraw.Draw(im)
    x0, y0, x1, y1 = box
    rounded(d, box, 12, CARD, CARD_BORDER, 1)
    # 标题栏三个圆点
    for i, c in enumerate(("#ff5f56", "#ffbd2e", "#27c93f")):
        cx = x0 + 18 + i * 16
        d.ellipse((cx - 4, y0 + 14, cx + 4, y0 + 22), fill=c)
    d.line([(x0, y0 + 38), (x1, y0 + 38)], fill=CARD_BORDER, width=1)

    mono = font(FONT_MONO, 12 if compact else 13)
    lines = [
        ("PS> python checkin.py --discover", MUTED),
        ("", MUTED),
        ("[OK]  主签到      每天 09:00", ACCENT),
        ("[OK]  断网韧性    30 分钟重试", ACCENT),
        ("[OK]  解锁补领    已启用", ACCENT),
        ("[OK]  今日签到    连签 31 天", ACCENT),
    ]
    if compact:
        lines = [lines[0], lines[2], lines[3], lines[5]]
    y = y0 + (54 if compact else 52)
    for text, color in lines:
        if text:
            # Consolas 不含中文字形，中文混排用雅黑分段绘制
            draw_mixed(d, (x0 + 16, y), text, FONT_RG, 12 if compact else 13, color)
        y += 31 if compact else 28


def draw_mixed(d, pos, text, cjk_font_path, size, color):
    """分段绘制：连续的 ASCII / 中文各用一次 text()，字距由字体引擎正确处理。

    逐字绘制会让中文之间被塞进额外的 advance 宽，看起来"主 签 到"散开；
    按同类字符切段后整段绘制，中文字距恢复正常，ASCII 仍保持等宽对齐。
    """
    x, y = pos
    f_cjk = font(cjk_font_path, size)
    f_mono = font(FONT_MONO, size)
    segments, buf, is_ascii = [], "", None
    for ch in text:
        cur = ord(ch) < 128
        if is_ascii is None:
            is_ascii = cur
        if cur != is_ascii:
            segments.append((buf, is_ascii))
            buf, is_ascii = "", cur
        buf += ch
    if buf:
        segments.append((buf, is_ascii))
    for seg, ascii_seg in segments:
        f = f_mono if ascii_seg else f_cjk
        d.text((x, y), seg, font=f, fill=color)
        x += f.getlength(seg)


def make_main():
    w, h = 900, 383
    im = gradient(w, h)
    d = ImageDraw.Draw(im)
    grid(d, w, h)

    # 左侧小标签
    rounded(d, (48, 46, 214, 74), 14, "#1d3a52")
    d.text((62, 53), "开源 · 零依赖 Python", font=font(FONT_RG, 14), fill=BLUE)

    # 主标题
    d.text((48, 100), "每天 10 秒的小事", font=font(FONT_BD, 40), fill=WHITE)
    d.text((48, 152), "交给电脑就好", font=font(FONT_BD, 40), fill=ACCENT)

    # 副标题
    d.text((50, 218), "WorkBuddy 每日积分自动领取", font=font(FONT_RG, 18), fill=WHITE)
    d.text((50, 248), "自动签到 · 断网重试 · 睡眠唤醒补领", font=font(FONT_RG, 15), fill=MUTED)

    # 底部仓库地址
    d.line([(48, 300), (420, 300)], fill="#31465c", width=1)
    d.text((50, 316), "github.com/ZlaxeyX/workbuddy-auto-checkin",
           font=font(FONT_MONO, 13), fill=MUTED)

    # 右侧终端卡片
    terminal_card(im, (560, 62, 862, 322))

    out = os.path.join(BASE, "封面-900x383.png")
    im.save(out, optimize=True)
    return out, im.size


def make_square():
    w = h = 600
    im = gradient(w, h)
    d = ImageDraw.Draw(im)
    grid(d, w, h, 50)

    rounded(d, (46, 52, 236, 82), 15, "#1d3a52")
    d.text((60, 60), "开源 · 零依赖 Python", font=font(FONT_RG, 15), fill=BLUE)

    d.text((46, 118), "每天 10 秒的小事", font=font(FONT_BD, 40), fill=WHITE)
    d.text((46, 172), "交给电脑就好", font=font(FONT_BD, 40), fill=ACCENT)
    d.text((48, 238), "WorkBuddy 每日积分自动领取", font=font(FONT_RG, 17), fill=WHITE)
    d.text((48, 268), "自动签到 · 断网重试 · 睡眠补领", font=font(FONT_RG, 14), fill=MUTED)

    terminal_card(im, (46, 320, 554, 492), compact=True)

    d.line([(46, 520), (554, 520)], fill="#31465c", width=1)
    d.text((48, 538), "github.com/ZlaxeyX/workbuddy-auto-checkin",
           font=font(FONT_MONO, 13), fill=MUTED)

    out = os.path.join(BASE, "封面-方图-600.png")
    im.save(out, optimize=True)
    return out, im.size


if __name__ == "__main__":
    for maker in (make_main, make_square):
        path, size = maker()
        print("OK %s  %s  %.1f KB" % (os.path.basename(path), size, os.path.getsize(path) / 1024))
