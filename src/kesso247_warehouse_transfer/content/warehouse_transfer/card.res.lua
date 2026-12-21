-- The "Transfer stock" card in the warehouse window (window.script.lua, Card). After the game's
-- Stocks (20) and Diagram (30) cards.
function data()
	return {
		type = "react-plugin ::WarehouseEowExtensionPoint",
		data = {
			filePath = "kesso247_warehouse_transfer::/warehouse_transfer/window.script@Card",
			order = 35,
		},
	}
end
