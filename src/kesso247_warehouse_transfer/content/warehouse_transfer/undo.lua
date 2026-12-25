--- The last transfer, kept so the player can undo it. Only in memory: loading a game forgets it, so it
-- never applies to another save.
-- A record: { src = {entity, name}, rate (money paid per unit, 0 when none was),
--   legs = { { dst = {entity, name}, goods = { {cargo, units} } } }, in the order they ran
--   slots = { {entity, name, stockId, from (cargo id or nil), to} }: empty slots the transfer set
--   deleted = true when it deleted goods to make room (they can't come back) }
local undo = {}

local last

function undo.last() return last end
function undo.forget() last = nil end

--- Makes the record of a finished transfer; nil when it changed nothing. `summary` comes from the
-- executor, `dst` is the destination of results without their own, `changes` are the copied slots.
function undo.record(summary, src, dst, changes)
	local record = { src = { entity = src.entity, name = src.name }, rate = 0, legs = {}, slots = {}, deleted = false }
	local byDst = {}
	for _i, r in ipairs(summary.results) do
		if r.ok and (r.moved or 0) > 0 then
			local to = r.dst or { entity = dst.entity, name = dst.name }
			local leg = byDst[to.entity]
			if leg == nil then
				leg = { dst = { entity = to.entity, name = to.name }, goods = {} }
				byDst[to.entity] = leg
				record.legs[#record.legs + 1] = leg
			end
			leg.goods[#leg.goods + 1] = { cargo = r.cargo, units = r.moved }
			for _j, l in ipairs(r.locked or {}) do
				record.slots[#record.slots + 1] = { entity = to.entity, name = to.name, stockId = l.stockId, from = l.from, to = r.cargo }
			end
			for _j, d in ipairs(r.deleted or {}) do if d.amount > 0 then record.deleted = true end end
		end
	end
	if summary.slots and summary.slots.ok then
		for _i, c in ipairs(changes or {}) do
			record.slots[#record.slots + 1] = { entity = dst.entity, name = dst.name, stockId = c.stockId, from = c.from, to = c.to }
		end
	end
	if summary.paid and summary.paid.ok then record.rate = summary.paid.rate end
	if #record.legs + #record.slots == 0 then return nil end
	return record
end

--- Remembers a finished transfer. One that changed nothing leaves the one before it.
function undo.remember(...)
	last = undo.record(...) or last
end

return undo
