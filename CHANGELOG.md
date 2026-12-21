# Changelog

## v0.1.0 (not uploaded)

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
