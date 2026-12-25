-- Version 2.0: the transfer cost, undo and Find a Good, clicked through in the window.
local mock = require("mock_game")
mock.reset()

local P = MOD_ID .. "::/warehouse_transfer/"
local GRAIN, FUEL, OIL, COAL = 1, 10, 11, 12
local FILES = { "settings.lua", "panel_page.lua", "k247_client.lua", "undo.lua", "pending.lua", "executor.lua",
	"window.lua", "window.script.lua", "button.script.lua" }

local settings, undo, B

-- a game session of its own: the modules keep the settings and the last transfer
local function start()
	mock.reset()
	for _i, f in ipairs(FILES) do package.loaded[P .. f] = nil end
	mock.warehouse(100, "North", {
		{ fixed = GRAIN, capacity = 1000, n = { [GRAIN] = 600 } },
		{ fixed = FUEL, capacity = 1000, n = { [FUEL] = 400 } },
	}, nil, 0, 0)
	mock.warehouse(200, "South", {
		{ fixed = GRAIN, capacity = 500, n = { [GRAIN] = 100 } },
		{ holds = { FUEL, OIL }, capacity = 500 },
	}, nil, 1000, 0)
	mock.warehouse(300, "East", { { fixed = GRAIN, capacity = 500 } }, nil, 2000, 0)
	settings = require(P .. "settings.lua")
	undo = require(P .. "undo.lua")
	B = require(P .. "button.script.lua")
end

local function click(inst, label)
	local b = mock.button(inst.tree, label)
	assert.truthy(b, "no button '" .. label .. "' in:\n" .. mock.texts(inst.tree))
	assert.truthy(b.props.meta.enabled ~= false, "button '" .. label .. "' is disabled")
	b.props.onClick()
	inst.render()
	return (mock.texts(inst.tree):gsub("\n", " "))
end

local function open()
	local button = mock.instance(B.ModButton())
	button.render()
	mock.find(button.tree, "Button").props.onClick()
	local inst = mock.instance(mock.windows.opened().props.content.props.children[1])
	inst.render()
	return inst
end

local function has(t, part) assert.truthy(t:find(part, 1, true), "no '" .. part .. "' in:\n" .. t) end
local function hasNot(t, part) assert.falsy(t:find(part, 1, true), "'" .. part .. "' in:\n" .. t) end
local function stock(entity, slot, cargo) return mock.world.store[entity][slot].n[cargo] or 0 end

local function toReview(inst)
	click(inst, "North")
	click(inst, "South")
	return click(inst, "Review transfer")
end

describe("transfer cost", function()
	before_each(start)

	it("is free until the player sets a price", function()
		local inst = open()
		hasNot(toReview(inst), "Cost:")
		hasNot(click(inst, "Transfer what fits"), "Paid")
		assert.equal(5000, mock.world.money)
		for _i, cmd in ipairs(mock.world.sent) do assert.falsy(cmd.kind == "book") end
	end)

	it("shows the cost in the review and takes it for the units that moved", function()
		mock.world.money = 100000
		settings.setCost(100)
		local inst = open()
		has(toReview(inst), "Cost: $80000 (800 × $100)") -- 400 Grain and 400 Fuel fit
		has(click(inst, "Transfer what fits"), "Paid: $80000")
		assert.equal(20000, mock.world.money)
		local cmd = mock.world.sent[#mock.world.sent]
		assert.equal("OTHER", cmd.entry.category.type)
		assert.equal(-1, cmd.entry.time)
	end)

	it("takes nothing for a good that failed", function()
		mock.world.money = 100000
		settings.setCost(100)
		local inst = open()
		toReview(inst)
		mock.world.refuse = function(cmd) return cmd.kind == "set" and cmd.cargo == FUEL end
		has(click(inst, "Transfer what fits"), "Paid: $40000")
		assert.equal(60000, mock.world.money)
	end)

	it("doesn't start without the money, and does once it is there", function()
		settings.setCost(100)
		local inst = open()
		has(toReview(inst), "Not enough money: you have $5000.")
		assert.equal(false, mock.button(inst.tree, "Transfer what fits").props.meta.enabled)
		mock.world.money = 80000
		inst.step()
		inst.render()
		click(inst, "Transfer what fits")
		assert.equal(0, mock.world.money)
	end)

	it("never charges a game with unlimited money", function()
		settings.setCost(500)
		mock.world.money = nil
		local inst = open()
		hasNot(toReview(inst), "Cost:")
		has(click(inst, "Transfer what fits"), "Moved 2 good(s)")
	end)

	it("asks again when the cost changed after the review was drawn", function()
		mock.world.money = 1000000
		local inst = open()
		toReview(inst)
		settings.setCost(250)
		has(click(inst, "Transfer what fits"), "The transfer cost changed.")
		assert.equal(600, stock(100, 0, GRAIN))
		has(click(inst, "Transfer what fits"), "Paid: $200000")
	end)

	it("charges for emptying a warehouse too", function()
		mock.world.money = 1000000
		settings.setCost(100)
		local inst = open()
		click(inst, "North")
		has(click(inst, "Empty This Warehouse"), "Cost: $100000 (1,000 × $100)")
		has(click(inst, "Transfer"), "Paid: $100000")
	end)

	it("says so when the game refuses the payment", function()
		mock.world.money = 100000
		settings.setCost(100)
		local inst = open()
		toReview(inst)
		mock.world.refuse = function(cmd) return cmd.kind == "book" end
		has(click(inst, "Transfer what fits"), "The game refused the payment")
		assert.equal(0, undo.last().rate) -- nothing paid, nothing to refund
	end)
end)

describe("settings", function()
	before_each(start)

	it("keeps the cost in the save", function()
		settings.setCost(250)
		assert.equal(250, mock.world.save[MOD_ID].cost)
		package.loaded[P .. "settings.lua"] = nil
		assert.equal(250, require(P .. "settings.lua").cost())
	end)

	it("counts an unknown cost as free, and changes nothing after a failed read", function()
		mock.world.save[MOD_ID] = { v = 1, cost = 77 }
		assert.equal(0, settings.cost())
		start()
		mock.world.saveBroken = true
		assert.is_false(settings.setCost(100))
		mock.world.saveBroken = false
		assert.is_nil(mock.world.save[MOD_ID])
	end)

	it("changes in the mod's own window, which works without K247 Control Panel", function()
		local inst = open()
		local t = click(inst, "Settings")
		has(t, "Transfer cost")
		hasNot(t, "K247 Control Panel")
		click(inst, "$250")
		assert.equal(250, settings.cost())
		assert.equal("primary", mock.button(inst.tree, "$250").props.meta.class)
		has(click(inst, "Back"), "MOVE GOODS FROM")
	end)

	it("hands K247 Control Panel the same page, and opens it straight from the Settings button", function()
		api.engine.config = { getModParams = function() return { kesso247_control_panel = {} } end }
		local hub = ug_require("::/gui/main/react.lua").k247ControlPanel
		local page = hub.pages[MOD_ID]
		assert.equal("Warehouse Transfer", page.name)
		local setting = page.groups()[1].settings[1]
		assert.equal(4, #setting.options)
		assert.equal(0, setting.get())
		setting.set(500)
		assert.equal(500, settings.cost())
		local asked
		hub.panel = { api = 1, ready = true, open = function(id) asked = id return true end }
		local inst = open()
		local t = click(inst, "Settings")
		assert.equal(MOD_ID, asked)
		has(t, "MOVE GOODS FROM") -- no settings view in between
		hasNot(t, "Transfer cost")
		-- a panel that can't open leaves the mod's own settings
		hub.panel.open = function() error("broken") end
		has(click(inst, "Settings"), "Transfer cost")
	end)
end)

describe("undo", function()
	before_each(start)

	it("is off until something moved", function()
		local inst = open()
		assert.equal(false, mock.button(inst.tree, "Undo Last Transfer").props.meta.enabled)
	end)

	it("brings the goods, the slot and the money back, once", function()
		mock.world.money = 100000
		settings.setCost(100)
		local inst = open()
		toReview(inst)
		click(inst, "Transfer what fits")
		assert.equal(FUEL, mock.world.store[200][1].fixed)
		local t = click(inst, "Undo")
		has(t, "Back from South")
		has(t, "Grain: 400 of 400")
		has(t, "Refund: $80000")
		t = click(inst, "Undo transfer")
		has(t, "Brought back to North: 800.")
		has(t, "Slots set back as they were: 1.")
		has(t, "Refunded: $80000")
		assert.equal(100000, mock.world.money)
		assert.equal(600, stock(100, 0, GRAIN))
		assert.equal(400, stock(100, 1, FUEL))
		assert.equal(100, stock(200, 0, GRAIN))
		assert.is_nil(mock.world.store[200][1].fixed)
		assert.is_nil(undo.last())
	end)

	it("brings back what is still there, and refunds only that", function()
		mock.world.money = 100000
		settings.setCost(100)
		local inst = open()
		toReview(inst)
		click(inst, "Transfer what fits")
		mock.world.store[200][1].n[FUEL] = 150 -- a truck took 250
		local t = click(inst, "Undo")
		has(t, "Fuel: 150 of 400")
		has(t, "The rest is no longer in South.")
		has(click(inst, "Undo transfer"), "Refunded: $55000")
		assert.equal(150, stock(100, 1, FUEL))
	end)

	it("leaves goods where they are when the source filled up", function()
		local inst = open()
		toReview(inst)
		click(inst, "Transfer what fits")
		mock.world.store[100][0].n[GRAIN] = 900
		local t = click(inst, "Undo")
		has(t, "Grain: 100 of 400")
		has(t, "North has no room for the rest.")
		click(inst, "Undo transfer")
		assert.equal(1000, stock(100, 0, GRAIN))
		assert.equal(400, stock(200, 0, GRAIN))
	end)

	it("asks again when the stock changed since the review", function()
		local inst = open()
		toReview(inst)
		click(inst, "Transfer what fits")
		click(inst, "Undo")
		mock.world.store[200][1].n[FUEL] = 10
		has(click(inst, "Undo transfer"), "The stock changed.")
		assert.equal(0, stock(100, 1, FUEL))
	end)

	it("undoes emptying into several warehouses", function()
		local inst = open()
		click(inst, "North")
		click(inst, "Empty This Warehouse")
		click(inst, "Transfer")
		assert.equal(200, stock(300, 0, GRAIN))
		local t = click(inst, "Undo")
		has(t, "Back from South")
		has(t, "Back from East")
		has(click(inst, "Undo transfer"), "Brought back to North: 1,000.")
		assert.equal(600, stock(100, 0, GRAIN))
		assert.equal(400, stock(100, 1, FUEL))
		assert.equal(0, stock(300, 0, GRAIN))
	end)

	it("undoes a copied slot setup, but not in a slot that holds goods by then", function()
		mock.warehouse(400, "New", { { fixed = OIL, holds = { FUEL, OIL } }, { holds = { GRAIN, COAL } } })
		local function copy()
			local inst = open()
			click(inst, "North")
			click(inst, "New")
			click(inst, "Clear")
			click(inst, "Copy Slot Setup")
			click(inst, "Review transfer")
			click(inst, "Copy slots")
			return inst
		end
		local inst = copy()
		assert.equal(FUEL, mock.world.store[400][0].fixed)
		click(inst, "Undo")
		has(click(inst, "Undo transfer"), "Slot setup undone.")
		assert.equal(OIL, mock.world.store[400][0].fixed)
		assert.is_nil(mock.world.store[400][1].fixed)
		inst = copy()
		mock.world.store[400][1].n[GRAIN] = 5
		click(inst, "Undo")
		has(click(inst, "Undo transfer"), "Slot 2 of New keeps its setting")
		assert.equal(5, stock(400, 1, GRAIN))
	end)

	it("says that deleted goods don't come back, and leaves their slot", function()
		mock.warehouse(400, "Silo", { { fixed = OIL, holds = { FUEL, OIL }, capacity = 500, n = { [OIL] = 50 } } })
		local inst = open()
		click(inst, "North")
		click(inst, "Silo")
		click(inst, "Use slot 1")
		click(inst, "Review transfer")
		click(inst, "Transfer")
		has(click(inst, "Undo"), "Goods that the transfer deleted to make room don't come back.")
		click(inst, "Undo transfer")
		assert.equal(400, stock(100, 1, FUEL))
		assert.equal(FUEL, mock.world.store[400][0].fixed)
	end)

	it("can't bring goods back to or from a warehouse that is gone", function()
		local inst = open()
		toReview(inst)
		click(inst, "Transfer what fits")
		mock.world.components[100] = nil
		has(click(inst, "Undo"), "North is gone")
		assert.equal(false, mock.button(inst.tree, "Undo transfer").props.meta.enabled)
	end)
end)

describe("find a good", function()
	before_each(start)

	it("shows stock and room per warehouse, and starts a transfer of that good only", function()
		local inst = open()
		has(click(inst, "Find a Good"), "Choose a good to see where it is.")
		local t = click(inst, "Fuel")
		has(t, "400 in stock · room for 600")
		has(t, "0 in stock · room for 500")
		hasNot(t, "East") -- can't store it
		assert.equal(false, mock.button(inst.tree, "Start transfer").props.meta.enabled)
		click(inst, "From here") -- North, the fullest first
		local last
		for _i, n in ipairs(mock.nodes(inst.tree)) do
			if n.kind == "Button" and mock.texts(n) == "To here" then last = n end
		end
		last.props.onClick() -- South
		inst.render()
		t = click(inst, "Start transfer")
		has(t, "SLOTS IN South")
		has(t, "Not moving.") -- Grain
		has(click(inst, "Review transfer"), "Move 1 good(s) to South?")
		click(inst, "Transfer")
		assert.equal(400, stock(200, 1, FUEL))
		assert.equal(600, stock(100, 0, GRAIN))
	end)

	it("keeps both warehouses in the transfer after Back too", function()
		local inst = open()
		click(inst, "Find a Good")
		click(inst, "Fuel")
		click(inst, "From here")
		local last
		for _i, n in ipairs(mock.nodes(inst.tree)) do
			if n.kind == "Button" and mock.texts(n) == "To here" then last = n end
		end
		last.props.onClick()
		inst.render()
		assert.equal("primary", mock.button(inst.tree, "From here").props.meta.class)
		local t = click(inst, "Back")
		has(t, "SLOTS IN South")
		has(t, "Not moving.") -- Grain
		hasNot(t, "MOVE GOODS FROM")
		-- and shows them again
		click(inst, "Find a Good")
		click(inst, "Fuel")
		assert.equal("primary", mock.button(inst.tree, "From here").props.meta.class)
	end)

	it("doesn't show a warehouse from before as the source when it lacks the good", function()
		local inst = open()
		click(inst, "East") -- empty
		click(inst, "Find a Good")
		click(inst, "Grain")
		local from = {}
		for _i, n in ipairs(mock.nodes(inst.tree)) do
			if n.kind == "Button" and mock.texts(n) == "From here" then
				from[#from + 1] = n
				assert.equal("secondary", n.props.meta.class)
			end
		end
		assert.equal(3, #from)
		assert.equal(false, mock.button(inst.tree, "Start transfer").props.meta.enabled)
		click(inst, "From here") -- North
		assert.equal("primary", mock.button(inst.tree, "From here").props.meta.class)
		-- East, where the search started, is where the grain goes
		has(click(inst, "Start transfer"), "SLOTS IN East")
	end)

	it("doesn't send a good back to where the search started when that has no room for it", function()
		local inst = open()
		click(inst, "East") -- grain only
		click(inst, "Find a Good")
		click(inst, "Fuel")
		click(inst, "From here") -- North
		hasNot(click(inst, "Start transfer"), "SLOTS IN")
	end)

	it("counts goods in shared slots, which can't move", function()
		mock.warehouse(400, "Shared", { { mixed = true, holds = { COAL }, n = { [COAL] = 40 } } })
		local inst = open()
		click(inst, "Find a Good")
		local t = click(inst, "Coal")
		has(t, "40 in shared slots can't be moved")
		assert.equal(false, mock.button(inst.tree, "From here").props.meta.enabled)
	end)
end)
