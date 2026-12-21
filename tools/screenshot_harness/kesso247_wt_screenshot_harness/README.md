# WT Screenshot Harness (dev only, never upload)

Adds two buttons at the top of the screen: "Set up screenshot scene" and "Remove screenshot scene".
How to use it and what it builds: `docs/screenshots.md`, "Using the harness".

- `scene.lua`: the layout, the goods and the amounts (as a share of each slot's capacity).
- `harness.lua`: builds, fills and removes the scene with the game's own commands.
- `spec/screenshot_harness_spec.lua` checks the scene against the main mod's planner.

Log lines in `stdout.txt` start with `[kesso247_wt_screenshot_harness]`.
