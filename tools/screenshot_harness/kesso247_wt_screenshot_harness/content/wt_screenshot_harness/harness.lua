--- Builds, fills and removes the screenshot scene (scene.lua) with the game's own commands.
-- A depot carries MARK in its construction params, so it is still recognized after a reload. Only
-- constructions with that mark are ever refilled or removed.
local MOD = "kesso247_wt_screenshot_harness"
local scene = require(MOD .. "::/wt_screenshot_harness/scene.lua")

local harness = {}

local built = {} -- depot key -> { x, y } of the depots built since the game was loaded

local WAREHOUSE_CON = "::/warehouses/warehouse.con"
local MARK = "kesso247_wt_screenshot_harness"
local MAX_BUILD_TRIES = 6
local MAX_WAIT_STEPS = 300

local function log(...)
	local parts = { "[" .. MOD .. "]" }
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	print(table.concat(parts, " "))
end
harness.log = log

local function component(entity, name)
	local ok, c = pcall(api.engine.getComponent, entity, api.type.ComponentType[name])
	if ok then return c end
	return nil
end

local function toList(v)
	local out = {}
	if v == nil then return out end
	for i = 1, #v do out[i] = v[i] end
	return out
end

--- A plain Lua copy of a table or of a native Lua table.
local function plain(v)
	if type(v) == "userdata" then
		local ok, t = pcall(function() return v:asTable() end)
		if not ok or type(t) ~= "table" then return nil end
		v = t
	end
	if type(v) ~= "table" then return v end
	local out = {}
	for k, x in pairs(v) do out[k] = plain(x) end
	return out
end

--- Sends one command; done(ok, reason, data).
local function send(make, done)
	local okMake, cmd = pcall(make)
	if not okMake or cmd == nil then done(false, "command not made: " .. tostring(cmd)) return end
	local okSend, err = pcall(api.cmd.sendCommand, cmd, function(data, success)
		local ok, e = pcall(done, success == true, success ~= true and "refused by the game" or nil, data)
		if not ok then
			log("ERROR in a callback:", e)
			if harness.fail then harness.fail("Error, see stdout.txt") end
		end
	end)
	if not okSend then done(false, "command not sent: " .. tostring(err)) end
end

local function refusal(data)
	local msgs = {}
	pcall(function()
		local state = data.resultProposalData.errorState
		for _i, m in ipairs(state.messages) do msgs[#msgs + 1] = tostring(m) end
		if #msgs == 0 and state.critical then msgs[1] = "critical" end
	end)
	return #msgs > 0 and table.concat(msgs, ", ") or "no reason given"
end

-- Finding the depots -------------------------------------------------------------------------------

--- depot key -> { warehouse, construction, stockList } for the depots this harness built.
function harness.find()
	local found = {}
	for _i, e in ipairs(toList(api.engine.getEntitiesWithComponent(api.type.ComponentType.WAREHOUSE))) do
		local w = component(e, "WAREHOUSE")
		local con = w and component(w.construction, "CONSTRUCTION")
		if con then
			local params = plain(con.params_native) or plain(con.params)
			local key = type(params) == "table" and params[MARK] or nil
			if key == nil then
				-- the site was free before, so a warehouse exactly there is ours
				for k, at in pairs(built) do
					local t = con.transf
					if math.abs(t[13] - at[1]) < 1 and math.abs(t[14] - at[2]) < 1 then key = k end
				end
			end
			if key then
				local stockList = w.stockList
				if stockList == nil or stockList < 0 then stockList = e end
				found[key] = { warehouse = e, construction = w.construction, stockList = stockList }
			end
		end
	end
	return found
end

local function count(t) local n = 0 for _k in pairs(t) do n = n + 1 end return n end

-- Building -----------------------------------------------------------------------------------------

--- nil when the ground is free and flat enough, else why not; also the height to build at.
local function siteProblem(cx, cy)
	local terrain = api.engine.terrain
	local low, high, sum, n = math.huge, -math.huge, 0, 0
	for _i, p in ipairs(scene.samplePoints(cx, cy)) do
		local v = api.type.Vec2f.new(p[1], p[2])
		if not terrain.isValidCoordinate(v) then return "outside the map" end
		if terrain.isOnWater(v) then return "water" end
		local h = terrain.getHeightAt(v)
		low, high, sum, n = math.min(low, h), math.max(high, h), sum + h, n + 1
	end
	if high - low > scene.MAX_SLOPE then return "not flat" end
	local center = api.type.Vec2f.new(cx, cy)
	for _i, name in ipairs({ "CONSTRUCTION", "BASE_EDGE" }) do
		if #api.engine.util.octree.findEntitiesInCircle(center, scene.CLEAR_RADIUS, api.type.ComponentType[name]) > 0 then
			return "not free"
		end
	end
	return nil, sum / n
end

--- One entry of params.modules, in the form of ModuleUpdateFnParams.Module
-- (base/tealdef/scripts/construction/construction_util_serialized.d.tl:79-84).
local function moduleEntry(name)
	local id = api.res.moduleRep.find(name)
	if type(id) ~= "number" or id < 0 then error("module not found: " .. name, 0) end
	local desc = api.res.moduleRep.get(id)
	return {
		name = name,
		variant = 0,
		metadata = plain(desc.metadata) or {},
		updateScript = { fileName = desc.updateScript.fileName, params = plain(desc.updateScript.params) or {} },
	}
end

local function proposal(cx, cy, z, year)
	local V = api.type.Vec4f.new
	local add = {}
	for i, depot in ipairs(scene.depots) do
		local modules = {}
		for slotId, class in pairs(scene.modules(depot)) do
			modules[slotId] = moduleEntry(scene.moduleName(class, year))
		end
		local ce = api.type.SimpleProposal.ConstructionEntity.new()
		ce.fileName = WAREHOUSE_CON
		ce.name = depot.name
		ce.playerEntity = api.engine.util.getPlayer()
		ce.autoFillSlots = false
		-- drive_in_layout 2: the Drive-in Warehouses mod then leaves the vanilla building alone; the
		-- game itself ignores the value
		ce.params = { seed = i, year = year, modules = modules, drive_in_layout = 2, [MARK] = depot.key }
		ce.transf = api.type.Mat4f.new(V(1, 0, 0, 0), V(0, 1, 0, 0), V(0, 0, 1, 0),
			V(cx + depot.dx, cy + scene.ORIGIN_DY, z, 1))
		add[i] = ce
	end
	local p = api.type.SimpleProposal.new()
	p.constructionsToAdd = add
	return p
end

local function context()
	local c = api.type.Context.new()
	c.player = api.engine.util.getPlayer()
	return c
end

local function build(done)
	local cam = api.gui.camera.getCameraData()
	local year = api.engine.util.getYear()
	log(string.format("looking for a site near %.0f, %.0f (year %s)", cam.x, cam.y, tostring(year)))
	local sites = scene.candidates(cam.x, cam.y)
	local reasons, tries, i, last = {}, 0, 0, nil
	local function nextSite()
		while i < #sites do
			i = i + 1
			local x, y = sites[i][1], sites[i][2]
			local problem, z = siteProblem(x, y)
			if problem == nil then
				tries = tries + 1
				log(string.format("building at %.0f, %.0f, height %.1f (try %d)", x, y, z, tries))
				send(function()
					return api.cmd.makeWorldBuildProposalCmd(proposal(x, y, z, year), context(), false, true)
				end, function(ok, reason, data)
					if ok then
						log("built")
						for _i, depot in ipairs(scene.depots) do
							built[depot.key] = { x + depot.dx, y + scene.ORIGIN_DY }
						end
						done(true, nil, x, y)
						return
					end
					last = data and refusal(data) or reason
					log("could not build here:", last)
					-- no answer data: the command itself is wrong, another site won't help
					if data == nil or tries >= MAX_BUILD_TRIES then done(false, "Could not build: " .. tostring(last)) return end
					nextSite()
				end)
				return
			end
			reasons[problem] = (reasons[problem] or 0) + 1
		end
		local parts = {}
		for r, n in pairs(reasons) do parts[#parts + 1] = r .. " " .. n end
		table.sort(parts)
		log("no site found; rejected:", table.concat(parts, ", "))
		done(false, last and ("Could not build: " .. last) or "No free flat ground within 1.5 km. Move the camera.")
	end
	nextSite()
end

-- Filling ------------------------------------------------------------------------------------------

local function stocks(d) return toList(component(d.stockList, "STOCK_LIST").stocks) end

local function cargoId(short)
	local id = api.res.cargoTypeRep.find(scene.cargoName(short))
	return type(id) == "number" and id >= 0 and id or nil
end

local function accepted(d, stockId)
	return toList(api.engine.util.stock.getStockCargoTypes(d.stockList, stockId))
end

local function contains(list, x)
	for _i, v in ipairs(list) do if v == x then return true end end
	return false
end

local function isFixed(stock)
	local c = stock.cargoType
	return (type(c) == "number" and c >= 0) or (type(c) == "string" and c ~= "" and c ~= "-1")
end

local function total(d, stockId)
	return api.engine.system.simEntityAtStockSystem.getStockCount(d.stockList, stockId)
end

local function units(d, stockId, cargo)
	return api.engine.system.simEntityAtStockSystem.getStockCountForCargoType(d.stockList, stockId, cargo)
end

local function setAmount(d, stockId, amount, cargo, done)
	local tries = 0
	local function attempt()
		tries = tries + 1
		send(function() return api.cmd.debug.makeStockSetCargoAmountCmd(d.stockList, stockId, amount, cargo) end,
			function(ok, reason)
				local now = total(d, stockId)
				if ok and now == amount then done(true) return end
				-- the first read after a set can still show the old amount on top; the same set again reads right
				if ok and tries < 3 then attempt() return end
				done(false, string.format("%s, shows %s instead of %d", reason or "no effect", tostring(now), amount))
			end)
	end
	attempt()
end

--- Runs steps (functions taking next(ok, problem)) one after the other.
local function chain(steps, done)
	local i = 0
	local function nextStep(ok, problem)
		if not ok then done(false, problem) return end
		i = i + 1
		if steps[i] == nil then done(true) return end
		local okStep, err = pcall(steps[i], nextStep)
		if not okStep then done(false, tostring(err)) end
	end
	nextStep(true)
end

local function fillSteps(depot, d)
	local steps = {}
	for i, slot in ipairs(depot.slots) do
		local stockId = i - 1
		local label = depot.name .. " slot " .. i .. " (" .. slot.class .. ")"
		-- empty the slot and clear its good, for a scene that is set up again
		steps[#steps + 1] = function(nextStep)
			if total(d, stockId) == 0 then nextStep(true) return end
			setAmount(d, stockId, 0, nil, function(ok, why) nextStep(ok, ok or (label .. ": could not empty it: " .. why)) end)
		end
		steps[#steps + 1] = function(nextStep)
			if not isFixed(stocks(d)[i]) then nextStep(true) return end
			send(function() return api.cmd.makeStockListSetStocksCargoTypeCmd(d.stockList, { stockId }) end, function(ok, why)
				if ok and isFixed(stocks(d)[i]) then ok, why = false, "no effect" end
				nextStep(ok, ok or (label .. ": could not clear its good: " .. why))
			end)
		end
		if slot.fill then
			local cargo, name
			steps[#steps + 1] = function(nextStep)
				local list = accepted(d, stockId)
				for _i, short in ipairs(slot.goods) do
					local id = cargoId(short)
					if id and contains(list, id) then
						cargo, name = id, short
						break
					end
				end
				if cargo == nil then
					nextStep(false, label .. ": takes none of " .. table.concat(slot.goods, ", "))
					return
				end
				send(function() return api.cmd.makeStockListSetStocksCargoTypeCmd(d.stockList, { stockId }, cargo) end, function(ok, why)
					if ok and not isFixed(stocks(d)[i]) then ok, why = false, "no effect" end
					nextStep(ok, ok or (label .. ": could not set it to " .. name .. ": " .. why))
				end)
			end
			steps[#steps + 1] = function(nextStep)
				local amount = scene.amount(slot, stocks(d)[i].capacity)
				setAmount(d, stockId, amount, cargo, function(ok, why)
					if ok and units(d, stockId, cargo) ~= amount then ok, why = false, "it holds another good" end
					if ok then
						log(string.format("%s: %d of %d %s", label, amount, stocks(d)[i].capacity, name))
					end
					nextStep(ok, ok or (label .. ": could not fill it with " .. name .. ": " .. why))
				end)
			end
		else
			steps[#steps + 1] = function(nextStep) log(label .. ": empty") nextStep(true) end
		end
	end
	return steps
end

--- Logs what the game says about each slot after filling.
local function report(depot, d)
	local function names(list)
		local out = {}
		for _i, v in ipairs(toList(list)) do
			local name = type(v) == "number" and api.res.cargoTypeRep.getName(v) or v
			out[#out + 1] = tostring(name):match("([^/]+)%.cargo$") or tostring(name)
		end
		return #out > 0 and table.concat(out, ",") or "-"
	end
	for i, s in ipairs(stocks(d)) do
		local rule = s.cargoTypes
		log(string.format("%s slot %d reads: set to %s, holds %s of %s, mixed %s, takes %s, rule classes %s, goods %s",
			depot.name, i, tostring(s.cargoType), tostring(total(d, i - 1)), tostring(s.capacity), tostring(s.mixedTypes),
			names(accepted(d, i - 1)), rule and names(rule.cargoClassesIncluded) or "?", rule and names(rule.cargoTypesIncluded) or "?"))
	end
end

local function fill(found, done)
	local steps = {}
	for _i, depot in ipairs(scene.depots) do
		local d = found[depot.key]
		steps[#steps + 1] = function(nextStep)
			local list = stocks(d)
			if #list ~= #depot.slots then
				nextStep(false, string.format("%s has %d slots instead of %d", depot.name, #list, #depot.slots))
				return
			end
			for i, s in ipairs(list) do
				if s.mixedTypes == true then nextStep(false, depot.name .. " slot " .. i .. " is a mixed slot") return end
			end
			if api.engine.util.getEntityName(d.warehouse) == depot.name then nextStep(true) return end
			send(function() return api.cmd.makeEntitySetNameCmd(d.warehouse, depot.name) end, function(ok, why)
				if not ok then log("could not name", depot.name, why) end
				nextStep(true) -- a wrong name is no reason to stop
			end)
		end
		for _j, s in ipairs(fillSteps(depot, d)) do steps[#steps + 1] = s end
	end
	chain(steps, function(ok, problem)
		for _i, depot in ipairs(scene.depots) do
			local okLog, err = pcall(report, depot, found[depot.key])
			if not okLog then log("could not read the slots of", depot.name, err) end
		end
		done(ok, problem)
	end)
end

-- The two buttons ----------------------------------------------------------------------------------

local busy = false
local waiting = nil -- { steps, fn }: looks for the new depots once per GUI step

local function finish(report, text)
	busy, waiting, harness.fail = false, nil, nil
	log(text)
	report(text)
end

local function start(report, fn)
	if busy then return end
	busy = true
	harness.fail = function(text) finish(report, text) end
	local ok, err = pcall(fn)
	if not ok then finish(report, "Error: " .. tostring(err)) end
end

local function fillAndReport(found, report)
	fill(found, function(ok, problem)
		finish(report, ok and "Scene ready: North Depot and South Depot." or ("Not filled: " .. tostring(problem)))
	end)
end

--- Builds the two depots and fills them. When they already stand, sets their stock back.
function harness.setUp(report)
	start(report, function()
		local found = harness.find()
		local n = count(found)
		if n == #scene.depots then
			log("the depots already stand; setting their stock back")
			fillAndReport(found, report)
			return
		elseif n > 0 then
			finish(report, "Only one depot is left. Remove the scene first.")
			return
		end
		report("Building...")
		build(function(ok, problem, x, y)
			if not ok then finish(report, problem) return end
			pcall(function() api.gui.camera.setManualCamera(api.type.Vec2f.new(x, y), 350) end)
			waiting = { steps = 0, fn = function()
				local new = harness.find()
				if count(new) == #scene.depots then
					waiting = nil
					fillAndReport(new, report)
				elseif waiting.steps >= MAX_WAIT_STEPS then
					finish(report, "Built, but the depots were not found afterwards.")
				end
			end }
		end)
	end)
end

--- Bulldozes the depots this harness built, and nothing else.
function harness.remove(report)
	start(report, function()
		local ids = {}
		for key, d in pairs(harness.find()) do
			ids[#ids + 1] = d.construction
			log("removing " .. key .. " depot, construction", d.construction)
		end
		if #ids == 0 then finish(report, "No screenshot scene to remove.") return end
		send(function()
			local p = api.type.SimpleProposal.new()
			p.constructionsToRemove = ids
			return api.cmd.makeWorldBuildProposalCmd(p, context(), false, true)
		end, function(ok, reason, data)
			if ok then built = {} end
			finish(report, ok and "Scene removed." or ("Could not remove it: " .. (data and refusal(data) or reason)))
		end)
	end)
end

--- Called on every GUI step.
function harness.step()
	if waiting == nil then return end
	waiting.steps = waiting.steps + 1
	local ok, err = pcall(waiting.fn)
	if not ok and harness.fail then harness.fail("Error: " .. tostring(err)) end
end

return harness
