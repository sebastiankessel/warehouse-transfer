--- Reads warehouses and their stock slots from the engine. Every function reads `api` when it is
-- called (api.engine is nil while the game validates mods), so nothing here runs at load time.
--
-- A warehouse model:
--   { entity, construction, stockList, name, slots = { slot, ... } }
-- A slot:
--   { stockId (0-based), mixed (bool), capacity, fixed (cargo id or nil), holds (cargo ids),
--     count (all units), counts (cargo id -> units), type (the engine's stock type),
--     borrowed (bool: holds came from other slots of the same type, see readSlots) }
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")

local model = {}

--- A 1-based Lua list from an engine array (a table or an indexable userdata).
local function toList(value)
	local out = {}
	if type(value) == "table" then
		for _i, v in ipairs(value) do out[#out + 1] = v end
	elseif type(value) == "userdata" then
		local ok, n = pcall(function() return #value end)
		if ok and type(n) == "number" then
			for i = 1, n do out[#out + 1] = value[i] end
		end
	end
	return out
end
model.toList = toList

local function component(entity, name)
	local ct = api.type.ComponentType[name]
	if ct == nil or entity == nil then return nil end
	local ok, c = pcall(api.engine.getComponent, entity, ct)
	if ok then return c end
	return nil
end

--- The cargo type id of a slot's cargoType: a number, or a cargo resource name such as
-- "::/cargos/grain/grain.cargo" (seen in game). -1, nil or an unknown name give nil.
function model.cargoId(value)
	if type(value) == "number" then
		if value < 0 then return nil end
		return value
	end
	if type(value) == "string" then
		local n = tonumber(value)
		if n then return n >= 0 and n or nil end
		local ok, id = pcall(api.res.cargoTypeRep.find, value)
		if ok and type(id) == "number" and id >= 0 then return id end
	end
	return nil
end

local function contains(list, x)
	for _i, v in ipairs(list) do if v == x then return true end end
	return false
end

local function stockSystem() return api.engine.system.simEntityAtStockSystem end

--- Units of one good in one slot.
function model.countFor(stockList, stockId, cargo)
	local ok, n = pcall(stockSystem().getStockCountForCargoType, stockList, stockId, cargo)
	if ok and type(n) == "number" then return n end
	return nil
end

--- All units in one slot.
function model.countAll(stockList, stockId)
	local ok, n = pcall(stockSystem().getStockCount, stockList, stockId)
	if ok and type(n) == "number" then return n end
	return nil
end

--- The cargo id a slot is fixed to now, or nil.
function model.fixedNow(stockList, stockId)
	local list = component(stockList, "STOCK_LIST")
	if list == nil then return nil end
	local stocks = toList(list.stocks)
	local s = stocks[stockId + 1]
	if s == nil then return nil end
	return model.cargoId(s.cargoType)
end

--- The slots of a stock list.
function model.readSlots(stockList)
	local slots = {}
	local list = component(stockList, "STOCK_LIST")
	if list == nil then return slots end
	for i, s in ipairs(toList(list.stocks)) do
		local stockId = i - 1
		local slot = {
			stockId = stockId,
			mixed = s.mixedTypes == true,
			capacity = tonumber(s.capacity) or 0,
			fixed = model.cargoId(s.cargoType),
			type = s.type,
			holds = {},
			counts = {},
		}
		local okTypes, types = pcall(api.engine.util.stock.getStockCargoTypes, stockList, stockId)
		if okTypes then
			for _j, id in ipairs(toList(types)) do
				local cargo = model.cargoId(id)
				if cargo and not contains(slot.holds, cargo) then slot.holds[#slot.holds + 1] = cargo end
			end
		end
		if slot.fixed and not contains(slot.holds, slot.fixed) then slot.holds[#slot.holds + 1] = slot.fixed end
		slots[#slots + 1] = slot
	end
	-- A slot that is fixed to a good reports only that good (seen in game: a slot fixed to another
	-- good did not list Grain, though the game lets the player set it to Grain). Such a slot gets the
	-- goods of the other slots of the same stock type. The lock command still has the last word: it
	-- works only for goods the slot really takes, and the executor checks it.
	for _i, slot in ipairs(slots) do
		if slot.fixed and not slot.mixed and #slot.holds <= 1 and slot.type ~= nil then
			for _j, other in ipairs(slots) do
				if other ~= slot and other.type == slot.type then
					for _k, cargo in ipairs(other.holds) do
						if not contains(slot.holds, cargo) then
							slot.holds[#slot.holds + 1] = cargo
							slot.borrowed = true
						end
					end
				end
			end
		end
	end
	for _i, slot in ipairs(slots) do
		slot.count = model.countAll(stockList, slot.stockId) or 0
		for _j, cargo in ipairs(slot.holds) do
			slot.counts[cargo] = model.countFor(stockList, slot.stockId, cargo) or 0
		end
		local names = {}
		for _j, cargo in ipairs(slot.holds) do names[#names + 1] = tostring(cargo) end
		log.once(string.format("stock list %s slot %d: type %s, fixed %s, mixed %s, capacity %s, takes [%s]%s",
			tostring(stockList), slot.stockId, tostring(slot.type), tostring(slot.fixed), tostring(slot.mixed),
			tostring(slot.capacity), table.concat(names, ","), slot.borrowed and " (borrowed from same type)" or ""))
	end
	return slots
end

--- A display name for an entity, or nil.
function model.entityName(entity)
	if entity == nil then return nil end
	local ok, name = pcall(api.engine.util.getEntityName, entity)
	if ok and type(name) == "string" and name ~= "" then return name end
	return nil
end

--- The model of a warehouse entity, or nil when it is not a warehouse.
function model.warehouse(entity)
	local w = component(entity, "WAREHOUSE")
	if w == nil then return nil end
	local stockList = w.stockList
	if stockList == nil or stockList < 0 then stockList = entity end
	return {
		entity = entity,
		construction = w.construction,
		stockList = stockList,
		name = model.entityName(entity) or model.entityName(w.construction) or ("Warehouse " .. tostring(entity)),
		slots = model.readSlots(stockList),
	}
end

--- All warehouse entities.
function model.allWarehouses()
	local out = {}
	local ok, err = pcall(api.engine.forEachEntityWithComponent, function(entity)
		out[#out + 1] = entity
	end, api.type.ComponentType.WAREHOUSE)
	if ok then return out end
	-- fallback, in case forEach is refused where the window renders
	local ok2, list = pcall(api.engine.getEntitiesWithComponent, api.type.ComponentType.WAREHOUSE)
	if ok2 and list ~= nil then return toList(list) end
	error(err, 0)
end

--- true: the player's; false: another company's; nil: the game doesn't say.
function model.isOwned(entity)
	local w = component(entity, "WAREHOUSE")
	local okPlayer, player = pcall(api.engine.util.getPlayer)
	if not okPlayer then return nil end
	for _i, e in ipairs({ entity, w and w.construction or nil }) do
		local po = component(e, "PLAYER_OWNED")
		if po ~= nil then return po.player == player end
	end
	return nil
end

--- The player's warehouses (a warehouse the game says nothing about counts as the player's).
function model.ownedWarehouses()
	local out = {}
	for _i, e in ipairs(model.allWarehouses()) do
		if model.isOwned(e) ~= false then out[#out + 1] = e end
	end
	return out
end

--- The warehouse an entity stands for: the warehouse itself, or the warehouse whose construction
-- it is. nil otherwise.
function model.resolveWarehouse(entity)
	if type(entity) ~= "number" then return nil end
	if component(entity, "WAREHOUSE") ~= nil then return entity end
	for _i, e in ipairs(model.allWarehouses()) do
		local w = component(e, "WAREHOUSE")
		if w and w.construction == entity then return e end
	end
	return nil
end

--- The player's money, or nil (unlimited money, or not readable).
function model.balance()
	local ok, value = pcall(function()
		return api.engine.util.finance.getPlayersBalance(api.engine.util.getPlayer())
	end)
	if ok and type(value) == "number" then return value end
	return nil
end

local nameCache = {}

--- The good's name in the game's language.
function model.cargoName(cargo)
	if nameCache[cargo] then return nameCache[cargo] end
	local name
	local ok, rep = pcall(api.res.cargoTypeRep.get, cargo)
	if ok and rep and type(rep.name) == "string" and rep.name ~= "" then
		name = rep.name
		if type(_) == "function" then name = _(name) end
	else
		local okName, res = pcall(api.res.cargoTypeRep.getName, cargo)
		name = (okName and type(res) == "string" and res:match("([^/]+)%.cargo$")) or ("Cargo " .. tostring(cargo))
	end
	nameCache[cargo] = name
	return name
end

return model
