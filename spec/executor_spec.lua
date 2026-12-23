local executor = require("kesso247_warehouse_transfer::/warehouse_transfer/executor.lua")
local planner = require("kesso247_warehouse_transfer::/warehouse_transfer/planner.lua")
local S = require("slots")

local GRAIN, FUEL, OIL = 1, 10, 11

--- An in-memory game: store[stockList][stockId] = { fixed, n = { cargo -> units } }.
-- opts.refuse(kind, n) -> true refuses the n-th command of that kind ("set" or "lock");
-- opts.noEffect(kind, n) -> true answers success but changes nothing (a silently ignored command).
local function fakeGame(store, opts)
	opts = opts or {}
	local calls = { set = 0, lock = 0 }
	local sent = {}
	local deps = {}
	function deps.makeSet(sl, sid, amount, cargo)
		return { kind = "set", sl = sl, sid = sid, amount = amount, cargo = cargo }
	end
	function deps.makeLock(sl, sid, cargo)
		return { kind = "lock", sl = sl, sid = sid, cargo = cargo }
	end
	function deps.send(cmd, callback)
		calls[cmd.kind] = (calls[cmd.kind] or 0) + 1
		local n = calls[cmd.kind]
		sent[#sent + 1] = cmd
		if opts.refuse and opts.refuse(cmd.kind, n) then callback(false) return end
		if cmd.kind == "log" then
			if opts.logs then opts.logs[#opts.logs + 1] = cmd end
			callback(not (opts.refuse and opts.refuse("log", n)))
			return
		end
		if not (opts.noEffect and opts.noEffect(cmd.kind, n)) then
			local slot = store[cmd.sl][cmd.sid]
			if cmd.kind == "lock" then
				slot.fixed = cmd.cargo
				slot.n = {}
			else
				local cargo = slot.fixed or cmd.cargo
				slot.n[cargo] = cmd.amount
			end
		end
		callback(true)
	end
	function deps.count(sl, sid, cargo) return store[sl][sid].n[cargo] or 0 end
	function deps.countAll(sl, sid)
		local t = 0
		for _, v in pairs(store[sl][sid].n) do t = t + v end
		return t
	end
	function deps.fixed(sl, sid) return store[sl][sid].fixed end
	function deps.balance() return 1000 end
	return deps, sent
end

local function run(plan, src, dst, deps)
	local summary
	executor.run(plan, src, dst, deps, nil, function(s) summary = s end)
	return summary
end

describe("executor.run with a slot the player agreed to overwrite", function()
	local src, dst, store
	before_each(function()
		src = S.warehouse(1, { S.slot(0, { fixed = OIL, counts = { [OIL] = 80 } }) })
		dst = S.warehouse(2, { S.slot(0, { fixed = FUEL, holds = { FUEL, OIL }, capacity = 100, counts = { [FUEL] = 40 } }) })
		store = {
			[1] = { [0] = { fixed = OIL, n = { [OIL] = 80 } } },
			[2] = { [0] = { fixed = FUEL, n = { [FUEL] = 40 } } },
		}
	end)

	it("deletes the other good, sets the slot and moves the good", function()
		local plan = planner.plan(src, dst, { { cargo = OIL, amount = 80, overwrite = { [0] = true } } })
		local r = run(plan, src, dst, fakeGame(store)).results[1]
		assert.is_true(r.ok)
		assert.equal(80, r.moved)
		assert.same({ { cargo = FUEL, amount = 40 } }, r.deleted)
		assert.equal(OIL, store[2][0].fixed)
		assert.equal(80, store[2][0].n[OIL])
		assert.is_nil(store[2][0].n[FUEL])
		assert.equal(0, store[1][0].n[OIL])
	end)

	it("puts the other good back when a later step fails", function()
		local plan = planner.plan(src, dst, { { cargo = OIL, amount = 80, overwrite = { [0] = true } } })
		-- set 1 credits, set 2 (debit) refused, then undo
		local deps = fakeGame(store, { refuse = function(kind, n) return kind == "set" and n == 2 end })
		local r = run(plan, src, dst, deps).results[1]
		assert.is_false(r.ok)
		assert.same({}, r.undoFailed)
		assert.is_nil(r.deleted)
		assert.equal(FUEL, store[2][0].fixed)
		assert.equal(40, store[2][0].n[FUEL])
		assert.equal(80, store[1][0].n[OIL])
	end)

	it("stops when the slot holds something else than at the review", function()
		local plan = planner.plan(src, dst, { { cargo = OIL, amount = 80, overwrite = { [0] = true } } })
		store[2][0].n[OIL] = 5
		local r = run(plan, src, dst, fakeGame(store)).results[1]
		assert.equal("slot_changed", r.problem)
		assert.equal(40, store[2][0].n[FUEL])
	end)
end)

describe("executor.run", function()
	local src, dst, store
	before_each(function()
		src = S.warehouse(1, {
			S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }),
			S.slot(1, { fixed = OIL, counts = { [OIL] = 50 } }),
		})
		dst = S.warehouse(2, {
			S.slot(0, { fixed = GRAIN, capacity = 100, counts = { [GRAIN] = 30 } }),
			S.slot(1, { holds = { FUEL, OIL }, capacity = 500 }),
		})
		store = {
			[1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } }, [1] = { fixed = OIL, n = { [OIL] = 50 } } },
			[2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } }, [1] = { fixed = nil, n = {} } },
		}
	end)

	it("credits the destination first, then debits the source", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		local deps, sent = fakeGame(store)
		local summary = run(plan, src, dst, deps)
		assert.is_true(summary.results[1].ok)
		assert.equal(70, summary.results[1].moved)
		assert.equal(100, store[2][0].n[GRAIN])
		assert.equal(50, store[1][0].n[GRAIN])
		assert.equal(2, sent[1].sl)
		assert.equal(1, sent[2].sl)
		assert.equal(1000, summary.moneyBefore)
		assert.equal(1000, summary.moneyAfter)
	end)

	it("locks an empty configurable slot before it fills it", function()
		local plan = planner.plan(src, dst, { { cargo = OIL, amount = 50 } })
		local deps, sent = fakeGame(store)
		local summary = run(plan, src, dst, deps)
		assert.is_true(summary.results[1].ok)
		assert.equal("lock", sent[1].kind)
		assert.equal(OIL, store[2][1].fixed)
		assert.equal(50, store[2][1].n[OIL])
		assert.equal(0, store[1][1].n[OIL])
	end)

	it("stops without debiting when the game refuses the stock command", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		local deps = fakeGame(store, { refuse = function(kind) return kind == "set" end })
		local r = run(plan, src, dst, deps).results[1]
		assert.is_false(r.ok)
		assert.equal("refused", r.problem)
		assert.equal(0, r.moved)
		assert.equal(120, store[1][0].n[GRAIN])
		assert.equal(30, store[2][0].n[GRAIN])
	end)

	it("treats a command that changes nothing as refused", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		local deps = fakeGame(store, { noEffect = function(kind) return kind == "set" end })
		local r = run(plan, src, dst, deps).results[1]
		assert.equal("no_effect:30:100:30", r.problem)
		assert.equal(120, store[1][0].n[GRAIN])
	end)

	it("counts a set whose amount shows on the next try as done", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		local deps, sent = fakeGame(store, { noEffect = function(kind, n) return kind == "set" and n == 1 end })
		local r = run(plan, src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.equal(100, store[2][0].n[GRAIN])
		assert.equal(50, store[1][0].n[GRAIN])
		assert.equal(100, sent[2].amount) -- the same target again, not a second +70
	end)

	it("adds to a slot that already holds the good", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 22 } })
		local deps = fakeGame(store)
		local r = run(plan, src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.equal(52, store[2][0].n[GRAIN])
	end)

	it("undoes the credit when the debit is refused", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		local deps = fakeGame(store, { refuse = function(kind, n) return kind == "set" and n == 2 end })
		local r = run(plan, src, dst, deps).results[1]
		assert.is_false(r.ok)
		assert.equal(30, store[2][0].n[GRAIN])
		assert.equal(120, store[1][0].n[GRAIN])
		assert.equal(0, #r.undoFailed)
	end)

	it("reports an undo that fails", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		-- set 1 credits, set 2 (debit) refused, set 3 (undo) refused
		local deps = fakeGame(store, { refuse = function(kind, n) return kind == "set" and n >= 2 end })
		local r = run(plan, src, dst, deps).results[1]
		assert.equal(1, #r.undoFailed)
		assert.same({ side = "destination", stockId = 0, expected = 30, cargo = GRAIN }, r.undoFailed[1])
		assert.is_nil(r.moved)
	end)

	it("stops a good when its lock has no effect", function()
		local plan = planner.plan(src, dst, { { cargo = OIL, amount = 50 } })
		local deps = fakeGame(store, { noEffect = function(kind) return kind == "lock" end })
		local r = run(plan, src, dst, deps).results[1]
		assert.equal("lock_no_effect", r.problem)
		assert.equal(50, store[1][1].n[OIL])
	end)

	it("fills only the space that is left when the slot filled up meanwhile", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } })
		store[2][0].n[GRAIN] = 90 -- a truck delivered 60 after the review
		local deps = fakeGame(store)
		local r = run(plan, src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.equal(10, r.moved)
		assert.equal(100, store[2][0].n[GRAIN])
		assert.equal(110, store[1][0].n[GRAIN])
	end)

	it("moves every good of the plan, one after the other", function()
		local plan = planner.plan(src, dst, { { cargo = GRAIN, amount = 70 }, { cargo = OIL, amount = 50 } })
		local deps = fakeGame(store)
		local summary = run(plan, src, dst, deps)
		assert.equal(2, #summary.results)
		assert.is_true(summary.results[1].ok)
		assert.is_true(summary.results[2].ok)
	end)

	it("reports a missing debug command", function()
		local saved = api
		api = { cmd = {} } -- luacheck: ignore 121
		assert.equal("no_debug", executor.commandProblem())
		api = { cmd = { debug = { makeStockSetCargoAmountCmd = function() end } } } -- luacheck: ignore 121
		assert.is_nil(executor.commandProblem())
		api = saved -- luacheck: ignore 121
	end)
end)

describe("executor.run counters", function()
	local src, dst, store
	before_each(function()
		src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 30 } }) })
		store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } } } }
	end)

	local function withLogs(deps, logs)
		function deps.makeLogEntry(entity, entries) return { kind = "log", entity = entity, entries = entries } end
		return deps, logs
	end

	it("adds the moved amount to Outgoing at the source and Incoming at the destination, total and per good", function()
		local logs = {}
		local deps = withLogs(fakeGame(store, { logs = logs }), logs)
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.equal(2, #logs)
		assert.equal(1, logs[1].entity)
		assert.same({ { "itemsLoaded", 70, true }, { "itemsLoaded1", 70, true } }, logs[1].entries)
		assert.equal(2, logs[2].entity)
		assert.same({ { "itemsUnloaded", 70, true }, { "itemsUnloaded1", 70, true } }, logs[2].entries)
		assert.same({ source = true, destination = true }, r.counters)
	end)

	it("keeps the move when a counter can't be written", function()
		local logs = {}
		local deps = withLogs(fakeGame(store, { logs = logs, refuse = function(kind) return kind == "log" end }), logs)
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.equal(70, r.moved)
		assert.equal(100, store[2][0].n[GRAIN])
		assert.same({ source = false, destination = false }, r.counters)
	end)

	it("writes no counter when the good did not move", function()
		local logs = {}
		local deps = withLogs(fakeGame(store, { logs = logs, refuse = function(kind) return kind == "set" end }), logs)
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
		assert.is_false(r.ok)
		assert.equal(0, #logs)
	end)
end)

describe("executor counter start", function()
	it("lists only the totals that have no entries yet", function()
		local have = { itemsUnloaded = 3 }
		local e = executor.startEntries("itemsUnloaded", { 1, 9 }, function(name) return have[name] or 0 end)
		assert.same({ { "itemsUnloaded1", 0, false }, { "itemsUnloaded9", 0, false } }, e)
		assert.same({}, executor.startEntries("itemsLoaded", { 1 }, nil))
	end)

	it("sends the 0 start in its own command before any good moves, then adds the amount", function()
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 30 } }) })
		local store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } } } }
		local logs = {}
		local deps, sent = fakeGame(store, { logs = logs })
		function deps.makeLogEntry(entity, entries) return { kind = "log", entity = entity, entries = entries } end
		function deps.logEntries(entity, name) return (entity == 2 and name == "itemsUnloaded") and 4 or 0 end
		run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps)
		assert.equal("log", sent[1].kind)
		assert.equal("log", sent[2].kind)
		assert.equal("set", sent[3].kind)
		assert.same({ { "itemsLoaded", 0, false }, { "itemsLoaded1", 0, false } }, logs[1].entries)
		assert.same({ { "itemsUnloaded1", 0, false } }, logs[2].entries)
		assert.same({ { "itemsLoaded", 70, true }, { "itemsLoaded1", 70, true } }, logs[3].entries)
		assert.same({ { "itemsUnloaded", 70, true }, { "itemsUnloaded1", 70, true } }, logs[4].entries)
	end)
end)

describe("executor holds a new total's first amount while the game is paused", function()
	local pending = require("kesso247_warehouse_transfer::/warehouse_transfer/pending.lua")

	local function setup(clock)
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 30 } }) })
		local store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } } } }
		local logs = {}
		local deps = fakeGame(store, { logs = logs })
		function deps.makeLogEntry(entity, entries) return { kind = "log", entity = entity, entries = entries } end
		function deps.logEntries() return 0 end
		function deps.gameTime() return clock.t end
		deps.hold = pending.add
		return src, dst, deps, logs
	end

	before_each(function() pending.items = {} end)

	it("writes the 0 starts now and the amounts once the game time moves on", function()
		local clock = { t = 1000 }
		local src, dst, deps, logs = setup(clock)
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.is_true(r.held)
		assert.equal(2, #logs) -- only the two 0 starts
		assert.equal(2, pending.count())
		pending.flush(function() return 1000 end) -- still paused
		assert.equal(2, #logs)
		pending.flush(function() return 1200 end)
		assert.equal(4, #logs)
		assert.same({ { "itemsLoaded", 70, true }, { "itemsLoaded1", 70, true } }, logs[3].entries)
		assert.same({ { "itemsUnloaded", 70, true }, { "itemsUnloaded1", 70, true } }, logs[4].entries)
		assert.equal(0, pending.count())
	end)

	it("writes at once when the game time moved during the transfer", function()
		local clock = { t = 1000 }
		local src, dst, deps, logs = setup(clock)
		local send = deps.send
		function deps.send(cmd, cb) clock.t = clock.t + 200; send(cmd, cb) end
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
		assert.is_true(r.ok)
		assert.falsy(r.held)
		assert.equal(4, #logs)
		assert.equal(0, pending.count())
	end)
end)

describe("executor log", function()
	local function setup(refuse)
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 30 } }) })
		src.name, dst.name = "North", "South"
		local store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } } } }
		local deps = fakeGame(store, { logs = {}, refuse = refuse })
		function deps.makeLogEntry(entity, entries) return { kind = "log", entity = entity, entries = entries } end
		function deps.logEntries() return 0 end
		LOG = {}
		return run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1], store
	end

	it("writes one line for a transfer that went well", function()
		assert.is_true(setup().ok)
		assert.equal(1, #LOG)
		assert.truthy(LOG[1]:find("transfer North -> South: cargo 1 +70", 1, true), LOG[1])
	end)

	it("writes why a counter failed, and keeps the move", function()
		local r, store = setup(function(kind) return kind == "log" end)
		assert.is_true(r.ok)
		assert.equal(100, store[2][0].n[GRAIN])
		local all = table.concat(LOG, "\n")
		assert.truthy(all:find("counter destination (entity 2): could not start at 0: refused", 1, true), all)
		assert.truthy(all:find("counter destination (entity 2): itemsUnloaded +70 for cargo 1 failed: refused", 1, true), all)
	end)

	it("writes why a good was not moved", function()
		assert.is_false(setup(function(kind) return kind == "set" end).ok)
		assert.truthy(LOG[#LOG]:find("cargo 1 not moved (", 1, true), LOG[#LOG])
	end)
end)

describe("executor reads a slot again when the first read is off", function()
	it("logs the wrong read in one line and sets again", function()
		LOG = {}
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 67 } }) })
		local store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 67 } } } }
		local deps = fakeGame(store)
		local count = deps.count
		local first = true
		function deps.count(sl, sid, cargo)
			local n = count(sl, sid, cargo)
			if sl == 2 and n == 131 and first then first = false return 198 end
			return n
		end
		local r = run(planner.plan(src, dst, { { cargo = GRAIN, amount = 64 } }), src, dst, deps).results[1]
		assert.is_true(r.ok)
		local found = false
		for _i, l in ipairs(LOG) do
			if l:find("credit cargo 1 slot 0: shows 198 instead of 131 (try 1)", 1, true) then found = true end
		end
		assert.is_true(found)
	end)
end)

describe("executor.runAll", function()
	local pending = require("kesso247_warehouse_transfer::/warehouse_transfer/pending.lua")
	local src, a, b, store
	before_each(function()
		pending.items = {}
		src = S.warehouse(1, { S.slot(0, { fixed = FUEL, capacity = 1000, counts = { [FUEL] = 1000 } }) })
		a = S.warehouse(2, { S.slot(0, { fixed = FUEL, capacity = 500 }) })
		b = S.warehouse(3, { S.slot(0, { fixed = FUEL, capacity = 500 }) })
		store = { [1] = { [0] = { fixed = FUEL, n = { [FUEL] = 1000 } } }, [2] = { [0] = { fixed = FUEL, n = {} } },
			[3] = { [0] = { fixed = FUEL, n = {} } } }
	end)
	local function runAll(deps)
		local summary, seen = nil, {}
		executor.runAll(planner.planEmpty(src, { a, b }).legs, src, deps,
			function(results) seen[#seen + 1] = #results end, function(s) summary = s end)
		return summary, seen
	end

	it("moves a good to one warehouse after the other, and names each", function()
		local s, seen = runAll((fakeGame(store)))
		assert.equal(0, store[1][0].n[FUEL])
		assert.equal(500, store[2][0].n[FUEL])
		assert.equal(500, store[3][0].n[FUEL])
		assert.equal(2, #s.results)
		assert.equal("W2", s.results[1].dst.name)
		assert.equal("W3", s.results[2].dst.name)
		assert.same({ 1, 2 }, seen)
	end)

	it("goes on when one warehouse fails, and keeps those goods in the source", function()
		local deps = fakeGame(store)
		local make = deps.makeSet
		function deps.makeSet(sl, ...) if sl == 2 then error("no") end return make(sl, ...) end
		local s = runAll(deps)
		assert.is_false(s.results[1].ok)
		assert.is_true(s.results[2].ok)
		assert.equal(500, store[1][0].n[FUEL])
		assert.equal(500, store[3][0].n[FUEL])
	end)

	it("holds the source's amounts of every leg while paused, so its 0 start is kept", function()
		local logs, have = {}, {}
		local deps = fakeGame(store, { logs = logs })
		function deps.makeLogEntry(entity, entries)
			for _, e in ipairs(entries) do have[entity .. e[1]] = 1 end
			return { kind = "log", entity = entity, entries = entries }
		end
		function deps.logEntries(entity, name) return have[entity .. name] or 0 end
		function deps.gameTime() return 1000 end
		deps.hold = pending.add
		runAll(deps)
		for _, l in ipairs(logs) do assert.equal(0, l.entries[1][2]) end -- only 0 starts so far
		assert.equal(4, pending.count())
		pending.flush(function() return 1200 end)
		local out = 0
		for _, l in ipairs(logs) do if l.entity == 1 then out = out + l.entries[1][2] end end
		assert.equal(1000, out)
	end)
end)

describe("executor.runWithSlots", function()
	local changes = { { stockId = 0, to = GRAIN }, { stockId = 1, from = OIL, to = FUEL } }
	local store
	before_each(function() store = { [2] = { [0] = { n = {} }, [1] = { fixed = OIL, n = {} } } } end)
	local function go(deps, results, onRun)
		local ran, summary = false, nil
		executor.runWithSlots(changes, S.warehouse(2, {}), deps, function(finish)
			ran = true
			if onRun then onRun() end
			finish({ results = results })
		end, function(s) summary = s end)
		return ran, summary
	end

	it("sets the slots, then runs the transfer", function()
		local ran, s = go((fakeGame(store)), { { cargo = GRAIN, ok = true, moved = 5 } }, function()
			assert.equal(GRAIN, store[2][0].fixed)
			assert.equal(FUEL, store[2][1].fixed)
		end)
		assert.is_true(ran)
		assert.same({ ok = true, count = 2, notRestored = {} }, s.slots)
	end)

	it("keeps the slots when there are no goods to move", function()
		local _, s = go((fakeGame(store)), {})
		assert.is_true(s.slots.ok)
		assert.equal(FUEL, store[2][1].fixed)
	end)

	it("puts every slot back and moves nothing when one can't be set", function()
		local ran, s = go((fakeGame(store, { refuse = function(_, n) return n == 2 end })), {})
		assert.is_false(ran)
		assert.is_nil(store[2][0].fixed)
		assert.equal(OIL, store[2][1].fixed)
		assert.is_false(s.slots.ok)
		assert.equal("lock_refused", s.slots.problem)
		assert.equal(1, s.slots.stockId)
		assert.same({}, s.slots.notRestored)
	end)

	it("puts the slots back when no good moved", function()
		local _, s = go((fakeGame(store)), { { cargo = GRAIN, ok = false, moved = 0 } })
		assert.is_false(s.slots.ok)
		assert.is_nil(store[2][0].fixed)
		assert.equal(OIL, store[2][1].fixed)
	end)

	it("never clears a slot that holds goods, and says which one it left", function()
		local _, s = go((fakeGame(store)), { { cargo = GRAIN, ok = false, moved = 0 } }, function() store[2][0].n[GRAIN] = 3 end)
		assert.same({ 0 }, s.slots.notRestored)
		assert.equal(3, store[2][0].n[GRAIN])
		assert.equal(OIL, store[2][1].fixed)
	end)
end)
