-- The fallback "Transfer" button in the mod button area at the top of the screen
-- (button.script.lua, ModButton). It opens the window without a source.
function data()
	return {
		type = "react-plugin ::MainModButtonAreaExtension",
		data = {
			filePath = "kesso247_warehouse_transfer::/warehouse_transfer/button.script@ModButton",
			order = 40,
		},
	}
end
