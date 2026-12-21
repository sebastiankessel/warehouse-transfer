--- Counter writes held until the game time moves on. A counter total that the mod starts at 0 needs
-- its first amount at a later game time, or the game keeps only the amount and the chart shows
-- nothing (seen in game while paused: 0 and 64 at the same time gave one entry of 64). So the
-- executor queues that write here, and the mod button and the window call flush() on every GUI step.
-- This file requires only log.lua, so the mod button can load it while the game UI starts.
local log = require("kesso247_warehouse_transfer::/warehouse_transfer/log.lua")

local pending = { items = {} }

--- Game time in ms, or nil.
function pending.gameTime()
	local ok, t = pcall(function()
		local world = api.engine.util.getWorld()
		local c = api.engine.getComponent(world, api.type.ComponentType.GAME_TIME)
		return c and c.gameTime
	end)
	if ok and type(t) == "number" then return t end
	return nil
end

--- Runs `fn` once the game time is later than `after`. `quiet` writes no line about it.
function pending.add(after, label, fn, quiet)
	pending.items[#pending.items + 1] = { after = after, label = label, fn = fn }
	if quiet then return end
	log.info("counter held until the game runs: " .. tostring(label))
end

function pending.count() return #pending.items end

--- Runs every held write whose time has come. Never raises.
function pending.flush(now)
	if #pending.items == 0 then return end
	local t = (now or pending.gameTime)()
	if t == nil then return end
	local keep = {}
	local due = {}
	for _i, item in ipairs(pending.items) do
		if item.after == nil or t > item.after then due[#due + 1] = item else keep[#keep + 1] = item end
	end
	if #due == 0 then return end
	pending.items = keep
	for _i, item in ipairs(due) do
		local ok, err = pcall(item.fn)
		if not ok then log.info("held counter failed: " .. tostring(item.label) .. ": " .. tostring(err)) end
	end
end

return pending
