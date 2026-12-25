--- The player's settings, kept in this mod's GUI save data, so each save has its own:
-- { v = 1, cost = money per moved unit }. Read once, on the first question. A cost that isn't one of
-- settings.COSTS counts as free. When the save can't be read, everything has its default and nothing
-- is written, so the save keeps what it had.
local MOD = "kesso247_warehouse_transfer"
local log = require(MOD .. "::/warehouse_transfer/log.lua")

local settings = {}

--- Money per unit; the first is the default. For comparison: delivering a unit pays about 3,000 to
-- 5,000 (docs/testing.md, the income tests).
settings.COSTS = { 0, 100, 250, 500 }

local data
local readFailed = false
local revision = 0

local function known(cost)
	for _i, c in ipairs(settings.COSTS) do if c == cost then return c end end
	return settings.COSTS[1]
end

local function load()
	if data then return data end
	local ok, stored = pcall(function() return api.gui.game.getGuiSaveData(MOD) end)
	readFailed = not ok
	if not ok then log.once("could not read the settings: " .. tostring(stored)) end
	data = {}
	if ok and type(stored) == "table" then
		for k, v in pairs(stored) do data[k] = v end
	end
	data.cost = known(tonumber(data.cost))
	return data
end

--- What moving one unit costs; 0 is free.
function settings.cost() return load().cost end

--- Whether the save could not be read: then the settings can't be changed.
function settings.failed() load() return readFailed end

--- A number that goes up with every change, for what is drawn from the settings.
function settings.revision() return revision end

--- Sets the cost per unit. False when nothing changed or the save can't keep it.
function settings.setCost(cost)
	local d = load()
	if readFailed or known(cost) ~= cost or cost == d.cost then return false end
	local copy = {}
	for k, v in pairs(d) do copy[k] = v end
	copy.v, copy.cost = 1, cost
	local ok, err = pcall(function() api.gui.game.setGuiSaveData(MOD, copy) end)
	if not ok then
		log.info("could not save the settings: " .. tostring(err))
		return false
	end
	data = copy
	revision = revision + 1
	log.info("transfer cost per unit: " .. cost)
	return true
end

return settings
