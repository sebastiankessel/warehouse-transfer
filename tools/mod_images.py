#!/usr/bin/env python3
"""Builds the mod.io images for Warehouse Transfer, 1920x1080: _metadata/0.png (cover), 1.png (first gallery
image, the same card) and the feature cards 2.png to 8.png. Blue diagonal gradient, Lato, white bold title, amber bar,
light text, in-game screenshots as rounded cards on the right, the Kesso247 logo bottom-left.
Dev only, not shipped. Needs Pillow.

Usage: python3 tools/mod_images.py <screenshot dir> [font dir] [card numbers...]
  screenshot dir  the shots listed in SHOT (docs/screenshots.md says where they are)
  font dir        default ~/Development/kesso247-brand/fonts (Lato-Bold.ttf, Lato-Regular.ttf, Lato-Light.ttf)
  card numbers    build only these, for example 8 (0 is the cover and 1.png)
The logo is taken from the 3.png that is there now: its bottom-left corner is the same on every card.
"""
import os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHOTS = sys.argv[1]
FONTS = sys.argv[2] if len(sys.argv) > 2 else os.path.expanduser("~/Development/kesso247-brand/fonts")
OUT = os.path.join(ROOT, "src/kesso247_warehouse_transfer/_metadata")
W, H = 1920, 1080
YELLOW = (240, 184, 64)
SUB = (214, 226, 242)
WHITE = (255, 255, 255)
KICKER = "WAREHOUSE TRANSFER"

# name: (file, crop box in the coordinates of a copy `width` px wide, width). Seb's shots of the harness scene:
# s* from 2026-12-21 (revisions 21 to 25), v12_* from 2026-12-23 (version 1.2.0),
# v20_find from 2026-12-25 (version 2.0.0, Seb's test city).
SHOT = {
    "dialog": ("v12_copy.png", (118, 82, 2163, 1594), 2184),   # the whole window, slot setup copied
    "status": ("v12_copy.png", (150, 385, 1334, 1472), 2184),  # goods column with each good's status
    "slots": ("v12_copy.png", (1418, 760, 2090, 1225), 2184),  # the slots of the chosen warehouse
    "copy": ("v12_copy.png", (1412, 192, 2120, 1225), 2184),   # the destination column
    "goods": ("v12_goods.png", (185, 270, 1412, 1351), 2324),  # goods column before a destination
    "empty": ("v12_empty.png", (157, 121, 2336, 1191), 2576),  # the review of Empty This Warehouse
    "button": ("v12_goods.png", (185, 270, 1412, 366), 2324),  # Empty This Warehouse
    "find": ("v20_find.png", (137, 213, 2430, 1077), 2576),   # the whole window, Find a Good with Grain chosen
    "find_rows": ("v20_find.png", (975, 340, 2332, 952), 2576),  # its warehouses, with stock and room
    "replace": ("s3_replace.png", (68, 255, 770, 440), 1400),
    "entry": ("s0_entry.png", (825, 25, 1355, 275), 1400),
    "pickmap": ("s2_pickmap.png", (1018, 330, 1390, 620), 1400),
    "picking": ("s2_pickmap.png", (640, 75, 995, 280), 1400),
    "review": ("s4_review.png", (65, 40, 1277, 634), 1400),
    "done": ("s6_done.png", (42, 35, 1242, 418), 1400),
    "after": ("s5_after.png", (0, 300, 1400, 840), 1400),
}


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


BG = background()


def shot(name):
    file, crop, width = SHOT[name]
    img = Image.open(os.path.join(SHOTS, file)).convert("RGB")
    k = img.width / width
    return img.crop(tuple(int(v * k) for v in crop))


def card(bg, name, x, y, w, maxh, radius=14):
    """Paste the shot as a rounded card inside the box x, y, w, maxh, keeping its shape, centred across the box.
    Returns the card's (x, y, w, h)."""
    img = shot(name)
    cw, ch = w, int(img.height * w / img.width)
    if ch > maxh:
        cw, ch = int(img.width * maxh / img.height), maxh
    x += (w - cw) // 2
    img = img.resize((cw, ch), Image.LANCZOS)
    shadow = Image.new("RGBA", (cw + 60, ch + 60), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((30, 36, cw + 30, ch + 36), radius, fill=(0, 0, 0, 110))
    shadow = shadow.filter(ImageFilter.GaussianBlur(14))
    bg.paste(shadow, (x - 30, y - 30), shadow)
    mask = Image.new("L", (cw, ch), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, cw - 1, ch - 1), radius, fill=255)
    bg.paste(img, (x, y), mask)
    return x, y, cw, ch


def caption(d, text, x, y, w):
    small = font("Regular", 28)
    for j, line in enumerate(wrap(d, text, small, w)):
        d.text((x, y + j * 36), line, font=small, fill=SUB)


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


LOGO_BOX = (0, H - 130, 280, H)
LOGO = Image.open(os.path.join(OUT, "3.png")).convert("RGB").crop(LOGO_BOX)


def add_logo(bg):
    bg.paste(LOGO, LOGO_BOX[:2])


def text_block(d, title_lines, body, y0=250, size=96, body_size=40):
    if KICKER:
        kick, x = font("Bold", 30), 118
        for ch in KICKER:
            d.text((x, y0 - 60), ch, font=kick, fill=YELLOW)
            x += d.textlength(ch, font=kick) + 5
    big = font("Bold", size)
    y = y0
    for t in title_lines:
        d.text((118, y), t, font=big, fill=WHITE)
        y += int(size * 1.17)
    y += 20
    d.rectangle((122, y, 252, y + 8), fill=YELLOW)
    y += 56
    fb = font("Light", body_size)
    for para in body:
        for line in wrap(d, para, fb, 700):
            d.text((120, y), line, font=fb, fill=SUB)
            y += int(body_size * 1.35)
        y += 18


def cover():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    big = font("Bold", 124)
    d.text((118, 250), "Warehouse", font=big, fill=WHITE)
    d.text((118, 390), "Transfer", font=big, fill=WHITE)
    d.rectangle((122, 572, 252, 580), fill=YELLOW)
    y = 630
    body = font("Light", 44)
    for line in wrap(d, "Move goods between your warehouses for free, or empty one in one go. "
                     "See what fits, what doesn't, and why.", body, 720):
        d.text((120, y), line, font=body, fill=SUB)
        y += 58
    card(bg, "dialog", 940, 200, 920, 680)
    add_logo(bg)
    return bg


def goods_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Pick the goods", "and amounts"], [
        "Open a warehouse and press Transfer Stock to Another Warehouse, or use the warehouse icon at the top of "
        "the screen.",
        "Set an amount for each good, press All for the whole stock, or All goods to take everything."])
    x, y, w, h = card(bg, "goods", 940, 110, 920, 600)
    x, y, w, h = card(bg, "entry", 1210, y + h + 50, 520, 230)
    caption(d, "The button in the warehouse window", x, y + h + 16, w)
    add_logo(bg)
    return bg


def dest_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Choose where", "it goes"], [
        "Press Pick on map and click a warehouse, or choose it from the list of your warehouses.",
        "Each warehouse in the list shows how many slots are free and how many of your goods fit fully."])
    x, y, w, h = card(bg, "pickmap", 940, 110, 920, 560)  # noqa
    x, y, w, h = card(bg, "picking", 1110, 110 + h + 40, 580, 260)
    caption(d, "Picking: click a warehouse, or choose it from the list", x, y + h + 16, w)
    add_logo(bg)
    return bg


def checks_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["See what fits,", "and why not"], [
        "Every good says if it fits, fits only in part, or why it doesn't: no storage for it, every slot holds "
        "another good, or no free space.",
        "If only part fits, Move only sets the amount to what fits. To make room, you can replace a slot, "
        "after a warning."])
    x, y, w, h = card(bg, "status", 940, 90, 920, 560)
    y2 = y + h + 44
    x1, y1, w1, h1 = card(bg, "replace", 940, y2, 450, 230)
    caption(d, "Replace a slot, with a warning", x1, y1 + h1 + 14, 450)
    x1, y1, w1, h1 = card(bg, "slots", 1420, y2, 440, 230)
    caption(d, "The chosen warehouse and its slots", x1, y1 + h1 + 14, max(w1, 1880 - x1))
    add_logo(bg)
    return bg


def review_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Review, then", "transfer"], [
        "Review lists what will move and what won't. If only part fits, choose Transfer what fits or go back.",
        "The goods arrive at once. If a step fails, the mod puts the amounts back and tells you."])
    x, y, w, h = card(bg, "review", 940, 90, 920, 520)
    y2 = y + h + 44
    x1, y1, w1, h1 = card(bg, "done", 940, y2, 520, 260)
    caption(d, "What moved", x1, y1 + h1 + 14, w1)
    x1, y1, w1, h1 = card(bg, "after", 1490, y2, 370, 260)
    caption(d, "Both depots after", x1, y1 + h1 + 14, w1)
    add_logo(bg)
    return bg


def empty_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Empty a", "warehouse"], [
        "Press Empty This Warehouse to move everything out in one go. If one warehouse can't hold it all, the rest "
        "goes to the next one.",
        "The destination you chose fills first, then the nearest ones. Skip any you don't want to use."])
    x, y, w, h = card(bg, "button", 940, 170, 920, 90)
    x, y, w, h = card(bg, "empty", 940, y + h + 50, 920, 560)
    caption(d, "The review: where everything goes, in order", x, y + h + 18, w)
    add_logo(bg)
    return bg


def slots_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Copy a", "slot setup"], [
        "Press Copy Slot Setup to set the new warehouse's empty slots to the same goods as the old one.",
        "Nothing changes until you confirm the transfer. Slots that already hold goods stay as they are."])
    x, y, w, h = card(bg, "copy", 1040, 90, 720, 820)
    caption(d, "Slots in amber will change with the transfer", x, y + h + 18, 720)
    add_logo(bg)
    return bg


def find_card():
    bg = BG.copy()
    d = ImageDraw.Draw(bg)
    text_block(d, ["Find a", "good"], [
        "Press Find a Good and choose one. You see which of your warehouses hold it, how much, and which have room "
        "for more.",
        "Choose From here and To here, and start the transfer from the same list."])
    x, y, w, h = card(bg, "find", 940, 90, 920, 400)
    x, y, w, h = card(bg, "find_rows", 940, y + h + 50, 920, 430)
    caption(d, "Stock and free room in every warehouse", x, y + h + 18, w)
    add_logo(bg)
    return bg


def main():
    cards = (goods_card, dest_card, checks_card, review_card, empty_card, slots_card, find_card)
    only = [int(n) for n in sys.argv[3:]] or range(len(cards) + 2)
    if 0 in only:
        img = cover()
        img.save(os.path.join(OUT, "0.png"))  # cover (mod grid)
        img.save(os.path.join(OUT, "1.png"))  # first gallery image
    for n, make in enumerate(cards, 2):
        if n in only:
            make().save(os.path.join(OUT, f"{n}.png"))


if __name__ == "__main__":
    main()
