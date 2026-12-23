local planner = require("kesso247_warehouse_transfer::/warehouse_transfer/planner.lua")
local S = require("slots")

local GRAIN, FUEL, OIL, LIVESTOCK, TOOLS, STONE = 1, 10, 11, 12, 13, 24

local function req(cargo, amount) return { cargo = cargo, amount = amount } end

describe("planner.kind", function()
	it("names the five slot kinds", function()
		assert.equal("mixed", planner.kind(S.slot(0, { mixed = true, holds = { GRAIN, FUEL } })))
		assert.equal("fixed", planner.kind(S.slot(0, { fixed = GRAIN })))
		assert.equal("single", planner.kind(S.slot(0, { holds = { GRAIN } })))
		assert.equal("configurable", planner.kind(S.slot(0, { holds = { GRAIN, STONE } })))
		assert.equal("unlocked", planner.kind(S.slot(0, { holds = { GRAIN, STONE }, counts = { [STONE] = 5 } })))
	end)
end)

describe("planner.sourceGoods", function()
	it("offers goods of usable slots and keeps goods of shared slots apart", function()
		local src = S.warehouse(1, {
			S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 300 } }),
			S.slot(1, { holds = { GRAIN }, counts = { [GRAIN] = 200 } }),
			S.slot(2, { mixed = true, holds = { FUEL, OIL }, counts = { [FUEL] = 40, [OIL] = 0 } }),
		})
		local s = planner.sourceGoods(src)
		assert.equal(1, #s.goods)
		assert.equal(500, s.goods[1].amount)
		assert.equal(2, #s.goods[1].slots)
		assert.equal(40, s.stuck[FUEL])
		assert.is_nil(s.stuck[OIL])
	end)
end)

describe("planner.plan", function()
	local src
	before_each(function()
		src = S.warehouse(1, {
			S.slot(0, { fixed = GRAIN, capacity = 2000, counts = { [GRAIN] = 1200 } }),
			S.slot(1, { fixed = TOOLS, counts = { [TOOLS] = 300 } }),
			S.slot(2, { fixed = FUEL, capacity = 2000, counts = { [FUEL] = 1000 } }),
			S.slot(3, { fixed = OIL, counts = { [OIL] = 400 } }),
			S.slot(4, { fixed = LIVESTOCK, counts = { [LIVESTOCK] = 80 } }),
		})
	end)

	it("moves a good that fits into a slot for it", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 800, counts = { [GRAIN] = 300 } }),
			S.slot(1, { holds = { GRAIN, STONE }, capacity = 1000 }) })
		local p = planner.plan(src, dst, { req(GRAIN, 1200) })
		local g = p.goods[1]
		assert.equal("ok", g.status)
		assert.equal(1200, g.moved)
		assert.same({ { stockId = 0, lock = false, add = 500 }, { stockId = 1, lock = true, add = 700 } }, g.credits)
		assert.same({ { stockId = 0, take = 1200 } }, g.debits)
		assert.equal(1, p.moving)
		assert.equal(0, p.problems)
	end)

	it("moves part of a good when the space runs out (1000 asked, 500 free)", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = FUEL, capacity = 500 }) })
		local g = planner.plan(src, dst, { req(FUEL, 1000) }).goods[1]
		assert.equal("partial", g.status)
		assert.equal("partial", g.reason)
		assert.equal(500, g.moved)
		assert.equal(1000, g.requested)
		assert.same({ { stockId = 2, take = 500 } }, g.debits)
	end)

	it("says when the destination has no storage for the good", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN }) })
		local g = planner.plan(src, dst, { req(LIVESTOCK, 80) }).goods[1]
		assert.equal("none", g.status)
		assert.equal("no_storage", g.reason)
		assert.equal(0, g.moved)
		assert.same({}, g.debits)
	end)

	it("says when only shared slots take the good", function()
		local dst = S.warehouse(2, { S.slot(0, { mixed = true, holds = { LIVESTOCK, GRAIN } }) })
		assert.equal("mixed_only", planner.plan(src, dst, { req(LIVESTOCK, 80) }).goods[1].reason)
	end)

	it("never uses a slot that holds another good", function()
		local dst = S.warehouse(2, {
			S.slot(0, { fixed = FUEL, holds = { FUEL, OIL }, counts = { [FUEL] = 10 } }),
			S.slot(1, { holds = { FUEL, OIL }, counts = { [FUEL] = 5 } }),
		})
		local g = planner.plan(src, dst, { req(OIL, 400) }).goods[1]
		assert.equal("occupied", g.reason)
		assert.same({}, g.credits)
	end)

	it("gives an empty configurable slot to the first good only", function()
		local dst = S.warehouse(2, { S.slot(0, { holds = { FUEL, OIL }, capacity = 5000 }) })
		local p = planner.plan(src, dst, { req(FUEL, 1000), req(OIL, 400) })
		assert.equal("ok", p.goods[1].status)
		assert.is_true(p.goods[1].credits[1].lock)
		assert.equal("full", p.goods[2].reason) -- its slot is taken in this transfer, by no other good before
	end)

	it("uses a single-good slot without a lock", function()
		local dst = S.warehouse(2, { S.slot(0, { holds = { TOOLS }, capacity = 500 }) })
		local g = planner.plan(src, dst, { req(TOOLS, 300) }).goods[1]
		assert.same({ { stockId = 0, lock = false, add = 300 } }, g.credits)
	end)

	it("switches an empty slot that is locked to another good once the player chose it", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 500 }) })
		assert.equal("none", planner.plan(src, dst, { req(OIL, 400) }).goods[1].status)
		local g = planner.plan(src, dst, { { cargo = OIL, amount = 400, overwrite = { [0] = true } } }).goods[1]
		assert.equal("ok", g.status)
		assert.same({ { stockId = 0, lock = true, add = 400, wipe = { cargo = FUEL, amount = 0 } } }, g.credits)
	end)

	it("keeps a slot for its own good, whatever the order, and says no space when all of it is taken", function()
		local function dst()
			return S.warehouse(2, {
				S.slot(3, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 500, counts = { [FUEL] = 250 } }),
				S.slot(5, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 500, counts = { [FUEL] = 500 } }),
			})
		end
		for _, order in ipairs({ { OIL, FUEL }, { FUEL, OIL } }) do
			local requests = {}
			for i, c in ipairs(order) do requests[i] = { cargo = c, amount = 400, overwrite = c == OIL and { [3] = true } or nil } end
			local by = {}
			for i, g in ipairs(planner.plan(src, dst(), requests).goods) do
				assert.equal(order[i], g.cargo)
				by[g.cargo] = g
			end
			assert.equal(250, by[FUEL].moved)
			assert.equal("partial", by[FUEL].reason)
			assert.equal("occupied", by[OIL].reason)
			assert.same({}, by[OIL].wipes) -- slot 4 stays Fuel's, though it was chosen before
			assert.equal(1, #by[OIL].overwritable)
			assert.equal(5, by[OIL].overwritable[1].stockId)
		end
		local g = planner.plan(src, S.warehouse(2, {
			S.slot(0, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 500, counts = { [FUEL] = 500 } }),
			S.slot(1, { fixed = OIL, holds = { FUEL, OIL }, capacity = 500, counts = { [OIL] = 5 } }),
		}), { req(FUEL, 10) }).goods[1]
		assert.equal("full", g.reason) -- one slot is Fuel's, so not every slot holds another good
		assert.equal(1, g.overwritable[1].stockId)
		-- a slot the player gave to one good is not offered to another, planned before it
		local p = planner.plan(src, S.warehouse(2, {
			S.slot(0, { fixed = TOOLS, holds = { TOOLS, FUEL, OIL }, capacity = 500, counts = { [TOOLS] = 5 } }),
		}), { req(FUEL, 10), { cargo = OIL, amount = 10, overwrite = { [0] = true } } })
		assert.equal("occupied", p.goods[1].reason)
		assert.same({}, p.goods[1].overwritable)
		assert.equal("ok", p.goods[2].status)
	end)

	it("says when the slots for the good are full", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = TOOLS, capacity = 100, counts = { [TOOLS] = 100 } }) })
		assert.equal("full", planner.plan(src, dst, { req(TOOLS, 10) }).goods[1].reason)
	end)

	it("takes the moved amount from several source slots in order", function()
		local s2 = S.warehouse(1, {
			S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 60 } }),
			S.slot(1, { fixed = GRAIN, counts = { [GRAIN] = 70 } }),
		})
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 1000 }) })
		local g = planner.plan(s2, dst, { req(GRAIN, 100) }).goods[1]
		assert.same({ { stockId = 0, take = 60 }, { stockId = 1, take = 40 } }, g.debits)
	end)

	it("clamps a request to what the source holds", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = TOOLS, capacity = 1000 }) })
		local g = planner.plan(src, dst, { req(TOOLS, 999) }).goods[1]
		assert.equal(300, g.requested)
		assert.equal(300, g.moved)
	end)

	it("refuses the source warehouse as destination", function()
		local g = planner.plan(src, src, { req(TOOLS, 10) }).goods[1]
		assert.equal("same", g.reason)
		assert.equal("none", g.status)
	end)

	it("leaves out goods with amount 0", function()
		local dst = S.warehouse(2, {})
		assert.equal(0, #planner.plan(src, dst, { req(TOOLS, 0) }).goods)
	end)

	it("compares plans", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = TOOLS, capacity = 1000 }) })
		local a = planner.plan(src, dst, { req(TOOLS, 100) })
		local b = planner.plan(src, dst, { req(TOOLS, 100) })
		local c = planner.plan(src, dst, { req(TOOLS, 50) })
		assert.is_true(planner.same(a, b))
		assert.is_false(planner.same(a, c))
	end)
end)

describe("planner.slotSummary", function()
	it("counts usable and free slots, without shared ones", function()
		local w = S.warehouse(2, {
			S.slot(0, { fixed = TOOLS, counts = { [TOOLS] = 1 } }),
			S.slot(1, { holds = { FUEL, OIL } }),
			S.slot(2, { mixed = true, holds = { FUEL } }),
		})
		assert.same({ usable = 2, free = 1 }, planner.slotSummary(w))
	end)
end)

describe("planner.plan with a slot that holds another good", function()
	local src, dst
	before_each(function()
		src = S.warehouse(1, { S.slot(0, { fixed = OIL, capacity = 2000, counts = { [OIL] = 400 } }) })
		dst = S.warehouse(2, {
			S.slot(0, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 300, counts = { [FUEL] = 120 } }),
		})
	end)

	it("offers the slot and moves nothing while the player has not agreed", function()
		local g = planner.plan(src, dst, { req(OIL, 400) }).goods[1]
		assert.equal("none", g.status)
		assert.equal("occupied", g.reason)
		assert.same({ { stockId = 0, cargo = FUEL, amount = 120, room = 300 } }, g.overwritable)
		assert.same({}, g.credits)
		assert.same({}, g.wipes)
	end)

	it("uses the slot and lists what it deletes when the player agreed", function()
		local p = planner.plan(src, dst, { { cargo = OIL, amount = 400, overwrite = { [0] = true } } })
		local g = p.goods[1]
		assert.equal("partial", g.status)
		assert.equal(300, g.moved)
		assert.same({ { stockId = 0, lock = true, add = 300, wipe = { cargo = FUEL, amount = 120 } } }, g.credits)
		assert.same({ { cargo = FUEL, amount = 120 } }, planner.deletions(p))
		assert.same({ { stockId = 0, cargo = FUEL, amount = 120 } }, g.wipes)
		assert.same({}, g.overwritable)
	end)

	it("never offers a slot another good of the same plan fills", function()
		src.slots[2] = S.slot(1, { fixed = FUEL, counts = { [FUEL] = 50 } })
		local p = planner.plan(src, dst, { req(FUEL, 50), { cargo = OIL, amount = 100, overwrite = { [0] = true } } })
		assert.equal("ok", p.goods[1].status)
		assert.equal("none", p.goods[2].status)
		assert.same({}, p.goods[2].wipes)
	end)

	it("sees a change in what a plan deletes", function()
		local a = planner.plan(src, dst, { { cargo = OIL, amount = 100, overwrite = { [0] = true } } })
		dst.slots[1].counts[FUEL] = 150
		dst.slots[1].count = 150
		local b = planner.plan(src, dst, { { cargo = OIL, amount = 100, overwrite = { [0] = true } } })
		assert.is_false(planner.same(a, b))
	end)
end)

describe("planner.plan with slots set to another good", function()
	local src
	before_each(function()
		src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, capacity = 2000, counts = { [GRAIN] = 64 } }) })
	end)

	it("offers each slot on its own, with its good and amount, and uses only the chosen one", function()
		local dst = S.warehouse(2, {
			S.slot(0, { fixed = FUEL, holds = { FUEL, GRAIN }, capacity = 100, counts = { [FUEL] = 30 } }),
			S.slot(1, { fixed = OIL, holds = { OIL, GRAIN }, capacity = 100 }),
			S.slot(2, { mixed = true, holds = { GRAIN, STONE } }),
		})
		local g = planner.plan(src, dst, { req(GRAIN, 64) }).goods[1]
		assert.equal("occupied", g.reason)
		assert.same({ { stockId = 0, cargo = FUEL, amount = 30, room = 64 }, { stockId = 1, cargo = OIL, amount = 0, room = 64 } },
			g.overwritable)
		g = planner.plan(src, dst, { { cargo = GRAIN, amount = 64, overwrite = { [1] = true } } }).goods[1]
		assert.equal("ok", g.status)
		assert.same({ { stockId = 1, cargo = OIL, amount = 0 } }, g.wipes)
		assert.same({}, g.overwritable)
	end)

	it("never changes an empty slot set to another good without asking", function()
		local dst = S.warehouse(2, { S.slot(0, { fixed = OIL, holds = { OIL, GRAIN }, capacity = 100 }) })
		local g = planner.plan(src, dst, { req(GRAIN, 64) }).goods[1]
		assert.equal("none", g.status)
		assert.same({}, g.credits)
		assert.equal(1, #g.overwritable)
	end)
end)

describe("planner.planEmpty", function()
	it("splits a good across warehouses in their order (1000 Fuel: 500 and 500)", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = FUEL, capacity = 600, counts = { [FUEL] = 600 } }),
			S.slot(1, { fixed = FUEL, capacity = 600, counts = { [FUEL] = 400 } }) })
		local south = S.warehouse(2, { S.slot(0, { fixed = FUEL, capacity = 500 }) })
		local east = S.warehouse(3, { S.slot(0, { holds = { FUEL, OIL }, capacity = 800 }) })
		local e = planner.planEmpty(src, { south, east })
		assert.equal(1000, e.moved)
		assert.same({}, e.left)
		assert.equal(2, #e.legs)
		assert.equal(500, e.legs[1].plan.goods[1].moved)
		assert.same({ { stockId = 0, take = 500 } }, e.legs[1].plan.goods[1].debits)
		assert.same({ { stockId = 0, take = 100 }, { stockId = 1, take = 400 } }, e.legs[2].plan.goods[1].debits)
		assert.equal(600, src.slots[1].count) -- the model it was given is not changed
		assert.equal(600, src.slots[1].counts[FUEL])
	end)

	it("says why goods stay, and never replaces another good", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = FUEL, counts = { [FUEL] = 90 } }),
			S.slot(1, { fixed = GRAIN, counts = { [GRAIN] = 50 } }), S.slot(2, { fixed = TOOLS, counts = { [TOOLS] = 5 } }) })
		local a = S.warehouse(2, { S.slot(0, { fixed = FUEL, capacity = 60 }),
			S.slot(1, { fixed = STONE, holds = { STONE, GRAIN } }) })
		local e = planner.planEmpty(src, { a, S.warehouse(3, {}) })
		assert.equal(60, e.moved)
		assert.equal(1, #e.legs)
		assert.same({ { cargo = FUEL, amount = 30, reason = "full" }, { cargo = GRAIN, amount = 50, reason = "occupied" },
			{ cargo = TOOLS, amount = 5, reason = "no_storage" } }, e.left)
	end)

	it("keeps everything when no warehouse is left to use", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = FUEL, counts = { [FUEL] = 90 } }) })
		local e = planner.planEmpty(src, {})
		assert.equal(0, #e.legs)
		assert.same({ { cargo = FUEL, amount = 90, reason = "no_storage" } }, e.left)
	end)

	it("compares two results", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = FUEL, counts = { [FUEL] = 90 } }) })
		local a, b = S.warehouse(2, { S.slot(0, { fixed = FUEL }) }), S.warehouse(3, { S.slot(0, { fixed = FUEL }) })
		assert.is_true(planner.sameEmpty(planner.planEmpty(src, { a }), planner.planEmpty(src, { a })))
		assert.is_false(planner.sameEmpty(planner.planEmpty(src, { a }), planner.planEmpty(src, { b })))
	end)
end)

describe("planner.planSlots", function()
	it("sets empty slots like the source, one for each of its slots", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN }), S.slot(1, { fixed = GRAIN }), S.slot(2, { fixed = FUEL }) })
		local dst = S.warehouse(2, { S.slot(0, { holds = { GRAIN, STONE } }), S.slot(1, { holds = { GRAIN, STONE } }),
			S.slot(2, { holds = { FUEL, OIL } }) })
		local p = planner.planSlots(src, dst)
		assert.same({ { stockId = 0, to = GRAIN }, { stockId = 1, to = GRAIN }, { stockId = 2, to = FUEL } }, p.changes)
		assert.same({}, p.missing)
	end)

	it("counts slots that are already right, and leaves slots with goods alone", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN }), S.slot(1, { fixed = FUEL }) })
		local dst = S.warehouse(2, { S.slot(0, { holds = { GRAIN, STONE } }), S.slot(1, { fixed = GRAIN, counts = { [GRAIN] = 5 } }),
			S.slot(2, { fixed = OIL, holds = { OIL, FUEL }, counts = { [OIL] = 7 } }) })
		local p = planner.planSlots(src, dst)
		assert.same({}, p.changes)
		assert.same({ { cargo = FUEL, slots = 1 } }, p.missing)
	end)

	it("takes a slot that isn't set before one that is, and says what it was set to", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN }) })
		local set = S.slot(0, { fixed = STONE, holds = { STONE, GRAIN } })
		local p = planner.planSlots(src, S.warehouse(2, { set, S.slot(1, { holds = { GRAIN, STONE } }) }))
		assert.same({ { stockId = 1, to = GRAIN } }, p.changes)
		p = planner.planSlots(src, S.warehouse(2, { set }))
		assert.same({ { stockId = 0, from = STONE, to = GRAIN } }, p.changes)
	end)

	it("ignores shared slots and source slots without a good", function()
		local src = S.warehouse(1, { S.slot(0, { mixed = true, holds = { GRAIN } }), S.slot(1, { holds = { GRAIN, STONE } }) })
		assert.equal(0, planner.planSlots(src, S.warehouse(2, { S.slot(0, { holds = { GRAIN, STONE } }) })).wanted)
		src = S.warehouse(1, { S.slot(0, { fixed = GRAIN }) })
		local p = planner.planSlots(src, S.warehouse(2, { S.slot(0, { mixed = true, holds = { GRAIN } }) }))
		assert.same({}, p.changes)
		assert.equal(1, #p.missing)
	end)
end)
