--- The script resource that card.res.lua names. The window lives in window.lua; it loads when the
-- game first draws a warehouse window. If it fails to load, the card is empty and the game log says
-- why: the warehouse window itself keeps working.
local MOD = "kesso247_warehouse_transfer"
local log = require(MOD .. "::/warehouse_transfer/log.lua")
local req = ug_require or require

local function emptyCard()
	local ok, builtin = pcall(req, "::/gui/main/builtin.lua")
	if ok and builtin then return builtin.BoxLayout{} end
	return nil
end

local M
local ok, loaded = pcall(require, MOD .. "::/warehouse_transfer/window.lua")
if ok and type(loaded) == "table" then
	M = loaded
else
	log.info("the window could not load: " .. tostring(loaded))
	M = { Card = function() return emptyCard() end }
end

-- The game loads *.script.lua resources by calling data().
function data()
	return M
end

return M
