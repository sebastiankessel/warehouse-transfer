--- Read-only look at the logbooks behind the warehouse window's Statistics chart.
--
-- The chart shows two logbook entries (WarehouseDiagramPlugin): "itemsUnloaded" (Incoming) and
-- "itemsLoaded" (Outgoing). The game adds to them when a vehicle unloads or loads, so a transfer
-- made with the debug stock command does not move them. A mod command can add to a logbook entry
-- (api.cmd.makeJournalLogEntryCmd), but which entity holds these entries, and how they are split per
-- good, is not documented. This module only writes what it finds to stdout.txt, so the next
-- revision can write to the right place. It changes nothing in the game.
-- Revision 16 also writes the times of the counter entries, the current game time, and every field
-- of a JournalLogEntry command (describeCommand), so the next test shows how the game keeps entries.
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

--- The usual time between two entries of a Log on `entities`: the median gap of the log with the
-- most entries. Also returns the time of that log's newest entry (where the periods line up). nil
-- when no log has 3 entries or more.
function counters.period(entities)
	local best
	for _i, entity in ipairs(entities) do
		local book = logBook(entity)
		pcall(function()
			for _name, entry in pairs(book.name2log) do
				local times = counters.series(entry)
				if times and #times >= 3 and (best == nil or #times > #best) then best = times end
			end
		end)
	end
	if best == nil then return nil end
	local gaps = {}
	for i = 2, #best do
		local d = best[i] - best[i - 1]
		if d > 0 then gaps[#gaps + 1] = d end
	end
	if #gaps == 0 then return nil end
	table.sort(gaps)
	return gaps[math.floor((#gaps + 1) / 2)], best[#best]
end

--- The start of the period before the one `now` is in, with periods of length `period` that line up
-- with `anchor` (the time of an existing entry). nil when the period is unknown.
function counters.previousPeriodStart(now, period, anchor)
	if type(now) ~= "number" or type(period) ~= "number" or period <= 0 then return nil end
	anchor = anchor or 0
	local k = math.floor((now - anchor) / period)
	return anchor + (k - 1) * period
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

--- Tries to set the entry time of a JournalLogEntry command. Returns where it went ("time" or
-- "data.time") once the field reads back as `t`, or nil and why not. A field that reads back right
-- doesn't prove the game uses it: the logbook times after the command tell.
function counters.setTime(cmd, t)
	local tried = {}
	local function try(path, get, set)
		local okSet, err = pcall(set)
		if not okSet then tried[#tried + 1] = path .. " can't be set (" .. tostring(err) .. ")" return false end
		local okGet, v = pcall(get)
		if okGet and v == t then return true end
		tried[#tried + 1] = path .. " reads back " .. (okGet and tostring(v) or "error")
		return false
	end
	if try("time", function() return cmd.time end, function() cmd.time = t end) then return "time" end
	local okD, data = pcall(function() return cmd.data end)
	if okD and data ~= nil and try("data.time", function() return data.time end, function() data.time = t end) then
		return "data.time"
	end
	if not okD or data == nil then tried[#tried + 1] = "no data" end
	return nil, table.concat(tried, "; ")
end

--- The times of one log of an entity's logbook, or nil.
function counters.timesOf(entity, name)
	local book = logBook(entity)
	if book == nil then return nil end
	local ok, entry = pcall(function() return book.name2log[name] end)
	if not ok or entry == nil then return nil end
	return (counters.series(entry))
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
	end)
	if not ok then log.info("logbook " .. label .. " failed: " .. tostring(err)) end
end

return counters
