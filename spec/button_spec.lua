-- The button loads while the game UI starts. Revision 2 broke the game's start-up there, so the
-- button must load without the window and its game modules, and a window that fails must not
-- break the button.
local mock = require("mock_game")
mock.reset()

local WINDOW = MOD_ID .. "::/warehouse_transfer/window.lua"

describe("button.script.lua", function()
	it("loads without loading the window or the content card", function()
		local asked = {}
		local real = ug_require
		ug_require = function(path) asked[#asked + 1] = path return real(path) end -- luacheck: ignore 121
		local B = require(MOD_ID .. "::/warehouse_transfer/button.script.lua")
		ug_require = real -- luacheck: ignore 121
		assert.truthy(B.ModButton)
		assert.is_nil(package.loaded[WINDOW])
		for _, p in ipairs(asked) do
			assert.falsy(p:find("content_card", 1, true), "loaded " .. p)
		end
	end)

	it("logs and keeps the game UI when the window fails to load", function()
		package.preload[WINDOW] = function() error("boom") end
		local B = require(MOD_ID .. "::/warehouse_transfer/button.script.lua")
		local inst = mock.instance(B.ModButton())
		local tree = inst.render()
		mock.find(tree, "Button").props.onClick()
		local found = false
		for _, l in ipairs(LOG) do if l:find("could not open the window", 1, true) then found = true end end
		assert.truthy(found)
		package.preload[WINDOW] = nil
	end)

	it("shows the mod's icon, no text, and says what it does in the tooltip", function()
		local B = require(MOD_ID .. "::/warehouse_transfer/button.script.lua")
		local button = mock.find(mock.instance(B.ModButton()).render(), "Button")
		assert.equal("ImageView", button.props.content.kind)
		assert.equal("", mock.texts(button))
		assert.truthy(button.props.meta.tooltip:find("Warehouse Transfer", 1, true))
		-- the game finds the @2x file by the name without it
		local file = button.props.content.props.path:match("^" .. MOD_ID .. "::/(.+)%.tga$")
		assert.truthy(file)
		assert.truthy(#read_file("src/" .. MOD_ID .. "/content/" .. file .. "@2x.tga") > 0)
	end)

	it("shows the old text when the icon can't be drawn", function()
		local styleutil = mock.GAME["::/gui/main/styleutil.tl"]
		local real = styleutil.makeStyle
		styleutil.makeStyle = function() error("boom") end
		local B = require(MOD_ID .. "::/warehouse_transfer/button.script.lua")
		local tree = mock.instance(B.ModButton()).render()
		styleutil.makeStyle = real
		assert.truthy(mock.button(tree, "Transfer"))
	end)
end)
