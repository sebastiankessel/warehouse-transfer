--- Read-only look at the logbooks behind the warehouse window's Statistics chart.
--
-- The chart shows two logbook entries (WarehouseDiagramPlugin): "itemsUnloaded" (Incoming) and
-- "itemsLoaded" (Outgoing). The game adds to them when a vehicle unloads or loads, so a transfer
-- made with the debug stock command does not move them. A mod command can add to a logbook entry
-- (api.cmd.makeJournalLogEntryCmd), but which entity holds these entries, and how they are split per
-- good, is not documented. This module only writes what it finds to stdout.txt, so the next
-- revision can write to the right place. The dumps change nothing in the game.
-- Revision 16 also writes the times of the counter entries, the current game time, and every field
-- of a JournalLogEntry command (describeCommand), so the next test shows how the game keeps entries.
-- Revision 17 writes what the chart itself gets from the game (dumpChart), and holds the one call that
-- writes: startWithLogValue, for the first 0 of a counter.
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")

local counters = {}

counters.NAMES = { "itemsUnloaded", "itemsLoaded" }

local MAX_NAMES = 40
--- How many of the newest entries of a counter log are written with their times.
counters.MAX_TIMES = 14

--- Game time in ms, or nil.
function counters.gameTime()
	local ok, t = pcall(function()
		local world = api.engine.util.getWorld()
		local c = api.engine.getComponent(world, api.type.ComponentType.GAME_TIME)
		return c and c.gameTime
	end)
	if ok and type(t) == "number" then return t end
	return nil
end

local function isCounter(name)
	for _i, prefix in ipairs(counters.NAMES) do
		if name:sub(1, #prefix) == prefix then return true end
	end
	return false
end

--- The times and values of a Log as two Lua lists, or nil.
function counters.series(entry)
	if entry == nil then return nil end
	local ok, times, values = pcall(function()
		local t, v = {}, {}
		for i = 1, #entry.times do t[i] = entry.times[i] end
		for i = 1, #entry.values do v[i] = entry.values[i] end
		return t, v
	end)
	if not ok then return nil end
	return times, values
end

--- "[time:value time:value ...]" of the newest `max` entries of a Log.
function counters.timeline(entry, max)
	local times, values = counters.series(entry)
	if times == nil then return "[times unreadable]" end
	local n = math.max(#times, #values)
	local first = math.max(1, n - (max or counters.MAX_TIMES) + 1)
	local parts = {}
	if first > 1 then parts[1] = "..." end
	for i = first, n do parts[#parts + 1] = tostring(times[i]) .. ":" .. tostring(values[i]) end
	return "[" .. table.concat(parts, " ") .. "]"
end

local function logBook(entity)
	if entity == nil then return nil end
	local ct = api.type.ComponentType.LOG_BOOK
	if ct == nil then return nil end
	local ok, c = pcall(api.engine.getComponent, entity, ct)
	if ok then return c end
	return nil
end

--- The last value of a Log, and how many entries it has.
local function lastOf(entry)
	local ok, values = pcall(function() return entry.values end)
	if not ok or values == nil then return nil, 0 end
	local okN, n = pcall(function() return #values end)
	if not okN or type(n) ~= "number" or n == 0 then return nil, 0 end
	local okV, v = pcall(function() return values[n] end)
	return okV and v or nil, n
end

--- "name=last(entries)" for up to MAX_NAMES logs of a {name: Log} table, sorted by name; with
-- `withTimes`, counter logs (itemsUnloaded*, itemsLoaded*) also get their newest times and values.
local function describe(map, withTimes)
	local names = {}
	local ok = pcall(function()
		for name, _entry in pairs(map) do names[#names + 1] = tostring(name) end
	end)
	if not ok then return "unreadable" end
	table.sort(names)
	local parts = {}
	for i, name in ipairs(names) do
		if i > MAX_NAMES then
			parts[#parts + 1] = "... " .. (#names - MAX_NAMES) .. " more"
			break
		end
		local last, n = lastOf(map[name])
		local text = string.format("%s=%s(%d)", name, tostring(last), n)
		if withTimes and isCounter(name) then text = text .. " " .. counters.timeline(map[name]) end
		parts[#parts + 1] = text
	end
	if #parts == 0 then return "none" end
	return table.concat(parts, ", ")
end

--- Writes the logbook of one entity: its own logs, and the logs it keeps per other entity.
function counters.dumpEntity(label, entity)
	local book = logBook(entity)
	if book == nil then
		log.info(string.format("logbook %s (entity %s): none", label, tostring(entity)))
		return
	end
	log.info(string.format("logbook %s (entity %s) at game time %s", label, tostring(entity), tostring(counters.gameTime())))
	local okOwn, own = pcall(function() return book.name2log end)
	log.info(string.format("logbook %s (entity %s): %s", label, tostring(entity), okOwn and own ~= nil and describe(own, true) or "unreadable"))
	local okRef, refs = pcall(function() return book.refEntity2name2log end)
	if okRef and refs ~= nil then
		local shown = 0
		pcall(function()
			for ref, map in pairs(refs) do
				shown = shown + 1
				if shown > 8 then
					log.info(string.format("logbook %s: more refs not shown", label))
					break
				end
				log.info(string.format("logbook %s ref %s: %s", label, tostring(ref), describe(map)))
			end
		end)
	end
	local util = api.engine.util and api.engine.util.logbook
	if util then
		for _i, name in ipairs(counters.NAMES) do
			local okY, perYear = pcall(util.getLogValuePerYear, entity, name)
			local okR, recent = pcall(util.getLogValueMostRecent, entity, name)
			log.info(string.format("logbook %s %s: per year %s, most recent %s", label, name,
				okY and tostring(perYear) or "error", okR and tostring(recent) or "error"))
		end
	end
end

--- Writes the per-good counters the stock window reads from a stock list.
function counters.dumpCargo(label, stockList, cargos)
	local util = api.engine.util and api.engine.util.stock
	if util == nil or util.getCargoLogValueDiffPerYear == nil then return end
	for _i, cargo in ipairs(cargos) do
		local parts = {}
		for _j, name in ipairs(counters.NAMES) do
			local ok, v = pcall(util.getCargoLogValueDiffPerYear, stockList, name, cargo)
			parts[#parts + 1] = name .. " " .. (ok and tostring(v) or "error")
		end
		log.info(string.format("cargo log %s cargo %s: %s", label, tostring(cargo), table.concat(parts, ", ")))
	end
end

--- Writes the series the Statistics chart draws: the same call and settings as the game's
-- EntityDiagramWidget (chartType "logbookDiff"), Incoming first, then Outgoing, as "x:y" points.
function counters.dumpChart(label, entity)
	local ok, text = pcall(function()
		local config = api.type.ChartConfig.new()
		config.count = 16
		config.minCount = 11
		local chart = api.engine.util.logbook.getChartDiff(entity, counters.NAMES, config)
		local parts = {}
		for i = 1, #chart.series do
			local points = {}
			for j = 1, #chart.series[i] do
				local p = chart.series[i][j]
				points[j] = tostring(p[1]) .. ":" .. tostring(p[2])
			end
			parts[i] = tostring(counters.NAMES[i]) .. " [" .. table.concat(points, " ") .. "]"
		end
		return #parts > 0 and table.concat(parts, ", ") or "no series"
	end)
	log.info(string.format("chart %s (entity %s): %s", label, tostring(entity), ok and text or ("error " .. tostring(text))))
end

--- Starts one counter at 0 with api.engine.util.logbook.logValue(entity, name, 0). The api files give
-- it no time and no result, and no script of the game that we found calls it. Returns true when the
-- call raised nothing (that doesn't prove it wrote: read the log back), or false and why not.
function counters.startWithLogValue(entity, name)
	local ok, err = pcall(function()
		local fn = api.engine.util.logbook.logValue
		if fn == nil then error("logValue is nil", 0) end
		fn(entity, name, 0)
	end)
	if ok then return true end
	return false, tostring(err)
end

local FIELDS = { "entity", "logName", "time", "value", "incremental", "logNamesAndValues", "data" }

local function fieldsOf(obj)
	local parts = { "type " .. type(obj) }
	local okS, s = pcall(tostring, obj)
	parts[#parts + 1] = "is " .. (okS and tostring(s) or "?")
	local okP = pcall(function()
		if type(obj) ~= "table" then error("not a table") end
		local keys = {}
		for k, v in pairs(obj) do keys[#keys + 1] = tostring(k) .. "=" .. tostring(v) end
		table.sort(keys)
		parts[#parts + 1] = "pairs {" .. table.concat(keys, ", ") .. "}"
	end)
	if not okP then parts[#parts + 1] = "pairs none" end
	pcall(function()
		local mt = getmetatable(obj)
		if type(mt) ~= "table" then return end
		local keys = {}
		for k, _v in pairs(mt) do keys[#keys + 1] = tostring(k) end
		table.sort(keys)
		parts[#parts + 1] = "metatable {" .. table.concat(keys, ", ") .. "}"
	end)
	for _i, f in ipairs(FIELDS) do
		local ok, v = pcall(function() return obj[f] end)
		parts[#parts + 1] = f .. "=" .. (ok and tostring(v) or "error")
	end
	return table.concat(parts, "; ")
end

--- Every field of a command (and of its `data`, if it has one) that can be read, as one line.
function counters.describeCommand(cmd)
	local text = fieldsOf(cmd)
	local ok, data = pcall(function() return cmd.data end)
	if ok and data ~= nil then text = text .. " | data: " .. fieldsOf(data) end
	return text
end

--- The times of one log of an entity's logbook, or nil.
function counters.timesOf(entity, name)
	local book = logBook(entity)
	if book == nil then return nil end
	local ok, entry = pcall(function() return book.name2log[name] end)
	if not ok or entry == nil then return nil end
	return (counters.series(entry))
end

--- "[time:value ...]" of one log of an entity's logbook, or "none".
function counters.entriesText(entity, name)
	local book = logBook(entity)
	local ok, entry = pcall(function() return book.name2log[name] end)
	if not ok or entry == nil then return "none" end
	return counters.timeline(entry)
end

--- How long (game time, ms) a transfer's counters are watched, and how often they are read.
counters.WATCH_FOR = 120000
counters.WATCH_EVERY = 1000

--- Revision 18: Seb saw Outgoing go up and then back a few seconds later, after the last dump. Reads
-- the counters and the stock of both warehouses about once a second of game time, and writes a line
-- each time something changed. Only reads. `add` is pending.add, `now` the game time function.
-- `count(stockList, stockId, cargo)` gives the units in a slot. A new transfer ends an older watch.
local watchId = 0
function counters.watch(src, dst, cargos, count, add, now)
	watchId = watchId + 1
	local id = watchId
	local started = now()
	if type(started) ~= "number" then return end
	local sides = { { "source", src }, { "destination", dst } }
	local last = {}
	local function look(t)
		for _i, side in ipairs(sides) do
			local m = side[2]
			local parts = {}
			for _j, name in ipairs(counters.NAMES) do
				parts[#parts + 1] = name .. " " .. counters.entriesText(m.entity, name)
				for _k, cargo in ipairs(cargos) do
					parts[#parts + 1] = name .. tostring(cargo) .. " " .. counters.entriesText(m.entity, name .. tostring(cargo))
				end
			end
			for _k, cargo in ipairs(cargos) do
				local ok, sum = pcall(function()
					local n = 0
					for _s, slot in ipairs(m.slots) do n = n + (count(m.stockList, slot.stockId, cargo) or 0) end
					return n
				end)
				parts[#parts + 1] = "stock of cargo " .. tostring(cargo) .. " " .. (ok and tostring(sum) or "unreadable")
			end
			local text = table.concat(parts, ", ")
			if text ~= last[side[1]] then
				log.info(string.format("watch %s (entity %s) at game time %s, %s ms after the transfer: %s", side[1],
					tostring(m.entity), tostring(t), tostring(t - started), text))
				counters.dumpChart("watch " .. side[1], m.entity)
				last[side[1]] = text
			end
		end
	end
	local function step()
		if id ~= watchId then return end
		local t = now()
		if type(t) ~= "number" or t < started then return end -- an earlier save was loaded
		look(t)
		if t - started >= counters.WATCH_FOR then
			log.info("watch ends at game time " .. tostring(t))
			return
		end
		add(t + counters.WATCH_EVERY - 1, "watch", step, true)
	end
	step()
end

--- Writes everything above for a warehouse model (model.warehouse) and the goods in `cargos`.
-- Never raises: a failure is written to the log instead.
function counters.dump(label, m, cargos)
	if m == nil then return end
	local ok, err = pcall(function()
		counters.dumpEntity(label .. " warehouse", m.entity)
		if m.stockList ~= m.entity then counters.dumpEntity(label .. " stock list", m.stockList) end
		if m.construction ~= nil and m.construction ~= m.entity then counters.dumpEntity(label .. " construction", m.construction) end
		counters.dumpCargo(label, m.stockList, cargos or {})
		counters.dumpChart(label .. " warehouse", m.entity)
	end)
	if not ok then log.info("logbook " .. label .. " failed: " .. tostring(err)) end
end

return counters
