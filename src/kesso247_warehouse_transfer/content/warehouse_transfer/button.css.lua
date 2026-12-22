--- The look of the toolbar button (button.script.lua): filled like the other buttons up there (a
-- plain Button has no fill). Only this mod's own class.
local ssu = require("::/gui/main/stylesheetutil.lua")

function data()
	local result = {}
	local add = ssu.makeAdder(result)
	local ok, colors = pcall(function()
		return api.gui.genericRep.get(api.gui.genericRep.find("::/gui/main/default_colors.gres")).data
	end)
	if ok and colors then
		add("Button!kwt-toolbar", { backgroundColor1 = colors.BaseDark })
		add("Button!kwt-toolbar:hover", { backgroundColor1 = colors.BaseDarkMedium })
	end
	return result
end
