-- Renders the window with stand-ins for the game's GUI and engine, and clicks through a transfer.
-- This checks the Lua runs and the flow holds together; it says nothing about how the game draws it.
local mock = require("mock_game")
mock.reset()

local GRAIN, FUEL, OIL, COAL = 1, 10, 11, 12

local function world()
	mock.reset()
	mock.warehouse(100, "Riverside Depot", {
		{ fixed = GRAIN, capacity = 2000, n = { [GRAIN] = 1200 } },
		{ fixed = FUEL, capacity = 2000, n = { [FUEL] = 1000 } },
		{ mixed = true, holds = { COAL, GRAIN }, n = { [COAL] = 40 } },
	})
	mock.warehouse(200, "Hillport Storage", {
		{ fixed = GRAIN, capacity = 800, n = { [GRAIN] = 300 } },
		{ holds = { FUEL, OIL }, capacity = 500 },
	})
	mock.warehouse(300, "Foreign Yard", { { fixed = GRAIN } }, 99)
end
world()

local W = require(MOD_ID .. "::/warehouse_transfer/window.script.lua")
local B = require(MOD_ID .. "::/warehouse_transfer/button.script.lua")

local function click(inst, label)
	local b = mock.button(inst.tree, label)
	assert.truthy(b, "no button '" .. label .. "' in:\n" .. mock.texts(inst.tree))
	assert.truthy(b.props.meta.enabled ~= false, "button '" .. label .. "' is disabled")
	b.props.onClick()
	return inst.render()
end

local function openFromModButton()
	local button = mock.instance(B.ModButton())
	button.render()
	mock.find(button.tree, "Button").props.onClick()
	assert.truthy(mock.windows.opened, "the window did not open")
	local win = mock.windows.opened()
	assert.equal("Window", win.kind)
	local content = mock.instance(win.props.content.props.children[1])
	content.render()
	return content
end

describe("window", function()
	before_each(world)

	it("exports the plugin recipes the res files name", function()
		assert.truthy(W.Card)
		assert.truthy(B.ModButton)
	end)

	it("lists only the player's warehouses as sources", function()
		local inst = openFromModButton()
		local t = mock.texts(inst.tree)
		assert.truthy(t:find("Riverside Depot", 1, true))
		assert.truthy(t:find("Hillport Storage", 1, true))
		assert.falsy(t:find("Foreign Yard", 1, true))
	end)

	it("moves what fits after review, and reports it", function()
		local inst = openFromModButton()
		local t = click(inst, "Riverside Depot")
		t = mock.texts(t)
		assert.truthy(t:find("GOODS TO MOVE", 1, true))
		assert.truthy(t:find("1,200 in stock", 1, true))
		assert.truthy(t:find("40 Coal sit in a shared slot", 1, true))
		click(inst, "All goods")
		t = mock.texts(inst.tree)
		assert.truthy(t:find("Pick a destination to check.", 1, true))
		t = mock.texts(click(inst, "Hillport Storage"))
		assert.truthy(t:find("Only 500 of 1,200 fit: not enough space.", 1, true), t)
		assert.truthy(t:find("Only 500 of 1,000 fit", 1, true), t)
		assert.truthy(mock.button(inst.tree, "Move only 500"), t)
		t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("Not everything fits in Hillport Storage", 1, true), t)
		assert.truthy(t:find("WILL MOVE", 1, true))
		assert.truthy(t:find("WON'T MOVE", 1, true))
		assert.truthy(t:find("quality and age may not carry over", 1, true))
		assert.falsy(t:lower():find("cost", 1, true), t)
		t = mock.texts(click(inst, "Transfer what fits"))
		assert.truthy(t:find("Moved 2 good(s) to Hillport Storage.", 1, true), t)
		assert.falsy(t:lower():find("money", 1, true), t) -- Seb: "No need to mention the money."
		local store = mock.world.store
		assert.equal(800, store[200][0].n[GRAIN])
		assert.equal(700, store[100][0].n[GRAIN])
		assert.equal(FUEL, store[200][1].fixed)
		assert.equal(500, store[200][1].n[FUEL])
		assert.equal(500, store[100][1].n[FUEL])
		assert.equal(40, store[100][2].n[COAL])
	end)

	it("offers to replace a slot that holds another good, warns, and moves only what fits", function()
		mock.warehouse(500, "Oil Field Depot", { { fixed = OIL, capacity = 2000, n = { [OIL] = 900 } } })
		mock.warehouse(400, "Lakeside Silo", { { fixed = FUEL, holds = { FUEL, OIL }, capacity = 600, n = { [FUEL] = 120 } } })
		local inst = openFromModButton()
		click(inst, "Oil Field Depot")
		local t = mock.texts(click(inst, "Lakeside Silo"))
		assert.truthy(t:find("holds another good", 1, true), t)
		local flat = t:gsub("\n", " ")
		assert.truthy(flat:find("Slot 1 could take 600 Crude_oil, but it is set to Fuel and holds 120 Fuel", 1, true), t)
		t = mock.texts(click(inst, "Use slot 1"))
		flat = t:gsub("\n", " ")
		assert.truthy(flat:find("All 120 Fuel will be deleted", 1, true), t)
		assert.truthy(t:find("Only 600 of 900 fit", 1, true), t)
		t = mock.texts(click(inst, "Move only 600"))
		assert.truthy(t:find("Fits.", 1, true), t)
		t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("SLOTS THAT CHANGE", 1, true), t)
		assert.truthy(t:find("Slot 1: delete all 120 Fuel, then take Crude_oil.", 1, true), t)
		assert.truthy(t:find("Deleted goods can't be brought back, not even with Undo.", 1, true), t)
		t = mock.texts(click(inst, "Transfer"))
		assert.truthy(t:find("Crude_oil: moved 600.", 1, true), t)
		assert.truthy(t:find("Deleted 120 Fuel to make room.", 1, true), t)
		local slot = mock.world.store[400][0]
		assert.equal(OIL, slot.fixed)
		assert.equal(600, slot.n[OIL])
		assert.is_nil(slot.n[FUEL])
		assert.equal(300, mock.world.store[500][0].n[OIL])
	end)

	it("finds slots set to another good that the game reports with that good only (Seb's Grain case)", function()
		mock.warehouse(600, "Bideford Warehouse", { { fixed = GRAIN, capacity = 500, n = { [GRAIN] = 64 } } })
		mock.warehouse(700, "Bideford Warehouse North", {
			{ fixed = FUEL, holds = { FUEL, GRAIN }, capacity = 200, n = { [FUEL] = 45 } },
			{ fixed = OIL, holds = { OIL, GRAIN }, capacity = 200, n = { [OIL] = 10 } },
			{ mixed = true, holds = { GRAIN, FUEL, OIL }, capacity = 400 },
			{ fixed = COAL, capacity = 200 },
		})
		local inst = openFromModButton()
		click(inst, "Bideford Warehouse")
		local t = mock.texts(click(inst, "Bideford Warehouse North"))
		local flat = t:gsub("\n", " ")
		assert.falsy(flat:find("only in shared slots", 1, true), t)
		assert.truthy(flat:find("Slot 1 could take 64 Grain, but it is set to Fuel and holds 45 Fuel", 1, true), t)
		assert.truthy(flat:find("Slot 2 could take 64 Grain, but it is set to Crude_oil and holds 10 Crude_oil", 1, true), t)
		assert.falsy(flat:find("Slot 4", 1, true), t) -- a slot for Coal only
		click(inst, "Use slot 2")
		click(inst, "Review transfer")
		t = mock.texts(click(inst, "Transfer"))
		assert.truthy(t:find("Grain: moved 64.", 1, true), t)
		local slots = mock.world.store[700]
		assert.equal(GRAIN, slots[1].fixed)
		assert.equal(64, slots[1].n[GRAIN])
		assert.equal(FUEL, slots[0].fixed)
		assert.equal(45, slots[0].n[FUEL])
	end)

	it("knows a set slot by its class: any other liquid, and nothing else", function()
		local TOOLS, MACHINES = 20, 21
		for _, noRule in ipairs({ false, true }) do
			mock.warehouse(500, "North Depot", {
				{ fixed = OIL, capacity = 500, n = { [OIL] = 400 } },
				{ fixed = MACHINES, capacity = 500, n = { [MACHINES] = 50 } },
			})
			mock.warehouse(400, "South Depot", {
				{ holds = { GRAIN, COAL }, class = "BULK", capacity = 500 },
				{ fixed = TOOLS, class = "GOODS", noRule = noRule, capacity = 500, n = { [TOOLS] = 5 } },
				{ fixed = FUEL, class = "LIQUID", noRule = noRule, capacity = 500, n = { [FUEL] = 500 } },
				{ holds = { FUEL, OIL }, class = "LIQUID", noRule = noRule, capacity = 500, n = { [FUEL] = 100 } }, -- filled, not set
			})
			local inst = openFromModButton()
			click(inst, "North Depot")
			local t = mock.texts(click(inst, "South Depot")):gsub("\n", " ")
			assert.truthy(t:find("Every slot for Crude_oil in South Depot holds another good.", 1, true), t)
			assert.truthy(t:find("South Depot has no storage for Machines.", 1, true), t)
			assert.truthy(mock.button(inst.tree, "Use slot 3"), t)
			assert.truthy(mock.button(inst.tree, "Use slot 4"), t)
			assert.falsy(mock.button(inst.tree, "Use slot 1"), t)
			assert.falsy(mock.button(inst.tree, "Use slot 2"), t) -- a goods slot was offered in revision 19
		end
	end)

	it("shows only the chosen destination, and Change Warehouse goes back to the list", function()
		mock.warehouse(400, "Aberdeen Yard", { { fixed = GRAIN, capacity = 500 } })
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		assert.falsy(mock.button(inst.tree, "Change Warehouse"))
		local function search()
			for _, n in ipairs(mock.nodes(inst.tree)) do
				if n.kind == "TextInputField" and n.props.placeholderText == "Search warehouses" then return n end
			end
		end
		local function check(when)
			local t = mock.texts(inst.tree)
			assert.truthy(t:find("Hillport Storage\n1 of 2 slots free", 1, true), when .. t)
			assert.falsy(t:find("Aberdeen Yard", 1, true), when)
			assert.falsy(mock.button(inst.tree, "Pick on map"), when)
			assert.is_nil(search(), when)
		end
		click(inst, "Hillport Storage")
		check("from the list")
		click(inst, "Change Warehouse")
		assert.truthy(search())
		assert.truthy(mock.button(inst.tree, "Aberdeen Yard"))
		assert.truthy(mock.button(inst.tree, "Hillport Storage"))
		assert.is_false(mock.button(inst.tree, "Review transfer").props.meta.enabled)
		click(inst, "Pick on map")
		inst.events.selectEntity("selectEntity", { entity = 201 })
		inst.render()
		check("from the map")
	end)

	it("keeps the goods rows at their natural height, with the controls in the middle", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "Hillport Storage")
		local blocks = 0
		for _, n in ipairs(mock.nodes(inst.tree)) do
			local s = n.kind == "Component" and n.props.meta and n.props.meta.styleSheet
			if s then
				blocks = blocks + 1
				assert.truthy(s.gravity[2] >= 0, "a block fills the spare height")
			end
		end
		assert.truthy(blocks > 5)
		local found = { All = 0, None = 0 }
		for _, n in ipairs(mock.nodes(inst.tree)) do
			local label = n.kind == "Button" and n.props.content and n.props.content.props.text
			if found[label] then
				found[label] = found[label] + 1
				assert.equal(0.5, n.props.meta.styleSheet.gravity[2], label)
			end
		end
		assert.truthy(found.All > 0 and found.None == found.All)
	end)

	it("shows the slots of the chosen destination, and scrolls only when a list is long", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		assert.falsy(mock.texts(inst.tree):find("SLOTS IN", 1, true))
		click(inst, "Hillport Storage")
		local t = mock.texts(inst.tree)
		assert.truthy(t:find("SLOTS IN Hillport Storage", 1, true), t)
		assert.truthy(t:find("1. Grain\n300 of 800", 1, true), t)
		assert.truthy(t:find("2. Empty\n0 of 500", 1, true), t)
		assert.is_nil(mock.find(inst.tree, "ScrollArea"))
		click(inst, "Review transfer")
		assert.is_nil(mock.find(inst.tree, "ScrollArea"))
		-- seven more warehouses fit; the list was cut off after three in revisions 20 to 23
		for i = 1, 6 do mock.warehouse(1000 + i * 10, "Yard " .. i, { { fixed = GRAIN } }) end
		inst = openFromModButton()
		click(inst, "Riverside Depot")
		assert.is_nil(mock.find(inst.tree, "ScrollArea"))
		-- with more, the list scrolls and takes all the height its column has left
		for i = 7, 30 do mock.warehouse(1000 + i * 10, "Yard " .. i, { { fixed = GRAIN } }) end
		inst = openFromModButton()
		assert.truthy(mock.find(inst.tree, "ScrollArea"))
		click(inst, "Riverside Depot")
		local function listHeight() return mock.find(inst.tree, "ScrollArea").props.meta.styleSheet.size[2] end
		local alone = listHeight()
		assert.truthy(alone > 440, alone)
		click(inst, "Hillport Storage")
		assert.is_nil(mock.find(inst.tree, "ScrollArea")) -- the list is gone, the two slots fit
	end)

	it("ends both columns with the game's vertical spacer, so spare height goes below the lists", function()
		local function check(inst, when)
			local found = {}
			for _, n in ipairs(mock.nodes(inst.tree)) do
				local items = n.kind == "BoxLayout" and n.props.children or {}
				local last = items[#items]
				local meta = type(last) == "table" and last.props and last.props.meta
				if meta and meta.class == "vertical-spacer" then found[#found + 1] = mock.texts(n) end
			end
			assert.equal(2, #found, when)
			assert.truthy(found[1]:find("FROM", 1, true), when)
			assert.truthy(found[2]:find("TO", 1, true), when)
		end
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		check(inst, "no destination yet")
		click(inst, "Hillport Storage")
		check(inst, "destination picked")
	end)

	it("lines up both review panels, and scrolls the review only when it is long", function()
		mock.warehouse(500, "North Depot", {
			{ fixed = OIL, class = "LIQUID", capacity = 500, n = { [OIL] = 400 } },
			{ fixed = FUEL, class = "LIQUID", capacity = 500, n = { [FUEL] = 400 } },
			{ fixed = GRAIN, class = "BULK", capacity = 1000, n = { [GRAIN] = 900 } },
			{ fixed = 20, class = "GOODS", capacity = 500, n = { [20] = 300 } },
			{ fixed = 21, class = "FLATBED", capacity = 500, n = { [21] = 50 } },
		})
		mock.warehouse(400, "South Depot", {
			{ holds = { GRAIN, COAL }, class = "BULK", capacity = 1000 },
			{ holds = { 20 }, class = "GOODS", capacity = 500 },
			{ fixed = FUEL, class = "LIQUID", capacity = 500, n = { [FUEL] = 250 } },
			{ fixed = FUEL, class = "LIQUID", capacity = 500, n = { [FUEL] = 500 } },
		})
		local inst = openFromModButton()
		click(inst, "North Depot")
		click(inst, "South Depot")
		assert.falsy(mock.button(inst.tree, "Use slot 3"))
		click(inst, "Use slot 4")
		local t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("Slot 4: delete all 500 Fuel, then take Crude_oil.", 1, true), t)
		assert.falsy(t:find("holds another good", 1, true), t)
		assert.is_nil(mock.find(inst.tree, "ScrollArea")) -- the fixed 460 high area left empty space here
		-- the rows of both panels: blocks as wide as a panel's inside
		local heights = {}
		for _, n in ipairs(mock.nodes(inst.tree)) do
			local s = n.props.meta and n.props.meta.styleSheet
			local size = s and s.size
			if size and size[1] == math.floor((560 + 320 + 56 - 72) / 2) - 20 then heights[#heights + 1] = size[2] end
		end
		assert.truthy(#heights > 0 and #heights % 2 == 0, #heights .. " rows")
		for i = 1, #heights / 2 do assert.equal(heights[i], heights[i + #heights / 2]) end
	end)

	it("can take back the replace before the review", function()
		mock.warehouse(500, "Oil Field Depot", { { fixed = OIL, capacity = 2000, n = { [OIL] = 900 } } })
		mock.warehouse(400, "Lakeside Silo", { { fixed = FUEL, holds = { FUEL, OIL }, capacity = 600, n = { [FUEL] = 120 } } })
		local inst = openFromModButton()
		click(inst, "Oil Field Depot")
		click(inst, "Lakeside Silo")
		click(inst, "Use slot 1")
		local t = mock.texts(click(inst, "Keep slot 1 as it is"))
		assert.falsy(t:gsub("\n", " "):find("will be deleted", 1, true), t)
		assert.truthy(mock.button(inst.tree, "Use slot 1"))
	end)

	it("tells clearly when the game refuses the stock command, and changes nothing", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "All goods")
		click(inst, "Hillport Storage")
		click(inst, "Review transfer")
		mock.world.refuse = function(cmd) return cmd.kind == "set" end
		local t = mock.texts(click(inst, "Transfer what fits"))
		assert.truthy(t:find("Nothing was moved.", 1, true), t)
		assert.truthy(t:find("The game refused the stock command.", 1, true), t)
		assert.equal(1200, mock.world.store[100][0].n[GRAIN])
		assert.equal(300, mock.world.store[200][0].n[GRAIN])
	end)

	it("blocks the review and says why when the debug command is missing", function()
		api.cmd.debug = nil
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "All goods")
		local t = mock.texts(click(inst, "Hillport Storage"))
		assert.truthy(t:find("api.cmd.debug is missing", 1, true), t)
		local b = mock.button(inst.tree, "Review transfer")
		assert.is_false(b.props.meta.enabled)
	end)

	it("picks the destination from a map click", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "Pick on map")
		inst.events.selectEntity("selectEntity", { entity = 201 }) -- the construction of warehouse 200
		local t = mock.texts(inst.render())
		assert.truthy(t:find("Picked Hillport Storage on the map.", 1, true), t)
		inst.events.selectEntity("selectEntity", { entity = 5 })
		t = mock.texts(inst.render())
		assert.falsy(t:find("That isn't a warehouse", 1, true)) -- not picking any more
	end)

	it("fills in the whole stock of every good by default", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		local field = mock.find(inst.tree, "TextInputField")
		assert.equal("1000", field.props.value) -- Fuel comes first by name
		local t = mock.texts(click(inst, "Hillport Storage"))
		assert.truthy(t:find("Only 500 of 1,200 fit", 1, true), t)
		assert.truthy(mock.button(inst.tree, "Review transfer").props.meta.enabled)
		t = mock.texts(click(inst, "Clear"))
		assert.truthy(t:find("Not moving.", 1, true), t)
		assert.is_false(mock.button(inst.tree, "Review transfer").props.meta.enabled)
	end)

	it("shows each good with the game's cargo icon, and no way to change the source", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		local icon = mock.find(inst.tree, "ImageView")
		assert.truthy(icon, "no cargo icon")
		assert.falsy(mock.button(inst.tree, "Change"))
	end)

	it("opens the review after a map pick (revision 5 crashed here)", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "Pick on map")
		inst.events.selectEntity("selectEntity", { entity = 201 })
		inst.render()
		local t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("WILL MOVE", 1, true), t)
	end)

	it("uses the game's button classes, primary for the main action", function()
		local inst = openFromModButton()
		click(inst, "Riverside Depot")
		click(inst, "Hillport Storage")
		assert.equal("primary", mock.button(inst.tree, "Review transfer").props.meta.class)
		assert.equal("secondary", mock.button(inst.tree, "Cancel").props.meta.class)
	end)

	it("measures itself and opens again, centred", function()
		local inst = openFromModButton()
		local node = { getPosition = function(_, gx, gy)
			return { x = gx == 0 and 0.0 or 0.6, y = gy == 0 and 0.0 or 0.5 }
		end }
		for _i = 1, 3 do
			inst.selfNode = node
			inst.step()
		end
		assert.truthy(mock.windows.opened, "the window should be open again")
		local found = false
		for _, l in ipairs(LOG) do if l:find("window measured 0.600 x 0.500, placed at 0.200, 0.120, screen height 878", 1, true) then found = true end end
		assert.truthy(found, table.concat(LOG, "\n"))
	end)

	it("shows the card in a warehouse window, but not in another company's", function()
		local card = mock.instance(W.Card({ entityId = 100, ownershipState = "Player" }))
		local tree = card.render()
		local section = mock.find(tree, "ContentCard")
		assert.truthy(section, "the card is not a game section")
		assert.equal("Transfer Stock", section.props.title)
		click(card, "Transfer Stock to Another Warehouse")
		local win = mock.windows.opened()
		local content = mock.instance(win.props.content.props.children[1])
		assert.truthy(mock.texts(content.render()):find("Riverside Depot", 1, true))
		local foreign = mock.instance(W.Card({ entityId = 300, ownershipState = "Foreign" }))
		assert.equal("", mock.texts(foreign.render()))
	end)

	local function emptyWorld()
		mock.reset()
		mock.warehouse(100, "North", { { fixed = FUEL, capacity = 1000, n = { [FUEL] = 1000 } },
			{ fixed = GRAIN, n = { [GRAIN] = 70 } } }, nil, 0, 0)
		mock.warehouse(200, "Far", { { fixed = FUEL, capacity = 500 } }, nil, 900, 0)
		mock.warehouse(300, "South", { { fixed = FUEL, capacity = 500 } }, nil, 100, 0)
		mock.warehouse(400, "East", { { fixed = FUEL, capacity = 500 } }, nil, 0, 300)
		mock.warehouse(500, "Foreign", { { fixed = GRAIN } }, 99, 1, 1)
	end

	it("empties a warehouse into the nearest ones, and says what stays", function()
		emptyWorld()
		local inst = openFromModButton()
		click(inst, "North")
		local t = mock.texts(click(inst, "Empty This Warehouse"))
		assert.truthy(t:find("South", 1, true) < t:find("East", 1, true), t)
		assert.falsy(t:find("Far", 1, true), t)
		assert.truthy(t:find("Filled in this order: South, East.", 1, true), t)
		assert.truthy(t:find("1. South\n0.1 km away", 1, true), t)
		assert.truthy(t:find("2. East\n0.3 km away", 1, true), t)
		assert.truthy(t:find("Grain: 70. None of the warehouses used here can store it.", 1, true), t)
		t = mock.texts(click(inst, "Transfer what fits"))
		assert.truthy(t:find("Moved out of North: 1,000.", 1, true), t)
		assert.truthy(t:find("Fuel: moved 500 to South.", 1, true), t)
		assert.truthy(t:find("Fuel: moved 500 to East.", 1, true), t)
		local store = mock.world.store
		assert.equal(0, store[100][0].n[FUEL])
		assert.equal(70, store[100][1].n[GRAIN])
		assert.equal(500, store[300][0].n[FUEL])
		assert.equal(500, store[400][0].n[FUEL])
		assert.is_nil(store[200][0].n[FUEL])
	end)

	it("skips a warehouse, takes it back, and puts the chosen destination first", function()
		emptyWorld()
		local inst = openFromModButton()
		click(inst, "North")
		click(inst, "Far")
		local t = mock.texts(click(inst, "Empty This Warehouse"))
		assert.truthy(t:find("1. Far\nyour chosen destination · 0.9 km away", 1, true) and t:find("2. South\n0.1 km away", 1, true), t)
		t = mock.texts(click(inst, "Skip"))
		assert.truthy(t:find("Skipped: Far", 1, true), t)
		assert.truthy(t:find(". East\n", 1, true), t)
		t = mock.texts(click(inst, "Use again"))
		assert.falsy(t:find("Skipped", 1, true), t)
		assert.falsy(t:find(". East\n", 1, true), t)
	end)

	it("shows the new numbers instead of moving when the stock changed", function()
		emptyWorld()
		local inst = openFromModButton()
		click(inst, "North")
		click(inst, "Empty This Warehouse")
		mock.world.store[100][0].n[FUEL] = 300
		local t = mock.texts(click(inst, "Transfer what fits"))
		assert.truthy(t:find("The stock changed. Check the new numbers.", 1, true), t)
		assert.equal(300, mock.world.store[100][0].n[FUEL])
	end)

	local function copyWorld()
		mock.reset()
		mock.warehouse(100, "North", { { fixed = GRAIN, class = "BULK", n = { [GRAIN] = 70 } }, { fixed = FUEL, class = "LIQUID" } }, nil, 0, 0)
		mock.warehouse(200, "New", { { fixed = OIL, class = "LIQUID" }, { class = "BULK", holds = { GRAIN, COAL } } }, nil, 100, 0)
		local inst = openFromModButton()
		click(inst, "North")
		click(inst, "New")
		return inst
	end
	local function unchanged()
		assert.equal(0, #mock.world.sent)
		assert.equal(OIL, mock.world.store[200][0].fixed)
		assert.is_nil(mock.world.store[200][1].fixed)
	end

	it("changes copied slots only when the transfer is confirmed", function()
		local inst = copyWorld()
		local t = mock.texts(click(inst, "Copy Slot Setup"))
		assert.truthy(t:find("1. Fuel", 1, true), t)
		assert.truthy(t:find("2. Grain", 1, true), t)
		unchanged()
		t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("SLOTS THAT CHANGE IN New", 1, true), t)
		assert.truthy(t:find("Slot 1: change from Crude_oil (empty) to Fuel.", 1, true), t)
		assert.truthy(t:find("Slot 2: set to Grain.", 1, true), t)
		assert.falsy(t:find("Deleted goods", 1, true), t) -- an undo sets empty slots back
		unchanged()
		click(inst, "Back")
		t = mock.texts(click(inst, "Don't copy slot setup"))
		assert.truthy(t:find("1. Crude_oil", 1, true), t)
		unchanged()
		click(inst, "Copy Slot Setup")
		click(inst, "Review transfer")
		t = mock.texts(click(inst, "Transfer"))
		assert.truthy(t:find("Slots set in New: 2.", 1, true), t)
		assert.equal(FUEL, mock.world.store[200][0].fixed)
		assert.equal(70, mock.world.store[200][1].n[GRAIN])
		assert.equal(0, mock.world.store[100][0].n[GRAIN])
		click(inst, "New transfer")
		t = mock.texts(click(inst, "Copy Slot Setup"))
		assert.truthy(t:find("New already has these slots.", 1, true), t)
	end)

	it("copies the slots without goods after a review of their own", function()
		local inst = copyWorld()
		click(inst, "Clear")
		click(inst, "Copy Slot Setup")
		local t = mock.texts(click(inst, "Review transfer"))
		assert.truthy(t:find("Copy the slot setup of North to New?", 1, true), t)
		unchanged()
		t = mock.texts(click(inst, "Copy slots"))
		assert.truthy(t:find("Slot setup copied.", 1, true), t)
		assert.equal(GRAIN, mock.world.store[200][1].fixed)
		assert.equal(70, mock.world.store[100][0].n[GRAIN])
	end)

	it("puts the slots back when the game refuses the goods", function()
		local inst = copyWorld()
		click(inst, "Copy Slot Setup")
		click(inst, "Review transfer")
		mock.world.refuse = function(cmd) return cmd.kind == "set" end
		local t = mock.texts(click(inst, "Transfer"))
		assert.truthy(t:find("Nothing was moved.", 1, true), t)
		assert.truthy(t:find("The slots of New are as they were before.", 1, true), t)
		assert.equal(OIL, mock.world.store[200][0].fixed)
		assert.is_nil(mock.world.store[200][1].fixed)
	end)

	it("copies the slots as part of emptying, and not when that warehouse is skipped", function()
		local inst = copyWorld()
		click(inst, "Copy Slot Setup")
		local t = mock.texts(click(inst, "Empty This Warehouse"))
		assert.truthy(t:find("SLOTS THAT CHANGE IN New", 1, true), t)
		t = mock.texts(click(inst, "Skip"))
		assert.falsy(t:find("SLOTS THAT CHANGE", 1, true), t)
		click(inst, "Use again")
		unchanged()
		t = mock.texts(click(inst, "Transfer"))
		assert.truthy(t:find("Slots set in New: 2.", 1, true), t)
		assert.equal(70, mock.world.store[200][1].n[GRAIN])
	end)
end)
