-- The "Transfer stock" card in the warehouse window (window.script.lua, Card). Right after the
-- game's Stocks card (20), above its Diagram / Statistics card (30). Seb asked for this place.
function data()
	return {
		type = "react-plugin ::WarehouseEowExtensionPoint",
		data = {
			filePath = "kesso247_warehouse_transfer::/warehouse_transfer/window.script@Card",
			order = 21,
		},
	}
end
