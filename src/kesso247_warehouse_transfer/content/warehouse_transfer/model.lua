--- Reads warehouses and their stock slots from the engine. Every function reads `api` when it is
-- called (api.engine is nil while the game validates mods), so nothing here runs at load time.
--
-- A warehouse model:
--   { entity, construction, stockList, name, slots = { slot, ... } }
-- A slot:
--   { stockId (0-based), mixed (bool), capacity, fixed (cargo id or nil), holds (cargo ids),
--     count (all units), counts (cargo id -> units), type (the engine's stock type),
--     accepts (cargo ids the slot can be set to, see acceptedBy), class ("BULK", ... or nil) }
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

local cargoTable -- cargo id -> { name, classes = { class -> true } }, for all goods of the game
local function allCargos()
	if cargoTable then return cargoTable end
	local out, any = {}, false
	local ok, err = pcall(function()
		for id, name in pairs(api.res.cargoTypeRep.getAll()) do
			local classes = {}
			for _i, c in ipairs(toList(api.res.cargoTypeRep.get(id).cargoClasses)) do classes[tostring(c)] = true end
			out[id] = { name = name, classes = classes }
			any = true
		end
	end)
	if not ok then log.once("could not read the cargo classes: " .. tostring(err)) end
	if ok and any then cargoTable = out end
	return out
end

local function set(list)
	local out, n = {}, 0
	for _i, v in ipairs(toList(list)) do out[tostring(v)] = true n = n + 1 end
	return out, n
end

local function overlaps(classes, wanted)
	for c in pairs(classes) do if wanted[c] then return true end end
	return false
end

--- The goods a slot can be set to, and its cargo class when it has exactly one.
-- 1. The slot's own rule, a CargoTypeSet (api/engine.d.tl:1138, api/type.d.tl:3952): the vanilla modules
--    include one class each, BULK, GOODS, LIQUID or FLATBED (warehouse.script.lua, result.addStock).
-- 2. Without a readable rule: the goods that share a class with the good the slot reports, not
--    counting UNIVERSAL, which every good has (cargoClasses in the .cargo files).
-- Goods the game reports for the slot always count.
local function acceptedBy(slot)
	local accepts, class = {}, nil
	for _i, cargo in ipairs(slot.holds) do accepts[#accepts + 1] = cargo end
	if slot.mixed then return accepts, nil end
	local cargos = allCargos()
	local classes, nClasses, types, nTypes, noClasses, noTypes = {}, 0, {}, 0, {}, {}
	pcall(function()
		local rule = slot.rule
		if rule == nil then return end
		classes, nClasses = set(rule.cargoClassesIncluded)
		types, nTypes = set(rule.cargoTypesIncluded)
		noClasses = set(rule.cargoClassesExcluded)
		noTypes = set(rule.cargoTypesExcluded)
	end)
	if nClasses + nTypes == 0 and #slot.holds == 1 and cargos[slot.holds[1]] then
		for c in pairs(cargos[slot.holds[1]].classes) do
			if c ~= "UNIVERSAL" then classes[c] = true nClasses = nClasses + 1 end
		end
	end
	if nClasses == 1 then class = next(classes) end
	local ids = {}
	for id in pairs(cargos) do ids[#ids + 1] = id end
	table.sort(ids)
	for _i, id in ipairs(ids) do
		local c = cargos[id]
		if (types[c.name] or overlaps(c.classes, classes)) and not noTypes[c.name]
			and not overlaps(c.classes, noClasses) and not contains(accepts, id) then
			accepts[#accepts + 1] = id
		end
	end
	return accepts, class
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
			rule = s.cargoTypes,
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
	-- A slot that is set to a good reports only that good, and so does a filled slot that is not set
	-- (both seen in game), though the player can set it to any good of its class.
	for _i, slot in ipairs(slots) do
		slot.accepts, slot.class = acceptedBy(slot)
		slot.rule = nil
	end
	for _i, slot in ipairs(slots) do
		slot.count = model.countAll(stockList, slot.stockId) or 0
		for _j, cargo in ipairs(slot.holds) do
			slot.counts[cargo] = model.countFor(stockList, slot.stockId, cargo) or 0
		end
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

--- Where a warehouse stands on the map: x, y, or nil.
function model.position(entity)
	local w = component(entity, "WAREHOUSE")
	local con = w and component(w.construction, "CONSTRUCTION")
	local ok, x, y = pcall(function() return con.transf[13], con.transf[14] end)
	if ok and type(x) == "number" and type(y) == "number" then return x, y end
	return nil
end

--- The straight distance between two warehouses in km, or nil.
function model.distanceKm(a, b)
	local ax, ay = model.position(a)
	local bx, by = model.position(b)
	if ax == nil or bx == nil then return nil end
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2) / 1000
end

--- The player's other warehouses, nearest to `entity` first (`first`, if given, before all). Without
-- positions they are in name order.
function model.nearestWarehouses(entity, first)
	local x, y = model.position(entity)
	local list = {}
	for _i, e in ipairs(model.ownedWarehouses()) do
		if e ~= entity then
			local ex, ey = model.position(e)
			local far = math.huge
			if x and ex then far = (ex - x) ^ 2 + (ey - y) ^ 2 else log.once("no map position for a warehouse; it goes last") end
			if e == first then far = -1 end
			list[#list + 1] = { entity = e, far = far, name = (model.entityName(e) or ""):lower() }
		end
	end
	table.sort(list, function(a, b)
		if a.far ~= b.far then return a.far < b.far end
		if a.name ~= b.name then return a.name < b.name end
		return a.entity < b.entity
	end)
	local out = {}
	for i, item in ipairs(list) do out[i] = item.entity end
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

--- An amount of money as the game writes it.
function model.money(amount)
	local ok, value = pcall(function() return api.util.formatMoney(amount) end)
	if ok and type(value) == "string" then return value end
	return "$" .. tostring(math.floor(amount))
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
