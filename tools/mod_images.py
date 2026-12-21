#!/usr/bin/env python3
"""Builds the mod.io images, 1920x1080: _metadata/0.png (cover) and 1.png (first gallery image, same card).
Same look as Helicopter Maintenance (Helicopter-Maintenance-Building/tools/mod_images.py), Line Manager Stats and
Easy Platform Choices: blue diagonal gradient, Lato, white bold title, amber bar, light summary, a line of facts, and
the Kesso247 logo bottom-left (24 px in).
No screenshot yet: the title block sits on the left and the right side stays empty. When the in-game shot exists,
save it as assets/screenshots/cover.png, set COVER_CROP to a 16:9 box, and rerun: the shot then shows as a rounded
card on the right.
Dev only, not shipped. Needs Pillow.

Usage: python3 tools/mod_images.py [brand dir] [output dir]
  brand dir   default ~/Development/kesso247-brand (fonts/Lato-*.ttf, logo/kesso247-logo@2x.png)
  output dir  default src/kesso247_warehouse_transfer/_metadata
"""
import os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BRAND = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Development/kesso247-brand")
OUT = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "src/kesso247_warehouse_transfer/_metadata")
COVER_SHOT = os.path.join(ROOT, "assets/screenshots/cover.png")
COVER_CROP = None  # (left, top, right, bottom), 16:9; None = the whole shot
W, H = 1920, 1080
YELLOW = (240, 184, 64)
SUB = (214, 226, 242)
WHITE = (255, 255, 255)
TITLE = ["Warehouse", "Transfer"]
SUMMARY = "Move goods from one of your warehouses to another. See what fits, what doesn't, and why."
FACTS = ["Script Mod", "Asks before it moves", "Safe to remove"]


def font(name, size):
    return ImageFont.truetype(os.path.join(BRAND, "fonts", "Lato-" + name + ".ttf"), size)


def background():
    top, bottom = (38, 82, 138), (84, 138, 196)
    bg = Image.new("RGB", (W, H))
    px = bg.load()
    for y in range(H):
        for x in range(W):
            t = min(1.0, max(0.0, (x / W) * 0.65 + (1 - y / H) * 0.35))
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return bg


def paste_card(bg, img, x, y, w, radius=14):
    h = int(img.height * w / img.width)
    img = img.resize((w, h), Image.LANCZOS)
    shadow = Image.new("RGBA", (w + 60, h + 60), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((30, 36, w + 30, h + 36), radius, fill=(0, 0, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(14))
    bg.paste(shadow, (x - 30, y - 30), shadow)
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1), radius, fill=255)
    bg.paste(img, (x, y), mask)
    return h


def wrap(draw, text, fnt, width):
    lines, line = [], ""
    for word in text.split():
        test = (line + " " + word).strip()
        if draw.textlength(test, font=fnt) <= width:
            line = test
        else:
            lines.append(line)
            line = word
    lines.append(line)
    return lines


def add_logo(bg):
    logo = Image.open(os.path.join(BRAND, "logo", "kesso247-logo@2x.png")).convert("RGBA")
    logo = logo.resize((220, 84), Image.LANCZOS)
    bg.paste(logo, (24, H - 24 - 84), logo)


def cover():
    bg = background()
    d = ImageDraw.Draw(bg)
    shot = os.path.exists(COVER_SHOT)
    width = 700 if shot else 1000  # text width: narrower when the shot takes the right side
    big = font("Bold", 124)
    d.text((118, 250), TITLE[0], font=big, fill=WHITE)
    d.text((118, 390), TITLE[1], font=big, fill=WHITE)
    d.rectangle((122, 572, 252, 580), fill=YELLOW)
    y = 630
    body = font("Light", 44)
    for line in wrap(d, SUMMARY, body, width):
        d.text((120, y), line, font=body, fill=SUB)
        y += 58
    facts = font("Regular", 30)
    d.text((120, y + 34), "  \u00b7  ".join(FACTS), font=facts, fill=YELLOW)
    if shot:
        img = Image.open(COVER_SHOT).convert("RGB")
        paste_card(bg, img.crop(COVER_CROP) if COVER_CROP else img, 940, 170, 920)
    add_logo(bg)
    return bg


img = cover()
img.save(os.path.join(OUT, "0.png"), optimize=True)  # cover (mod grid)
img.save(os.path.join(OUT, "1.png"), optimize=True)  # first gallery image
for n in "01":
    p = os.path.join(OUT, n + ".png")
    print(n, Image.open(p).size, os.path.getsize(p))
