# Warehouse Transfer: plan

Mod id: `kesso247_warehouse_transfer` · repo: `~/Development/warehouse-transfer` · status: **v2, Seb's answers in (2026-12-20)**

## 1. Is it possible?

**Probably yes, with one big unknown that a probe mod has to settle first.**

What the TF3 script API offers (https://wiki.transportfever3.com/script-doc/):

| Need | API | Notes |
|---|---|---|
| Find warehouses | `Engine.Component.Warehouse` → `stockList`, `construction` | `ComponentType.WAREHOUSE` |
| Read the slots of a warehouse | `Engine.Component.StockList.stocks[]` | each `Stock` has `type` (Input/Output/**StorageStock**), `cargoType` (fixed type, empty if none), `cargoTypes` (accepted set), `mixedTypes`, `capacity` |
| Read what's in a slot | `api.engine.system.simEntityAtStockSystem.getStockCount(entity, stockId)` and `getStockCountForCargoType(...)`; `api.engine.util.stock.getStockCargoTypes(...)` | cargo is stored as sim entities waiting at the stock |
| Group slots for the UI | `api.engine.util.stock.getStockGroupsByTypeAndCargoTypes(...)` | same grouping the game's own window uses |
| **Change the amount in a slot** | `api.cmd.debug.makeStockSetCargoAmountCmd(entity, stockId, amount, cargoType)` | ⚠️ lives in **`Cmd.Debug`** |
| Set or clear a slot's fixed cargo type | `api.cmd.make.makeStockListSetStocksCargoTypeCmd(...)` | normal command (not needed for v1) |
| Discard cargo | `makeStockListDiscardCargoCmd(...)` | normal command, fallback for the source side |

There is **no "move cargo" command**. The transfer has to be: set destination amount up, set source amount down, both with the debug command.

### Risks the probe must answer

1. **Does `api.cmd.debug.*` run in a normal (non-debug) game?** If it's a no-op or errors, the mod can't work as designed.
2. Does using it mark the save as modified/cheated or block achievements?
3. Does a mod that calls it still pass Mod Hub's console checks (PS5/Xbox)?
4. Semantics of `amount` + `cargoType`: is it "total in this slot" or "amount of this cargo type"? What happens in a `mixedTypes` slot?
5. Lowering the source: which items are removed (oldest first)? Raising the destination: are new items created with fresh arrival time and default quality? (Expect quality / origin info to be lost; note it in the description if so.)
6. Is a value above `capacity` clamped or does it overfill?
7. From which state does it work: GUI state (`api.cmd.sendCommand` runs next sim step) vs. engine state via `mod.script.lua` + `makeScriptingSendEventCmd`?

If (1) fails, the fallback is to stop and tell Seb: there's no supported way to move stock.

## 2. Feature (what the player sees)

1. Open any warehouse window → new **Transfer stock** button.
2. Transfer dialog:
   - Left: source warehouse contents, one row per cargo type (icon, name, amount in source). Each row: number field + slider (0 … amount) + **All** button. Header button **Select everything**.
   - Right: **Destination**: list of my other warehouses (name, town, distance), sorted by distance, with a search box, **plus a "Pick on map" button**. Pick mode hides the dialog, shows a hint bar ("Click a warehouse · Esc to cancel"), and the next warehouse clicked becomes the destination; anything else is ignored. If the probe shows the click can't be caught cheaply, v1 ships with the list only.
3. As soon as a destination and amounts are set, the mod checks every row and shows the result next to it (green tick or red message) plus a summary at the bottom.
4. **Transfer…** opens a confirm dialog that always shows **what fits and what doesn't**:
   - All fits: "Move 400 Fuel, 1,200 Grain from A to B? No cost." → **Transfer** / **Cancel**.
   - Some doesn't fit: two lists, "Will move" (green) and "Won't move" (red, with the reason, e.g. "Fuel: 500 of 1,000, only 500 free"). Buttons: **Transfer what fits** / **Cancel**. Partly fitting rows move the part that fits.
   - Nothing fits: only the red list and **Close**.
   - Quality warning (if the probe shows quality or origin is lost): amber line "Moved goods arrive as fresh stock: quality resets to X." Warn only, never block.
5. On confirm: transfer, then a short message "Moved 2 goods from A to B" and both windows refresh.
6. **No cost**: nothing touches money. (The debug command doesn't charge; the probe confirms the balance doesn't move.)

## 3. Validation rules

Only `StorageStock` slots count (warehouses may also report input/output slots).

For each selected cargo type `C` with requested amount `N`:

| # | Check | Error shown (example) |
|---|---|---|
| 0 | Destination ≠ source, both still exist and belong to me | "Pick a different warehouse." |
| 1 | **Accepts the type**: at least one destination slot has `C` in `cargoTypes` (or is fixed to `C`) | "B has no storage for Fuel (needs a liquid tank)." |
| 2 | **Free container for the type**: among those slots, at least one either already holds `C`, or is empty and not fixed to another type | "B's liquid tanks are all in use by Oil. Empty one first." |
| 3 | **Space**: sum over usable slots of (`capacity` − current amount) ≥ `N` | "Not enough space for Fuel: 1,000 requested, 500 free." |
| 4 | Combined: several cargo types competing for the same empty slots | solved by planning slots for all rows together (below); the row that doesn't fit gets error 2 or 3 |

**Slot planning** (also used for the transfer itself), per cargo type, in this order:
1. Slots already holding `C` (fill to capacity).
2. Empty slots fixed to `C`.
3. Empty, unfixed slots that accept `C`; each claimed slot is reserved so a later row can't use it.

Errors are shown inline on the row and repeated in the summary and the confirm dialog, in plain words with the numbers (e.g. "Not enough space for Fuel: 1,000 requested, 500 free"). The player decides: cancel, or transfer only what fits (see section 2, step 4).

## 4. Transfer

1. Re-run validation at click time (stock changes while the dialog is open: trucks load and unload).
2. Build the slot plan, clipped to what fits if the player chose "Transfer what fits".
3. Send destination commands first (raise amounts), then source commands (lower amounts). Use `sendCommand` callbacks; if any destination command fails, put the amounts that already moved back and show "Transfer failed, nothing was moved". The move of what fits is still all-or-nothing.
4. Log every step as `[kesso247_warehouse_transfer] ...` in `stdout.txt`.

## 5. Files

```
src/kesso247_warehouse_transfer/
  mod.json                 # severityAdd/Remove "None" (no placed assets); not cosmetic: it changes game state
  strings.json             # en, de, es, zh_CN, + other game languages
  _metadata/modinfo.json   # "Warehouse Transfer (v1.0.0)", tags incl. Script Mod
  content/warehouse_transfer/gui/
    hook.lua               # adds the button to the warehouse window (wrapped, pcall, falls back)
    dialog.lua             # transfer dialog + confirm dialog
    model.lua              # pure logic: read stocks, validate, slot plan (no GUI, unit-tested)
    transfer.lua           # sends the commands, rollback
spec/model_spec.lua        # validation + slot planning cases
spec/package_spec.lua      # usual package guards
docs/testing.md            # in-game checklist
```

`model.lua` gets the warehouse data passed in as plain tables, so all of section 3 is covered by busted specs without the game.

## 6. Steps

1. **Repo skeleton** from Helicopter Maintenance (tools, spec support, package.json, CLAUDE.md, issue template).
2. **Probe mod** `.planning/probe/skessel_whtransfer_probe/`: console-friendly buttons that (a) dump a warehouse's `StockList` + counts to `stdout.txt`, (b) call `makeStockSetCargoAmountCmd` on one slot with +100 / −100, (c) try a mixed slot, an over-capacity amount and a fixed-type slot, (d) log what the GUI receives when the player clicks a warehouse (for pick on map), (e) log cargo quality before and after a set. Seb runs it in a test game; results go to `.planning/02-probe-results.md`. **Go / no-go here.**
3. Find the warehouse window recipe in `base/content/gui.zip` and the `.d.tl` types; note the hook point.
4. `model.lua` + specs (TDD).
5. Dialog + button hook + confirm dialog (fits / doesn't fit).
5b. Pick on map (after the list works; drop if the probe says it's costly).
6. Transfer + rollback.
7. strings.json, modinfo.json (4 languages, HTML), title card.
8. `npm test`, `tools/deploy.sh`, in-game checklist with Seb.

## 7. Decisions (Seb, 2026-12-20)

1. Doesn't fit → ask the player; show what fits and what doesn't; offer "Transfer what fits".
2. Pick the destination on the map if it isn't much more work; the list always stays.
3. Quality loss → warn, don't block.
4. Space check means: can't move 1,000 units into 500 free.
5. Screen layout: pick one of A, B or C from the mockups: https://claude.ai/artifact/NsoFoJTTEAA7BJDDniZLUy (confirm dialog and pick-on-map are shared by all three).
