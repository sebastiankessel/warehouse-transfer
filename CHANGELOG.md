# Changelog

Newest first. The first release has no entry; entries start with the first version after it. The
mod's name shows only vX.Y; the full vX.Y.Z goes here and in each description's changelog.

## v1.2.0 (revision 33, uploaded 2026-12-22)

- **Empty This Warehouse** moves everything out in one go, split across several warehouses if one can't
  hold it all: the chosen destination first, then the nearest ones. A review shows where everything goes,
  by name and in fill order with the distance, and what stays, and each warehouse can be skipped. It never replaces the good in a slot.
- **Copy Slot Setup** sets the destination's empty slots to the same goods as the source, as part of the
  transfer: the window shows the new setup in amber, and nothing changes until the review is confirmed.
  If the transfer then moves nothing, the slots go back. Slots with goods in them never change.

## v1.1.0 (revisions 29 and 30, uploaded by 2026-12-22)

- The button at the top of the screen shows an icon, a warehouse with an arrow, instead of the word
  Transfer. Hover over it to see what it does.

## v0.1.0 (not uploaded)

Revision 10:
- Fix: slots set to another good were not offered (Grain showed "only in shared slots"). The game
  reports only the set good for such a slot, so the mod now takes the goods of the warehouse's
  other slots of the same stock type. The lock command still checks it.
- Each slot set to another good is offered on its own, with its good and amount: **Use slot N**
  and **Keep slot N as it is**. Empty slots set to another good are asked about too; the mod no
  longer changes them silently. Review lists the slots that change.
- The log lists every slot (type, set good, goods it takes) and the game's stock and cargo commands.

Revision 9:
- A good that fits only in part gets a **Move only N** button that sets the amount to what fits.
- A destination slot that could take the good but holds one other good can be replaced: the row
  shows how much more would fit and warns that all of the other good in that slot is deleted.
  **Replace and delete** uses it, **Don't replace** takes it back. Review lists what will be
  deleted, and the result says what was deleted. If a later step fails, the slot gets its old good
  and amount back.
- The Transfer Stock section now sits right after Stocks, above the Diagram (statistics) section.

Revision 8:
- The window no longer talks about money: no "No cost" in the footer, review or tooltips, and no
  money line after a transfer.

Revision 7:
- Fix: clicking Transfer dropped the game UI ("The same node appears more than once in the graph").
  A helper returned a button's width as a second value. In the goods rows and the All goods / Clear
  bar that number became an extra layout child, and the game read it as a node id. The spec mock now
  refuses any layout child that is not a node.

Revision 6:
- Fix: Review transfer dropped the game UI ("Item of Component must be a layout").
- Each good shows the game's cargo icon next to its name (also in review and result).
- The source can't be changed in the window.
- The footer buttons stay inside the window.

Revision 5:
- Fix: revision 4's window dropped the game UI ("Recipe child must be a layout"). The spec mock now
  enforces that rule too.

Revision 4:
- The window opens centred (it measures itself once, then opens again in the middle).
- Every good starts with its whole stock filled in. Clear sets all to 0, All goods fills them again.
- All actions are game buttons; Review transfer, Transfer and Done use the primary style.
- New look: each good in its own panel, fixed sizes, All and None next to the amount.
- A set that the slot doesn't show yet is sent again (twice at most, same target). Every set logs
  before, target and after. The error names the numbers.

Revision 3:
- Fix: the game stopped at start-up with "Error while using ...window.script@ModButton".
  The top button now has its own small script that loads the window only on the first click, and
  the content card module is loaded only when a warehouse window draws.

Revision 2:
- Fix: the window crashed the game UI on open ("ScrollArea does not accept a Layout as content").
- The warehouse window shows a Transfer Stock section with one button, like the game's own sections.

Revision 1:

- First build: Transfer stock card in the warehouse window, Transfer button in the mod button area,
  side-by-side transfer window (layout A), confirm and result views, pick on map.
