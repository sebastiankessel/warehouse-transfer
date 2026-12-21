-- The dev-only screenshot harness (tools/screenshot_harness): builds its scene in the mock game and
-- checks with the main mod's own reader and planner that every status shows up.
local json = require("json")
local mock = require("mock_game")

local ID = "kesso247_wt_screenshot_harness"
local DIR = "tools/screenshot_harness/" .. ID
table.insert(package.searchers, 2, function(name)
	local own = name:match("^" .. ID .. "::(/.*)$")
	if not own then return nil end
	return assert(load(read_file(DIR .. "/content" .. own), "@" .. name)), own
end)

local GRAIN, FUEL, CRUDE, TOOLS, MACHINES = 1, 10, 11, 20, 21
local HOLDS = { bulk = { GRAIN, 12 }, goods = { TOOLS }, liquid = { CRUDE, FUEL }, flatbed = { MACHINES } }
local scene = require(ID .. "::/wt_screenshot_harness/scene.lua")
local world, H, said, proposals, terrain, busyAt, keepParams

local function install(capacity)
	world = mock.reset()
	proposals, said, busyAt, keepParams = {}, {}, nil, true
	terrain = function() return 10 end
	local CT = api.type.ComponentType
	CT.CONSTRUCTION, CT.BASE_EDGE = 50, 51
	local function vec(...) return { ... } end
	api.type.Vec2f = { new = vec }
	api.type.Vec4f = { new = vec }
	api.type.Mat4f = { new = function(a, b, c, d)
		local t = {}
		for _, col in ipairs({ a, b, c, d }) do for _, v in ipairs(col) do t[#t + 1] = v end end
		return t
	end }
	api.type.Context = { new = function() return {} end }
	api.type.SimpleProposal = { new = function() return {} end, ConstructionEntity = { new = function() return {} end } }
	api.gui = { camera = { getCameraData = function() return { x = 0, y = 0 } end, setManualCamera = function() end } }
	api.engine.terrain = {
		isValidCoordinate = function(v) return math.abs(v[1]) < 3000 and math.abs(v[2]) < 3000 end,
		isOnWater = function() return false end,
		getHeightAt = function(v) return terrain(v[1], v[2]) end,
	}
	api.engine.util.getYear = function() return 1961 end
	api.engine.util.octree = { findEntitiesInCircle = function(c) return busyAt and busyAt(c[1], c[2]) and { 1 } or {} end }
	api.engine.getEntitiesWithComponent = function(ct)
		local ids = {}
		for e, c in pairs(world.components) do if c[ct] then ids[#ids + 1] = e end end
		return ids
	end
	local classes = { "bulk", "goods", "liquid", "flatbed" }
	api.res.moduleRep = {
		find = function(name)
			for id, class in ipairs(classes) do if name == "::/warehouses/wh_" .. class .. ".module" then return id end end
			return -1
		end,
		get = function(id) return { metadata = {}, updateScript = { fileName = classes[id] .. "@fn", params = { yearFrom = 1940 } } } end,
	}
	api.cmd.makeEntitySetNameCmd = function(e, name) return { kind = "name", e = e, name = name } end
	api.cmd.makeWorldBuildProposalCmd = function(p) return { kind = "build", p = p } end
	local send, nextId = api.cmd.sendCommand, 1000
	api.cmd.sendCommand = function(cmd, cb)
		if cmd.kind == "name" then world.names[cmd.e] = cmd.name cb(cmd, true) return end
		if cmd.kind ~= "build" then send(cmd, cb) return end
		proposals[#proposals + 1] = cmd.p
		if world.refuseBuild and world.refuseBuild(#proposals) then
			cb({ resultProposalData = { errorState = { messages = { "Collision" }, critical = true } } }, false)
			return
		end
		for _, con in ipairs(cmd.p.constructionsToRemove or {}) do
			world.components[con], world.components[con - 1] = nil, nil
		end
		for _, ce in ipairs(cmd.p.constructionsToAdd or {}) do
			local ids, slots = {}, {}
			for id in pairs(ce.params.modules) do ids[#ids + 1] = id end
			table.sort(ids)
			for i, id in ipairs(ids) do
				local class = ce.params.modules[id].name:match("wh_(%a+)%.module")
				slots[i] = { holds = HOLDS[class], class = class:upper(), capacity = capacity }
			end
			nextId = nextId + 10
			mock.warehouse(nextId, "New York Warehouse", slots)
			world.components[nextId + 1] = { [CT.CONSTRUCTION] = { params = keepParams and ce.params or {}, transf = ce.transf } }
		end
		cb(cmd, true)
	end
	package.loaded[ID .. "::/wt_screenshot_harness/harness.lua"] = nil
	H = require(ID .. "::/wt_screenshot_harness/harness.lua")
end

local function quiet(fn)
	local real = print
	print = function() end -- luacheck: ignore 121
	local ok, err = pcall(fn)
	print = real -- luacheck: ignore 121
	if not ok then error(err, 0) end
end
local function report(t) said[#said + 1] = t end
local function setUp() quiet(function() H.setUp(report) H.step() end) return said[#said] end

local function planned()
	local model = require(MOD_ID .. "::/warehouse_transfer/model.lua")
	local planner = require(MOD_ID .. "::/warehouse_transfer/planner.lua")
	local found = H.find()
	local src, dst = model.warehouse(found.north.warehouse), model.warehouse(found.south.warehouse)
	local requests = {}
	for _, g in ipairs(planner.sourceGoods(src).goods) do requests[#requests + 1] = { cargo = g.cargo, amount = g.amount } end
	-- the window's order: by name
	table.sort(requests, function(a, b) return model.cargoName(a.cargo):lower() < model.cargoName(b.cargo):lower() end)
	local by = {}
	for _, g in ipairs(planner.plan(src, dst, requests).goods) do by[g.cargo] = g end
	return by, src, dst
end

local READY = "Scene ready: North Depot and South Depot."

describe("screenshot harness", function()
	it("uses the vanilla slot ids, in stock order", function()
		-- decoded like warehouse.script.lua's DecodeSlotId
		local ids = {}
		for id in pairs(scene.modules(scene.depots[1])) do ids[#ids + 1] = id end
		table.sort(ids)
		local at = {}
		for i, id in ipairs(ids) do
			local n = id // 10
			at[i] = (n % 250000 - 250) .. "," .. (n // 250000 - 250)
		end
		assert.same({ "-4,3", "0,3", "4,3", "-4,7", "0,7", "4,7" }, at)
	end)

	it("shows every status of the transfer window, at any capacity", function()
		for _, capacity in ipairs({ 500, 400, 300 }) do
			install(capacity)
			assert.equal(READY, setUp())
			local by, src, dst = planned()
			assert.equal("North Depot", src.name)
			assert.equal("South Depot", dst.name)
			assert.equal("ok", by[GRAIN].status)
			assert.equal("ok", by[TOOLS].status)
			assert.equal("partial", by[FUEL].status)
			assert.equal("none", by[CRUDE].status)
			assert.equal("occupied", by[CRUDE].reason)
			assert.equal(1, #by[CRUDE].overwritable)
			assert.equal(FUEL, by[CRUDE].overwritable[1].cargo)
			assert.equal("no_storage", by[MACHINES].reason)
			assert.equal(capacity * 0.5, by[FUEL].moved)
			assert.equal(5, by[CRUDE].overwritable[1].stockId)
			for _, i in ipairs({ 4, 6 }) do -- both liquid slots are set to Fuel
				assert.equal(FUEL, dst.slots[i].fixed)
			end
		end
	end)

	it("sets the stock back on a second click without building again", function()
		install(500)
		setUp()
		local s = H.find().south
		world.store[s.stockList][0].n = { [GRAIN] = 77 }
		world.store[s.stockList][0].fixed = GRAIN
		world.components[s.stockList][api.type.ComponentType.STOCK_LIST].stocks[1].cargoType = "::/cargos/grain/grain.cargo"
		assert.equal(READY, setUp())
		assert.equal(1, #proposals)
		assert.equal("ok", planned()[GRAIN].status)
		assert.equal(0, api.engine.system.simEntityAtStockSystem.getStockCount(s.stockList, 0))
	end)

	it("removes its own two depots and nothing else", function()
		install(500)
		mock.warehouse(500, "North Depot", { { holds = { GRAIN } } })
		world.components[501] = { [50] = { params = {}, transf = api.type.Mat4f.new({ 1, 0, 0, 0 }, { 0, 1, 0, 0 }, { 0, 0, 1, 0 }, { 900, 0, 0, 1 }) } }
		setUp()
		quiet(function() H.remove(report) end)
		assert.equal("Scene removed.", said[#said])
		assert.equal(2, #proposals[2].constructionsToRemove)
		assert.truthy(world.components[500])
		assert.same({}, H.find())
		quiet(function() H.remove(report) end)
		assert.equal("No screenshot scene to remove.", said[#said])
	end)

	it("finds its depots by their place when the game drops the mark", function()
		install(500)
		keepParams = false
		assert.equal(READY, setUp())
	end)

	it("skips ground that is taken or steep, and tries again after a refusal", function()
		install(500)
		busyAt = function(x) return x > -150 end
		terrain = function(_, y) return y > 200 and y / 5 or 10 end
		world.refuseBuild = function(n) return n == 1 end
		assert.equal(READY, setUp())
		assert.equal(2, #proposals)
		assert.truthy(proposals[2].constructionsToAdd[2].transf[13] < -150)
	end)

	it("says why it stopped", function()
		install(500)
		busyAt = function() return true end
		assert.truthy(setUp():find("No free flat ground", 1, true))
		install(500)
		world.refuseBuild = function() return true end
		assert.equal("Could not build: Collision", setUp())
		install(500)
		world.refuse = function(cmd) return cmd.kind == "lock" end
		assert.truthy(setUp():find("Not filled: South Depot slot 4 (liquid): could not set it to fuel", 1, true))
	end)

	it("has two buttons and a status line", function()
		install(500)
		local B = require(ID .. "::/wt_screenshot_harness/button.script.lua")
		local inst = mock.instance(B.HarnessButtons())
		local tree = inst.render()
		quiet(function()
			mock.button(tree, "Set up screenshot scene").props.onClick()
			inst.step()
		end)
		assert.truthy(mock.texts(inst.render()):find(READY, 1, true))
		assert.truthy(mock.button(tree, "Remove screenshot scene"))
	end)

	it("lists its files and stays out of the shipped mod", function()
		assert.equal(ID, json.decode(read_file(DIR .. "/mod.json")).modId)
		local actual = {}
		for f in list_files(DIR .. "/content"):gmatch("[^\n]+") do actual[#actual + 1] = f end
		assert.same(actual, json.decode(read_file(DIR .. "/_content.json")).files)
		assert.falsy(list_files("src/" .. MOD_ID):find("harness", 1, true))
	end)
end)
