--- Loaded before every spec file (tools/lua/run_specs.js): makes the mod's modules loadable outside
-- the game ("kesso247_warehouse_transfer::/x.lua" -> src/kesso247_warehouse_transfer/content/x.lua)
-- and keeps their log lines in LOG instead of printing them.
package.path = "spec/support/?.lua;" .. package.path

MOD_ID = "kesso247_warehouse_transfer"
local CONTENT = "src/" .. MOD_ID .. "/content"

local function searcher(name)
	local own = name:match("^" .. MOD_ID .. "::(/.*)$")
	if not own then return nil end
	local path = CONTENT .. own
	local ok, code = pcall(read_file, path)
	if not ok then return "\n\tno file '" .. path .. "'" end
	local chunk, err = load(code, "@" .. name)
	if not chunk then error(err) end
	return chunk, path
end
table.insert(package.searchers, 2, searcher)

LOG = {}
local real_print = print
print = function(...) -- luacheck: ignore 121
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	local line = table.concat(parts, " ")
	local prefix = "[" .. MOD_ID .. "]"
	if line:sub(1, #prefix) == prefix then
		LOG[#LOG + 1] = line
	else
		real_print(...)
	end
end
