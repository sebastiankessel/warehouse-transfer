# mod.io images (1920x1080, PNG)

Same style as Helicopter Maintenance, Line Manager Stats and Easy Platform Choices: blue gradient, Lato, amber bar,
the Kesso247 logo bottom-left. They are in `src/kesso247_warehouse_transfer/_metadata/`. The shots show the
screenshot scene below, in English. The cover, `2.png` (goods list), `4.png` (statuses, slots), `6.png` and `7.png` show
version 1.2.0; the other shots are from revisions 21 to 25, and those views have not changed. `8.png` shows
version 2.0.0 in Seb's test city, not the harness scene. Transfer cost and Undo have no card (Seb's choice, 2026-12-25).

| Card | Title | Shots |
| --- | --- | --- |
| `0.png`, `1.png` | Warehouse Transfer (cover and first gallery image, the same card) | the window with South Depot chosen and the slot setup copied |
| `2.png` | Pick the goods and amounts | the goods list with no destination yet; the North Depot warehouse window |
| `3.png` | Choose where it goes | South Depot on the map while picking; the picking button and the warehouse list |
| `4.png` | See what fits, and why not | every status; the warning before a slot is replaced; the chosen warehouse and its slots |
| `5.png` | Review, then transfer | the review; the result; both depots after the transfer |
| `6.png` | Empty a warehouse | the Empty This Warehouse button; its review with two warehouses |
| `7.png` | Copy a slot setup | South Depot after Copy Slot Setup, with the amber slots |
| `8.png` | Find a good | Find a Good with Grain chosen (whole window); its list of warehouses |

Seb's rule (2026-12-22): every version's cards show its features.

The cover has a title, a summary, the shot and the logo, and no line of facts (Seb's rule for all his covers).

`python3 tools/mod_images.py <screenshot dir> [font dir]` builds all nine; card
numbers after the font dir build only those. The source shots are in the project's shared
files (`warehouse-transfer/images/assets/screenshots/`), not in this repo; `SHOT` in the script lists each file and crop.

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
| 6 | liquid: Crude oil 400 | liquid: Fuel 500 (full), set to Fuel |

With all goods selected, North to South shows: Grain and Tools fit, Fuel fits in part (250 of 400), Machines have no
storage there, and Crude oil finds its slots taken, with the offer to replace the good in slot 6.

After filling, the log lists what the game reports for each slot: set good, amount, goods it takes and its rule.

### Using the harness

1. Work in a copy of the test city save. Building the depots is charged like any other construction.
2. Turn on "WT Screenshot Harness" next to Warehouse Transfer and load the save.
3. Pause, and point the camera at open, flat ground. The harness takes the nearest free site within 1.5 km.
4. Click "Set up screenshot scene" and wait for "Scene ready".
5. Take the shots. Click "Set up screenshot scene" again to set the stock back after a transfer.
6. Click "Remove screenshot scene" when done, before the mod is turned off.

`bash tools/deploy.sh tools/screenshot_harness/kesso247_wt_screenshot_harness` stages it; add `--remove` to take it out.
