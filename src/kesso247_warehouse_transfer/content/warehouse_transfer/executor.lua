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
--   deps.makeLogEntry(entity, entries) -> cmd or nil         (api.cmd.makeJournalLogEntryCmd, optional)
--   deps.logEntries(entity, name) -> number of entries of a logbook entry (optional, 0 if none)
--   deps.gameTime() -> game time in ms (optional; a 0 start and its first amount need different times)
--   deps.hold(after, label, fn) -> runs fn once the game time is later than `after` (pending.add)
--   deps.describeCommand(cmd) -> one line with every readable field of a command (optional)
--   deps.startWithLogValue(entity, name) -> true, or false and why not (optional)
--   deps.entriesText(entity, name) -> the entries of a logbook entry with their times (optional)
--   deps.logTimes(entity, name) -> the times of a logbook entry, or nil (optional)
--   deps.dump(label, model, cargos) -> writes a warehouse's logbook to the log (optional)
--   deps.watch(src, dst, cargos) -> logs later changes of both warehouses' counters (optional)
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
-- moves (startCounters).
-- Revision 15 held the amount until the game time moved on, and the chart still showed nothing
-- (game times 1754800 and 1755400). The first 0 of the game's own totals is dated 1 ms before a game
-- year starts, so the chart seems to need a total from an earlier year. A JournalLogEntry command takes
-- no time (revision 16: "no writable member 'time'"). Revision 17 tries the game's logValue for the
-- first 0 and reads the logbook back. A total that logValue did not start gets its 0 from the command,
-- and its amount is held until the game time moves on, as in revision 15.
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")
local pending = require("kesso247_warehouse_transfer::/warehouse_transfer/pending.lua")
local counters = require("kesso247_warehouse_transfer::/warehouse_transfer/counters.lua")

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
			return api.cmd.makeStockListSetStocksCargoTypeCmd(stockList, { stockId }, cargo)
		end,
		count = model.countFor,
		countAll = model.countAll,
		fixed = model.fixedNow,
		balance = model.balance,
		makeLogEntry = (api.cmd.makeJournalLogEntryCmd ~= nil) and function(entity, entries)
			return api.cmd.makeJournalLogEntryCmd(entity, entries)
		end or nil,
		gameTime = pending.gameTime,
		hold = pending.add,
		describeCommand = counters.describeCommand,
		startWithLogValue = counters.startWithLogValue,
		entriesText = counters.entriesText,
		logTimes = counters.timesOf,
		dump = counters.dump,
		watch = function(src, dst, cargos)
			counters.watch(src, dst, cargos, model.countFor, pending.add, pending.gameTime)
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
			log.info(string.format("%s cargo %s slot %d: before %s, set %s, now %s (try %d%s)", label, tostring(cargo),
				stockId, tostring(before), tostring(target), tostring(after), tries, ok and "" or (", " .. tostring(problem))))
			if not ok then done(false, after, problem) return end
			if after == target then done(true, after) return end
			-- revision 11 on: the first read after a credit can show the old amount on top. Read again
			-- without a command, and the whole slot too, to see if it is a late read or a real add.
			local again = deps.count(stockList, stockId, cargo)
			local all = deps.countAll and deps.countAll(stockList, stockId) or nil
			log.info(string.format("%s cargo %s slot %d: read again %s, whole slot %s", label, tostring(cargo), stockId,
				tostring(again), tostring(all)))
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

local function gameTime(deps)
	if deps.gameTime == nil then return "?" end
	local ok, t = pcall(deps.gameTime)
	return ok and tostring(t) or "?"
end

--- Makes a JournalLogEntry command and writes all its fields to the log.
local function makeLog(deps, what, entity, entries)
	local cmd = deps.makeLogEntry(entity, entries)
	if deps.describeCommand then
		local ok, text = pcall(deps.describeCommand, cmd)
		log.info(string.format("counter command %s (entity %s): %s", what, tostring(entity), ok and tostring(text) or ("error " .. tostring(text))))
	end
	return cmd
end

--- Tries the game's logValue for each 0 of `entries` and reads the logbook back. Returns the entries
-- that still have nothing (they need the command). Never raises.
local function startWithLogValue(deps, side, entries)
	if deps.startWithLogValue == nil or deps.logEntries == nil then return entries end
	local left = {}
	for _i, e in ipairs(entries) do
		local okCall, done, why = pcall(deps.startWithLogValue, side[2], e[1])
		if not okCall then done, why = false, done end
		local okRead, n = pcall(deps.logEntries, side[2], e[1])
		local there = okRead and type(n) == "number" and n > 0
		local okText, text = pcall(function() return deps.entriesText and deps.entriesText(side[2], e[1]) end)
		log.info(string.format("counter %s (entity %s): logValue(%s, 0) at game time %s: %s, logbook now %s", side[1],
			tostring(side[2]), e[1], gameTime(deps), done and "called" or ("failed: " .. tostring(why)),
			okText and tostring(text) or "unreadable"))
		if not there then left[#left + 1] = e end
	end
	return left
end

--- True when every total of `entries` has its newest entry before `now`: an amount written now then
-- gets an entry of its own.
local function allBefore(deps, entity, entries, now)
	if deps.logTimes == nil then return false end
	for _i, e in ipairs(entries) do
		local ok, times = pcall(deps.logTimes, entity, e[1])
		local last = ok and type(times) == "table" and times[#times] or nil
		if type(last) ~= "number" or last >= now then return false end
	end
	return true
end

--- Starts the totals that don't exist yet at 0, before any good moves: with logValue first, and what
-- that did not start with a command of its own. Revision 13 sent the 0 and the amount in one command,
-- and the game kept only the amount (one entry: entries at the same game time replace each other).
-- started[side] = game time of the 0 when the amount has to wait for a later game time.
-- `done()` when answered.
local function startCounters(deps, src, dst, cargos, started, done)
	if deps.makeLogEntry == nil then done() return end
	local steps = {}
	for _i, side in ipairs(sides(src, dst)) do
		local entriesOf = deps.logEntries and function(name) return deps.logEntries(side[2], name) end or nil
		local entries = executor.startEntries(side[3], cargos, entriesOf)
		if #entries > 0 then
			steps[#steps + 1] = function(nextStep)
				local function finish()
					local okT, t = pcall(function() return deps.gameTime and deps.gameTime() end)
					if okT and type(t) == "number" and not allBefore(deps, side[2], entries, t) then started[side[1]] = t end
					nextStep(true)
				end
				local left = startWithLogValue(deps, side, entries)
				if #left == 0 then finish() return end
				send(deps, function() return makeLog(deps, "start", side[2], left) end, function(ok, problem)
					local names = {}
					for _j, e in ipairs(left) do names[#names + 1] = e[1] end
					log.info(string.format("counter %s (entity %s): started at 0 with the command at game time %s: %s%s", side[1],
						tostring(side[2]), gameTime(deps), table.concat(names, " "), ok and "" or (" failed: " .. tostring(problem))))
					if ok or #left < #entries then finish() else nextStep(true) end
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
				send(deps, function() return makeLog(deps, "amount", side[2], entries) end, function(ok, problem)
					log.info(string.format("counter %s at game time %s%s", label, gameTime(deps),
						ok and "" or (" failed: " .. tostring(problem))))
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
				if result.onHeld then result.onHeld() end
				deps.hold(t, label, function() write(function() if result.onHeldWritten then result.onHeldWritten() end end) end)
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
-- summary = { results, moneyBefore, moneyAfter }.
function executor.run(plan, src, dst, deps, onProgress, onDone)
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

	local started = {} -- side -> game time of its 0 start (startCounters)
	local cargos = {}
	for _i, g in ipairs(todo) do cargos[#cargos + 1] = g.cargo end

	-- once the run is done and every counter write went out (held ones too), write both logbooks
	-- again a little later (once the game time moved on), to see what the game kept
	local outstanding, finished, wrote, dumped = 0, false, false, false
	local function dumpLater()
		if dumped or not finished or outstanding > 0 or not wrote then return end
		if deps.dump == nil or deps.hold == nil then return end
		dumped = true
		local okT, t = pcall(function() return deps.gameTime and deps.gameTime() end)
		deps.hold(okT and t or nil, "logbook dump after the held counters", function()
			deps.dump("later source", src, cargos)
			deps.dump("later destination", dst, cargos)
		end)
	end
	local function onHeld() outstanding = outstanding + 1 end
	local function onHeldWritten() outstanding = outstanding - 1; dumpLater() end

	local i = 0
	local function nextGood()
		i = i + 1
		local g = todo[i]
		if g == nil then
			summary.moneyAfter = deps.balance()
			log.info("transfer done: " .. #results .. " good(s)")
			finished = true
			onDone(summary)
			dumpLater()
			if wrote and deps.watch then
				local okW, err = pcall(deps.watch, src, dst, cargos)
				if not okW then log.info("watch failed: " .. tostring(err)) end
			end
			return
		end
		moveGood(g, src, dst, deps, function(result)
			result.onHeld, result.onHeldWritten = onHeld, onHeldWritten
			results[#results + 1] = result
			-- read the changed slots once more: in revision 11 the first read after a set showed the
			-- old amount added on top (30 + set 77 read 107), and the second set read right
			for _j, c in ipairs(g.credits) do
				log.info(string.format("check cargo %s destination slot %d now %s", tostring(g.cargo), c.stockId,
					tostring(deps.count(dst.stockList, c.stockId, g.cargo))))
			end
			for _j, d in ipairs(g.debits) do
				log.info(string.format("check cargo %s source slot %d now %s", tostring(g.cargo), d.stockId,
					tostring(deps.count(src.stockList, d.stockId, g.cargo))))
			end
			local function after()
				if onProgress then pcall(onProgress, results) end
				nextGood()
			end
			if result.ok and deps.makeLogEntry ~= nil then wrote = true end
			if result.ok then addCounters(deps, src, dst, result, started, after) else after() end
		end)
	end
	if #todo == 0 then nextGood() return end
	startCounters(deps, src, dst, cargos, started, nextGood)
end

return executor
