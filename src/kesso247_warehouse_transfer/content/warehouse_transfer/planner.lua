--- Pure logic (no engine calls): which goods can move, where each one goes, and why the rest can't.
-- Works on the warehouse models of model.lua.
--
-- Slot kinds (rules verified in game, docs/plan.md section 4.5):
--   mixed        mixedTypes == true: never a source or a destination
--   fixed        locked to one good
--   single       not locked, accepts one good only: usable for that good without a lock
--   configurable not locked, accepts several goods, empty: usable after a lock
--   unlocked     not locked, accepts several goods, holds goods: not usable
local planner = {}

local function contains(list, x)
	for _i, v in ipairs(list) do if v == x then return true end end
	return false
end

--- Whether a slot can be set to a good (model.lua, acceptedBy); `holds` is only what the game reports.
local function accepts(slot, cargo)
	return contains(slot.accepts or slot.holds, cargo)
end

function planner.kind(slot)
	if slot.mixed then return "mixed" end
	if slot.fixed then return "fixed" end
	if #slot.holds == 1 then return "single" end
	if #slot.holds > 1 then return slot.count == 0 and "configurable" or "unlocked" end
	return "none"
end

--- The one good a usable slot is for, or nil.
function planner.slotGood(slot)
	local k = planner.kind(slot)
	if k == "fixed" then return slot.fixed end
	if k == "single" then return slot.holds[1] end
	return nil
end

local function countOf(slot, cargo)
	local n = slot.counts and slot.counts[cargo]
	if n == nil then n = slot.count or 0 end
	return n
end

--- The goods a warehouse can give: { goods = { {cargo, amount, slots = { {stockId, count} }} },
-- stuck = { cargo -> units in slots the mod can't use } }. Goods keep the order of their first slot.
function planner.sourceGoods(m)
	local goods, byCargo, stuck = {}, {}, {}
	for _i, slot in ipairs(m.slots) do
		local good = planner.slotGood(slot)
		if good then
			local n = countOf(slot, good)
			if n > 0 then
				local g = byCargo[good]
				if g == nil then
					g = { cargo = good, amount = 0, slots = {} }
					byCargo[good] = g
					goods[#goods + 1] = g
				end
				g.amount = g.amount + n
				g.slots[#g.slots + 1] = { stockId = slot.stockId, count = n }
			end
		else
			for cargo, n in pairs(slot.counts or {}) do
				if n > 0 then stuck[cargo] = (stuck[cargo] or 0) + n end
			end
		end
	end
	return { goods = goods, byCargo = byCargo, stuck = stuck }
end

--- Free and total usable slots of a warehouse (for the destination list).
function planner.slotSummary(m)
	local usable, free = 0, 0
	for _i, slot in ipairs(m.slots) do
		local k = planner.kind(slot)
		if k ~= "mixed" and k ~= "none" then
			usable = usable + 1
			if slot.count == 0 then free = free + 1 end
		end
	end
	return { usable = usable, free = free }
end

--- The one other good a slot is set to or holds, and how much of it, when the slot can be given to
-- `cargo` by deleting that good; else nil. A slot fixed to another good counts even when empty
-- (setting its type is a change the player has to agree to as well).
local function soleOther(slot, cargo)
	if slot.fixed and slot.fixed ~= cargo then
		local n = countOf(slot, slot.fixed)
		if n ~= slot.count then return nil end -- holds a good it isn't fixed to: leave it alone
		return slot.fixed, n
	end
	local other, n = nil, 0
	for c, units in pairs(slot.counts or {}) do
		if units > 0 then
			if other ~= nil or c == cargo then return nil end
			other, n = c, units
		end
	end
	if other == nil then return nil end
	return other, n
end

--- Plans a transfer. `requests` = { {cargo, amount, overwrite}, ... } in the order to handle them.
-- overwrite = { [stockId] = true }: destination slots the player agreed to give to this good, though
-- they are set to or hold another good. The plan deletes that good (credit.wipe and good.wipes).
-- Returns { goods = { good, ... }, moving, problems }, where a good is
--   { cargo, requested, moved, status = "ok"|"partial"|"none", reason, credits, debits }
--   credits = { {stockId, lock (bool), add, wipe = {cargo, amount} or nil} } on the destination
--   overwritable = { {stockId, cargo, amount, room} }: slots the player can agree to give to this
--     good; room = how much more would move then (only while some does not fit)
--   wipes = { {stockId, cargo, amount} }: what the plan deletes, in the slots the player chose
--   debits  = { {stockId, take} } on the source
-- "occupied": every slot for the good is set to or holds another good. "full": there is a slot for it,
-- but no room is left, also when another good of this transfer takes that slot.
-- Reasons: "same", "not_in_source", "partial", "mixed_only", "no_storage", "occupied", "full".
function planner.plan(src, dst, requests)
	local result = { goods = {}, moving = 0, problems = 0 }
	local source = planner.sourceGoods(src)
	local claimed = {} -- destination stock ids already given to a good in this plan

	-- Two passes: first every good gets the slots that are already its own, then the empty slots and
	-- the slots to replace are given out. So a slot that a selected good moves into is never offered
	-- to another good, whatever the order of the requests.
	local open = {} -- the goods that need the second pass
	for _i, req in ipairs(requests) do
		local available = source.byCargo[req.cargo] and source.byCargo[req.cargo].amount or 0
		local requested = math.max(0, math.min(math.floor(req.amount or 0), available))
		if (req.amount or 0) > 0 then
			local cargo = req.cargo
			local g = { cargo = cargo, requested = requested, moved = 0, credits = {}, debits = {},
				overwritable = {}, wipes = {} }
			local remaining = requested

			if src.entity == dst.entity then
				g.reason = "same"
				remaining = requested
			elseif requested == 0 then
				g.reason = "not_in_source"
			else
				local acceptsUsable, acceptsMixed = false, false
				local anyRoom = false -- a slot that is this good's, or that was empty: full or taken now
				-- 1. slots that are already for this good
				for _j, slot in ipairs(dst.slots) do
					local k = planner.kind(slot)
					if k == "mixed" then
						if contains(slot.holds, cargo) then acceptsMixed = true end
					elseif planner.slotGood(slot) == cargo then
						acceptsUsable, anyRoom = true, true
						local free = slot.capacity - countOf(slot, cargo)
						if free > 0 and remaining > 0 and not claimed[slot.stockId] then
							claimed[slot.stockId] = true
							local add = math.min(free, remaining)
							g.credits[#g.credits + 1] = { stockId = slot.stockId, lock = false, add = add }
							remaining = remaining - add
						end
					elseif accepts(slot, cargo) then
						acceptsUsable = true
						if slot.count == 0 and not slot.fixed then anyRoom = true end
					end
				end
				open[#open + 1] = { g = g, req = req, remaining = remaining, acceptsUsable = acceptsUsable,
					acceptsMixed = acceptsMixed, anyRoom = anyRoom }
			end
			result.goods[#result.goods + 1] = g
		end
	end

	for _i, o in ipairs(open) do
		local g, req, remaining, cargo = o.g, o.req, o.remaining, o.g.cargo
		-- 2. empty slots that take this good after a lock (never one holding another good)
		for _j, slot in ipairs(dst.slots) do
			local k = planner.kind(slot)
			local lockable = k == "configurable" and slot.count == 0 and contains(slot.holds, cargo)
			if lockable and not claimed[slot.stockId] and remaining > 0 and slot.capacity > 0 then
				local add = math.min(slot.capacity, remaining)
				claimed[slot.stockId] = true
				g.credits[#g.credits + 1] = { stockId = slot.stockId, lock = true, add = add }
				remaining = remaining - add
			end
		end

		-- 3. slots set to (or holding) one other good: only the ones the player chose; the
		-- others are offered while some of the good does not fit
		local chosen = type(req.overwrite) == "table" and req.overwrite or {}
		local offers = {}
		for _j, slot in ipairs(dst.slots) do
			local k = planner.kind(slot)
			if k ~= "mixed" and planner.slotGood(slot) ~= cargo and accepts(slot, cargo)
				and not claimed[slot.stockId] and slot.capacity > 0 and (slot.fixed or slot.count > 0) then
				local other, n = soleOther(slot, cargo)
				if other then
					if chosen[slot.stockId] and remaining > 0 then
						local add = math.min(slot.capacity, remaining)
						claimed[slot.stockId] = true
						g.credits[#g.credits + 1] = { stockId = slot.stockId, lock = true, add = add,
							wipe = { cargo = other, amount = n } }
						g.wipes[#g.wipes + 1] = { stockId = slot.stockId, cargo = other, amount = n }
						remaining = remaining - add
					elseif not chosen[slot.stockId] then
						offers[#offers + 1] = { stockId = slot.stockId, cargo = other, amount = n, capacity = slot.capacity }
					end
				end
			end
		end
		if remaining > 0 then
			for _j, offer in ipairs(offers) do
				g.overwritable[#g.overwritable + 1] = { stockId = offer.stockId, cargo = offer.cargo,
					amount = offer.amount, room = math.min(offer.capacity, remaining) }
			end
		end

		g.moved = g.requested - remaining
		if g.moved < g.requested then
			if g.moved > 0 then g.reason = "partial"
			elseif not o.acceptsUsable and o.acceptsMixed then g.reason = "mixed_only"
			elseif not o.acceptsUsable then g.reason = "no_storage"
			elseif o.anyRoom then g.reason = "full"
			else g.reason = "occupied" end
		end

		-- take the moved amount out of the source slots, in their order
		local left = g.moved
		for _j, s in ipairs(source.byCargo[cargo].slots) do
			if left <= 0 then break end
			local take = math.min(s.count, left)
			g.debits[#g.debits + 1] = { stockId = s.stockId, take = take }
			left = left - take
		end
	end

	for _i, g in ipairs(result.goods) do
		-- a good planned later can have been given a slot that was offered here
		for j = #g.overwritable, 1, -1 do
			if claimed[g.overwritable[j].stockId] then table.remove(g.overwritable, j) end
		end
		if g.moved == g.requested and g.requested > 0 and g.reason == nil then g.status = "ok"
		elseif g.moved > 0 then g.status = "partial"
		else g.status = "none" end
		if g.moved > 0 then result.moving = result.moving + 1 end
		if g.status ~= "ok" then result.problems = result.problems + 1 end
	end
	return result
end

local function wiped(g)
	local list = {}
	for _i, w in ipairs(g.wipes or {}) do list[#list + 1] = w.stockId .. ":" .. tostring(w.cargo) .. ":" .. w.amount end
	return table.concat(list, ",")
end

--- Whether two plans move the same amounts of the same goods and delete the same goods.
function planner.same(a, b)
	if #a.goods ~= #b.goods then return false end
	for i, g in ipairs(a.goods) do
		local h = b.goods[i]
		if h.cargo ~= g.cargo or h.moved ~= g.moved or h.requested ~= g.requested then return false end
		if wiped(g) ~= wiped(h) then return false end
	end
	return true
end

--- What a plan deletes, per good: { {cargo, amount} } summed over slots, in plan order.
function planner.deletions(plan)
	local list, byCargo = {}, {}
	for _i, g in ipairs(plan.goods) do
		for _j, w in ipairs(g.wipes or {}) do
			local d = byCargo[w.cargo]
			if d == nil then
				d = { cargo = w.cargo, amount = 0 }
				byCargo[w.cargo] = d
				list[#list + 1] = d
			end
			d.amount = d.amount + w.amount
		end
	end
	return list
end

return planner
