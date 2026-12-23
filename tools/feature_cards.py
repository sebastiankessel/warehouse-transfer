#!/usr/bin/env python3
"""Builds the mod.io cards of version 1.2.0 (dev only, not shipped): 6.png (Empty a warehouse) and 7.png (Copy a slot
setup), and writes the summary on the cover (0.png, 1.png) again. 1920x1080.

6 and 7 show drawings, not screenshots of the game. Replace them once there are shots of the two features.
The logo comes from 5.png, whose bottom-left corner is the same on every card.

Usage: python3 tools/feature_cards.py [font dir]
  font dir  default ~/Development/kesso247-brand/fonts (Lato-Bold.ttf, Lato-Regular.ttf, Lato-Light.ttf)
Needs Pillow.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONTS = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/Development/kesso247-brand/fonts")
OUT = os.path.join(ROOT, "src/kesso247_warehouse_transfer/_metadata")
W, H = 1920, 1080
AMBER, SUB, WHITE = (240, 184, 64), (214, 226, 242), (255, 255, 255)
GREEN, MUTED = (112, 212, 153), (160, 172, 190)
PANEL, ROW, TRACK = (27, 33, 42), (39, 47, 59), (62, 72, 88)
COVER_TEXT = ("Move goods between your warehouses for free, or empty one in one go. See what fits, what "
              "doesn't, and why.")


def font(name, size):
    return ImageFont.truetype(os.path.join(FONTS, "Lato-" + name + ".ttf"), size)


def background():
    top, bottom = (38, 82, 138), (84, 138, 196)
    bg = Image.new("RGB", (W, H))
    px = bg.load()
    for y in range(H):
        for x in range(W):
            t = min(1.0, max(0.0, (x / W) * 0.65 + (1 - y / H) * 0.35))
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return bg


def wrap(d, text, fnt, width):
    lines, line = [], ""
    for word in text.split():
        test = (line + " " + word).strip()
        if d.textlength(test, font=fnt) <= width:
            line = test
        else:
            lines.append(line)
            line = word
    return lines + [line]


def text_block(d, title, body):
    x = 118
    for ch in "WAREHOUSE TRANSFER":
        d.text((x, 190), ch, font=font("Bold", 30), fill=AMBER)
        x += d.textlength(ch, font=font("Bold", 30)) + 5
    y = 250
    for line in title:
        d.text((118, y), line, font=font("Bold", 96), fill=WHITE)
        y += 112
    d.rectangle((122, y + 20, 252, y + 28), fill=AMBER)
    y += 76
    for para in body:
        for line in wrap(d, para, font("Light", 40), 700):
            d.text((120, y), line, font=font("Light", 40), fill=SUB)
            y += 54
        y += 18


def panel(d, x, y, w, h, title, note=None):
    d.rounded_rectangle((x, y, x + w, y + h), 16, fill=PANEL)
    d.text((x + 28, y + 22), title, font=font("Bold", 34), fill=WHITE)
    if note:
        d.text((x + 28, y + 68), note, font=font("Regular", 24), fill=MUTED)


def amount(d, x, y, w, good, value, part, color=GREEN):
    """A good, its amount and a bar that is `part` full."""
    d.text((x, y), good, font=font("Regular", 28), fill=WHITE)
    d.text((x + w, y), value, font=font("Regular", 28), fill=WHITE, anchor="ra")
    d.rounded_rectangle((x, y + 46, x + w, y + 56), 5, fill=TRACK)
    if part > 0:
        d.rounded_rectangle((x, y + 46, x + int(w * part), y + 56), 5, fill=color)


def arrow(d, points):
    """An amber line through the points, with a head at the end (the last part runs to the right)."""
    x, y = points[-1]
    d.line(points[:-1] + [(x - 18, y)], fill=AMBER, width=7, joint="curve")
    d.polygon([(x, y), (x - 26, y - 17), (x - 26, y + 17)], fill=AMBER)


def caption(d, text, y):
    d.text((1400, y), text, font=font("Regular", 28), fill=SUB, anchor="ma")


def empty_card(bg):
    d = ImageDraw.Draw(bg)
    text_block(d, ["Empty a", "warehouse"], [
        "Press Empty This Warehouse to move everything out in one go. If one warehouse can't hold it all, the rest "
        "goes to the next one.",
        "The destination you chose fills first, then the nearest ones. Skip any you don't want to use."])
    panel(d, 940, 330, 380, 210, "North", "Emptied")
    amount(d, 968, 450, 324, "Fuel", "1,000 to 0", 0)
    panel(d, 1480, 190, 380, 210, "1. South", "Your chosen destination")
    amount(d, 1508, 310, 324, "Fuel", "+500", 1)
    panel(d, 1480, 470, 380, 210, "2. East", "The nearest with room")
    amount(d, 1508, 590, 324, "Fuel", "+500", 1)
    arrow(d, [(1332, 435), (1400, 435), (1400, 295), (1468, 295)])
    arrow(d, [(1332, 435), (1400, 435), (1400, 575), (1468, 575)])
    caption(d, "Example: 1,000 Fuel, split across two warehouses", 730)


def slots_card(bg):
    d = ImageDraw.Draw(bg)
    text_block(d, ["Copy a", "slot setup"], [
        "Press Copy Slot Setup to set the new warehouse's empty slots to the same goods as the old one.",
        "Nothing changes until you confirm the transfer. Slots that already hold goods stay as they are."])
    rows = ["Grain", "Tools", "Fuel"]
    for x, title, note in ((940, "Old warehouse", "Its slots"), (1480, "New warehouse", "Empty slots, set to match")):
        panel(d, x, 220, 380, 420, title, note)
        for i, good in enumerate(rows):
            y = 340 + i * 94
            d.rounded_rectangle((x + 20, y, x + 360, y + 76), 10, fill=ROW,
                                outline=AMBER if x > 1000 else None, width=3)
            d.text((x + 42, y + 38), f"{i + 1}. {good}", font=font("Regular", 30),
                   fill=AMBER if x > 1000 else WHITE, anchor="lm")
    for i in range(3):
        arrow(d, [(1332, 378 + i * 94), (1468, 378 + i * 94)])
    caption(d, "Example: three slots, ready before the goods arrive", 690)


def main():
    clean = background()
    logo_box = (0, H - 130, 280, H)
    logo = Image.open(os.path.join(OUT, "5.png")).convert("RGB").crop(logo_box)
    for name, draw in (("6", empty_card), ("7", slots_card)):
        bg = clean.copy()
        draw(bg)
        bg.paste(logo, logo_box[:2])
        bg.save(os.path.join(OUT, name + ".png"))
    box = (100, 610, 880, 940)  # the cover's summary, on the plain background
    cover = Image.open(os.path.join(OUT, "0.png")).convert("RGB")
    cover.paste(clean.crop(box), box[:2])
    d = ImageDraw.Draw(cover)
    y = 630
    for line in wrap(d, COVER_TEXT, font("Light", 44), 720):
        d.text((120, y), line, font=font("Light", 44), fill=SUB)
        y += 58
    cover.save(os.path.join(OUT, "0.png"))
    cover.save(os.path.join(OUT, "1.png"))


if __name__ == "__main__":
    main()
