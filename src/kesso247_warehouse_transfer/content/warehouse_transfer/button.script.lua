--- The fallback "Transfer" button in the mod button area at the top of the screen. It loads while
-- the game UI starts, so it loads nothing of this mod but log.lua: the window module is loaded on
-- the first click, inside pcall. An error there is logged and never stops the game UI.
local MOD = "kesso247_warehouse_transfer"
local req = ug_require or require

local react = req("::/gui/main/react.lua")
local builtin = req("::/gui/main/builtin.lua")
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

local function window()
	return require(MOD .. "::/warehouse_transfer/window.lua")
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
		-- every stock or cargo command the game offers (looking for one that counts as loaded in / out)
		local function names(t, prefix)
			local out = {}
			if type(t) ~= "table" then return out end
			for k in pairs(t) do
				local key = tostring(k)
				if key:find("[Ss]tock") or key:find("[Cc]argo") then out[#out + 1] = prefix .. key end
			end
			table.sort(out)
			return out
		end
		if type(api) == "table" and type(api.cmd) == "table" then
			local list = names(api.cmd, "api.cmd.")
			for _i, n in ipairs(names(api.cmd.debug, "api.cmd.debug.")) do list[#list + 1] = n end
			log.info("stock and cargo commands: " .. (#list > 0 and table.concat(list, ", ") or "none"))
		end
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
					meta = { tooltip = tr("Warehouse Transfer: move goods between your warehouses.") },
					content = builtin.TextView{ meta = { class = "font-scale-body" }, text = tr("Transfer") },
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
