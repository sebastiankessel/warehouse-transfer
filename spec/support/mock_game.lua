--- A small stand-in for the parts of the TF3 engine and GUI that this mod uses, for the specs.
-- mock.reset() builds an empty world and installs the globals `api`, `_` and `ug_require`.
local mock = {}

local CT = { WAREHOUSE = 78, STOCK_LIST = 9, PLAYER_OWNED = 3, CONSTRUCTION = 13 }
local CARGO = { [1] = "grain", [10] = "fuel", [11] = "crude_oil", [12] = "coal", [20] = "tools", [21] = "machines" }

local CLASS = { grain = "BULK", coal = "BULK", fuel = "LIQUID", crude_oil = "LIQUID", tools = "GOODS", machines = "FLATBED" }

local function resName(id) return "::/cargos/" .. CARGO[id] .. "/" .. CARGO[id] .. ".cargo" end

function mock.reset()
	local world = { components = {}, names = {}, store = {}, money = 5000, sent = {}, refuse = nil, save = {} }
	mock.GAME["::/gui/main/react.lua"].k247ControlPanel = nil
	mock.world = world

	local function comp(e, ct)
		local c = world.components[e]
		return c and c[ct] or nil
	end

	api = { -- luacheck: ignore 121
		type = { ComponentType = CT, Vec4f = { new = function(a, b, c, d) return { a, b, c, d } end },
			JournalEntry = { Type = { OTHER = "OTHER" }, new = function() return { category = {} } end } },
		gui = { game = {
			getGuiSaveData = function(id)
				if world.saveBroken then error("no save data") end
				return world.save[id]
			end,
			setGuiSaveData = function(id, data) world.save[id] = data end,
		} },
		engine = {
			getComponent = comp,
			forEachEntityWithComponent = function(fn, ct)
				local ids = {}
				for e, c in pairs(world.components) do if c[ct] then ids[#ids + 1] = e end end
				table.sort(ids)
				for _, e in ipairs(ids) do fn(e) end
			end,
			system = { simEntityAtStockSystem = {
				getStockCount = function(sl, sid)
					local t = 0
					for _, n in pairs(world.store[sl][sid].n) do t = t + n end
					return t
				end,
				getStockCountForCargoType = function(sl, sid, cargo) return world.store[sl][sid].n[cargo] or 0 end,
			} },
			util = {
				-- like the game: a slot that is set to a good, or that holds one, reports only that good
				stock = { getStockCargoTypes = function(sl, sid)
					local s = world.store[sl][sid]
					if s.mixed then return s.holds end
					if s.fixed then return { s.fixed } end
					for cargo, n in pairs(s.n) do if n > 0 then return { cargo } end end
					return s.holds
				end },
				getEntityName = function(e) return world.names[e] end,
				getPlayer = function() return 7 end,
				finance = { getPlayersBalance = function() return world.money end },
			},
		},
		res = { cargoTypeRep = {
			find = function(name)
				for id in pairs(CARGO) do if resName(id) == name then return id end end
				return -1
			end,
			get = function(id)
				return { name = CARGO[id] and (CARGO[id]:gsub("^%l", string.upper)) or nil, cargoClasses = { "UNIVERSAL", CLASS[CARGO[id]] } }
			end,
			getAll = function()
				local all = {}
				for id in pairs(CARGO) do all[id] = resName(id) end
				return all
			end,
			getName = function(id) return resName(id) end,
		} },
		cmd = {
			debug = { makeStockSetCargoAmountCmd = function(sl, sid, amount, cargo)
				return { kind = "set", sl = sl, sid = sid, amount = amount, cargo = cargo }
			end },
			makeStockListSetStocksCargoTypeCmd = function(sl, sids, cargo)
				return { kind = "lock", sl = sl, sid = sids[1], cargo = cargo }
			end,
			makeJournalLogEntryCmd = function(entity, entries) return { kind = "log", entity = entity, entries = entries } end,
			makeJournalBookAssetCmd = function(player, entry) return { kind = "book", player = player, entry = entry } end,
			sendCommand = function(cmd, callback)
				world.sent[#world.sent + 1] = cmd
				if world.refuse and world.refuse(cmd) then callback(cmd, false) return end
				if cmd.kind == "log" then
					world.logs = world.logs or {}
					world.logs[#world.logs + 1] = cmd
					callback(cmd, true)
					return
				end
				if cmd.kind == "book" then
					world.money = world.money + cmd.entry.amount
					callback(cmd, true)
					return
				end
				local slot = world.store[cmd.sl][cmd.sid]
				local stock = world.components[cmd.sl][CT.STOCK_LIST].stocks[cmd.sid + 1]
				if cmd.kind == "lock" then
					stock.cargoType = cmd.cargo and resName(cmd.cargo) or -1 -- no good: the slot is not fixed any more
					slot.fixed = cmd.cargo
					slot.n = {}
				else
					-- like the game: a slot that is not fixed takes the last good of its list
					local cargo = slot.fixed or slot.holds[#slot.holds]
					slot.n = { [cargo] = cmd.amount }
				end
				callback(cmd, true)
			end,
		},
	}
	_ = function(s) return s end -- luacheck: ignore 121
	return world
end

--- Adds a warehouse. slots: { {fixed=, holds=, mixed=, capacity=, n = {cargo -> units}} }.
-- x, y: its place on the map (optional).
function mock.warehouse(entity, name, slots, owner, x, y)
	local world = mock.world
	local stocks, store = {}, {}
	for i, s in ipairs(slots) do
		local holds = s.holds or { s.fixed }
		stocks[i] = { cargoType = s.fixed and resName(s.fixed) or -1, mixedTypes = s.mixed == true,
			capacity = s.capacity or 1000, type = 2 }
		-- the slot's own rule: `class` like the vanilla modules, else the goods in `holds`; `noRule`: unreadable
		if not s.noRule then
			local included = {}
			if not s.class then for j, c in ipairs(holds) do included[j] = resName(c) end end
			stocks[i].cargoTypes = { cargoClassesIncluded = { s.class }, cargoTypesIncluded = included,
				cargoClassesExcluded = {}, cargoTypesExcluded = {} }
		end
		store[i - 1] = { fixed = s.fixed, holds = holds, mixed = s.mixed, n = s.n or {} }
	end
	world.components[entity] = {
		[CT.WAREHOUSE] = { construction = entity + 1, stockList = entity },
		[CT.STOCK_LIST] = { stocks = stocks },
		[CT.PLAYER_OWNED] = { player = owner or 7 },
	}
	if x then -- on the map: a column-major matrix, the position in 13 and 14 (seen in game)
		local transf = {}
		for i = 1, 16 do transf[i] = 0 end
		transf[13], transf[14] = x, y or 0
		world.components[entity + 1] = { [CT.CONSTRUCTION] = { transf = transf } }
	end
	world.names[entity] = name
	world.store[entity] = store
end

-- GUI stand-ins ---------------------------------------------------------------------------------------

local builtin = setmetatable({ type = {
	Orientation = { Horizontal = "h", Vertical = "v" },
	ScrollBarPolicy = { AlwaysOff = 0, AsNeededButAlwaysReserveSpace = 1 },
	ImageViewScaling = { AutoFit = 0 },
} }, { __index = function(_, kind)
	return function(props)
		props = props or {}
		-- the game's rule, seen in game: "ScrollArea does not accept a Layout as content"
		if kind == "Component" and props.layout ~= nil and (type(props.layout) ~= "table"
			or (props.layout.kind ~= "BoxLayout" and props.layout.kind ~= "TableLayout")) then
			error("Item of Component must be a layout", 2)
		end
		if kind == "ScrollArea" and type(props.content) == "table"
			and (props.content.kind == "BoxLayout" or props.content.kind == "TableLayout") then
			error("ScrollArea does not accept a Layout as content", 2)
		end
		-- the game takes a number in a layout's children as a node id and so shows some other node
		-- (seen in game: "The same node appears more than once in the graph", the node id was a width)
		if kind == "BoxLayout" or kind == "TableLayout" then
			for i, child in pairs(props.children or {}) do
				if type(child) ~= "table" then
					error("layout child " .. tostring(i) .. " is not a node (" .. type(child) .. " " .. tostring(child) .. ")", 2)
				end
			end
		end
		return { kind = kind, props = props }
	end
end })

local current -- the instance whose recipe is rendering

local react = {}
function react.RegisterRecipe(name, fn)
	return function(params) return { kind = "recipe", name = name, fn = fn, params = params or {} } end
end
function react.RegisterPluginRecipe(_ep, name, fn) return react.RegisterRecipe(name, fn) end
function react.RegisterWrapperRecipe(_name, _builtin, fn) return fn end
function react.useState(initial)
	current.index = current.index + 1
	local i = current.index
	if current.states[i] == nil then current.states[i] = { value = initial } end
	local cell = current.states[i]
	local drawn = cell.value -- as the game's own code expects: old() is the value of the last draw, also after a set
	return { old = function() return drawn end, set = function(_, v) cell.value = v end }
end
function react.useSelfRef()
	current.index = current.index + 1
	local inst = current
	return { get = function() return inst.selfNode end }
end
function react.useRef(initial)
	current.index = current.index + 1
	local i = current.index
	if current.states[i] == nil then current.states[i] = { value = initial } end
	local cell = current.states[i]
	return { get = function() return cell.value end, set = function(_, v) cell.value = v end }
end
function react.onStep(fn)
	current.index = current.index + 1
	current.step = fn
end
function react.onEvent(name, fn)
	current.index = current.index + 1
	current.events[name] = fn
end

mock.windows = { opened = nil }
mock.GAME = {
	["::/gui/main/react.lua"] = react,
	["::/gui/main/builtin.lua"] = builtin,
	["::/gui/main/styleutil.tl"] = { makeStyle = function(d) return d end },
	["::/gui/main/game_react_globals.tl"] = { getDefaultWindowApi = function()
		return {
			addSingletonWindow = function(w) mock.windows.opened = w end,
			removeAllWindows = function() mock.windows.opened = nil end,
		}
	end },
	["::/gui/entity_window/warehouse/warehouse_eow.script.tl"] = { WarehouseEowExtensionPoint = "::WarehouseEowExtensionPoint" },
	["::/gui/main/cargo_react_util.tl"] = {
		makeCargoIcon = function(cargo, class) return { kind = "ImageView", props = { cargo = cargo, meta = { class = class } } } end,
	},
	["::/gui/main/content_card.tl"] = {
		ContentCard = function(props) return { kind = "ContentCard", props = props } end,
		makeRecipeAndParam = function(recipe, param) return { recipe = recipe, param = param } end,
	},
	["::/gui/main/main_mod_button_area.tl"] = { MainModButtonAreaExtension = "::MainModButtonAreaExtension" },
}
-- stylesheets load with require, not ug_require
package.preload["::/gui/main/stylesheetutil.lua"] = function()
	return { makeAdder = function(result) return function(selector, style) result[#result + 1] = { selector, style } end end }
end
ug_require = function(path) -- luacheck: ignore 121
	local m = mock.GAME[path]
	if m == nil then error("no game module " .. path) end
	return m
end

--- A rendering instance of a recipe node: render() runs it with its own hook state.
function mock.instance(node)
	local inst = { node = node, states = {}, events = {} }
	function inst.render()
		local saved = current
		current = inst
		inst.index = 0
		local ok, tree = pcall(node.fn, node.params)
		current = saved
		if not ok then error(tree, 0) end
		-- the game's rule, seen in game: "Recipe child must be a layout"
		if type(tree) ~= "table" or (tree.kind ~= "BoxLayout" and tree.kind ~= "TableLayout") then
			error("Recipe child must be a layout (" .. tostring(node.name) .. " returned " .. tostring(type(tree) == "table" and tree.kind or tree) .. ")", 0)
		end
		inst.tree = tree
		return tree
	end
	return inst
end

local function children(node)
	local out = {}
	if type(node) ~= "table" then return out end
	local p = node.props or {}
	for _, c in ipairs(p.children or {}) do out[#out + 1] = c end
	if p.content then out[#out + 1] = p.content end
	if p.layout then out[#out + 1] = p.layout end
	if p.recipeAndParamPermanent then
		local rp = p.recipeAndParamPermanent
		out[#out + 1] = mock.instance(rp.recipe(rp.param)).render()
	end
	if p.child then out[#out + 1] = p.child end
	return out
end

--- All nodes of a tree, depth first.
function mock.nodes(tree, out)
	out = out or {}
	if type(tree) ~= "table" then return out end
	out[#out + 1] = tree
	for _, c in ipairs(children(tree)) do mock.nodes(c, out) end
	return out
end

--- The texts of a tree, joined by newlines.
function mock.texts(tree)
	local t = {}
	for _, n in ipairs(mock.nodes(tree)) do
		if n.kind == "TextView" then t[#t + 1] = n.props.text end
	end
	return table.concat(t, "\n")
end

--- The first Button whose texts contain `label`.
function mock.button(tree, label)
	for _, n in ipairs(mock.nodes(tree)) do
		if n.kind == "Button" and mock.texts(n):find(label, 1, true) then return n end
	end
	return nil
end

--- The first node of a kind.
function mock.find(tree, kind)
	for _, n in ipairs(mock.nodes(tree)) do if n.kind == kind then return n end end
	return nil
end

return mock
