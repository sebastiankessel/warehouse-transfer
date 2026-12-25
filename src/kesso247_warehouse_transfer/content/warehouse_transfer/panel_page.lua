--- This mod's settings page: for K247 Control Panel (k247_client.lua says what a page is) and for the
-- Settings view of the mod's own window, which draws the same groups, so the two never differ.
-- The mod button loads this file while the game UI starts, so it loads no game modules but react.
local MOD = "kesso247_warehouse_transfer"
local client = require(MOD .. "::/warehouse_transfer/k247_client.lua")
local settings = require(MOD .. "::/warehouse_transfer/settings.lua")
local model = require(MOD .. "::/warehouse_transfer/model.lua")

local panel_page = {}

local function tr(key)
	local ok, t = pcall(_, key)
	return ok and type(t) == "string" and t or key
end

panel_page.PAGE = {
	modId = MOD,
	name = "Warehouse Transfer",
	problem = function()
		return settings.failed()
			and tr("The game could not read this mod's settings from the save, so they can't be changed. Load the save again.") or nil
	end,
	groups = function()
		local options = {}
		for i, cost in ipairs(settings.COSTS) do
			options[i] = { value = cost, label = cost == 0 and tr("Free") or model.money(cost) }
		end
		return {
			{ name = tr("Transfers"), settings = {
				{ key = "cost", name = tr("Transfer cost"),
					help = tr("The price of each unit you move. You pay when the goods have moved."),
					description = tr("The review shows the cost before you confirm, and you pay only for goods that moved. Games with unlimited money never pay."),
					options = options, get = settings.cost, set = settings.setCost },
			} },
		}
	end,
}

function panel_page.register() client.register(panel_page.PAGE) end

return panel_page
