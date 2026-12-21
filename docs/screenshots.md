# mod.io images (1920x1080, PNG)

Same style as Helicopter Maintenance, Line Manager Stats and Easy Platform Choices. `tools/mod_images.py` builds
them in `src/kesso247_warehouse_transfer/_metadata/`, with Lato and the logo from `~/Development/kesso247-brand`.

Cards:

- `0.png` (cover in the mod grid) and `1.png` (first gallery image), the same card: title "Warehouse Transfer",
  amber bar, one-line summary, a line of facts (Script Mod, asks before it moves, safe to remove), the Kesso247 logo
  bottom-left. No screenshot yet, so the right side is empty.

To add the screenshot: take the in-game shot (vanilla test game, medium font, Cmd+Shift+3), save it as
`assets/screenshots/cover.png`, set `COVER_CROP` in the script to a 16:9 box, and run `python3 tools/mod_images.py`.
The shot then shows as a rounded card on the right and the summary wraps narrower. Feature cards (2.png, ...) come
with the screenshots.
