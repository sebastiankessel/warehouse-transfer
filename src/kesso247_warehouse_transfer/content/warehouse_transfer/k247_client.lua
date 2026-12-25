--- The link between a Kesso247 mod and K247 Control Panel. Every mod with settings ships a copy of this file;
-- the original is shared/k247_client.lua in the kesso247-control-panel repo. Change it there, never in a copy.
--
-- Both sides meet in a table on the game's react module, which all mods share, so neither needs the other
-- installed and the load order does not matter:
--   react.k247ControlPanel = { pages = { [modId] = page }, panel = nil or { api, ready, failed, hide_icons(), open(modId) } }
--
-- A page (all texts already in the game's language):
--   modId, name     the mod's id, and its name without the "K247: " prefix and the version
--   api             set by register
--   groups()        { { name, settings = { setting } } }
--     setting       { key, name, help (the line under the name), description (tooltip),
--                     options = { { value, label } } (2 to 4), get() -> value, set(value) }
--   intro           optional function: a line of text above the settings
--   problem         optional function: why the settings can't be changed now, or nil
--   help            optional function: { intro, groups = { { name, rows = { { label or image (and color), text, off } } } } }
-- The settings stay in the mod's own save data; the panel only calls get and set.
local client = {}

client.API = 1 -- goes up when a page needs something an older panel doesn't have
client.PANEL_ID = "kesso247_control_panel"

local GRACE = 120 -- game steps an icon stays hidden while an installed panel hasn't reported in

local req = ug_require or require -- luacheck: ignore 113
local react = req("::/gui/main/react.lua")

local own_page -- the page this mod registered
local installed -- whether the panel is in this game; nil until the game can say
local steps = 0

local function hub()
	local h = react.k247ControlPanel
	if type(h) ~= "table" then
		h = { pages = {} }
		react.k247ControlPanel = h
	end
	return h
end

--- Hands this mod's settings page to the panel, now or whenever the panel loads.
function client.register(page)
	page.api = client.API
	own_page = page
	hub().pages[page.modId] = page
end

--- Whether the panel is one of this game's active mods.
function client.installed()
	if installed == nil then
		local ok, params = pcall(function() return api.engine.config.getModParams() end)
		if not ok or type(params) ~= "table" then return false end
		installed = params[client.PANEL_ID] ~= nil
	end
	return installed
end

--- Whether the panel runs and can show this mod's page.
function client.ready()
	if not client.installed() or own_page == nil or own_page.failed then return false end
	local panel = hub().panel
	return type(panel) == "table" and panel.ready == true and not panel.failed
		and (tonumber(panel.api) or 0) >= client.API
end

--- Opens the panel's window on this mod's page. False when it can't.
function client.open()
	if not client.ready() then return false end
	local ok, opened = pcall(hub().panel.open, own_page.modId)
	return ok and opened == true
end

--- Whether an icon that only opens settings should be hidden now. An installed panel gets a moment to report in,
-- so the icon doesn't flash while the game loads; if it never does, the icon comes back.
function client.hidden()
	if not client.installed() or own_page == nil or own_page.failed then return false end
	local panel = hub().panel
	if type(panel) ~= "table" or not (panel.ready or panel.failed) then return steps < GRACE end
	if not client.ready() then return false end
	local ok, hide = pcall(panel.hide_icons)
	return ok and hide == true
end

--- For the recipe of such an icon: declares two hooks (useState, onStep) and returns whether to draw nothing.
-- Call it on every render, before anything that can fail.
function client.useHidden()
	local hidden = react.useState(client.hidden())
	react.onStep(function()
		if steps < GRACE then steps = steps + 1 end
		local now = client.hidden()
		if now ~= hidden:old() then hidden:set(now) end
	end)
	return hidden:old()
end

return client
