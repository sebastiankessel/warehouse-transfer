--- Log lines for stdout.txt, each starting with the mod id so players can grep for it.
local log = {}

log.PREFIX = "[kesso247_warehouse_transfer]"

local seen = {}

local function line(...)
	local parts = { log.PREFIX }
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	return table.concat(parts, " ")
end

function log.info(...) print(line(...)) end

--- Writes a line only the first time this exact text comes up.
function log.once(...)
	local text = line(...)
	if seen[text] then return end
	seen[text] = true
	print(text)
end

return log
