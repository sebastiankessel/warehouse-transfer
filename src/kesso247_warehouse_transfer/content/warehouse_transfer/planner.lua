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

--- A copy of a warehouse model whose slots can be changed without changing `m`.
local function copyModel(m)
	local out = {}
	for k, v in pairs(m) do out[k] = v end
	out.slots = {}
	for i, slot in ipairs(m.slots) do
		local copy = {}
		for k, v in pairs(slot) do copy[k] = v end
		copy.counts = {}
		for cargo, n in pairs(slot.counts or {}) do copy.counts[cargo] = n end
		out.slots[i] = copy
	end
	return out
end

-- Why a good stays, the most useful reason last: a warehouse that is only full says more than one
-- that can't store the good at all.
local STAY_RANK = { no_storage = 1, mixed_only = 1, occupied = 2, full = 3, partial = 3 }
local STAY_REASON = { "no_storage", "occupied", "full" }

--- Plans moving everything out of `src` into the warehouses `dsts`, in their order: each one takes what
-- it can, and the next one gets the rest. Slots set to or holding another good are never used.
-- Returns { legs = { {dst, plan} }, moved (units), left = { {cargo, amount, reason} } } with reason
-- "no_storage", "occupied" or "full". Goods in shared slots are not in it (sourceGoods().stuck).
function planner.planEmpty(src, dsts)
	local rest = copyModel(src)
	local result = { legs = {}, moved = 0, left = {} }
	local rank = {}
	for _i, dst in ipairs(dsts) do
		local requests = {}
		for _j, g in ipairs(planner.sourceGoods(rest).goods) do requests[#requests + 1] = { cargo = g.cargo, amount = g.amount } end
		if #requests == 0 then break end
		local plan = planner.plan(rest, dst, requests)
		for _j, g in ipairs(plan.goods) do
			rank[g.cargo] = math.max(rank[g.cargo] or 1, STAY_RANK[g.reason] or 1)
			result.moved = result.moved + g.moved
			for _k, d in ipairs(g.debits) do
				for _l, slot in ipairs(rest.slots) do
					if slot.stockId == d.stockId then
						slot.counts[g.cargo] = countOf(slot, g.cargo) - d.take
						slot.count = slot.count - d.take
					end
				end
			end
		end
		if plan.moving > 0 then result.legs[#result.legs + 1] = { dst = dst, plan = plan } end
	end
	for _i, g in ipairs(planner.sourceGoods(rest).goods) do
		result.left[#result.left + 1] = { cargo = g.cargo, amount = g.amount, reason = STAY_REASON[rank[g.cargo] or 1] }
	end
	return result
end

--- Whether two results of planEmpty move the same amounts to the same warehouses.
function planner.sameEmpty(a, b)
	if #a.legs ~= #b.legs then return false end
	for i, leg in ipairs(a.legs) do
		if leg.dst.entity ~= b.legs[i].dst.entity or not planner.same(leg.plan, b.legs[i].plan) then return false end
	end
	return true
end

--- Plans bringing the goods of a transfer back (undo.lua, the record). `get(entity)` reads a warehouse,
-- nil when it is gone. Goods that have left the destination since, or that the source has no room for,
-- don't come back. Returns { home (the source, nil when it is gone), moved (units),
--   legs = { { dst = {entity, name}, from (the warehouse model or nil), plan,
--     goods = { {cargo, units (what the transfer moved), back, reason} } } } }
-- with reason "gone" (no longer in that warehouse), "no_warehouse" or "no_room".
function planner.planUndo(record, get)
	local home = get(record.src.entity)
	local result = { home = home, moved = 0, legs = {} }
	local filling = home and copyModel(home) or nil
	for _i, leg in ipairs(record.legs) do
		local from = get(leg.dst.entity)
		local out = { dst = leg.dst, from = from, goods = {}, plan = { goods = {}, moving = 0, problems = 0 } }
		local byCargo = {}
		if filling and from then
			local requests = {}
			for _j, g in ipairs(leg.goods) do requests[#requests + 1] = { cargo = g.cargo, amount = g.units } end
			out.plan = planner.plan(from, filling, requests)
			for _j, g in ipairs(out.plan.goods) do
				byCargo[g.cargo] = g
				for _k, c in ipairs(g.credits) do
					for _l, slot in ipairs(filling.slots) do
						if slot.stockId == c.stockId then
							local now = c.lock and 0 or countOf(slot, g.cargo)
							if c.lock then slot.fixed, slot.holds = g.cargo, { g.cargo } end
							slot.counts = { [g.cargo] = now + c.add }
							slot.count = now + c.add
						end
					end
				end
			end
		end
		for _j, g in ipairs(leg.goods) do
			local p = byCargo[g.cargo]
			local back = p and p.moved or 0
			local reason
			if back < g.units then
				if p == nil then reason = "no_warehouse"
				elseif back < p.requested then reason = "no_room"
				else reason = "gone" end
			end
			out.goods[#out.goods + 1] = { cargo = g.cargo, units = g.units, back = back, reason = reason }
			result.moved = result.moved + back
		end
		result.legs[#result.legs + 1] = out
	end
	return result
end

--- Whether two results of planUndo bring back the same amounts.
function planner.sameUndo(a, b)
	if (a.home == nil) ~= (b.home == nil) or #a.legs ~= #b.legs then return false end
	for i, leg in ipairs(a.legs) do
		if not planner.same(leg.plan, b.legs[i].plan) then return false end
	end
	return true
end

--- How much of a good a warehouse holds: { all, movable (not in shared slots) }.
function planner.stockOf(m, cargo)
	local all, movable = 0, 0
	for _i, slot in ipairs(m.slots) do
		local n = (slot.counts or {})[cargo] or 0
		all = all + n
		if planner.slotGood(slot) == cargo then movable = movable + n end
	end
	return { all = all, movable = movable }
end

--- How much more of a good a warehouse can take without replacing another good.
function planner.roomFor(m, cargo)
	local room = 0
	for _i, slot in ipairs(m.slots) do
		if planner.slotGood(slot) == cargo then room = room + math.max(0, slot.capacity - countOf(slot, cargo))
		elseif planner.kind(slot) == "configurable" and contains(slot.holds, cargo) then room = room + slot.capacity end
	end
	return room
end

--- The good a slot is set up for: the one it is set to, or the only one it holds. An empty slot that
-- isn't set has none.
local function setupGood(slot)
	if slot.mixed then return nil end
	if slot.fixed then return slot.fixed end
	if slot.count > 0 then return planner.slotGood(slot) end
	return nil
end

--- Plans setting the empty slots of `dst` like the slots of `src`. A slot of `dst` that already is for a
-- good the source has a slot for counts for it, and stays. Slots with goods in them never change.
-- Returns { changes = { {stockId, from (cargo id or nil), to} }, missing = { {cargo, slots} }, wanted }:
-- missing = goods with fewer slots than in the source, because no empty slot can take them.
function planner.planSlots(src, dst)
	local result = { changes = {}, missing = {}, wanted = 0 }
	local used, open = {}, {}
	for _i, slot in ipairs(src.slots) do
		local cargo = setupGood(slot)
		if cargo then
			result.wanted = result.wanted + 1
			local found = false
			for _j, d in ipairs(dst.slots) do
				if not found and not used[d.stockId] and setupGood(d) == cargo then
					used[d.stockId] = true
					found = true
				end
			end
			if not found then open[#open + 1] = { cargo = cargo, class = slot.class } end
		end
	end
	local missing = {}
	for _i, want in ipairs(open) do
		-- a slot of the same class first (a good can have several), then one that isn't set to anything
		local best, bestScore
		for _j, d in ipairs(dst.slots) do
			if not d.mixed and d.count == 0 and not used[d.stockId] and accepts(d, want.cargo) then
				local score = (d.class == want.class and 2 or 0) + (d.fixed == nil and 1 or 0)
				if best == nil or score > bestScore then best, bestScore = d, score end
			end
		end
		if best then
			used[best.stockId] = true
			result.changes[#result.changes + 1] = { stockId = best.stockId, from = best.fixed, to = want.cargo }
		elseif missing[want.cargo] then
			missing[want.cargo].slots = missing[want.cargo].slots + 1
		else
			missing[want.cargo] = { cargo = want.cargo, slots = 1 }
			result.missing[#result.missing + 1] = missing[want.cargo]
		end
	end
	table.sort(result.changes, function(a, b) return a.stockId < b.stockId end)
	return result
end

--- `m` as it will be once `changes` (planSlots) are made. `m` itself stays as it is.
function planner.withSlots(m, changes)
	if #changes == 0 then return m end
	local to = {}
	for _i, c in ipairs(changes) do to[c.stockId] = c.to end
	local out = {}
	for k, v in pairs(m) do out[k] = v end
	out.slots = {}
	for i, slot in ipairs(m.slots) do
		local cargo = to[slot.stockId]
		if cargo then
			local copy = {}
			for k, v in pairs(slot) do copy[k] = v end
			copy.fixed, copy.holds, copy.counts, copy.count = cargo, { cargo }, { [cargo] = 0 }, 0
			slot = copy
		end
		out.slots[i] = slot
	end
	return out
end

--- Whether two results of planSlots change the same slots in the same way.
function planner.sameSlots(a, b)
	if #a.changes ~= #b.changes then return false end
	for i, c in ipairs(a.changes) do
		local d = b.changes[i]
		if c.stockId ~= d.stockId or c.from ~= d.from or c.to ~= d.to then return false end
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
