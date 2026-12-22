"""Draws the toolbar icon: a warehouse with an arrow. White mask (L mode), 48x48 @2x TGA.
Dev only (needs Pillow); the rendered TGA ships, this script does not.
Usage: python3 tools/art/make_icon.py <out.tga>"""
import sys
from PIL import Image, ImageDraw

u = 16  # draw at 16x, then shrink for smooth edges
im = Image.new("L", (48 * u, 48 * u), 0)
d = ImageDraw.Draw(im)
d.polygon([(x * u, y * u) for x, y in ((4, 17), (24, 5), (44, 17), (44, 43), (4, 43))], fill=255)
d.rectangle([(11 * u, 27 * u), (29 * u, 33 * u)], fill=0)
d.polygon([(x * u, y * u) for x, y in ((28, 20.5), (38, 30), (28, 39.5))], fill=0)
im.resize((48, 48), Image.LANCZOS).save(sys.argv[1])
