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


## The screenshot scene

The dev-only mod `tools/screenshot_harness/kesso247_wt_screenshot_harness` builds two warehouses from vanilla
modules and fills them. Amounts are for slots of 500; with another capacity they scale with it.

| Slot | North Depot (from) | South Depot (to) |
| --- | --- | --- |
| 1 | bulk: Grain 500 | bulk: empty |
| 2 | bulk: Grain 400 | bulk: empty |
| 3 | goods: Tools 300 | goods: empty |
| 4 | liquid: Fuel 400 | liquid: Fuel 250, set to Fuel |
| 5 | flatbed: Machines 50 | goods: empty |
| 6 | liquid: Crude oil 400 | liquid: full, not set to a good |

With all goods selected, North to South shows: Grain and Tools fit, Fuel fits in part (250 of 400), Machines have no
storage there, and Crude oil finds its slots taken, with the offer to replace the good in slot 6.

The game itself picks the good in South's slot 6 (the last liquid of the slot's list). If that is Crude oil, North
gets another liquid instead of Crude oil. The log says which goods were used.

### Using the harness

1. Work in a copy of the test city save. Building the depots is charged like any other construction.
2. Turn on "WT Screenshot Harness" next to Warehouse Transfer and load the save.
3. Pause, and point the camera at open, flat ground. The harness takes the nearest free site within 1.5 km.
4. Click "Set up screenshot scene" and wait for "Scene ready".
5. Take the shots. Click "Set up screenshot scene" again to set the stock back after a transfer.
6. Click "Remove screenshot scene" when done, before the mod is turned off.

`bash tools/deploy.sh tools/screenshot_harness/kesso247_wt_screenshot_harness` stages it; add `--remove` to take it out.
