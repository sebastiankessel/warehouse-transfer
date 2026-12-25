--- Runs a plan (planner.lua) with the game's commands, one step at a time: each step waits for the
-- command's callback and then reads the slot again to make sure the step worked.
--
-- Per good: lock the empty slots it needs, credit the destination, then debit the source. When a
-- step fails, the slots of that good that were already changed are set back (undo). Locks on empty
-- slots are not undone. A lock that deleted another good (credit.wipe, the player agreed) is undone:
-- the slot is set back to that good and its amount.
--
-- The engine calls come in through `deps` (default: executor.gameDeps()), so the specs can run this
-- without the game:
--   deps.send(cmd, callback(success))
--   deps.makeSet(stockList, stockId, amount, cargo) -> cmd   (api.cmd.debug.makeStockSetCargoAmountCmd)
--   deps.makeLock(stockList, stockId, cargo) -> cmd           (api.cmd.makeStockListSetStocksCargoTypeCmd)
--   deps.count(stockList, stockId, cargo) -> units or nil
--   deps.countAll(stockList, stockId) -> units or nil
--   deps.fixed(stockList, stockId) -> cargo id or nil
--   deps.balance() -> money or nil
--   deps.makeBooking(amount) -> cmd: adds an amount to the player's money (negative: takes it)
--   deps.makeLogEntry(entity, entries) -> cmd or nil         (api.cmd.makeJournalLogEntryCmd, optional)
--   deps.logEntries(entity, name) -> number of entries of a logbook entry (optional, 0 if none)
--   deps.gameTime() -> game time in ms (optional; a 0 start and its first amount need different times)
--   deps.exists(entity) -> false when the entity is gone (optional)
--   deps.hold(after, label, fn) -> runs fn once the game time is later than `after` (pending.add)
--
-- Counters: the warehouse window's Statistics chart reads the warehouse's logbook entries
-- "itemsUnloaded" (Incoming) and "itemsLoaded" (Outgoing), each kept as a running total plus one entry
-- per good ("itemsUnloaded<cargo id>"), seen in game in revision 11. The stock command skips them, so
-- after each good that moved, the mod adds the amount: Outgoing at the source, Incoming at the
-- destination. A counter that can't be written is logged and doesn't undo the move.
-- The chart shows how much a running total grew, so a total needs two entries before it shows
-- anything: the game starts each one at 0 (seen in game: itemsLoaded=10 with 2 entries, per year 10).
-- Revision 12 started new totals at the moved amount (64 with 1 entry, per year 0), so the chart
-- showed nothing. A total that has no entries yet now gets a 0 first, in its own command before the
-- moves (startCounters), and its first amount waits until the game time moved on. Confirmed in game
-- while running and while paused. The numbers are on the window's Warehouse tab: the Road Station tab
-- has its own logbook, which only counts what vehicles load and unload.
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")
local pending = require("kesso247_warehouse_transfer::/warehouse_transfer/pending.lua")

local executor = {}

--- nil when the stock command can be made; otherwise why not (a short text for the window).
function executor.commandProblem()
	if type(api) ~= "table" or type(api.cmd) ~= "table" then return "no_api" end
	local debug = api.cmd.debug
	if debug == nil then return "no_debug" end
	local ok, fn = pcall(function() return debug.makeStockSetCargoAmountCmd end)
	if not ok or fn == nil then return "no_set_command" end
	return nil
end

function executor.gameDeps()
	local model = require("kesso247_warehouse_transfer::/warehouse_transfer/model.lua")
	return {
		send = function(cmd, callback)
			api.cmd.sendCommand(cmd, function(_data, success) callback(success == true) end)
		end,
		makeSet = function(stockList, stockId, amount, cargo)
			return api.cmd.debug.makeStockSetCargoAmountCmd(stockList, stockId, amount, cargo)
		end,
		makeLock = function(stockList, stockId, cargo)
			-- without a good the slot is not set to anything any more (the harness does the same in game)
			if cargo == nil then return api.cmd.makeStockListSetStocksCargoTypeCmd(stockList, { stockId }) end
			return api.cmd.makeStockListSetStocksCargoTypeCmd(stockList, { stockId }, cargo)
		end,
		count = model.countFor,
		countAll = model.countAll,
		fixed = model.fixedNow,
		balance = model.balance,
		-- the same command as the money field of the game's own bar (gui/game_bar/game_bar.tl)
		makeBooking = function(amount)
			local entry = api.type.JournalEntry.new()
			entry.amount = amount
			entry.time = -1
			entry.category.type = api.type.JournalEntry.Type.OTHER
			return api.cmd.makeJournalBookAssetCmd(api.engine.util.getPlayer(), entry)
		end,
		makeLogEntry = (api.cmd.makeJournalLogEntryCmd ~= nil) and function(entity, entries)
			return api.cmd.makeJournalLogEntryCmd(entity, entries)
		end or nil,
		gameTime = pending.gameTime,
		hold = pending.add,
		exists = function(entity)
			local ok, there = pcall(api.engine.entityExists, entity)
			return not ok or there ~= false
		end,
		logEntries = function(entity, name)
			local ok, n = pcall(function()
				local book = api.engine.getComponent(entity, api.type.ComponentType.LOG_BOOK)
				local entry = book and book.name2log and book.name2log[name]
				if entry == nil then return 0 end
				return #entry.values
			end)
			return ok and type(n) == "number" and n or 0
		end,
	}
end

--- Sends one command; `done(ok, problem)` with problem "make_failed:<err>", "send_failed:<err>"
-- or "refused".
local function send(deps, make, done)
	local okMake, cmd = pcall(make)
	if not okMake or cmd == nil then
		done(false, "make_failed:" .. tostring(cmd))
		return
	end
	local answered = false
	local okSend, err = pcall(deps.send, cmd, function(success)
		if answered then return end
		answered = true
		if success then done(true) else done(false, "refused") end
	end)
	if not okSend and not answered then
		answered = true
		done(false, "send_failed:" .. tostring(err))
	end
end

local RETRIES = 2

--- Sets one slot to `target` and reads it back. The set is idempotent (it sets, it doesn't add), so a
-- slot that doesn't show the target yet gets the same set again, up to RETRIES times: a command whose
-- effect shows a little later then counts as done. `done(ok, after, problem)`.
local function setAndCheck(deps, label, stockList, stockId, before, target, cargo, done)
	local tries = 0
	local function attempt()
		tries = tries + 1
		send(deps, function() return deps.makeSet(stockList, stockId, target, cargo) end, function(ok, problem)
			local after = deps.count(stockList, stockId, cargo)
			if not ok then done(false, after, problem) return end
			if after == target then done(true, after) return end
			-- seen in game: the first read after a credit can show the old amount on top (67 + set 131
			-- read 198), and the second set reads right
			log.info(string.format("%s cargo %s slot %d: shows %s instead of %s (try %d)", label, tostring(cargo), stockId,
				tostring(after), tostring(target), tries))
			if tries <= RETRIES then attempt() return end
			done(false, after, string.format("no_effect:%s:%s:%s", tostring(before), tostring(target), tostring(after)))
		end)
	end
	attempt()
end

--- Runs `steps` (functions taking next(ok, problem)) in order; `finish(ok, problem)` at the end or at
-- the first failure.
local function chain(steps, finish)
	local i = 0
	local function nextStep(ok, problem)
		if not ok then finish(false, problem) return end
		i = i + 1
		local step = steps[i]
		if step == nil then finish(true) return end
		local okStep, err = pcall(step, nextStep)
		if not okStep then finish(false, "error:" .. tostring(err)) end
	end
	nextStep(true)
end

--- Moves one good. `done(result)` with result =
-- { cargo, moved, ok, problem, undoFailed = { {side, stockId, expected} } }
local function moveGood(g, src, dst, deps, done)
	local cargo = g.cargo
	local changed = {} -- { side, stockList, stockId, before } in the order they were changed
	local credited = 0
	local result = { cargo = cargo, moved = 0, ok = false, undoFailed = {} }
	local steps = {}

	-- 1. locks
	for _i, c in ipairs(g.credits) do
		if c.lock then
			steps[#steps + 1] = function(nextStep)
				local all = deps.countAll(dst.stockList, c.stockId)
				local wipe = c.wipe
				if wipe then
					-- the slot must still hold only the good the player agreed to delete
					local n = deps.count(dst.stockList, c.stockId, wipe.cargo)
					if all == nil or n == nil or n ~= all then nextStep(false, "slot_changed") return end
					wipe.deleted = n
				elseif (all or -1) ~= 0 then
					nextStep(false, "slot_not_empty") return
				end
				send(deps, function() return deps.makeLock(dst.stockList, c.stockId, cargo) end, function(ok, problem)
					if wipe and (deps.count(dst.stockList, c.stockId, wipe.cargo) or 0) ~= wipe.deleted then
						changed[#changed + 1] = { side = "destination", kind = "wipe", stockList = dst.stockList,
							stockId = c.stockId, cargo = wipe.cargo, before = wipe.deleted }
					end
					if not ok then nextStep(false, "lock_" .. tostring(problem)) return end
					if deps.fixed(dst.stockList, c.stockId) ~= cargo then nextStep(false, "lock_no_effect") return end
					if wipe == nil or wipe.deleted == 0 then -- the slot was empty: an undo can set it back
						result.locked = result.locked or {}
						result.locked[#result.locked + 1] = { stockId = c.stockId, from = wipe and wipe.cargo or nil }
					end
					if wipe then
						log.info("deleted " .. tostring(wipe.deleted) .. " of cargo " .. tostring(wipe.cargo) .. " in slot " .. c.stockId
							.. " to make room for cargo " .. tostring(cargo))
						result.deleted = result.deleted or {}
						result.deleted[#result.deleted + 1] = { cargo = wipe.cargo, amount = wipe.deleted }
					end
					nextStep(true)
				end)
			end
		end
	end

	-- 2. credit the destination
	for _i, c in ipairs(g.credits) do
		steps[#steps + 1] = function(nextStep)
			local now = deps.count(dst.stockList, c.stockId, cargo)
			if now == nil then nextStep(false, "read_failed") return end
			local capacity = c.capacity
			local add = c.add
			if capacity and now + add > capacity then add = capacity - now end
			if add <= 0 then nextStep(false, "space_changed") return end
			local target = now + add
			setAndCheck(deps, "credit", dst.stockList, c.stockId, now, target, cargo, function(ok, after, problem)
				if after ~= nil and after ~= now then
					changed[#changed + 1] = { side = "destination", stockList = dst.stockList, stockId = c.stockId, before = now }
				end
				if not ok then nextStep(false, problem) return end
				credited = credited + add
				nextStep(true)
			end)
		end
	end

	-- 3. debit the source, as much as was credited
	for _i, d in ipairs(g.debits) do
		steps[#steps + 1] = function(nextStep)
			local left = credited - result.moved
			if left <= 0 then nextStep(true) return end
			local now = deps.count(src.stockList, d.stockId, cargo)
			if now == nil then nextStep(false, "read_failed") return end
			local take = math.min(now, left)
			if take <= 0 then nextStep(true) return end
			local target = now - take
			setAndCheck(deps, "debit", src.stockList, d.stockId, now, target, cargo, function(ok, after, problem)
				if after ~= nil and after ~= now then
					changed[#changed + 1] = { side = "source", stockList = src.stockList, stockId = d.stockId, before = now }
				end
				if not ok then nextStep(false, problem) return end
				result.moved = result.moved + take
				nextStep(true)
			end)
		end
	end
	steps[#steps + 1] = function(nextStep)
		if result.moved < credited then nextStep(false, "source_changed") return end
		nextStep(true)
	end

	chain(steps, function(ok, problem)
		if ok then
			result.ok = true
			done(result)
			return
		end
		result.problem = problem
		log.info("good " .. tostring(cargo) .. " stopped: " .. tostring(problem) .. "; undoing " .. #changed .. " change(s)")
		-- undo, newest change first
		local undo = {}
		for i = #changed, 1, -1 do
			local c = changed[i]
			local function restore(nextStep, good)
				setAndCheck(deps, "undo", c.stockList, c.stockId, nil, c.before, good, function(okUndo, after)
					if not okUndo then
						result.undoFailed[#result.undoFailed + 1] = { side = c.side, stockId = c.stockId, expected = c.before, cargo = good }
						log.info("undo failed: " .. c.side .. " slot " .. c.stockId .. " should hold " .. c.before .. ", holds " .. tostring(after))
					end
					nextStep(true) -- keep undoing the others
				end)
			end
			if c.kind == "wipe" then
				-- set the slot back to the deleted good, then put its amount back
				undo[#undo + 1] = function(nextStep)
					send(deps, function() return deps.makeLock(c.stockList, c.stockId, c.cargo) end, function(okLock)
						if not okLock or deps.fixed(c.stockList, c.stockId) ~= c.cargo then
							result.undoFailed[#result.undoFailed + 1] = { side = c.side, stockId = c.stockId, expected = c.before, cargo = c.cargo }
							log.info("undo failed: slot " .. c.stockId .. " could not be set back to cargo " .. tostring(c.cargo))
							nextStep(true)
							return
						end
						restore(nextStep, c.cargo)
					end)
				end
			else
				undo[#undo + 1] = function(nextStep) restore(nextStep, cargo) end
			end
		end
		chain(undo, function()
			result.moved = 0
			if #result.undoFailed == 0 then result.deleted = nil end
			if #result.undoFailed > 0 then result.moved = nil end
			done(result)
		end)
	end)
end

--- The logbook entries one move adds to: `prefix` is "itemsLoaded" or "itemsUnloaded". Each entry is
-- { name, value, incremental }; incremental true adds the value to the running total.
function executor.counterEntries(prefix, cargo, amount)
	return { { prefix, amount, true }, { prefix .. tostring(cargo), amount, true } }
end

--- The totals of one side that have no entries yet, as 0 entries: { {name, 0, false}, ... }.
function executor.startEntries(prefix, cargos, entriesOf)
	local out = {}
	if entriesOf == nil then return out end
	local names = { prefix }
	for _i, cargo in ipairs(cargos) do names[#names + 1] = prefix .. tostring(cargo) end
	for _i, name in ipairs(names) do
		if entriesOf(name) == 0 then out[#out + 1] = { name, 0, false } end
	end
	return out
end

local function sides(src, dst)
	return {
		{ "source", src.entity, "itemsLoaded" },
		{ "destination", dst.entity, "itemsUnloaded" },
	}
end

--- Starts the totals that don't exist yet at 0, in a command of its own before any good moves.
-- Revision 13 sent the 0 and the amount in one command, and the game kept only the amount (one
-- entry: entries at the same game time replace each other), so the chart still showed nothing. Now
-- the 0 goes first, and the moves in between let the game time move on. `done()` when answered.
local function startCounters(deps, src, dst, cargos, started, done)
	if deps.makeLogEntry == nil then done() return end
	local steps = {}
	for _i, side in ipairs(sides(src, dst)) do
		local entriesOf = deps.logEntries and function(name) return deps.logEntries(side[2], name) end or nil
		local entries = executor.startEntries(side[3], cargos, entriesOf)
		if #entries > 0 then
			steps[#steps + 1] = function(nextStep)
				send(deps, function() return deps.makeLogEntry(side[2], entries) end, function(ok, problem)
					if not ok then
						log.info(string.format("counter %s (entity %s): could not start at 0: %s", side[1], tostring(side[2]), tostring(problem)))
					end
					if ok and deps.gameTime then
						local okT, t = pcall(deps.gameTime)
						if okT and type(t) == "number" then started[side[1]] = t end
					end
					nextStep(true)
				end)
			end
		end
	end
	chain(steps, function() done() end)
end

--- Adds a moved good to the counters of both warehouses; `done()` when both answered.
local function addCounters(deps, src, dst, result, started, done)
	if deps.makeLogEntry == nil or (result.moved or 0) <= 0 then done() return end
	result.counters = {}
	local steps = {}
	for _i, side in ipairs(sides(src, dst)) do
		steps[#steps + 1] = function(nextStep)
			local entries = executor.counterEntries(side[3], result.cargo, result.moved)
			local label = string.format("%s (entity %s): %s +%d for cargo %s", side[1], tostring(side[2]),
				side[3], result.moved, tostring(result.cargo))
			local function write(callback)
				send(deps, function() return deps.makeLogEntry(side[2], entries) end, function(ok, problem)
					if not ok then log.info(string.format("counter %s failed: %s", label, tostring(problem))) end
					callback(ok)
				end)
			end
			-- the 0 start of this side went in at game time t: while the game stands still (paused),
			-- hold the amount until the time moves on
			local t = started[side[1]]
			local okNow, now = pcall(function() return deps.gameTime and deps.gameTime() end)
			if t ~= nil and deps.hold ~= nil and okNow and type(now) == "number" and now <= t then
				result.counters[side[1]] = "held"
				result.held = true
				deps.hold(t, label, function()
					-- the warehouse can be bulldozed while the game is paused: nothing to count any more
					if deps.exists and not deps.exists(side[2]) then return end
					write(function() end)
				end)
				nextStep(true)
				return
			end
			write(function(ok)
				result.counters[side[1]] = ok
				nextStep(true)
			end)
		end
	end
	chain(steps, function() done() end)
end

--- Runs the whole plan. `onProgress(results)` after each good, `onDone(summary)` at the end, with
-- summary = { results, moneyBefore, moneyAfter }. `sourceStart`: when the source's totals were started
-- by an earlier run of the same transfer (runAll); returned as summary.sourceStart. `destStart` is the
-- same for the destination (runUndo).
function executor.run(plan, src, dst, deps, onProgress, onDone, sourceStart, destStart)
	deps = deps or executor.gameDeps()
	local results = {}
	local summary = { results = results, moneyBefore = deps.balance() }
	-- the capacities, so a credit can be clamped when the slot filled up meanwhile
	local capacity = {}
	for _i, slot in ipairs(dst.slots) do capacity[slot.stockId] = slot.capacity end

	local todo = {}
	for _i, g in ipairs(plan.goods) do
		if g.moved and g.moved > 0 then
			for _j, c in ipairs(g.credits) do c.capacity = capacity[c.stockId] end
			todo[#todo + 1] = g
		end
	end

	local started = { source = sourceStart, destination = destStart } -- side -> game time of its 0 start (startCounters)
	local i = 0
	local function nextGood()
		i = i + 1
		local g = todo[i]
		if g == nil then
			summary.moneyAfter = deps.balance()
			summary.sourceStart = started.source
			summary.destStart = started.destination
			local parts = {}
			for _j, r in ipairs(results) do
				parts[#parts + 1] = string.format("cargo %s %s", tostring(r.cargo),
					r.ok and ("+" .. tostring(r.moved)) or ("not moved (" .. tostring(r.problem) .. ")"))
			end
			log.info(string.format("transfer %s -> %s: %s", tostring(src.name or src.entity), tostring(dst.name or dst.entity),
				#parts > 0 and table.concat(parts, ", ") or "nothing to move"))
			onDone(summary)
			return
		end
		moveGood(g, src, dst, deps, function(result)
			results[#results + 1] = result
			local function after()
				if onProgress then pcall(onProgress, results) end
				nextGood()
			end
			if result.ok then addCounters(deps, src, dst, result, started, after) else after() end
		end)
	end
	local cargos = {}
	for _i, g in ipairs(todo) do cargos[#cargos + 1] = g.cargo end
	if #todo == 0 then nextGood() return end
	startCounters(deps, src, dst, cargos, started, nextGood)
end

--- Runs the legs of planner.planEmpty one after the other. `onProgress(results)` after each good,
-- `onDone({ results })` at the end; each result also has dst = the warehouse the good went to. A good
-- that fails in one leg stays in the source, and the next legs still run.
function executor.runAll(legs, src, deps, onProgress, onDone)
	deps = deps or executor.gameDeps()
	local all = {}
	local sourceStart
	local i = 0
	local function nextLeg()
		i = i + 1
		local leg = legs[i]
		if leg == nil then onDone({ results = all }) return end
		local before = #all
		local function collect(results)
			for j = #all - before + 1, #results do
				results[j].dst = { entity = leg.dst.entity, name = leg.dst.name }
				all[#all + 1] = results[j]
			end
		end
		executor.run(leg.plan, src, leg.dst, deps, function(results)
			collect(results)
			if onProgress then onProgress(all) end
		end, function(summary)
			collect(summary.results)
			sourceStart = summary.sourceStart
			nextLeg()
		end, sourceStart)
	end
	nextLeg()
end

--- Sets one empty slot to a good, or to none (nil). `done(problem)`, nil when it worked.
local function setSlot(deps, stockList, stockId, cargo, done)
	if deps.countAll(stockList, stockId) ~= 0 then done("slot_not_empty") return end
	send(deps, function() return deps.makeLock(stockList, stockId, cargo) end, function(ok, problem)
		if not ok then done("lock_" .. tostring(problem)) return end
		if deps.fixed(stockList, stockId) ~= cargo then done("lock_no_effect") return end
		done(nil)
	end)
end

--- Copies a slot setup (planner.planSlots, changes) and runs a transfer as one step: all or nothing.
-- `run(finish)` is the transfer; it calls finish(summary). If a slot can't be set, the transfer does not
-- run; if the transfer moves none of its goods, the slots go back too. When some goods moved, the slots
-- stay, since the goods are in them. `onDone(summary)` with summary.slots =
-- { ok, count, problem, stockId, notRestored = { stockId, ... } } when there were changes.
function executor.runWithSlots(changes, dst, deps, run, onDone)
	if #changes == 0 then run(onDone) return end
	deps = deps or executor.gameDeps()
	local done = {}
	local function restore(summary)
		local steps = {}
		for i = #done, 1, -1 do
			local c = done[i]
			steps[#steps + 1] = function(nextStep)
				setSlot(deps, dst.stockList, c.stockId, c.from, function(problem)
					if problem then
						summary.slots.notRestored[#summary.slots.notRestored + 1] = c.stockId
						log.info(string.format("slot %d of %s could not be set back: %s", c.stockId, tostring(dst.name), problem))
					end
					nextStep(true)
				end)
			end
		end
		chain(steps, function() onDone(summary) end)
	end
	local steps = {}
	local failedAt
	for _i, c in ipairs(changes) do
		steps[#steps + 1] = function(nextStep)
			setSlot(deps, dst.stockList, c.stockId, c.to, function(problem)
				if problem then
					failedAt = c.stockId
					nextStep(false, problem)
					return
				end
				done[#done + 1] = c
				nextStep(true)
			end)
		end
	end
	chain(steps, function(ok, problem)
		log.info(string.format("slot setup of %s: %s", tostring(dst.name),
			ok and (#done .. " slot(s) set") or ("slot " .. tostring(failedAt) .. " failed (" .. tostring(problem) .. "), going back")))
		if not ok then
			restore({ results = {}, slots = { ok = false, count = 0, problem = problem, stockId = failedAt, notRestored = {} } })
			return
		end
		run(function(summary)
			local moved = #summary.results == 0
			for _i, r in ipairs(summary.results) do
				-- an undo that failed can leave goods in the slots: moved is nil then
				if r.ok or r.moved == nil then moved = true end
			end
			summary.slots = { ok = moved, count = moved and #done or 0, notRestored = {} }
			if moved then onDone(summary) else restore(summary) end
		end)
	end)
end

--- The units a run really moved.
function executor.movedUnits(summary)
	local units = 0
	for _i, r in ipairs(summary.results) do if r.ok then units = units + (r.moved or 0) end end
	return units
end

--- Books money for the units a run moved: `rate` per unit, taken from the player, or given back with
-- `refund`. Unlimited money (no balance) books nothing. `done(summary)` with summary.paid (or
-- summary.refund) = { rate, units, amount, ok, problem } when there was something to book.
function executor.settle(summary, rate, refund, deps, done)
	local units = executor.movedUnits(summary)
	if rate <= 0 or units <= 0 then done(summary) return end
	deps = deps or executor.gameDeps()
	if deps.balance() == nil then done(summary) return end
	local entry = { rate = rate, units = units, amount = rate * units }
	summary[refund and "refund" or "paid"] = entry
	send(deps, function() return deps.makeBooking(refund and entry.amount or -entry.amount) end, function(ok, problem)
		entry.ok, entry.problem = ok, problem
		log.info(string.format("%s %d for %d units: %s", refund and "refund" or "cost", entry.amount, units,
			ok and "booked" or tostring(problem)))
		done(summary)
	end)
end

--- Undoes a transfer: brings the goods back (planner.planUndo), then sets the empty slots it had
-- changed (`slots` of the undo.lua record) back. `stockListOf(entity)` -> stock list, nil when the
-- warehouse is gone. `onDone({ results, slotsBack = { count, kept = { slot, ... } } })`; kept = slots that
-- hold goods, were changed since, or that the game refused. Each result has src and dst names.
function executor.runUndo(plan, slots, stockListOf, deps, onProgress, onDone)
	deps = deps or executor.gameDeps()
	local all = {}
	local steps = {}
	local destStart
	for _i, leg in ipairs(plan.legs) do
		if leg.plan.moving > 0 then
			steps[#steps + 1] = function(nextStep)
				local before = #all
				local function collect(results)
					for j = #all - before + 1, #results do
						results[j].src = { entity = leg.from.entity, name = leg.from.name }
						results[j].dst = { entity = plan.home.entity, name = plan.home.name }
						all[#all + 1] = results[j]
					end
				end
				executor.run(leg.plan, leg.from, plan.home, deps, function(results)
					collect(results)
					if onProgress then onProgress(all) end
				end, function(summary)
					collect(summary.results)
					destStart = summary.destStart
					nextStep(true)
				end, nil, destStart)
			end
		end
	end
	local back = { count = 0, kept = {} }
	for i = #slots, 1, -1 do
		local s = slots[i]
		steps[#steps + 1] = function(nextStep)
			local stockList = stockListOf(s.entity)
			if stockList == nil then nextStep(true) return end
			if deps.fixed(stockList, s.stockId) ~= s.to then
				back.kept[#back.kept + 1] = s
				nextStep(true)
				return
			end
			setSlot(deps, stockList, s.stockId, s.from, function(problem)
				if problem then
					back.kept[#back.kept + 1] = s
					log.info(string.format("undo: slot %d of %s keeps its good: %s", s.stockId, tostring(s.name), problem))
				else
					back.count = back.count + 1
				end
				nextStep(true)
			end)
		end
	end
	chain(steps, function(ok, problem)
		if not ok then log.info("undo stopped: " .. tostring(problem)) end
		onDone({ results = all, slotsBack = back })
	end)
end

return executor
