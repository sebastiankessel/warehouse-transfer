--- The icon button in the mod button area at the top of the screen. It loads while
-- the game UI starts, so it loads nothing of this mod but log.lua and the settings page (inside pcall):
-- the window module is loaded on the first click, inside pcall. An error there is logged and never stops the game UI.
local MOD = "kesso247_warehouse_transfer"
local req = ug_require or require

local react = req("::/gui/main/react.lua")
local builtin = req("::/gui/main/builtin.lua")
local styleutil = req("::/gui/main/styleutil.tl")
local log = require(MOD .. "::/warehouse_transfer/log.lua")

local okArea, modButtonArea = pcall(req, "::/gui/main/main_mod_button_area.tl")
if not okArea or type(modButtonArea) ~= "table" then modButtonArea = nil end

local function tr(key)
	if type(_) == "function" then
		local ok, t = pcall(_, key)
		if ok and type(t) == "string" then return t end
	end
	return key
end

-- the settings page for K247 Control Panel; without it the settings are only in the mod's own window
local okPage, pageErr = pcall(function() require(MOD .. "::/warehouse_transfer/panel_page.lua").register() end)
if not okPage then log.once("the Control Panel page failed: " .. tostring(pageErr)) end

local function window()
	return require(MOD .. "::/warehouse_transfer/window.lua")
end

-- the mod's own icon: a warehouse with an arrow (tools/art/make_icon.py draws it). The file is
-- toolbar_icon@2x.tga. If it can't be shown, the button has its old text.
local ICON = MOD .. "::/warehouse_transfer/toolbar_icon.tga"
local function icon()
	local ok, node = pcall(function()
		return builtin.ImageView{
			meta = { styleSheet = styleutil.makeStyle{ size = { 26, 26 } } },
			path = ICON,
			scaling = builtin.type.ImageViewScaling.AutoFit,
		}
	end)
	if ok then return node end
	log.once("toolbar icon failed: " .. tostring(node))
	return builtin.TextView{ meta = { class = "font-scale-body" }, text = tr("Transfer") }
end

local diagnosed = false
local function diagnose()
	if diagnosed then return end
	diagnosed = true
	local ok, err = pcall(function()
		local executor = require(MOD .. "::/warehouse_transfer/executor.lua")
		local problem = executor.commandProblem()
		log.info("stock command: " .. (problem and ("NOT available (" .. problem .. ")") or "available"))
		local points = {}
		if type(_react) == "table" and type(_react.extensionPoints) == "table" then
			for id in pairs(_react.extensionPoints) do
				if tostring(id):find("Warehouse") then points[#points + 1] = tostring(id) end
			end
		end
		log.info("warehouse extension points: " .. (#points > 0 and table.concat(points, ", ") or "none"))
	end)
	if not ok then log.info("diagnose failed: " .. tostring(err)) end
end

local function buttonFn()
	-- held counter writes (pending.lua) go out once the game runs again, also after the window closed
	if react.onStep then
		pcall(react.onStep, function()
			local okFlush, err = pcall(function() require(MOD .. "::/warehouse_transfer/pending.lua").flush() end)
			if not okFlush then log.once("held counters failed: " .. tostring(err)) end
		end)
	end
	local ok, node = pcall(function()
		return builtin.BoxLayout{
			orientation = builtin.type.Orientation.Horizontal,
			children = {
				builtin.Button{
					meta = { class = "kwt-toolbar", tooltip = tr("Warehouse Transfer: move goods between your warehouses.") },
					content = icon(),
					onClick = function()
						diagnose()
						local okOpen, err = pcall(function() window().openWindow(nil) end)
						if not okOpen then log.info("could not open the window: " .. tostring(err)) end
					end,
				},
			},
		}
	end)
	if ok then return node end
	log.info("button failed: " .. tostring(node))
	return builtin.BoxLayout{}
end

local ModButton
if modButtonArea and modButtonArea.MainModButtonAreaExtension then
	ModButton = react.RegisterPluginRecipe(modButtonArea.MainModButtonAreaExtension, "Kesso247WarehouseTransferButton", buttonFn)
else
	log.once("mod button area extension point not found")
	ModButton = react.RegisterRecipe("Kesso247WarehouseTransferButton", buttonFn)
end

local M = { ModButton = ModButton }

-- The game loads *.script.lua resources by calling data().
function data()
	return M
end

return M
