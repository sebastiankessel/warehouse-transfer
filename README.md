# Warehouse Transfer

A Transport Fever 3 mod by Kesso247: move goods from one of your warehouses to another. Transfers are free unless the player sets a cost.
It checks that the destination has a slot for each good, that the slot is free or holds the same
good, and that there is space. It shows what fits, what doesn't and why, and asks before it moves
anything. It can also empty a warehouse into several others, copy a slot setup,
undo the last transfer, and show which warehouses hold a good or have room for it.

Status: version 2.0.0 (revision 38), not uploaded yet. See `docs/testing.md` for the in-game checks.

## Layout

```
src/kesso247_warehouse_transfer/   the mod (folder name == modId)
docs/plan.md                       the plan (ASD-STE100)
docs/testing.md                    the in-game checklist
spec/                              specs (npm test): planner, executor, window, package rules
tools/deploy.sh                    copy the mod into the staging area (--remove takes it out)
tools/lua/                         spec runner on fengari
```

## Commands

- `npm install` once, then `npm test`.
- `tools/deploy.sh` stages the mod for the game.

## License

MIT, see `LICENSE`. The spec tooling comes from UI Overhaul by maxblan (MIT), see
`THIRD_PARTY_NOTICES.md`.
