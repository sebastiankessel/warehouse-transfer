--- Read-only look at the logbooks behind the warehouse window's Statistics chart.
--
-- The chart shows two logbook entries (WarehouseDiagramPlugin): "itemsUnloaded" (Incoming) and
-- "itemsLoaded" (Outgoing). The game adds to them when a vehicle unloads or loads, so a transfer
-- made with the debug stock command does not move them. A mod command can add to a logbook entry
-- (api.cmd.makeJournalLogEntryCmd), but which entity holds these entries, and how they are split per
-- good, is not documented. This module only writes what it finds to stdout.txt, so the next
-- revision can write to the right place. It changes nothing in the game.
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")

local counters = {}

counters.NAMES = { "itemsUnloaded", "itemsLoaded" }

local MAX_NAMES = 40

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

--- "name=last(entries)" for up to MAX_NAMES logs of a {name: Log} table, sorted by name.
local function describe(map)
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
		parts[#parts + 1] = string.format("%s=%s(%d)", name, tostring(last), n)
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
	local okOwn, own = pcall(function() return book.name2log end)
	log.info(string.format("logbook %s (entity %s): %s", label, tostring(entity), okOwn and own ~= nil and describe(own) or "unreadable"))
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
