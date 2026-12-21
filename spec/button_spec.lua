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
		mock.button(tree, "Transfer").props.onClick()
		local found = false
		for _, l in ipairs(LOG) do if l:find("could not open the window", 1, true) then found = true end end
		assert.truthy(found)
		package.preload[WINDOW] = nil
	end)
end)
