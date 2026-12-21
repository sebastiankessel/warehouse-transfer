--- What the screenshot scene looks like: pure data and arithmetic, no engine calls (specs run it).
local scene = {}

-- Slot ids of the vanilla warehouse, from base/content/warehouses.zip, warehouse.script.lua
-- (EncodeSlotId): 10 * (250000 * (y + 250) + (x + 250)) + type, with type 0 = "warehouse_large".
function scene.slotId(x, y)
	return 10 * (250000 * (y + 250) + (x + 250))
end

-- A large module is 4 grid cells (32 m) wide. The first one sits at (0, 3), behind the entrance;
-- its neighbors are 4 cells to the side and 4 cells back.
local POSITIONS = { { -4, 3 }, { 0, 3 }, { 4, 3 }, { -4, 7 }, { 0, 7 }, { 4, 7 } }

-- The game numbers the stocks in the order of the slot ids, which is the order of POSITIONS.
-- Per slot: `class` (module), `goods` (the first one the slot takes is used), `fill` (share of the
-- slot's capacity), `lock` (set the slot to the good first). No goods = empty.
-- `lastOfList`: filled without a lock. The game then uses the last good of the slot's own list
-- (docs/plan.md 4.4). Such a slot reports every liquid, so the window can offer to replace it; a slot
-- set to Fuel reports only Fuel.
-- `notLastOfList`: a good that slot does not hold.
local TOOLS = { "tools", "furniture", "clothes" }
local FUEL = { "fuel", "chemicals", "dyes" }
scene.depots = {
	-- South first: North's last good depends on what South's unlocked slot got
	{ key = "south", name = "South Depot", dx = 60, slots = {
		{ class = "bulk" },
		{ class = "bulk" },
		{ class = "goods" },
		{ class = "liquid", goods = FUEL, fill = 0.5, lock = true },
		{ class = "goods" },
		{ class = "liquid", lastOfList = true, fill = 1 },
	} },
	{ key = "north", name = "North Depot", dx = -60, slots = {
		{ class = "bulk", goods = { "grain", "coal", "stone" }, fill = 1, lock = true },
		{ class = "bulk", goods = { "grain", "coal", "stone" }, fill = 0.8, lock = true },
		{ class = "goods", goods = TOOLS, fill = 0.6, lock = true },
		{ class = "liquid", goods = FUEL, fill = 0.8, lock = true },
		{ class = "flatbed", goods = { "machines", "planks", "steel" }, fill = 0.1, lock = true },
		{ class = "liquid", goods = { "crude_oil", "chemicals", "dyes", "rubber" }, notLastOfList = true, fill = 0.8, lock = true },
	} },
}

function scene.moduleName(class, year)
	return "::/warehouses/wh_" .. (year < 1940 and "era_a_" or "") .. class .. ".module"
end

--- slot id -> module class
function scene.modules(depot)
	local out = {}
	for i, slot in ipairs(depot.slots) do
		out[scene.slotId(POSITIONS[i][1], POSITIONS[i][2])] = slot.class
	end
	return out
end

function scene.cargoName(short) return "::/cargos/" .. short .. "/" .. short .. ".cargo" end

function scene.amount(slot, capacity)
	return math.floor(capacity * (slot.fill or 0) + 0.5)
end

-- The ground both depots need, around the middle of the scene. Each depot reaches from 52 m left to
-- 52 m right, and from its street side (18 m in front of its origin) to 76 m behind the origin.
scene.ORIGIN_DY = -29
scene.HALF_X = 112
scene.HALF_Y = 47
scene.CLEAR_RADIUS = 125 -- a circle around that rectangle
scene.MAX_SLOPE = 6 -- meters between the lowest and the highest point

--- Points to look at when checking a site, every ~16 m.
function scene.samplePoints(cx, cy)
	local out = {}
	for i = -7, 7 do
		for j = -3, 3 do
			out[#out + 1] = { cx + i * scene.HALF_X / 7, cy + j * scene.HALF_Y / 3 }
		end
	end
	return out
end

--- Sites to try, nearest first: the camera's point, then rings around it, up to 1.5 km away.
function scene.candidates(cx, cy)
	local out = { { cx, cy } }
	for ring = 1, 15 do
		local r = ring * 100
		local n = 6 * ring
		for k = 0, n - 1 do
			local a = 2 * math.pi * k / n
			out[#out + 1] = { cx + r * math.cos(a), cy + r * math.sin(a) }
		end
	end
	return out
end

return scene
