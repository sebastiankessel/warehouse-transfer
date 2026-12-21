-- counters.lua only reads and logs: it must never raise and never send a command.
local mock = require("mock_game")

local function captured(fn)
	local lines, saved = {}, print
	print = function(s) lines[#lines + 1] = s end -- luacheck: ignore 121
	local ok, err = pcall(fn)
	print = saved -- luacheck: ignore 121
	assert.truthy(ok, tostring(err))
	return table.concat(lines, "\n")
end

describe("counters", function()
	local counters
	before_each(function()
		mock.reset()
		mock.warehouse(100, "Riverside Depot", { { fixed = 1, capacity = 100, n = { [1] = 10 } } })
		api.type.ComponentType.LOG_BOOK = 55
		api.engine.util.logbook = {
			getLogValuePerYear = function() return 12 end,
			getLogValueMostRecent = function() return 40 end,
		}
		api.engine.util.stock.getCargoLogValueDiffPerYear = function(_sl, name) return name == "itemsUnloaded" and 7 or 3 end
		counters = require(MOD_ID .. "::/warehouse_transfer/counters.lua")
	end)

	it("logs the logbook names, their last values and the per-good counters", function()
		mock.world.components[100][55] = {
			name2log = { itemsUnloaded = { values = { 10, 40 } }, itemsLoaded = { values = { 5 } } },
			refEntity2name2log = { [200] = { itemsTransported = { values = { 2 } } } },
		}
		local m = { entity = 100, stockList = 100, name = "Riverside Depot" }
		local out = captured(function() counters.dump("before destination", m, { 1 }) end)
		assert.truthy(out:find("itemsLoaded=5(1), itemsUnloaded=40(2)", 1, true), out)
		assert.truthy(out:find("ref 200: itemsTransported=2(1)", 1, true), out)
		assert.truthy(out:find("itemsUnloaded: per year 12, most recent 40", 1, true), out)
		assert.truthy(out:find("cargo 1: itemsUnloaded 7, itemsLoaded 3", 1, true), out)
		assert.equal(0, #mock.world.sent)
	end)

	it("says none when an entity has no logbook, and never raises", function()
		local m = { entity = 100, stockList = 101, construction = 102 }
		local out = captured(function() counters.dump("before source", m, {}) end)
		assert.truthy(out:find("logbook before source warehouse (entity 100): none", 1, true), out)
		assert.truthy(out:find("stock list (entity 101): none", 1, true), out)
		api.engine.getComponent = function() error("boom") end
		captured(function() counters.dump("after source", m, { 1 }) end)
	end)
end)
