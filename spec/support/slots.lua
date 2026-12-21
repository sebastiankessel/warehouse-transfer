--- Builders for warehouse models (the shape model.lua returns), for the specs.
local slots = {}

--- A slot. opts: mixed, fixed, holds (list), capacity, counts (cargo -> n).
function slots.slot(stockId, opts)
	local s = {
		stockId = stockId,
		mixed = opts.mixed == true,
		capacity = opts.capacity or 100,
		fixed = opts.fixed,
		holds = opts.holds or (opts.fixed and { opts.fixed }) or {},
		counts = opts.counts or {},
	}
	local total = 0
	for _, n in pairs(s.counts) do total = total + n end
	s.count = total
	return s
end

function slots.warehouse(entity, list)
	return { entity = entity, construction = entity + 1000, stockList = entity, name = "W" .. entity, slots = list }
end

return slots
