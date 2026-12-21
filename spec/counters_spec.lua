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
			name2log = { itemsUnloaded = { times = { 100, 200 }, values = { 10, 40 } }, itemsLoaded = { times = { 150 }, values = { 5 } } },
			refEntity2name2log = { [200] = { itemsTransported = { values = { 2 } } } },
		}
		local m = { entity = 100, stockList = 100, name = "Riverside Depot" }
		local out = captured(function() counters.dump("before destination", m, { 1 }) end)
		assert.truthy(out:find("itemsLoaded=5(1) [150:5], itemsUnloaded=40(2) [100:10 200:40]", 1, true), out)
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

	it("writes the current game time with each logbook, and only the newest entries", function()
		api.type.ComponentType.GAME_TIME = 56
		api.engine.util.getWorld = function() return 1 end
		mock.world.components[1] = { [56] = { gameTime = 1755400 } }
		local times, values = {}, {}
		for i = 1, 20 do times[i] = i * 10; values[i] = i end
		mock.world.components[100][55] = { name2log = { itemsUnloaded1 = { times = times, values = values }, other = { times = { 1 }, values = { 9 } } } }
		local out = captured(function() counters.dumpEntity("x", 100) end)
		assert.truthy(out:find("logbook x (entity 100) at game time 1755400", 1, true), out)
		assert.truthy(out:find("itemsUnloaded1=20(20) [... 70:7 80:8", 1, true), out)
		assert.truthy(out:find("200:20]", 1, true), out)
		assert.falsy(out:find("60:6", 1, true), out)
		assert.truthy(out:find("other=9(1)", 1, true), out)
		assert.falsy(out:find("other=9(1) [", 1, true), out)
	end)

	it("finds the period between entries and the start of the previous period", function()
		mock.world.components[100][55] = { name2log = {
			few = { times = { 0, 5 }, values = { 1, 2 } },
			many = { times = { 1000, 2000, 3000, 4000, 5100 }, values = { 1, 2, 3, 4, 5 } },
		} }
		local period, anchor = counters.period({ 100, 999 })
		assert.equal(1000, period)
		assert.equal(5100, anchor)
		assert.equal(4100, counters.previousPeriodStart(5600, 1000, 5100))
		assert.equal(5100, counters.previousPeriodStart(6100, 1000, 5100))
		assert.is_nil(counters.previousPeriodStart(5600, nil, 5100))
		mock.world.components[100][55] = { name2log = { few = { times = { 0, 5 }, values = { 1, 2 } } } }
		assert.is_nil(counters.period({ 100 }))
	end)

	it("writes every readable field of a command, and of its data", function()
		local cmd = { entity = 4, data = { time = 7, logName = "itemsUnloaded" } }
		local text = counters.describeCommand(cmd)
		assert.truthy(text:find("type table", 1, true), text)
		assert.truthy(text:find("entity=4", 1, true), text)
		assert.truthy(text:find("| data: ", 1, true), text)
		assert.truthy(text:find("logName=itemsUnloaded", 1, true), text)
		local ud = setmetatable({}, { __index = function(_t, k) error("no field " .. k) end })
		assert.truthy(counters.describeCommand(ud):find("time=error", 1, true))
	end)

	it("sets the time only where it reads back, and says why not otherwise", function()
		local cmd = {}
		assert.equal("time", counters.setTime(cmd, 50))
		assert.equal(50, cmd.time)
		local locked = setmetatable({}, { __newindex = function() error("read only") end, __index = function() return nil end })
		local where, why = counters.setTime(locked, 50)
		assert.is_nil(where)
		assert.truthy(why:find("time can't be set", 1, true), why)
		assert.truthy(why:find("no data", 1, true), why)
		local inner = { data = setmetatable({}, { __newindex = function(t, k, v) rawset(t, k, v) end }) }
		local frozen = setmetatable({ data = inner.data }, { __newindex = function() error("read only") end })
		assert.equal("data.time", counters.setTime(frozen, 60))
		local ignored = setmetatable({}, { __newindex = function() end })
		where, why = counters.setTime(ignored, 70)
		assert.is_nil(where)
		assert.truthy(why:find("time reads back nil", 1, true), why)
	end)

	it("reads the times of one log", function()
		mock.world.components[100][55] = { name2log = { itemsLoaded = { times = { 3, 4 }, values = { 0, 9 } } } }
		assert.same({ 3, 4 }, counters.timesOf(100, "itemsLoaded"))
		assert.is_nil(counters.timesOf(100, "itemsUnloaded"))
		assert.is_nil(counters.timesOf(999, "itemsLoaded"))
	end)
end)
