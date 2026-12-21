-- counters.lua reads and logs (only startWithLogValue writes): it must never raise and never send a command.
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

	it("writes the series the Statistics chart gets, and says why when it can't", function()
		api.type.ChartConfig = { new = function() return {} end }
		local asked
		api.engine.util.logbook.getChartDiff = function(entity, names, config)
			asked = { entity, names, config.count, config.minCount }
			return { series = { { { 13, 0 }, { 14, 64 } }, { { 14, 10 } } } }
		end
		local out = captured(function() counters.dumpChart("later destination warehouse", 100) end)
		assert.same({ 100, { "itemsUnloaded", "itemsLoaded" }, 16, 11 }, asked)
		assert.truthy(out:find("chart later destination warehouse (entity 100): itemsUnloaded [13:0 14:64], itemsLoaded [14:10]", 1, true), out)
		api.engine.util.logbook.getChartDiff = function() error("boom") end
		out = captured(function() counters.dumpChart("x", 100) end)
		assert.truthy(out:find("chart x (entity 100): error", 1, true), out)
	end)

	it("starts a counter at 0 with logValue, and says why when it can't", function()
		local args
		api.engine.util.logbook.logValue = function(...) args = { ... } end
		assert.is_true(counters.startWithLogValue(100, "itemsUnloaded"))
		assert.same({ 100, "itemsUnloaded", 0 }, args)
		api.engine.util.logbook.logValue = function() error("not here") end
		local ok, why = counters.startWithLogValue(100, "itemsUnloaded")
		assert.is_false(ok)
		assert.truthy(why:find("not here", 1, true), why)
		api.engine.util.logbook.logValue = nil
		ok, why = counters.startWithLogValue(100, "itemsUnloaded")
		assert.is_false(ok)
		assert.equal("logValue is nil", why)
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

	it("watches both warehouses after a transfer and writes a line only when something changed", function()
		local t, held = 1000, {}
		local units = 67
		local function add(after, _label, fn, quiet) assert.is_true(quiet); held[#held + 1] = { after = after, fn = fn } end
		local function tick(to)
			t = to
			local due = held
			held = {}
			for _i, h in ipairs(due) do if t > h.after then h.fn() else held[#held + 1] = h end end
		end
		mock.world.components[100][55] = { name2log = { itemsLoaded = { times = { 900 }, values = { 77 } } } }
		local src = { entity = 100, stockList = 100, slots = { { stockId = 0 } } }
		local dst = { entity = 200, stockList = 200, slots = { { stockId = 0 } } }
		local out = captured(function()
			counters.watch(src, dst, { 1 }, function() return units end, add, function() return t end)
			tick(1500) -- too early
			tick(2000) -- nothing changed
		end)
		assert.truthy(out:find("watch source (entity 100) at game time 1000, 0 ms after the transfer", 1, true), out)
		assert.truthy(out:find("itemsLoaded [900:77]", 1, true), out)
		assert.truthy(out:find("stock of cargo 1 67", 1, true), out)
		assert.falsy(out:find("at game time 2000", 1, true), out)
		mock.world.components[100][55].name2log.itemsLoaded = { times = { 800 }, values = { 10 } }
		out = captured(function() tick(3000) end)
		assert.truthy(out:find("watch source (entity 100) at game time 3000, 2000 ms after the transfer", 1, true), out)
		assert.truthy(out:find("itemsLoaded [800:10]", 1, true), out)
		assert.falsy(out:find("watch destination", 1, true), out)
		out = captured(function() tick(1000 + counters.WATCH_FOR) end)
		assert.truthy(out:find("watch ends", 1, true), out)
		assert.equal(0, #held)
		assert.equal(0, #mock.world.sent)
	end)

	it("ends an older watch when a new transfer starts one", function()
		local t, held = 1000, {}
		local function add(after, _label, fn) held[#held + 1] = { after = after, fn = fn } end
		local m = { entity = 100, stockList = 100, slots = {} }
		captured(function()
			counters.watch(m, m, {}, function() return 0 end, add, function() return t end)
			counters.watch(m, m, {}, function() return 0 end, add, function() return t end)
			t = 3000
			local due = held
			held = {}
			for _i, h in ipairs(due) do h.fn() end
		end)
		assert.equal(1, #held)
	end)

	it("reads the times of one log", function()
		mock.world.components[100][55] = { name2log = { itemsLoaded = { times = { 3, 4 }, values = { 0, 9 } } } }
		assert.same({ 3, 4 }, counters.timesOf(100, "itemsLoaded"))
		assert.is_nil(counters.timesOf(100, "itemsUnloaded"))
		assert.is_nil(counters.timesOf(999, "itemsLoaded"))
		assert.equal("[3:0 4:9]", counters.entriesText(100, "itemsLoaded"))
		assert.equal("none", counters.entriesText(100, "itemsUnloaded"))
		assert.equal("none", counters.entriesText(999, "itemsLoaded"))
	end)
end)
