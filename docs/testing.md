# Testing Warehouse Transfer in the game

Build 0.1.0, revision 10. Nobody has run this build in the game yet. It was written and tested
offline only (68 specs with stand-ins for the engine and the GUI). Use a throwaway save.

## Setup

1. Load a save with at least two of your warehouses that hold goods. Save it under a new name, for
   example `wt-test`. Use only that copy.
2. Unzip `kesso247_warehouse_transfer.zip` into
   `~/Library/Application Support/Steam/userdata/<steam id>/3493540/local/staging_area/`.
   You get the folder `staging_area/kesso247_warehouse_transfer/`.
3. Turn debug mode **off** (Settings → Advanced). Test A needs it off.
4. Turn on Warehouse Transfer in the mod list of `wt-test` and load the save.
5. Pause the game before each transfer. The mod reads the stock, and a running game changes it.

## A. The open question: does the stock command work with debug mode off?

- [ ] A1. The save loads. If the game refuses the mod, copy the error text.
- [ ] A2. In `crash_dump/stdout.txt`, find the lines that start with `[kesso247_warehouse_transfer]`.
      They appear after you see the mod button for the first time. Copy them. They say:
      `stock command: available` or `NOT available (...)`, the warehouse extension points, and
      whether the warehouse card is registered.
- [ ] A3. Open one of your warehouses. A **Transfer Stock** section shows right after Stocks, above Diagram,
      with a **Transfer Stock to Another Warehouse** button, in the look of the On the Map section.
      A button with a warehouse icon also shows in the mod buttons at the top of the screen, filled like the
      buttons next to it. Hovering shows "Warehouse Transfer: move goods between your warehouses."
- [ ] A4. Press Transfer Stock to Another Warehouse. The window opens without an error. If red text says "This game doesn't give mods the stock command",
      the command is missing with debug mode off. Write that down and go to B.
- [ ] A5. Otherwise select one good, type a small amount (10), select a destination that fits,
      press Review transfer, then Transfer. Write down the result text:
      "Moved 1 good(s)", "The game refused the stock command", or "accepted the stock command,
      but the amount did not change".
- [ ] A6. Open both warehouse windows. The destination has 10 more, the source has 10 less.
      The result says "Your money did not change".
- [ ] A7. Save, then load the save again. The new amounts stay.

## B. The same with debug mode on

Do this only if A4 or A5 failed.

- [ ] B1. Turn debug mode on, load `wt-test`, and do A4 to A7 again.

If the mod works only with debug mode on, the mod description must say so, and the mod can't go to
consoles. Tell me, and I'll change the description.

## C. The rules (with whichever mode works)

- [ ] C1. Partial fit: ask for more than the free space. The row says "Only X of Y fit" in amber.
      Review shows Will move and Won't move. Transfer what fits moves only X.
- [ ] C2. No storage: select a good that the destination has no slot for. The row says
      "<warehouse> has no storage for <good>".
- [ ] C3. Occupied: a destination whose only slot for the good holds a different good. The row says
      "Every slot for <good> in <dest> holds another good", then how much more fits if you replace
      the other good, and a **Replace and delete** button.
- [ ] C3b. Replace: press Replace and delete. The row warns that the other good will be deleted.
      Review lists it under Will be deleted. After Transfer, the slot holds the moved good, the
      other good is gone, and the result says "Deleted N <good> to make room".
- [ ] C1b. Partial fit: press **Move only X**. The amount changes to X and the row says "Fits."
- [ ] C4. Lock: a destination with an empty slot that takes several goods. After the transfer, that
      slot holds the good, and nothing else in the destination changed.
- [ ] C5. Shared slots: a warehouse whose goods sit in a shared (mixed) slot. A grey line says the
      mod can't move them. They are not in the list.
- [ ] C6. Pick on map: press Pick on map, then click a warehouse on the map. The window says
      "Picked <name> on the map". Write down if the transfer window stayed open, and if the
      clicked warehouse opened its own window.
- [ ] C7. The Transfer button at the top opens the window with a list of sources. Picking a source
      shows its goods.
- [ ] C8. Quality: look at the quality or age of the moved goods at the destination. The warning
      says they may not carry over. Write down what really happens.
- [ ] C9. Look and feel: write down anything that is cut off, overlaps, is too big for the
      screen, or has wrong colours. The layout was built without the game, so expect some of this.

## What to send me

1. The `[kesso247_warehouse_transfer]` lines from `stdout.txt` (copy the file before you start the
   game again).
2. A screenshot of the transfer window and of the confirm view.
3. Your notes for A4 to A7, B1 (if you did it), C6 and C8.

## Findings

- 2026-12-21, revision 1: the button opened the window, and the game UI reloaded with "ScrollArea does
  not accept a Layout as content". Fixed in revision 2 (the scroll areas take a Component). Seb asked
  for a section with a button like the game's "On the Map" section: done in revision 2.
- 2026-12-21, revision 2: the game stopped at start-up: "Error while using
  'kesso247_warehouse_transfer::/warehouse_transfer/window.script@ModButton'", with an empty error
  message. Likely cause: loading the game's content card module while the UI starts. Revision 3 loads
  it later and gives the top button its own script.
- 2026-12-21, revision 3: the window opened and a transfer ran. Vegetables (22) moved at no cost. Grain
  (22) into Bideford Mega Warehouse, which already held grain, failed: "accepted the stock command, but
  the amount did not change". Also: window at the top left, amounts not filled in, buttons look like
  links, layout looked poor. All addressed in revision 4; the grain cause is not known yet (the new
  log lines show the numbers).
- 2026-12-21, revision 4: "Recipe child must be a layout" on open. Fixed in revision 5.
- 2026-12-21, revision 5: the window looked better. Map pick worked; Review transfer then crashed with
  "Item of Component must be a layout". Review transfer ran past the window's right edge. Seb asked
  for cargo icons and for no way to change the source. All in revision 6.
- 2026-12-21, revision 6: clicking Transfer crashed with "The same node appears more than once in
  the graph". Our bug: a button's width (80, 130) slipped into layouts as an extra child, and the
  game showed node 80 or 130 (some other node) there. Fixed in revision 7.
- 2026-12-21, revision 7: the transfer worked perfectly. Seb: "No need to mention the money." Revision 8
  drops every money and cost line from the window.
- 2026-12-21, revision 8: Seb asked for Move only (set the amount to what fits), for replacing a slot
  that holds another good (with a warning that it is deleted), and for the section right after
  Stocks. All in revision 9.
- 2026-12-21, revision 9: Grain into Bideford Warehouse North said "only in shared slots", though two
  slots set to other goods take Grain in the game. Seb asked to pick each slot, with its good and
  amount shown. Revision 10. Seb also asked whether the warehouse loaded in / loaded out numbers can
  count the transfer: no known command does that; revision 10 logs the game's stock and cargo
  commands to check.
- 2026-12-21, revision 19: in the screenshot scene Crude oil said "no storage" though South has liquid
  slots, and goods slots could be offered for it. Seb also asked for less empty space and for the
  chosen warehouse at the top of the list. Revision 20.

## Revision 20 checks

- [ ] R1. Screenshot scene, all goods, North to South: Crude oil says "Every slot for Crude oil in
      South Depot holds another good" and offers slot 6 only (Fuel 500). Machines: no storage.
- [ ] R2. The chosen destination is first in the list, also when the search does not match it.
- [ ] R3. The window has no large empty area in the edit, review and result views. It stays on the
      screen when many goods are listed.
- [ ] R4. "SLOTS IN <dest>" shows every slot with its good, amount and bar.

Revision 20 in game (2026-12-21): R1 failed. Slots 4 and 6 were both offered for Crude oil, and after
"Use slot 4" Fuel said that every slot holds another good. The review had unequal boxes and empty
space above its buttons. Revision 21.

## Revision 21 checks

- [ ] S1. R1 again: only slot 6 is offered for Crude oil. Fuel: 250 of 400 fit.
- [ ] S2. Use slot 6: Crude oil fits, and Fuel still says 250 of 400.
- [ ] S3. Set Fuel to 0: slot 4 is offered for Crude oil as well.
- [ ] S4. Review: Will move and Won't move are the same height, and the buttons sit right under the text.
      `stdout.txt` has a "view confirm: W x H of the screen" line to compare with the window.

Revision 21 in game (2026-12-21): with no destination picked, the "To" column had empty space above the
warehouse list and around Pick on map. Revision 22.

## Revision 22 checks

- [ ] T1. No destination picked: the warehouse list sits right under Search warehouses, and any spare
      height is below the list. The same while picking on the map.
- [ ] T2. Destination picked, with the slot list taller than the goods: From starts at the top, level
      with To.

Revision 23 in game (2026-12-21): the gap was gone, but the warehouse list stopped after three rows with
empty space under it (a fixed limit of 186 px). Seb: "Can we make it as tall as we can?" Revision 24.

## Revision 24 checks

- [ ] U1. No destination chosen: the list shows all warehouses, or scrolls down to just above the buttons.
- [ ] U2. South Depot chosen: it is first, all its six slots show, and the list has the rest of the column.
- [ ] U3. The tallest window (all goods, a destination chosen) stays on the screen with its buttons.

Revision 24 in game (2026-12-21): Seb asked for no warehouse list once a destination is chosen, only that
warehouse, its slots and a "Change Warehouse" button. The goods rows were stretched. Revision 25.
U2 and R2 (the chosen warehouse first in the list) no longer apply.

## Revision 25 checks

- [ ] V1. Choosing a destination from the list or on the map shows only that warehouse and its slots.
- [ ] V2. Change Warehouse goes back to the list, with search and Pick on map. The amounts stay.
- [ ] V3. In each goods row the amount box lines up with All and None, and the status line sits right
      under them, before and after choosing a destination.

## Revision 26 checks

The window is translated into all 13 game languages. Long texts now wrap in Chinese and Japanese (no
spaces) and at the right width in Russian.

- [ ] W1. German or French: no button text is cut off, in the edit, review and result views.
- [ ] W2. Chinese or Japanese: long lines (Use slot 6, the shared slot note, the review warning) break inside
      their boxes, and no text runs past the window's edge.
- [ ] W3. Russian: long lines use the full width of the column.
- [ ] W4. The warehouse list: "slots free · fit fully" stays inside its button in every language checked.
- [ ] W5. English looks the same as in revision 25.

## Revision 33 checks (version 1.2.0)

New: Empty This Warehouse and Copy Slot Setup. Use a copy of a save. Seb approved the release on 2026-12-22;
the single checks were not reported back, so they are not ticked.

Copy Slot Setup:
- [ ] X1. Choose a source and a new, empty warehouse. Press Copy Slot Setup: the slots show in amber with
      their new goods. The warehouse's own window still shows the old setup.
- [ ] X2. Press Cancel, or "Don't copy slot setup": the warehouse's own window still shows the old setup.
- [ ] X3. Copy again, Review transfer: "Slots that change" lists every slot. Transfer: the slots are set and
      the goods are in them.
- [ ] X4. The same with all amounts at 0: the review asks about the slots only, and Copy slots sets them.
- [ ] X5. A destination with goods in some slots: those slots don't change. An empty slot that was set to
      another good shows as "change from ... (empty) to ...".
- [ ] X6. Copy, then Empty This Warehouse: that review lists the slots too.

Empty This Warehouse:
- [ ] Y1. A source with more of a good than one warehouse can take: the review splits it, nearest warehouse
      first. After Transfer, the amounts in each warehouse match the review.
- [ ] Y2. Choose a destination first, then Empty This Warehouse: that warehouse is number 1,
      marked "your chosen destination". The line above the list names all of them in order, and the distances
      look right on the map.
- [ ] Y3. Skip a warehouse: its goods go elsewhere or stay. Use again brings it back.
- [ ] Y4. Goods that fit nowhere are under "Stays in ..." with the reason.
- [ ] Y5. Do Y1 while paused, then unpause: the Warehouse tab's Incoming and Outgoing show the amounts, also
      for a good that went to two warehouses.
- [ ] Y6. The new buttons and both new views fit inside the window, with nothing cut off.

## Revision 38 checks (version 2.0.0)

New: the transfer cost, Undo Last Transfer and Find a Good. Use a copy of a save. Revision 37 is the same
with the new texts in English only.

Transfer cost (the money command has not run in the game yet):
- [ ] C1. Settings, Free: a transfer costs nothing and no view mentions a cost.
- [ ] C2. Settings, $100, then a transfer: the review shows the cost, and the money drops by that amount.
      Look in which row of the Finances window it appears (booked as "Other").
- [ ] C3. A transfer that costs more than you have: red lines in the review, and Transfer is off.
- [ ] C4. Save, load: the price is still set. Another save has its own.
- [ ] C5. With unlimited money, no cost shows and nothing is paid.
- [ ] C6. With K247 Control Panel: Warehouse Transfer is in its list, a price set there shows in this window and
      the other way round.
- [ ] C7. With K247 Control Panel (revision 39): the Settings button opens it at once on this mod's page, in front
      of this window, also when it was already open. This window stays on the transfer.
- [ ] C8. Without K247 Control Panel: the Settings button opens this mod's own settings.

Undo:
- [ ] D1. Transfer, then Undo: the goods are back in the source, and an empty slot the transfer set is as before.
- [ ] D2. The same with a cost: the refund is the full amount.
- [ ] D3. Let a truck load some of the goods first: the review says what comes back, and only that is refunded.
- [ ] D4. Empty a warehouse into two others, then Undo: everything comes back from both.
- [ ] D5. Load a save: Undo Last Transfer is off.

Find a Good:
- [ ] E1. The amounts and the room match the warehouses' own windows.
- [ ] E2. From here, To here, Start transfer: only that good is selected, with both warehouses set.
- [ ] E3. The same with Back in place of Start transfer (revision 40), and both show again in Find a Good.
- [ ] E4. Open the window from a warehouse without the good (revision 41): no From here is filled in, and the hint at
      the bottom is amber until one is chosen.
- [ ] E5. Open the window from warehouse A, find a good, press From here on B (revision 42): To here on A is filled in
      too, when A has room for the good.

Look:
- [ ] F1. The row of buttons at the top fits, and the window is not taller than the screen with many goods.
- [ ] F2. Empty This Warehouse and Clear end at the same right edge.
- [ ] F3. German or French: no button text is cut off.
