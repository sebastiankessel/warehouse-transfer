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

--- Plans a transfer. `requests` = { {cargo, amount}, ... } in the order to handle them.
-- Returns { goods = { good, ... }, moving, problems }, where a good is
--   { cargo, requested, moved, status = "ok"|"partial"|"none", reason, credits, debits }
--   credits = { {stockId, lock (bool), add} } on the destination
--   debits  = { {stockId, take} } on the source
-- Reasons: "same", "not_in_source", "partial", "mixed_only", "no_storage", "occupied", "full".
function planner.plan(src, dst, requests)
	local result = { goods = {}, moving = 0, problems = 0 }
	local source = planner.sourceGoods(src)
	local claimed = {} -- destination stock ids already given to a good in this plan

	for _i, req in ipairs(requests) do
		local available = source.byCargo[req.cargo] and source.byCargo[req.cargo].amount or 0
		local requested = math.max(0, math.min(math.floor(req.amount or 0), available))
		if (req.amount or 0) > 0 then
			local cargo = req.cargo
			local g = { cargo = cargo, requested = requested, moved = 0, credits = {}, debits = {} }
			local remaining = requested

			if src.entity == dst.entity then
				g.reason = "same"
				remaining = requested
			elseif requested == 0 then
				g.reason = "not_in_source"
			else
				local acceptsUsable, acceptsMixed, blocked = false, false, false
				-- 1. slots that are already for this good
				for _j, slot in ipairs(dst.slots) do
					local k = planner.kind(slot)
					if k == "mixed" then
						if contains(slot.holds, cargo) then acceptsMixed = true end
					elseif planner.slotGood(slot) == cargo then
						acceptsUsable = true
						local free = slot.capacity - countOf(slot, cargo)
						if free > 0 and remaining > 0 then
							local add = math.min(free, remaining)
							g.credits[#g.credits + 1] = { stockId = slot.stockId, lock = false, add = add }
							remaining = remaining - add
						end
					elseif contains(slot.holds, cargo) then
						acceptsUsable = true
						-- holds another good: only usable when empty (step 2)
						if slot.count > 0 then blocked = true end
					end
				end
				-- 2. empty slots that take this good after a lock (never one holding another good)
				for _j, slot in ipairs(dst.slots) do
					local k = planner.kind(slot)
					local lockable = (k == "configurable" or (k == "fixed" and slot.fixed ~= cargo))
						and slot.count == 0 and contains(slot.holds, cargo)
					if lockable then
						if claimed[slot.stockId] then
							blocked = true
						elseif remaining > 0 and slot.capacity > 0 then
							local add = math.min(slot.capacity, remaining)
							claimed[slot.stockId] = true
							g.credits[#g.credits + 1] = { stockId = slot.stockId, lock = true, add = add }
							remaining = remaining - add
						end
					end
				end

				g.moved = requested - remaining
				if g.moved < requested then
					if g.moved > 0 then g.reason = "partial"
					elseif not acceptsUsable and acceptsMixed then g.reason = "mixed_only"
					elseif not acceptsUsable then g.reason = "no_storage"
					elseif blocked then g.reason = "occupied"
					else g.reason = "full" end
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

			if g.moved == requested and requested > 0 and g.reason == nil then g.status = "ok"
			elseif g.moved > 0 then g.status = "partial"
			else g.status = "none" end
			if g.moved > 0 then result.moving = result.moving + 1 end
			if g.status ~= "ok" then result.problems = result.problems + 1 end
			result.goods[#result.goods + 1] = g
		end
	end
	return result
end

--- Whether two plans move the same amounts of the same goods.
function planner.same(a, b)
	if #a.goods ~= #b.goods then return false end
	for i, g in ipairs(a.goods) do
		local h = b.goods[i]
		if h.cargo ~= g.cargo or h.moved ~= g.moved or h.requested ~= g.requested then return false end
	end
	return true
end

return planner
