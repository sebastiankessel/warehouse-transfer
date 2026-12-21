--- Two buttons and a status line in the mod button area. Dev only. Everything runs inside pcall, so
-- an error is logged and never stops the game UI.
local MOD = "kesso247_wt_screenshot_harness"
local req = ug_require or require

local react = req("::/gui/main/react.lua")
local builtin = req("::/gui/main/builtin.lua")
local modButtonArea = req("::/gui/main/main_mod_button_area.tl")

local function harness() return require(MOD .. "::/wt_screenshot_harness/harness.lua") end

local function buttonsFn()
	local status = react.useState("")
	local function report(text) pcall(function() status:set(text) end) end
	local function run(name)
		local ok, err = pcall(function() harness()[name](report) end)
		if not ok then
			print("[" .. MOD .. "] " .. name .. " failed: " .. tostring(err))
			report("Error, see stdout.txt")
		end
	end
	if react.onStep then pcall(react.onStep, function() pcall(function() harness().step() end) end) end
	local function button(text, tooltip, name)
		return builtin.Button{
			meta = { tooltip = tooltip },
			content = builtin.TextView{ meta = { class = "font-scale-body" }, text = text },
			onClick = function() run(name) end,
		}
	end
	return builtin.BoxLayout{
		orientation = builtin.type.Orientation.Horizontal,
		children = {
			button("Set up screenshot scene", "Builds and fills North Depot and South Depot near the camera. Click again to set their stock back.", "setUp"),
			button("Remove screenshot scene", "Bulldozes only the two depots of the scene.", "remove"),
			builtin.TextView{ meta = { class = "font-scale-body" }, text = status:old() },
		},
	}
end

local M = {
	HarnessButtons = react.RegisterPluginRecipe(modButtonArea.MainModButtonAreaExtension, "Kesso247WtScreenshotHarness", buttonsFn),
}

function data() return M end

return M
