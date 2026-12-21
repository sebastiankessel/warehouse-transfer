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

describe("executor starts a new total with logValue", function()
	local pending = require("kesso247_warehouse_transfer::/warehouse_transfer/pending.lua")

	--- opts.logValue(entity, name, book): the fake game's logValue; nil when the game has none.
	local function setup(opts)
		local src = S.warehouse(1, { S.slot(0, { fixed = GRAIN, counts = { [GRAIN] = 120 } }) })
		local dst = S.warehouse(2, { S.slot(0, { fixed = GRAIN, capacity = 200, counts = { [GRAIN] = 30 } }) })
		local store = { [1] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 120 } } }, [2] = { [0] = { fixed = GRAIN, n = { [GRAIN] = 30 } } } }
		local logs, clock = {}, opts.clock or { t = 1000 }
		local deps = fakeGame(store, { logs = logs, refuse = opts.refuse })
		local book = { {}, {} } -- entity -> name -> times
		function deps.makeLogEntry(entity, entries) return { kind = "log", entity = entity, entries = entries } end
		local send = deps.send
		function deps.send(cmd, cb)
			if cmd.kind == "log" and not (opts.refuse and opts.refuse("log")) then
				for _i, e in ipairs(cmd.entries) do
					book[cmd.entity][e[1]] = book[cmd.entity][e[1]] or {}
					table.insert(book[cmd.entity][e[1]], clock.t)
				end
			end
			send(cmd, cb)
		end
		function deps.logEntries(entity, name) return book[entity][name] and #book[entity][name] or 0 end
		function deps.logTimes(entity, name) return book[entity][name] end
		function deps.entriesText(entity, name) return book[entity][name] and table.concat(book[entity][name], " ") or "none" end
		function deps.gameTime() return clock.t end
		deps.hold = pending.add
		if opts.logValue then
			deps.startWithLogValue = function(entity, name) return opts.logValue(entity, name, book) end
		end
		deps.dumps = {}
		function deps.dump(label) deps.dumps[#deps.dumps + 1] = label end
		return src, dst, deps, logs, store
	end

	before_each(function() pending.items = {}; LOG = {} end)

	local function logged(text)
		for _i, l in ipairs(LOG) do if l:find(text, 1, true) then return true end end
		return false
	end
	local function transfer(src, dst, deps)
		return run(planner.plan(src, dst, { { cargo = GRAIN, amount = 70 } }), src, dst, deps).results[1]
	end

	it("writes the amount at once when the 0 got an earlier time", function()
		local src, dst, deps, logs = setup({ logValue = function(e, name, book) book[e][name] = { 499 } return true end })
		local r = transfer(src, dst, deps)
		assert.is_true(r.ok)
		assert.falsy(r.held)
		assert.equal(2, #logs) -- no 0 commands, only the amounts
		assert.same({ { "itemsLoaded", 70, true }, { "itemsLoaded1", 70, true } }, logs[1].entries)
		assert.same({ { "itemsUnloaded", 70, true }, { "itemsUnloaded1", 70, true } }, logs[2].entries)
		assert.is_true(logged("counter destination (entity 2): logValue(itemsUnloaded, 0) at game time 1000: called, logbook now 499"))
	end)

	it("holds the amount when the 0 got the current time", function()
		local src, dst, deps, logs = setup({ logValue = function(e, name, book) book[e][name] = { 1000 } return true end })
		local r = transfer(src, dst, deps)
		assert.is_true(r.ok)
		assert.is_true(r.held)
		assert.equal(0, #logs)
		pending.flush(function() return 1200 end)
		assert.equal(2, #logs)
	end)

	it("falls back to the command when logValue is missing, fails, raises or writes nothing", function()
		local cases = {
			{},
			{ logValue = function() return false, "not here" end, text = "failed: not here, logbook now none" },
			{ logValue = function() error("boom") end, text = "boom" },
			{ logValue = function() return true end, text = "called, logbook now none" },
		}
		for _i, opts in ipairs(cases) do
			pending.items = {}
			LOG = {}
			local src, dst, deps, logs = setup(opts)
			local r = transfer(src, dst, deps)
			assert.is_true(r.ok)
			assert.is_true(r.held)
			assert.equal(2, #logs)
			assert.same({ { "itemsLoaded", 0, false }, { "itemsLoaded1", 0, false } }, logs[1].entries)
			assert.same({ { "itemsUnloaded", 0, false }, { "itemsUnloaded1", 0, false } }, logs[2].entries)
			if opts.text then assert.is_true(logged(opts.text)) end
			pending.flush(function() return 1200 end)
			assert.equal(4, #logs)
		end
	end)

	it("sends the command only for the totals logValue did not start", function()
		local src, dst, deps, logs = setup({ logValue = function(e, name, book)
			if name == "itemsLoaded" or name == "itemsUnloaded" then book[e][name] = { 499 } end
			return true
		end })
		assert.is_true(transfer(src, dst, deps).held)
		assert.same({ { "itemsLoaded1", 0, false } }, logs[1].entries)
		assert.same({ { "itemsUnloaded1", 0, false } }, logs[2].entries)
	end)

	it("keeps the move when every counter write fails", function()
		local src, dst, deps, _logs, store = setup({
			logValue = function() error("boom") end,
			refuse = function(kind) return kind == "log" end,
		})
		local r = transfer(src, dst, deps)
		assert.is_true(r.ok)
		assert.equal(70, r.moved)
		assert.equal(100, store[2][0].n[GRAIN])
	end)

	it("starts the watch after the transfer, and a failing watch changes nothing", function()
		local src, dst, deps = setup({})
		local seen
		deps.watch = function(s, d, cargos) seen = { s, d, cargos } error("boom") end
		assert.is_true(transfer(src, dst, deps).ok)
		assert.equal(src, seen[1])
		assert.equal(dst, seen[2])
		assert.same({ GRAIN }, seen[3])
		assert.is_true(logged("watch failed: "))
	end)

	it("writes both logbooks again a little after the held amounts went out", function()
		local clock = { t = 1000 }
		local src, dst, deps = setup({ clock = clock })
		transfer(src, dst, deps)
		clock.t = 1200
		pending.flush(deps.gameTime) -- the held amounts go out
		pending.flush(deps.gameTime) -- same time: not yet
		assert.same({}, deps.dumps)
		clock.t = 1400
		pending.flush(deps.gameTime)
		assert.same({ "later source", "later destination" }, deps.dumps)
		assert.equal(0, pending.count())
	end)
end)

describe("executor reads a slot again when the first read is off", function()
	it("logs a second read and the whole slot before it sets again", function()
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
			if l:find("credit cargo 1 slot 0: read again 131, whole slot 131", 1, true) then found = true end
		end
		assert.is_true(found)
	end)
end)
