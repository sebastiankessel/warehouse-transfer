# Warehouse Transfer: plan (v2)

Written in ASD-STE100 (Simplified Technical English).

This plan replaces plan v1 (commit `25c7f3f`, `docs/plan.md` on Seb's Mac). Plan v2 adds Seb's
in-game findings of 2026-12-21 (findings note and addendum) and the chosen layout A.

## 1. Goal

The mod moves goods from one warehouse to a different warehouse. The player selects the goods, the
amounts and the destination. The transfer is free. The mod does not move goods that do not fit.

## 2. Requirements (from Seb)

1. The player can move one good, some goods or all goods.
2. The player can move a part of a good or all of it.
3. The player selects the destination warehouse.
4. The mod checks these conditions for each good:
   - The destination has a storage slot that accepts the good.
   - That slot is empty, or it already holds the same good.
   - The slot has sufficient free space.
5. The mod shows each problem clearly, on the row of the good.
6. If a good does not fit fully, the mod shows the part that fits and the part that does not fit.
   The player then selects "Transfer what fits" or cancels.
7. The mod asks the player to confirm before it moves goods.
8. The transfer has no cost.
9. If moved goods can lose quality, the mod shows a warning. The mod does not block the transfer.
10. The player can select the destination on the map. The player can also select it from a list.

## 3. Layout (layout A, chosen by Seb)

1. The mod adds a "Transfer stock" card to the warehouse window.
2. The card opens the transfer window: goods on the left, destination on the right.
3. Each good row shows: name, amount in stock, amount to move, "All" and "0" buttons.
4. Under each row, a status line shows: fits (green), fits partly (amber), or the error (red).
5. The destination panel shows: "Pick on map", a search field and the list of warehouses.
6. The footer shows the totals, "No cost", "Cancel" and "Review transfer".
7. The confirm view shows "Will move", "Won't move" with the reason, and the quality warning.
8. The result view shows what moved and what did not move.
9. A second button in the mod button area (top of the screen) opens the same window without a source.
   The player then selects the source first. This button is a fallback. It works if the warehouse
   card does not show.

## 4. Engine facts (verified by Seb in game, 2026-12-21)

### 4.1 Mod loading

1. A TF3 mod uses `mod.json`, `_metadata/modinfo.json` and `content/`.
2. Development mods go into `<userdata>/staging_area/<mod folder>/`.
3. The log is `<userdata>/crash_dump/stdout.txt`.
4. Do not declare global variables. The validation stops the mod if a script declares a global.
5. `api.engine` is nil while the game validates mods. Use `api.engine` only in functions that run
   after a save loads.

### 4.2 Data model

1. `api.engine.forEachEntityWithComponent(fn, ComponentType.WAREHOUSE)` lists all warehouses.
2. `getComponent(e, WAREHOUSE)` gives `construction` and `stockList` (on warehouses, `stockList == e`).
3. `getComponent(stockList, STOCK_LIST).stocks` is a 1-based array. The engine stock id is `i - 1`.
4. Each stock (slot) has `type`, `cargoType`, `mixedTypes` and `capacity`.
5. `cargoType` is `-1` when the slot is not fixed. When the slot is fixed, `cargoType` is the cargo
   resource name (for example `::/cargos/grain/grain.cargo`). The mod also accepts a number.
6. `api.res.cargoTypeRep.find(resName)` gives the cargo type id. `getName(id)` gives the resource name.

### 4.3 Read calls (all verified)

1. `api.engine.system.simEntityAtStockSystem.getStockCount(stockList, stockId)`: all units in a slot.
2. `...getStockCountForCargoType(stockList, stockId, cargoTypeId)`: units of one good in a slot.
3. `api.engine.util.stock.getStockCargoTypes(stockList, stockId)`: the goods that a slot accepts.

### 4.4 Write calls and their limits

1. There is no command that moves cargo between stock lists.
2. `api.cmd.debug.makeStockSetCargoAmountCmd(stockList, stockId, amount, cargoType)` sets the amount
   in a slot. It ignores `cargoType` on slots that are not fixed. It uses the slot's fixed type, or
   the last type in the slot's list.
3. `api.cmd.makeStockListSetStocksCargoTypeCmd(stockList, { stockId }, cargoTypeId)` fixes (locks)
   a slot to one good. It works only if the good is in the slot's list. It deletes all cargo in the
   slot when the type changes. The engine ignores it on mixed slots.
4. `api.cmd.makeStockListDiscardCargoCmd` deletes all cargo in a slot. The mod does not use it.

### 4.5 Slot rules (from the addendum)

1. The mod ignores all slots with `mixedTypes == true`. They are not sources and not destinations.
   Reason: the engine cannot add a selected good to them, cannot lock them and cannot discard a part.
2. A slot with `mixedTypes == false` has one of three states:
   - Fixed: `cargoType` is a good. The mod can use it for that good.
   - Single-good, not fixed: the list of the slot has one good. The mod can use it for that good
     without a lock.
   - Configurable, not fixed: the list has more than one good. The mod can use it only when it is
     empty. The mod locks it to the good first.
3. The mod changes the type of a slot that is set to (or holds) a different good only when the
   player selects that slot ("Use slot N"). The window shows the good and its amount first. The
   lock deletes that good.
4. The game reports only the set good for a slot that is set to a good, and can do the same for a
   filled slot that is not set. The mod therefore reads the slot's own rule, a `CargoTypeSet`: a
   vanilla slot includes one cargo class (BULK, GOODS, LIQUID or FLATBED). If the rule is not
   readable, the mod takes the goods that share a class with the reported good, without UNIVERSAL.
   It never takes the goods of other slots (revisions 10 to 19 did, and that gave wrong "no storage"
   texts and wrong replace offers). The executor still checks the lock.

## 5. Transfer algorithm

For each selected good, in the order of the list. Step 2a runs for all goods first, then 2b and 2c,
so a slot that a selected good moves into is not offered to another good:

1. Read the source slots that hold the good (non-mixed slots only). Add their amounts.
2. Find destination slots in this order:
   a. Slots that are fixed to the good, or single-good slots of the good.
   b. Empty configurable slots whose list contains the good.
   c. Only when the player selects "Replace and delete" for the good: slots whose list contains
      the good and that hold exactly one other good. The lock deletes that other good. Show the
      amount that will be deleted before the player confirms.
3. Calculate the free space: `capacity - count` for each slot. Clamp the amount to the free space.
4. Mark a configurable slot as used. Another good in the same transfer cannot use it.
5. If the free space is 0, record the reason (see 6).

When the player confirms:

1. Read all slots again. If the result changed, show the confirm view again with the new numbers.
2. For each good, do these steps one after the other. Each step waits for the command callback.
   a. Lock each empty configurable destination slot. Make sure that the slot is now fixed.
      For a slot to replace: make sure that it holds only the other good, then lock it. If a
      later step fails, lock the slot to the other good again and set its amount back.
   b. Credit the destination first: read the count now, then set `count + amount`.
   c. Make sure that the count is correct.
   d. Debit the source: read the count now, then set `count - amount`.
   e. Make sure that the count is correct.
3. If a credit fails, set the credited slots back. Do not debit the source.
4. If a debit fails, set all slots of that good back to their earlier counts.
5. If an undo fails, show the slot and the numbers in the result view.
6. Record the player's money before and after. Show the difference.

## 6. Error and warning texts

| Case | Text |
|---|---|
| No non-mixed slot accepts the good | "<Destination> has no storage for <good>." |
| Only mixed slots accept it | "<Destination> takes <good> only in shared slots. The mod can't fill those." |
| All slots for the good hold other goods | "Every slot for <good> in <dest> holds another good." Then an offer: "Replace and delete". |
| There is a slot for the good, but it is full or taken in this transfer | "No free space for <good>." |
| Partial fit | "Only <free> of <requested> fit: not enough space." |
| Source holds good in a mixed slot | "<n> <good> sit in a shared slot. The mod can't move goods from shared slots." |
| Same warehouse | "Choose a different warehouse." |
| Stock command missing | "This game doesn't give mods the stock command." (see 7) |
| Command refused | "The game refused the stock command." |
| Quality warning | "Moved goods are created again at the destination. Their quality and age may not carry over." |

## 7. Open question: debug mode

`makeStockSetCargoAmountCmd` is in `api.cmd.debug`. We do not know if it works when
`debugMode = false`. Do not guess. The mod finds it out and tells the player:

1. If `api.cmd.debug` or the function is missing, the window shows an error. "Review transfer" is
   disabled.
2. If making the command fails, the mod shows the error text.
3. If the callback reports `success = false`, the mod shows "The game refused the stock command".
4. If the callback reports success but the count did not change, the mod shows the same error.
5. Each of these cases writes a `[kesso247_warehouse_transfer]` line to `stdout.txt`.

Seb tests this in a throwaway save (see `docs/testing.md`). If the command works only with debug
mode on, the mod description must say "needs debug mode". That also blocks console publishing.

## 8. Not in this build

1. Coloured outlines on the map while picking. "Pick on map" uses the next warehouse click.
2. Distances in the destination list.
3. Feature cards (2.png, ...).

The in-game texts are in all 13 game languages since revision 26; `python3 tools/check_strings.py` checks them.

## 9. Files

```
src/kesso247_warehouse_transfer/
  mod.json, _content.json, strings.json, _metadata/modinfo.json
  content/warehouse_transfer/
    log.lua              log lines with the mod id
    model.lua            reads warehouses and slots (api.engine)
    planner.lua          pure logic: what fits where, and why not
    executor.lua         sends the commands, checks, undoes
    window.script.lua    window, warehouse card, mod button (React)
    card.res.lua         react-plugin ::WarehouseEowExtensionPoint
    button.res.lua       react-plugin ::MainModButtonAreaExtension
spec/                    planner, executor, model and package specs (fengari)
tools/                   deploy.sh, lua/run_specs.js, lua/busted.lua
docs/plan.md, docs/testing.md
```
