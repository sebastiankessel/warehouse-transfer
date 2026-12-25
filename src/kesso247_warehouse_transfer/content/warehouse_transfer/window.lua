--- The Warehouse Transfer window (layout A: goods on the left, destination on the right), its
-- confirm and result views, the "Transfer stock" card in the warehouse window and the fallback
-- button in the mod button area.
--
-- Plugins (docs/plan.md section 3):
--   card.res.lua    react-plugin ::WarehouseEowExtensionPoint  -> window.script.lua (Card)
--   button.res.lua  react-plugin ::MainModButtonAreaExtension  -> button.script.lua (ModButton)
--
-- GUI rules (from Seb's other mods): every hook first and in the same order on each render, then
-- pcall the rest and render a short error on failure, so an error never drops the game UI.
local MOD = "kesso247_warehouse_transfer"
local req = ug_require or require

local react = req("::/gui/main/react.lua")
local builtin = req("::/gui/main/builtin.lua")
local styleutil = req("::/gui/main/styleutil.tl")
local gameGlobals = req("::/gui/main/game_react_globals.tl")

local function optional(path)
	local ok, m = pcall(req, path)
	if ok and type(m) == "table" then return m end
	return nil
end
local warehouseEow = optional("::/gui/entity_window/warehouse/warehouse_eow.script.tl")

local log = require(MOD .. "::/warehouse_transfer/log.lua")
local pending = require(MOD .. "::/warehouse_transfer/pending.lua")
local model = require(MOD .. "::/warehouse_transfer/model.lua")
local planner = require(MOD .. "::/warehouse_transfer/planner.lua")
local executor = require(MOD .. "::/warehouse_transfer/executor.lua")
local settings = require(MOD .. "::/warehouse_transfer/settings.lua")
local panelPage = require(MOD .. "::/warehouse_transfer/panel_page.lua")
local client = require(MOD .. "::/warehouse_transfer/k247_client.lua")
local undo = require(MOD .. "::/warehouse_transfer/undo.lua")

local WINDOW_ID = "kesso247-warehouse-transfer-window"
local LEFT_W, RIGHT_W = 560, 320
-- The window is as tall as its content, up to this part of the screen; then its lists scroll.
local MAX_PART, MAX_TOP = 0.78, 0.12
local DEFAULT_SCREEN_H = 900 -- until the window has measured itself
local WIN_W = LEFT_W + RIGHT_W + 56 -- the content, padding and the gap between the columns
local WRAP = 62 -- columns per line in the left column (TextViews do not wrap)

local AMBER = { 0.94, 0.72, 0.25, 1 }
local GREEN = { 0.44, 0.83, 0.60, 1 }
local RED = { 1.0, 0.54, 0.48, 1 }
local MUTED = { 0.66, 0.69, 0.72, 1 }
local WHITE = { 0.91, 0.92, 0.93, 1 }

-- texts ---------------------------------------------------------------------------------------------

local function tr(key, vars)
	local s = key
	if type(_) == "function" then
		local ok, t = pcall(_, key)
		if ok and type(t) == "string" then s = t end
	end
	if vars then
		s = s:gsub("{(%w+)}", function(k)
			local v = vars[k]
			if v == nil then return "{" .. k .. "}" end
			return tostring(v)
		end)
	end
	return s
end

local function fmt(n)
	if n == nil then return "?" end
	local s = tostring(math.floor(n))
	local sign, digits = s:match("^(-?)(%d+)$")
	if not digits then return s end
	digits = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return sign .. digits
end

-- Line breaking for every language. A character is one column wide, a Chinese, Japanese or Korean one
-- two. Chinese and Japanese have no spaces, so a line may also break next to one of their characters,
-- but not before closing punctuation or after an opening bracket. (By lead byte of the UTF-8
-- character: E3-E9 and EF are Chinese, Japanese and their punctuation, EA-ED Korean.)
local NO_LINE_START = {}
for c in ("。 、 ， ． ！ ？ ： ； ） 」 』 】 ー ） . , ! ? : ; ) %"):gmatch("%S+") do NO_LINE_START[c] = true end
local NO_LINE_END = { ["（"] = true, ["「"] = true, ["『"] = true, ["【"] = true, ["("] = true }

--- The pieces of a word that a line break may separate: { { text, columns }, ... }.
local function pieces(word)
	local list, last = {}, nil
	local lastBreaks = false
	for c in word:gmatch("[^\128-\191][\128-\191]*") do
		local lead = c:byte()
		local breaks = (lead >= 0xE3 and lead <= 0xE9) or lead == 0xEF
		local columns = (breaks or (lead >= 0xEA and lead <= 0xED)) and 2 or 1
		if #list > 0 and not ((breaks or lastBreaks) and not NO_LINE_START[c] and not NO_LINE_END[last]) then
			local piece = list[#list]
			piece[1], piece[2] = piece[1] .. c, piece[2] + columns
		else
			list[#list + 1] = { c, columns }
		end
		last, lastBreaks = c, breaks
	end
	return list
end

local function wrap(value, width)
	local lines, line, used = {}, "", 0
	for word in tostring(value):gmatch("%S+") do
		for i, piece in ipairs(pieces(word)) do
			local space = (i == 1 and line ~= "") and " " or ""
			if line == "" or used + #space + piece[2] <= width then
				line, used = line .. space .. piece[1], used + #space + piece[2]
			else
				lines[#lines + 1] = line
				line, used = piece[1], piece[2]
			end
		end
	end
	if line ~= "" then lines[#lines + 1] = line end
	return table.concat(lines, "\n")
end

local REASONS = {
	same = "Choose a different warehouse.",
	not_in_source = "The source holds none of it now.",
	mixed_only = "{dest} takes {good} only in shared slots. The mod can't fill those.",
	no_storage = "{dest} has no storage for {good}.",
	occupied = "Every slot for {good} in {dest} holds another good.",
	full = "No free space for {good}.",
}

local PROBLEMS = {
	refused = "The game refused the stock command.",
	no_effect = "The game accepted the stock command, but the slot did not show the new amount.",
	lock_refused = "The game refused to set the slot to this good.",
	lock_no_effect = "The slot could not be set to this good.",
	slot_not_empty = "The slot is no longer empty.",
	slot_changed = "The slot to replace holds other goods than at the review.",
	space_changed = "The destination filled up in the meantime.",
	source_changed = "The source has less of this good now.",
	read_failed = "The mod could not read the slot.",
}

local function problemText(problem)
	if problem == nil then return "" end
	local base = problem:match("^([%w_]+)")
	if PROBLEMS[problem] then return tr(PROBLEMS[problem]) end
	local before, target, after = problem:match("^no_effect:([^:]*):([^:]*):([^:]*)$")
	if before then
		return tr("The game accepted the stock command, but the slot shows {after} instead of {target} (it held {before}).",
			{ before = before, target = target, after = after })
	end
	if base == "make_failed" or base == "send_failed" or base == "error" then
		return tr("The stock command failed: {err}", { err = problem:gsub("^[%w_]+:", "") })
	end
	if base and base:match("^lock_") then return tr(PROBLEMS.lock_refused) end
	return tostring(problem)
end

local COMMAND_PROBLEMS = {
	no_api = "This game gives mods no command access here.",
	no_debug = "This game doesn't give mods the stock command (api.cmd.debug is missing). Debug mode may be off.",
	no_set_command = "This game has no stock command (makeStockSetCargoAmountCmd is missing).",
}

-- building blocks -----------------------------------------------------------------------------------
-- What the game does with sizes (from Seb's other mods and UI Overhaul's notes): a BoxLayout ignores a
-- size, a Component with a styleSheet keeps it, a TextView with a size makes a fixed gap, and layouts
-- never shrink below their content. Buttons get the game's own look from the classes "primary" and
-- "secondary"; an inline styleSheet without a class leaves a Button looking like plain text.

local PANEL = { 0.13, 0.15, 0.17, 1 }
local BAR_EMPTY = { 0.28, 0.30, 0.33, 1 }

local function style(def)
	local padding = def.padding
	def.padding = nil
	local result = styleutil.makeStyle(def)
	if padding then result.padding = api.type.Vec4f.new(padding[1], padding[2], padding[3], padding[4]) end
	return result
end

--- A TextView. Always passes a styleSheet (a node keeps an old inline one otherwise).
local function text(value, color, tooltip)
	return builtin.TextView{
		text = value,
		meta = { class = "font-scale-body", styleSheet = style{ color = color or WHITE }, tooltip = tooltip },
	}
end

local function layout(orientation, children)
	return builtin.BoxLayout{ orientation = orientation, children = children }
end
local function hbox(children) return layout(builtin.type.Orientation.Horizontal, children) end
local function vbox(children) return layout(builtin.type.Orientation.Vertical, children) end

--- A Component around a layout: the only way to give a block a size, a padding or a background.
-- def: size {w, h} (fixed; -1 = free), padding {top, right, bottom, left}, backgroundColor, middle.
-- A block keeps its natural height, at the top of its place, or in the middle with `middle`. (In the
-- game's gravity -1 fills the place, 0 is the start, 0.5 the middle; filling blocks shared the spare
-- height of the window and stretched the goods rows, revision 24.)
local function block(def, child)
	local s = { gravity = { -1, def.middle and 0.5 or 0 } }
	if def.size then s.size = def.size; s.maxSize = def.size end
	if def.minSize then s.minSize = def.minSize end
	if def.backgroundColor then s.backgroundColor = def.backgroundColor end
	if def.padding then s.padding = def.padding end
	return builtin.Component{ meta = { styleSheet = style(s) }, layout = hbox({ child }) }
end

--- A fixed gap (an empty TextView with a size, as Line Roles does it).
local function gap(w, h)
	return builtin.TextView{ text = "", meta = { styleSheet = style{ size = { w, h }, maxSize = { w, h } } } }
end

--- Takes all the spare height of a column (the game's own class, as in its map editor). The game makes
-- the two columns equally tall; without this the shorter one spreads the difference between its items.
local function verticalSpacer()
	return builtin.Component{ meta = { class = "vertical-spacer" } }
end

--- A game button. opts: primary, enabled, tooltip, width, middle (with width: in the middle of its row).
local function button(label, onClick, opts)
	opts = opts or {}
	local meta = { class = opts.primary and "primary" or "secondary", enabled = opts.enabled ~= false, tooltip = opts.tooltip }
	if opts.width then
		meta.styleSheet = style{ size = { opts.width, -1 }, maxSize = { opts.width, -1 },
			gravity = { 0, opts.middle and 0.5 or 0 } }
	end
	local node = builtin.Button{
		meta = meta,
		content = builtin.TextView{ meta = { class = "font-scale-body" }, text = label },
		onClick = function()
			local ok, err = pcall(onClick)
			if not ok then log.info("button '" .. tostring(label) .. "' failed: " .. tostring(err)) end
		end,
	}
	-- one value only: a second value (the width) slipped into layouts as an extra child when a
	-- button was the last item of a table, and the game read that number as a node id (revision 6)
	return node
end

--- A button for bar(): { node, width }.
local function barButton(label, onClick, opts)
	return { button(label, onClick, opts), (opts and opts.width) or 120 }
end

-- Rough heights, only to decide whether a list needs a scroll bar (the game lays out the rest).
local LINE_H, BUTTON_H = 24, 40

--- `content` in a scroll area of `maxH` when its rough height `est` is more than that, else as it is.
local scroll
local function fit(content, w, est, maxH)
	if est > maxH then return scroll(content, w, maxH) end
	return block({ size = { w, -1 } }, content)
end

function scroll(content, w, h)
	return builtin.ScrollArea{
		meta = { styleSheet = style{ size = { w, h }, maxSize = { w, h } } },
		horizontalPolicy = builtin.type.ScrollBarPolicy.AlwaysOff,
		verticalPolicy = builtin.type.ScrollBarPolicy.AsNeededButAlwaysReserveSpace,
		-- a ScrollArea takes a Component, not a layout ("ScrollArea does not accept a Layout as content"),
		-- and a Component takes a layout, not a Component ("Item of Component must be a layout")
		content = builtin.Component{ layout = vbox({ content }) },
	}
end

local function heading(value) return text(value, AMBER) end

local BUTTON_GAP = 8
local BUTTON_SLACK = 12 -- the game's button frame is a little wider than its size

--- A bar of width `width`: `left` in `leftWidth`, then buttons pressed to the right edge.
-- `buttons` = { {node, width}, ... } (barButton() makes them).
local function bar(width, left, leftWidth, buttons)
	local used = leftWidth
	for i, b in ipairs(buttons) do used = used + b[2] + BUTTON_SLACK + (i > 1 and BUTTON_GAP or 0) end
	local children = { block({ size = { leftWidth, -1 } }, left), gap(math.max(0, width - used), 1) }
	for i, b in ipairs(buttons) do
		if i > 1 then children[#children + 1] = gap(BUTTON_GAP, 1) end
		children[#children + 1] = b[1]
	end
	return hbox(children)
end

--- The game's icon for a good, in a fixed square, or an empty square.
local ICON = 26
local function cargoIcon(cargo)
	local ok, node = pcall(function()
		local cargoUtil = optional("::/gui/main/cargo_react_util.tl")
		if cargoUtil == nil or cargoUtil.makeCargoIcon == nil then return nil end
		return cargoUtil.makeCargoIcon(cargo, "kesso247-wt-icon", nil, true)
	end)
	if ok and node then return block({ size = { ICON, ICON } }, node) end
	return gap(ICON, ICON)
end

--- An icon and a text on one line.
local function withIcon(cargo, child)
	return hbox({ cargoIcon(cargo), gap(8, 1), child })
end

-- the window ----------------------------------------------------------------------------------------

local WAREHOUSE_ROW_H = 62 -- a button of the warehouse list and the gap under it

-- placement: the window opens with its top left corner at (x, y), as parts of the screen. The first
-- time it opens, the content measures itself and the window opens again, centred (UI Overhaul does
-- the same for its popovers). The measured place is kept for the rest of the game session.
local session = { source = nil, nonce = 0, open = false, place = nil, measured = false, screenH = nil }

--- The height the columns (or the review text) can have: the window's limit without its padding, the
-- gap over the footer and the footer.
local function bodyHeight()
	return math.floor((session.screenH or DEFAULT_SCREEN_H) * MAX_PART) - 84
end

local TransferWindow

local function closeWindow()
	if not session.open then return end -- removing the window calls onClose again
	session.open = false
	local windows = gameGlobals.getDefaultWindowApi()
	if windows then pcall(windows.removeAllWindows, TransferWindow) end
end

--- Opens the window for a source warehouse (nil: the player picks the source first).
local function openWindow(source)
	local windows = gameGlobals.getDefaultWindowApi()
	if not windows then
		log.info("no window api: can't open the window")
		return
	end
	if session.open then
		session.open = false
		pcall(windows.removeAllWindows, TransferWindow)
	end
	session.source = source
	session.nonce = session.nonce + 1
	windows.addSingletonWindow(TransferWindow, {})
	session.open = true
	log.info("window opened, source " .. tostring(source))
end

--- Called by the content a few steps after it is laid out, with its corners in parts of the screen.
local function measured(left, top, right, bottom)
	if session.measured then return end
	session.measured = true
	local w, h = right - left, bottom - top
	if w <= 0 or h <= 0 then return end
	local x = math.max(0.01, math.min(0.99 - w, (1 - w) / 2))
	-- the window grows with its content after this, so it starts high enough for its tallest form
	local y = math.max(0.01, math.min(0.95 - h, (1 - h) / 2, MAX_TOP))
	-- the screen's height in the units of our sizes: WIN_W is `w` of its width
	local ratio = 9 / 16
	pcall(function()
		local size = api.gui.camera.getSize()
		if size.x > 0 and size.y > 0 then ratio = size.y / size.x end
	end)
	session.screenH = WIN_W / w * ratio
	session.place = { x = x, y = y }
	log.info(string.format("window measured %.3f x %.3f, placed at %.3f, %.3f, screen height %.0f", w, h, x, y, session.screenH))
	if math.abs(x - left) > 0.01 or math.abs(y - top) > 0.01 then
		openWindow(session.source)
	end
end

local function parseAmount(value, max)
	local digits = tostring(value or ""):gsub("[^%d]", "")
	local n = tonumber(digits) or 0
	if n > max then n = max end
	return n
end

--- The amount to move of each good: what the player typed, else all of it.
local function amountOf(g, amounts)
	local n = amounts[g.cargo]
	if n == nil then return g.amount end
	return math.min(n, g.amount)
end

local function requestsOf(goods, amounts, overwrite)
	local list = {}
	for _i, g in ipairs(goods) do
		local n = amountOf(g, amounts)
		if n > 0 then list[#list + 1] = { cargo = g.cargo, amount = n, overwrite = (overwrite or {})[g.cargo] } end
	end
	return list
end

local function sortByName(list, nameOf)
	table.sort(list, function(a, b)
		local na, nb = nameOf(a):lower(), nameOf(b):lower()
		if na == nb then return tostring(a) < tostring(b) end
		return na < nb
	end)
	return list
end

--- The status under a good row, with the buttons that fix it.
-- actions.fit(n): set the amount to n. actions.overwrite(on): use (or stop using) the slots that
-- hold another good.
local function goodStatus(g, destName, actions)
	local name = model.cargoName(g.cargo)
	local lines, buttons = {}, {}
	if g.status == "ok" then
		lines[#lines + 1] = text(tr("Fits."), GREEN)
	elseif g.status == "partial" then
		lines[#lines + 1] = text(tr("Only {free} of {asked} fit: not enough space.", { free = fmt(g.moved), asked = fmt(g.requested) }), AMBER)
		buttons[#buttons + 1] = button(tr("Move only {n}", { n = fmt(g.moved) }), function() actions.fit(g.moved) end, { width = 170 })
	else
		lines[#lines + 1] = text(wrap(tr(REASONS[g.reason] or "Does not fit.", { dest = destName, good = name }), WRAP), RED)
	end
	if #buttons > 0 then
		lines[#lines + 1] = gap(1, 4)
		lines[#lines + 1] = hbox(buttons)
		buttons = {}
	end
	-- slots set to another good: one line and one button each, so the player picks the slots
	for _i, w in ipairs(g.wipes or {}) do
		local what = w.amount > 0
			and tr("Slot {slot} of {dest} is set to {good} and holds {n}. All {n} {good} will be deleted, and the slot will take {cargo}.",
				{ slot = w.stockId + 1, dest = destName, good = model.cargoName(w.cargo), n = fmt(w.amount), cargo = name })
			or tr("Slot {slot} of {dest} is set to {good} and is empty. It will be changed to take {cargo}.",
				{ slot = w.stockId + 1, dest = destName, good = model.cargoName(w.cargo), cargo = name })
		lines[#lines + 1] = gap(1, 6)
		lines[#lines + 1] = text(wrap(what, WRAP), RED)
		lines[#lines + 1] = gap(1, 4)
		lines[#lines + 1] = button(tr("Keep slot {slot} as it is", { slot = w.stockId + 1 }),
			function() actions.overwrite(w.stockId, false) end, { width = 240 })
	end
	for _i, o in ipairs(g.overwritable or {}) do
		local what = o.amount > 0
			and tr("Slot {slot} could take {n} {cargo}, but it is set to {good} and holds {amount} {good}. Using it deletes all of that {good}.",
				{ slot = o.stockId + 1, n = fmt(o.room), cargo = name, good = model.cargoName(o.cargo), amount = fmt(o.amount) })
			or tr("Slot {slot} could take {n} {cargo}, but it is set to {good} (empty). Using it changes the slot to {cargo}.",
				{ slot = o.stockId + 1, n = fmt(o.room), cargo = name, good = model.cargoName(o.cargo) })
		lines[#lines + 1] = gap(1, 6)
		lines[#lines + 1] = text(wrap(what, WRAP), AMBER)
		lines[#lines + 1] = gap(1, 4)
		lines[#lines + 1] = button(tr("Use slot {slot}", { slot = o.stockId + 1 }),
			function() actions.overwrite(o.stockId, true) end, { width = 240 })
	end
	if #buttons > 0 then
		lines[#lines + 1] = gap(1, 4)
		lines[#lines + 1] = hbox(buttons)
	end
	return vbox(lines)
end

--- The list of warehouses as buttons (to choose the source or the destination).
local function warehouseList(entities, onPick, describe, width)
	local rows = {}
	for _i, e in ipairs(entities) do
		local m = model.warehouse(e)
		if m then
			if #rows > 0 then rows[#rows + 1] = gap(1, 6) end
			rows[#rows + 1] = builtin.Button{
				meta = { class = "secondary", styleSheet = style{ size = { width, 56 }, maxSize = { width, 56 } } },
				content = vbox({ text(m.name, WHITE), text(describe(m), MUTED) }),
				onClick = function()
					local ok, err = pcall(onPick, e)
					if not ok then log.info("pick failed: " .. tostring(err)) end
				end,
			}
		end
	end
	if #rows == 0 then rows[1] = text(tr("No other warehouses found."), MUTED) end
	return vbox(rows)
end

local function matches(entity, needle)
	if needle == "" then return true end
	local name = model.entityName(entity) or ""
	return name:lower():find(needle, 1, true) ~= nil
end

--- The rough height of a good's row in the edit view.
local function rowHeight(g)
	local h = 16 + 40 + 4 + LINE_H + 6
	if g == nil then return h end
	if g.status == "partial" then h = h + BUTTON_H + 4 end
	return h + (#(g.wipes or {}) + #(g.overwritable or {})) * (2 * LINE_H + BUTTON_H + 10)
end

local CLASS_ICONS = { BULK = "bulk", GOODS = "goods", LIQUID = "liquid", FLATBED = "flatbed" }

--- The slots of the chosen destination: class, good, amount and a bar for how full each one is.
local SLOT_ROW_H = 40
-- `changes` (planner.planSlots): slots that change with the transfer, shown in amber.
local function slotSummary(m, width, changes)
	local rows = {}
	local changing = {}
	for _i, c in ipairs(changes) do changing[c.stockId] = true end
	for _i, slot in ipairs(m.slots) do
		local good, n = slot.fixed, slot.count
		for cargo, units in pairs(slot.counts) do
			if good == nil and units > 0 then good = cargo end
		end
		local name
		if slot.mixed then name = tr("Shared slot")
		elseif good == nil then name = tr("Empty")
		else name = model.cargoName(good) end
		local icon = gap(ICON, ICON)
		if good and not slot.mixed then
			icon = cargoIcon(good)
		elseif CLASS_ICONS[slot.class] then
			icon = block({ size = { ICON, ICON } }, builtin.ImageView{
				path = "::/warehouses/icons/wh_" .. CLASS_ICONS[slot.class] .. ".tga",
				scaling = builtin.type.ImageViewScaling.AutoFit,
				meta = { styleSheet = style{ size = { ICON, ICON }, maxSize = { ICON, ICON } } },
			})
		end
		local barW = width - ICON - 8
		local filled = 0
		if slot.capacity > 0 then filled = math.floor(barW * math.min(1, n / slot.capacity) + 0.5) end
		local parts = {}
		if filled > 0 then parts[#parts + 1] = block({ size = { filled, 4 }, backgroundColor = GREEN }, gap(filled, 4)) end
		if filled < barW then parts[#parts + 1] = block({ size = { barW - filled, 4 }, backgroundColor = BAR_EMPTY }, gap(barW - filled, 4)) end
		if #rows > 0 then rows[#rows + 1] = gap(1, 6) end
		rows[#rows + 1] = hbox({ icon, gap(8, 1), vbox({
			hbox({
				block({ size = { barW - 110, -1 } }, text((slot.stockId + 1) .. ". " .. name, changing[slot.stockId] and AMBER or good and WHITE or MUTED)),
				block({ size = { 110, -1 } }, text(tr("{n} of {max}", { n = fmt(n), max = fmt(slot.capacity) }), MUTED)),
			}),
			hbox(parts),
		}) })
	end
	return vbox(rows), #m.slots * SLOT_ROW_H
end

--- The frame every view of the window uses: always the same width, as tall as its content.
local function frame(children)
	return block({ size = { WIN_W, -1 }, padding = { 12, 16, 12, 16 } }, vbox(children))
end

local TransferContent = react.RegisterRecipe("Kesso247WarehouseTransferContent", function()
	-- hooks: always all of them, always in this order
	local view = react.useState("edit") -- edit | confirm | empty | undo | find | settings | working | result
	local source = react.useState(session.source)
	local dest = react.useState(nil)
	local amounts = react.useState({}) -- cargo -> amount the player chose; missing = all of it
	local overwrite = react.useState(nil) -- { dest = entity, cargos = { cargo -> true } }: slots to replace
	local search = react.useState("")
	local picking = react.useState(nil) -- nil | "source" | "dest"
	local note = react.useState(nil) -- { text, color }
	local confirmed = react.useState(nil) -- { plan, requests }
	local outcome = react.useState(nil) -- executor summary
	local progress = react.useState(0)
	local selfRef = react.useSelfRef and react.useSelfRef() or nil
	local steps = react.useRef and react.useRef(0) or nil
	local copyTo = react.useState(nil) -- the destination that gets the source's slot setup with the transfer
	local skipped = react.useState({}) -- warehouse entity -> true: not used to empty the source
	local sized = react.useRef and react.useRef(nil) or nil -- { view, steps }: the view measured for the log
	local finding = react.useState({}) -- { cargo, here }: the good chosen in Find a Good, and the source
	-- the transfer had when it opened (its picks are source and dest)
	local redraw = react.useState(0)
	-- what this draw shows of the settings and the money: { revision, cost, afford }
	local shown = react.useRef and react.useRef(nil) or nil

	if react.onStep and selfRef and steps then
		react.onStep(function()
			pending.flush()
			pcall(function()
				-- a cost changed in K247 Control Panel, or the money for this transfer came in or went out
				local s = shown:get()
				if s == nil then return end
				local money = s.cost > 0 and model.balance() or nil
				if s.revision ~= settings.revision() or s.afford ~= (money == nil or money >= s.cost) then
					shown:set(nil) -- once per draw
					redraw:set(redraw:old() + 1)
				end
			end)
			pcall(function()
				-- the height of each view once it is laid out, to tell apart empty space inside the content
				-- and a window that stays taller than its content
				local at = sized:get()
				if at == nil or at.view ~= view:old() then
					at = { view = view:old(), steps = 0 }
					sized:set(at)
				end
				at.steps = at.steps + 1
				local node = at.steps == 4 and selfRef:get() or nil
				if node == nil then return end
				local tl, br = node:getPosition(0, 0), node:getPosition(1, 1)
				log.info(string.format("view %s: %.3f x %.3f of the screen", at.view, br.x - tl.x, br.y - tl.y))
			end)
			local step = steps:get() or 0
			if step > 2 then return end
			steps:set(step + 1)
			if step ~= 2 or session.measured then return end
			local ok, err = pcall(function()
				local node = selfRef:get()
				if node == nil then return end
				local tl, br = node:getPosition(0, 0), node:getPosition(1, 1)
				measured(tl.x, tl.y, br.x, br.y)
			end)
			if not ok then
				session.measured = true
				log.info("could not measure the window: " .. tostring(err))
			end
		end)
	end

	react.onEvent("selectEntity", function(_name, param)
		local ok, err = pcall(function()
			local mode = picking:old()
			if mode == nil or type(param) ~= "table" then return end
			local w = model.resolveWarehouse(param.entity)
			if w == nil then
				note:set({ text = tr("That isn't a warehouse. Click a warehouse, or pick one from the list."), color = RED })
				return
			end
			if mode == "dest" then
				if w == source:old() then
					note:set({ text = tr("Choose a different warehouse."), color = RED })
					return
				end
				dest:set(w)
			else
				source:set(w)
				amounts:set({})
				if dest:old() == w then dest:set(nil) end
			end
			picking:set(nil)
			note:set({ text = tr("Picked {name} on the map.", { name = model.entityName(w) or "?" }), color = GREEN })
		end)
		if not ok then log.info("map pick failed: " .. tostring(err)) end
	end)

	local ok, node = pcall(function()
		local commandProblem = executor.commandProblem()
		local srcEntity, dstEntity = source:old(), dest:old()
		local src = srcEntity and model.warehouse(srcEntity) or nil
		local dst = dstEntity and model.warehouse(dstEntity) or nil
		-- The copied slot setup is part of the transfer: until it runs, only `dst` shows it.
		local copying = src ~= nil and dst ~= nil and copyTo:old() == dstEntity
		local function slotPlanFor(source2, dest2)
			if not copying then return { changes = {}, missing = {}, wanted = 0 } end
			return planner.planSlots(source2, dest2)
		end
		local slotPlan = slotPlanFor(src, dst)
		if dst then dst = planner.withSlots(dst, slotPlan.changes) end
		local owned = model.ownedWarehouses()
		local needle = (search:old() or ""):lower()
		local rows = {}

		local function banner()
			local out = {}
			if commandProblem then
				out[#out + 1] = text(wrap(tr(COMMAND_PROBLEMS[commandProblem] or commandProblem), 110), RED)
				out[#out + 1] = text(tr("Transfers can't run in this game."), RED)
			end
			local n = note:old()
			if n then out[#out + 1] = text(wrap(n.text, 110), n.color) end
			return out
		end

		local rate = settings.cost()
		local function show(cost, afford)
			if shown then pcall(function() shown:set({ revision = settings.revision(), cost = cost, afford = afford }) end) end
		end
		show(0, true)

		--- What moving `units` costs now; 0 when it is free or the player has unlimited money.
		local function costOf(units)
			if rate == 0 or units == 0 or model.balance() == nil then return 0 end
			return rate * units
		end

		--- The cost lines of a review, and whether the player can pay.
		local function costLines(units)
			local cost = costOf(units)
			if cost == 0 then return {}, true end
			local money = model.balance() or 0
			local afford = money >= cost
			show(cost, afford)
			local lines = { text(tr("Cost: {cost} ({n} × {rate})", { cost = model.money(cost), n = fmt(units), rate = model.money(rate) }), afford and WHITE or RED) }
			if not afford then
				lines[2] = text(tr("Not enough money: you have {money}.", { money = model.money(money) }), RED)
			end
			return lines, afford
		end

		--- Whether the review still shows today's cost and the player can pay it; else says so.
		local function costHolds(units)
			if settings.cost() ~= rate then
				note:set({ text = tr("The transfer cost changed. Check it again."), color = AMBER })
				return false
			end
			local cost, money = costOf(units), model.balance()
			if cost > 0 and money ~= nil and money < cost then
				redraw:set(redraw:old() + 1)
				return false
			end
			return true
		end

		--- After a transfer: takes its cost, remembers it for Undo, shows the result.
		local function finished(summary, srcModel, dstModel, changes)
			executor.settle(summary, rate, false, nil, function()
				undo.remember(summary, srcModel, dstModel, changes)
				outcome:set(summary)
				view:set("result")
			end)
		end

		local function openUndo()
			picking:set(nil)
			note:set(nil)
			view:set("undo")
		end

		--- The slots that change, for both reviews: copied slots, then the ones the player replaces.
		-- Returns the panel and its rough height, or nil.
		local function slotChanges(copied, wipes)
			if #copied + #wipes == 0 then return nil end
			local del = { text(tr("SLOTS THAT CHANGE IN {dest}", { dest = dst.name }), AMBER), gap(1, 4) }
			for _i, c in ipairs(copied) do
				del[#del + 1] = withIcon(c.to, text(c.from
					and tr("Slot {slot}: change from {good} (empty) to {cargo}.",
						{ slot = c.stockId + 1, good = model.cargoName(c.from), cargo = model.cargoName(c.to) })
					or tr("Slot {slot}: set to {cargo}.", { slot = c.stockId + 1, cargo = model.cargoName(c.to) }), AMBER))
			end
			for _i, c in ipairs(wipes) do
				local line = c.w.amount > 0
					and tr("Slot {slot}: delete all {n} {good}, then take {cargo}.",
						{ slot = c.w.stockId + 1, n = fmt(c.w.amount), good = model.cargoName(c.w.cargo), cargo = model.cargoName(c.cargo) })
					or tr("Slot {slot}: change from {good} (empty) to {cargo}.",
						{ slot = c.w.stockId + 1, good = model.cargoName(c.w.cargo), cargo = model.cargoName(c.cargo) })
				del[#del + 1] = withIcon(c.w.cargo, text(line, RED))
			end
			local deletes = false
			for _i, c in ipairs(wipes) do if c.w.amount > 0 then deletes = true end end
			if deletes then
				del[#del + 1] = gap(1, 4)
				del[#del + 1] = text(tr("Deleted goods can't be brought back, not even with Undo."), RED)
			end
			return block({ size = { WIN_W - 60, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, vbox(del)),
				16 + 8 + 2 * LINE_H + (#copied + #wipes) * (ICON + 2)
		end

		-- result view ----------------------------------------------------------------------------
		if view:old() == "result" or view:old() == "working" then
			local summary = outcome:old()
			local working = view:old() == "working"
			local list = {}
			local movedGoods, movedUnits = 0, 0
			local emptying = confirmed:old() ~= nil and confirmed:old().empty == true
			if working then list[#list + 1] = heading(tr("Moving goods. Don't close this window.")) end
			local results = summary and summary.results or (confirmed:old() and confirmed:old().partial) or {}
			for _i, r in ipairs(results) do
				local name = model.cargoName(r.cargo)
				list[#list + 1] = gap(1, 4)
				if r.ok then
					movedGoods = movedGoods + 1
					movedUnits = movedUnits + (r.moved or 0)
					list[#list + 1] = withIcon(r.cargo, text(r.dst
						and tr("{good}: moved {n} to {dest}.", { good = name, n = fmt(r.moved), dest = r.dst.name })
						or tr("{good}: moved {n}.", { good = name, n = fmt(r.moved) }), GREEN))
					for _j, d in ipairs(r.deleted or {}) do
						if d.amount > 0 then
							list[#list + 1] = text(tr("Deleted {n} {good} to make room.", { n = fmt(d.amount), good = model.cargoName(d.cargo) }), MUTED)
						end
					end
				else
					list[#list + 1] = withIcon(r.cargo, text(wrap(tr("{good}: not moved. {why}", { good = name, why = problemText(r.problem) }), 104), RED))
					for _j, u in ipairs(r.undoFailed or {}) do
						local where = u.side == "source" and (r.src and r.src.name or src and src.name or "?") or (r.dst and r.dst.name or dst and dst.name or "?")
						list[#list + 1] = text(wrap(tr("Could not undo: slot {slot} of {where} should hold {n} {good}.",
							{ slot = u.stockId + 1, where = where, n = fmt(u.expected), good = name }), 110), RED)
					end
				end
			end
			local held = false
			for _i, r in ipairs(results) do if r.held then held = true end end
			if held and not working then
				list[#list + 1] = gap(1, 8)
				list[#list + 1] = text(wrap(tr("The game is paused. The warehouse statistics count these goods once the game runs again."), 110), AMBER)
			end
			local slots = not working and summary and summary.slots or nil
			if slots then
				local name = dst and dst.name or "?"
				list[#list + 1] = gap(1, 8)
				if slots.ok then
					list[#list + 1] = text(tr("Slots set in {dest}: {n}.", { dest = name, n = slots.count }), GREEN)
				elseif #slots.notRestored == 0 then
					list[#list + 1] = text(wrap(tr("The slots of {dest} are as they were before.", { dest = name }), 110), AMBER)
				end
				if slots.problem then
					list[#list + 1] = text(wrap(tr("Slot {slot} could not be set, so nothing was moved. {why}",
						{ slot = slots.stockId + 1, why = problemText(slots.problem) }), 110), RED)
				end
				for _i, stockId in ipairs(slots.notRestored) do
					list[#list + 1] = text(wrap(tr("Slot {slot} of {dest} could not be set back. Check it in the warehouse window.",
						{ slot = stockId + 1, dest = name }), 110), RED)
				end
			end
			local undone = confirmed:old() ~= nil and confirmed:old().undo or nil
			local slotsBack = not working and summary and summary.slotsBack or nil
			if slotsBack then
				if #list > 0 then list[#list + 1] = gap(1, 8) end
				if slotsBack.count > 0 then
					list[#list + 1] = text(tr("Slots set back as they were: {n}.", { n = slotsBack.count }), GREEN)
				end
				for _i, s in ipairs(slotsBack.kept) do
					list[#list + 1] = text(wrap(tr("Slot {slot} of {dest} keeps its setting: it holds goods or was changed since.",
						{ slot = s.stockId + 1, dest = s.name }), 110), AMBER)
				end
			end
			local money = not working and summary and (summary.paid or summary.refund) or nil
			if money then
				list[#list + 1] = gap(1, 8)
				if money.ok then
					list[#list + 1] = text(summary.refund and tr("Refunded: {cost}", { cost = model.money(money.amount) })
						or tr("Paid: {cost}", { cost = model.money(money.amount) }))
				else
					list[#list + 1] = text(tr("The game refused the payment, so your money did not change."), AMBER)
				end
			end
			if not working and summary then
				local title = undone and ((movedGoods > 0 and tr("Brought back to {src}: {n}.", { src = undone, n = fmt(movedUnits) }))
						or slotsBack and slotsBack.count > 0 and tr("Slot setup undone.")
						or tr("Nothing was moved."))
					or movedGoods > 0
					and (emptying and tr("Moved out of {src}: {n}.", { src = src and src.name or "?", n = fmt(movedUnits) }))
					or movedGoods > 0 and tr("Moved {n} good(s) to {dest}.", { n = movedGoods, dest = dst and dst.name or "?" })
					or slots and slots.ok and tr("Slot setup copied.")
					or tr("Nothing was moved.")
				table.insert(list, 1, heading(title))
			end
			local buttons = {}
			if not working then
				buttons = {
					barButton(tr("New transfer"), function()
						amounts:set({}); overwrite:set(nil); skipped:set({}); copyTo:set(nil); confirmed:set(nil); outcome:set(nil); note:set(nil); view:set("edit")
					end, { width = 140 }),
					barButton(tr("Done"), closeWindow, { primary = true, width = 140 }),
				}
				if undo.last() and not undone then
					table.insert(buttons, 1, barButton(tr("Undo"), openUndo, { width = 140 }))
				end
			end
			return frame({
				fit(block({ padding = { 6, 6, 6, 6 } }, vbox(list)), WIN_W - 32, 12 + #list * LINE_H, bodyHeight()),
				gap(1, 12),
				bar(WIN_W - 32, text(""), 200, buttons),
			})
		end

		-- confirm view ---------------------------------------------------------------------------
		if view:old() == "confirm" and confirmed:old() and src and dst then
			local c = confirmed:old()
			local plan = c.plan
			local list = {}
			local allOk = plan.problems == 0
			local title
			if #plan.goods == 0 then title = tr("Copy the slot setup of {src} to {dest}?", { src = src.name, dest = dst.name })
			elseif allOk then title = tr("Move {n} good(s) to {dest}?", { n = plan.moving, dest = dst.name })
			elseif plan.moving > 0 then title = tr("Not everything fits in {dest}", { dest = dst.name })
			else title = tr("Nothing fits in {dest}", { dest = dst.name }) end
			list[#list + 1] = heading(title)
			list[#list + 1] = text(tr("From {src} to {dest}.", { src = src.name, dest = dst.name }), MUTED)
			list[#list + 1] = gap(1, 12)
			-- what moves and what stays, side by side when there are both. Row n is as high in both
			-- panels, and the shorter panel gets empty rows, so the panels line up.
			local both = plan.moving > 0 and plan.problems > 0
			local panelW = both and math.floor((WIN_W - 72) / 2) or (WIN_W - 60)
			local panels = {}
			local est = 12 + 3 * LINE_H + 22
			local heights = {}
			local function addRow(rows, cargo, line, color)
				local value = wrap(line, both and 46 or 96)
				local _s, breaks = value:gsub("\n", "")
				rows[#rows + 1] = { cargo = cargo, value = value, color = color }
				heights[#rows] = math.max(heights[#rows] or 0, ICON + 2, (breaks + 1) * LINE_H)
			end
			local function addPanel(title2, color, rows)
				local children = { block({ size = { panelW - 20, LINE_H } }, text(title2, color)), gap(1, 4) }
				for i, h in ipairs(heights) do
					local r = rows[i]
					children[#children + 1] = r
						and block({ size = { panelW - 20, h } }, withIcon(r.cargo, text(r.value, r.color)))
						or gap(panelW - 20, h)
				end
				if #panels > 0 then panels[#panels + 1] = gap(12, 1) end
				panels[#panels + 1] = block({ size = { panelW, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, vbox(children))
			end
			local moving, staying = {}, {}
			if plan.moving > 0 then
				for _i, g in ipairs(plan.goods) do
					if g.moved > 0 then
						local name = model.cargoName(g.cargo)
						local line = name .. ": " .. fmt(g.moved)
						if g.moved < g.requested then
							line = line .. "  " .. tr("({moved} of {asked}: only {moved} free)", { moved = fmt(g.moved), asked = fmt(g.requested) })
						end
						addRow(moving, g.cargo, line, g.moved < g.requested and AMBER or WHITE)
					end
				end
			end
			if plan.problems > 0 then
				for _i, g in ipairs(plan.goods) do
					local name = model.cargoName(g.cargo)
					if g.status == "partial" then
						addRow(staying, g.cargo, tr("{good}, the rest: {n} stay. No more space.", { good = name, n = fmt(g.requested - g.moved) }), RED)
					elseif g.status == "none" then
						addRow(staying, g.cargo, name .. " " .. fmt(g.requested) .. ": "
							.. tr(REASONS[g.reason] or "Does not fit.", { dest = dst.name, good = name }), RED)
					end
				end
			end
			if #moving > 0 then addPanel(tr("WILL MOVE"), GREEN, moving) end
			if #staying > 0 then addPanel(tr("WON'T MOVE"), RED, staying) end
			if #panels > 0 then
				list[#list + 1] = hbox(panels)
				list[#list + 1] = gap(1, 10)
				est = est + 16 + LINE_H + 4 + 10
				for _i, h in ipairs(heights) do est = est + h end
			end
			local changes = {}
			for _i, g in ipairs(plan.goods) do
				for _j, w in ipairs(g.wipes or {}) do changes[#changes + 1] = { w = w, cargo = g.cargo } end
			end
			local changesPanel, changesH = slotChanges(c.slots.changes, changes)
			if changesPanel then
				list[#list + 1] = changesPanel
				list[#list + 1] = gap(1, 10)
				est = est + changesH + 10
			end
			if plan.moving > 0 then
				list[#list + 1] = text(wrap(tr("Moved goods are created again at the destination. Their quality and age may not carry over."), 110), AMBER)
			end
			local units = 0
			for _i, g in ipairs(plan.goods) do units = units + g.moved end
			local costs, afford = costLines(units)
			for _i, l in ipairs(costs) do list[#list + 1] = l; est = est + LINE_H end
			for _i, b in ipairs(banner()) do list[#list + 1] = b end

			local buttons = { barButton(tr("Back"), function() note:set(nil); view:set("edit") end, { width = 140 }) }
			if plan.moving > 0 or #c.slots.changes > 0 then
				local label = plan.moving == 0 and tr("Copy slots") or allOk and tr("Transfer") or tr("Transfer what fits")
				buttons[#buttons + 1] = barButton(label, function()
					-- read everything again: the game kept running
					local src2, dst2 = model.warehouse(src.entity), model.warehouse(dst.entity)
					local slots2 = slotPlanFor(src2, dst2)
					dst2 = planner.withSlots(dst2, slots2.changes)
					local fresh = planner.plan(src2, dst2, c.requests)
					if not planner.same(fresh, plan) or not planner.sameSlots(slots2, c.slots) then
						confirmed:set({ plan = fresh, requests = c.requests, slots = slots2 })
						note:set({ text = tr("The stock changed. Check the new numbers."), color = AMBER })
						return
					end
					if not costHolds(units) then return end
					note:set(nil)
					outcome:set(nil)
					view:set("working")
					executor.runWithSlots(slots2.changes, dst2, nil, function(finish)
						executor.run(fresh, src2, dst2, nil, function(results)
							confirmed:set({ plan = fresh, requests = c.requests, slots = slots2, partial = results })
							progress:set(#results)
						end, finish)
					end, function(summary) finished(summary, src2, dst2, slots2.changes) end)
				end, { enabled = commandProblem == nil and afford, primary = true, width = 180 })
			end
			return frame({
				fit(block({ padding = { 6, 6, 6, 6 } }, vbox(list)), WIN_W - 32, est, bodyHeight()),
				gap(1, 12),
				bar(WIN_W - 32, text(""), 200, buttons),
			})
		end

		-- empty view: everything out of the source, split across warehouses ------------------------
		if view:old() == "empty" and src then
			local skip = skipped:old()
			-- the chosen destination first, then the nearest ones
			local function planNow(source2)
				local dsts = {}
				local slots2 = { changes = {} } -- none when the destination is skipped
				for _i, e in ipairs(model.nearestWarehouses(src.entity, dstEntity)) do
					local m = not skip[e] and model.warehouse(e) or nil
					if m and e == dstEntity then
						slots2 = slotPlanFor(source2, m)
						m = planner.withSlots(m, slots2.changes)
					end
					if m then dsts[#dsts + 1] = m end
				end
				return planner.planEmpty(source2, dsts), slots2
			end
			local function setSkip(entity, on)
				local copy = {}
				for k, v in pairs(skip) do copy[k] = v end
				copy[entity] = on or nil
				note:set(nil)
				skipped:set(copy)
			end
			local plan, copied = planNow(src)
			local stuck = {}
			for cargo, n in pairs(planner.sourceGoods(src).stuck) do stuck[#stuck + 1] = { cargo = cargo, n = n } end
			table.sort(stuck, function(a, b) return a.cargo < b.cargo end)
			local panelW = WIN_W - 60
			local list = {}
			local est = 12
			local function add(node, h) list[#list + 1] = node; est = est + h end
			local function panel(children, h)
				add(block({ size = { panelW, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, vbox(children)), h + 16)
				add(gap(1, 8), 8)
			end
			add(heading(tr("Empty {src}", { src = src.name })), LINE_H)
			local names = {}
			for _i, leg in ipairs(plan.legs) do names[#names + 1] = leg.dst.name end
			if #names > 0 then
				local order = wrap(tr("Filled in this order: {list}. Skip the ones you don't want to use.", { list = table.concat(names, ", ") }), 104)
				local _s, breaks = order:gsub("\n", "")
				add(text(order, MUTED), (breaks + 1) * LINE_H)
			end
			add(gap(1, 10), 10)
			for i, leg in ipairs(plan.legs) do
				local why = {}
				if leg.dst.entity == dstEntity then why[#why + 1] = tr("your chosen destination") end
				local km = model.distanceKm(src.entity, leg.dst.entity)
				if km then why[#why + 1] = tr("{km} km away", { km = string.format("%.1f", km) }) end
				local lines = { text(i .. ". " .. leg.dst.name, GREEN) }
				if #why > 0 then lines[#lines + 1] = text(table.concat(why, " · "), MUTED) end
				lines[#lines + 1] = gap(1, 4)
				for _j, g in ipairs(leg.plan.goods) do
					if g.moved > 0 then
						lines[#lines + 1] = withIcon(g.cargo, text(model.cargoName(g.cargo) .. ": " .. fmt(g.moved)))
					end
				end
				panel({ hbox({
					block({ size = { panelW - 180, -1 } }, vbox(lines)),
					button(tr("Skip"), function() setSkip(leg.dst.entity, true) end, { width = 140, middle = true }),
				}) }, math.max(BUTTON_H, 2 * LINE_H + 4 + leg.plan.moving * (ICON + 2)))
			end
			if #plan.left > 0 or #stuck > 0 then
				local lines = { text(tr("STAYS IN {src}", { src = src.name }), RED), gap(1, 4) }
				for _i, g in ipairs(plan.left) do
					local vars = { good = model.cargoName(g.cargo), n = fmt(g.amount) }
					local line
					if g.reason == "full" then line = tr("{good}: {n}. No more space in the warehouses used here.", vars)
					elseif g.reason == "occupied" then line = tr("{good}: {n}. Every slot for it is set to another good or holds one.", vars)
					else line = tr("{good}: {n}. None of the warehouses used here can store it.", vars) end
					lines[#lines + 1] = withIcon(g.cargo, text(wrap(line, 96), RED))
				end
				for _i, s in ipairs(stuck) do
					lines[#lines + 1] = withIcon(s.cargo, text(wrap(tr("{n} {good} sit in a shared slot. The mod can't move goods from shared slots.",
						{ n = fmt(s.n), good = model.cargoName(s.cargo) }), 96), MUTED))
				end
				panel(lines, LINE_H + 4 + (#plan.left + #stuck) * 2 * LINE_H)
			elseif #plan.legs == 0 then
				add(text(tr("This warehouse holds no goods the mod can move."), MUTED), LINE_H)
			end
			local skippedList = {}
			for _i, e in ipairs(owned) do if skip[e] then skippedList[#skippedList + 1] = e end end
			sortByName(skippedList, function(e) return model.entityName(e) or "" end)
			for _i, e in ipairs(skippedList) do
				add(hbox({
					gap(10, 1),
					block({ size = { panelW - 180, -1 }, middle = true }, text(tr("Skipped: {name}", { name = model.entityName(e) or "?" }), MUTED)),
					button(tr("Use again"), function() setSkip(e, false) end, { width = 140 }),
				}), BUTTON_H)
				add(gap(1, 4), 4)
			end
			local changesPanel, changesH = slotChanges(copied.changes, {})
			if changesPanel then
				add(changesPanel, changesH)
				add(gap(1, 8), 8)
			end
			if plan.moved > 0 then
				add(text(wrap(tr("Moved goods are created again at the destination. Their quality and age may not carry over."), 110), AMBER), 2 * LINE_H)
			end
			local costs, afford = costLines(plan.moved)
			for _i, l in ipairs(costs) do add(l, LINE_H) end
			for _i, b in ipairs(banner()) do add(b, LINE_H) end

			local buttons = { barButton(tr("Back"), function() note:set(nil); view:set("edit") end, { width = 140 }) }
			if plan.moved > 0 then
				buttons[#buttons + 1] = barButton(#plan.left == 0 and tr("Transfer") or tr("Transfer what fits"), function()
					-- read everything again: the game kept running
					local src2 = model.warehouse(src.entity)
					local fresh, slots2 = planNow(src2)
					if not planner.sameEmpty(fresh, plan) or not planner.sameSlots(slots2, copied) then
						note:set({ text = tr("The stock changed. Check the new numbers."), color = AMBER })
						return
					end
					if not costHolds(plan.moved) then return end
					note:set(nil)
					outcome:set(nil)
					confirmed:set({ empty = true })
					view:set("working")
					executor.runWithSlots(slots2.changes, dst, nil, function(finish)
						executor.runAll(fresh.legs, src2, nil, function(results)
							confirmed:set({ empty = true, partial = results })
							progress:set(#results)
						end, finish)
					end, function(summary) finished(summary, src2, dst, slots2.changes) end)
				end, { enabled = commandProblem == nil and afford, primary = true, width = 180 })
			end
			return frame({
				fit(block({ padding = { 6, 6, 6, 6 } }, vbox(list)), WIN_W - 32, est, bodyHeight()),
				gap(1, 12),
				bar(WIN_W - 32, text(""), 200, buttons),
			})
		end

		-- undo view: the last transfer the other way round -------------------------------------------
		if view:old() == "undo" and undo.last() then
			local record = undo.last()
			local plan = planner.planUndo(record, model.warehouse)
			local list = {}
			local est = 12
			local function add(node, h) list[#list + 1] = node; est = est + h end
			add(heading(tr("Undo the last transfer?")), LINE_H)
			if plan.home then
				add(text(tr("The goods go back to {src}.", { src = plan.home.name }), MUTED), LINE_H)
			else
				add(text(tr("{src} is gone, so nothing can go back to it.", { src = record.src.name }), RED), LINE_H)
			end
			add(gap(1, 10), 10)
			for _i, leg in ipairs(plan.legs) do
				local lines = { text(tr("Back from {dest}", { dest = leg.from and leg.from.name or leg.dst.name }), GREEN), gap(1, 4) }
				local h = LINE_H + 4
				for _j, g in ipairs(leg.goods) do
					local name = model.cargoName(g.cargo)
					lines[#lines + 1] = withIcon(g.cargo, text(name .. ": " .. tr("{n} of {max}", { n = fmt(g.back), max = fmt(g.units) }),
						g.back == g.units and WHITE or AMBER))
					h = h + ICON + 2
					local why
					if g.reason == "gone" then why = tr("The rest is no longer in {dest}.", { dest = leg.dst.name })
					elseif g.reason == "no_room" then why = tr("{src} has no room for the rest.", { src = record.src.name })
					elseif g.reason == "no_warehouse" and plan.home then why = tr("{dest} is gone.", { dest = leg.dst.name }) end
					if why then
						lines[#lines + 1] = text(wrap(why, 96), MUTED)
						h = h + LINE_H
					end
				end
				add(block({ size = { WIN_W - 60, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, vbox(lines)), h + 16)
				add(gap(1, 8), 8)
			end
			if #record.slots > 0 then
				add(text(wrap(tr("Slots that the transfer set to another good go back too, if they are empty by then."), 110), MUTED), 2 * LINE_H)
			end
			if record.deleted then
				add(text(wrap(tr("Goods that the transfer deleted to make room don't come back."), 110), RED), LINE_H)
			end
			if plan.moved > 0 then
				add(text(wrap(tr("Moved goods are created again at the destination. Their quality and age may not carry over."), 110), AMBER), 2 * LINE_H)
				if record.rate > 0 and model.balance() ~= nil then
					add(text(tr("Refund: {cost}", { cost = model.money(record.rate * plan.moved) }), GREEN), LINE_H)
				end
			end
			for _i, b in ipairs(banner()) do add(b, LINE_H) end
			local can = commandProblem == nil and plan.home ~= nil and (plan.moved > 0 or #record.slots > 0)
			return frame({
				fit(block({ padding = { 6, 6, 6, 6 } }, vbox(list)), WIN_W - 32, est, bodyHeight()),
				gap(1, 12),
				bar(WIN_W - 32, text(""), 200, {
					barButton(tr("Back"), function() note:set(nil); view:set("edit") end, { width = 140 }),
					barButton(tr("Undo transfer"), function()
						-- read everything again: the game kept running
						local fresh = planner.planUndo(record, model.warehouse)
						if not planner.sameUndo(fresh, plan) then
							note:set({ text = tr("The stock changed. Check the new numbers."), color = AMBER })
							redraw:set(redraw:old() + 1)
							return
						end
						note:set(nil)
						outcome:set(nil)
						confirmed:set({ undo = record.src.name })
						view:set("working")
						executor.runUndo(fresh, record.slots, function(entity)
							local m = model.warehouse(entity)
							return m and m.stockList or nil
						end, nil, function(results)
							confirmed:set({ undo = record.src.name, partial = results })
							progress:set(#results)
						end, function(summary)
							executor.settle(summary, record.rate, true, nil, function()
								-- once: a transfer that came back in part can't be undone again
								if executor.movedUnits(summary) > 0 or summary.slotsBack.count > 0 then undo.forget() end
								outcome:set(summary)
								view:set("result")
							end)
						end)
					end, { enabled = can, primary = true, width = 180 }),
				}),
			})
		end

		-- find view: which warehouses hold a good and have room for it -----------------------------
		if view:old() == "find" then
			local chosen = finding:old()
			local all, totals, cargos = {}, {}, {}
			for _i, e in ipairs(owned) do
				local m = model.warehouse(e)
				if m then
					all[#all + 1] = m
					for _j, slot in ipairs(m.slots) do
						for cargo, n in pairs(slot.counts) do
							if n > 0 then
								if totals[cargo] == nil then totals[cargo] = 0; cargos[#cargos + 1] = cargo end
								totals[cargo] = totals[cargo] + n
							end
						end
					end
				end
			end
			sortByName(cargos, model.cargoName)
			local cargo = chosen.cargo
			-- the amounts for moving all of this good and nothing else
			local function onlyGood(m, c)
				local only = {}
				for _i, g in ipairs(planner.sourceGoods(m).goods) do
					if g.cargo ~= c then only[g.cargo] = 0 end
				end
				return only
			end
			-- the source from before (such as the warehouse whose window opened this one) counts only if it has the good
			local canStart = cargo ~= nil and src ~= nil and planner.stockOf(src, cargo).movable > 0
			local goodsRows = {}
			for _i, c in ipairs(cargos) do
				if #goodsRows > 0 then goodsRows[#goodsRows + 1] = gap(1, 6) end
				goodsRows[#goodsRows + 1] = builtin.Button{
					meta = { class = c == cargo and "primary" or "secondary",
						styleSheet = style{ size = { RIGHT_W - 40, 56 }, maxSize = { RIGHT_W - 40, 56 } } },
					content = withIcon(c, vbox({ text(model.cargoName(c)), text(tr("{n} in stock", { n = fmt(totals[c]) }), MUTED) })),
					onClick = function() finding:set({ cargo = c, here = chosen.here }) end,
				}
			end
			if #cargos == 0 then goodsRows[1] = text(wrap(tr("Your warehouses hold no goods."), 40), MUTED) end

			local right = {}
			local rightH = 0
			if cargo then
				local rows = {}
				for _i, m in ipairs(all) do
					local stock, room = planner.stockOf(m, cargo), planner.roomFor(m, cargo)
					if stock.all > 0 or room > 0 then rows[#rows + 1] = { m = m, stock = stock, room = room } end
				end
				table.sort(rows, function(a, b)
					if a.stock.all ~= b.stock.all then return a.stock.all > b.stock.all end
					if a.room ~= b.room then return a.room > b.room end
					return a.m.entity < b.m.entity
				end)
				for _i, r in ipairs(rows) do
					local e = r.m.entity
					local line = tr("{n} in stock", { n = fmt(r.stock.all) }) .. " · " .. tr("room for {n}", { n = fmt(r.room) })
					local texts = { text(r.m.name), text(line, r.stock.all > 0 and GREEN or MUTED) }
					if r.stock.all > r.stock.movable then
						texts[3] = text(tr("{n} in shared slots can't be moved", { n = fmt(r.stock.all - r.stock.movable) }), MUTED)
					end
					-- a pick is the transfer's own warehouse at once, so it is there however the player leaves this view
					local function pick(side)
						local mine, other = source, dest
						if side == "to" then mine, other = dest, source end
						if mine:old() == e then
							mine:set(nil)
						else
							mine:set(e)
							if other:old() == e then other:set(nil) end
							if side == "from" then
								amounts:set(onlyGood(r.m, cargo))
								-- opened from a warehouse to find it a good: that warehouse is where the good goes
								local here = chosen.here and chosen.here ~= e and dstEntity == nil and model.warehouse(chosen.here) or nil
								if here and planner.roomFor(here, cargo) > 0 then dest:set(chosen.here) end
							end
						end
						overwrite:set(nil)
						copyTo:set(nil)
						skipped:set({})
						note:set(nil)
						log.info("find a good: " .. side .. " " .. tostring(e))
					end
					if #right > 0 then right[#right + 1] = gap(1, 6) end
					right[#right + 1] = block({ size = { LEFT_W - 20, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, hbox({
						block({ size = { LEFT_W - 280, -1 }, middle = true }, vbox(texts)),
						button(tr("From here"), function() pick("from") end,
							{ width = 104, middle = true, primary = srcEntity == e and r.stock.movable > 0, enabled = r.stock.movable > 0 }),
						gap(6, 1),
						button(tr("To here"), function() pick("to") end,
							{ width = 104, middle = true, primary = dstEntity == e and r.room > 0, enabled = r.room > 0 }),
					}))
					rightH = rightH + 22 + #texts * LINE_H
				end
			else
				right[1] = text(tr("Choose a good to see where it is."), MUTED)
				rightH = LINE_H
			end
			local left = { heading(tr("GOODS")), gap(1, 6), fit(vbox(goodsRows), RIGHT_W, #cargos * WAREHOUSE_ROW_H, bodyHeight() - 60), verticalSpacer() }
			local col = { heading(tr("WAREHOUSES")), gap(1, 6), fit(vbox(right), LEFT_W, rightH, bodyHeight() - 60), verticalSpacer() }
			local body = {
				hbox({ block({ size = { RIGHT_W, -1 } }, vbox(left)), gap(24, 1), block({ size = { LEFT_W, -1 } }, vbox(col)) }),
			}
			for _i, b in ipairs(banner()) do body[#body + 1] = b end
			body[#body + 1] = gap(1, 12)
			body[#body + 1] = bar(WIN_W - 32, text(cargo and tr("Choose where it comes from, and where it goes if you know.") or "", canStart and MUTED or AMBER), 540, {
				barButton(tr("Back"), function() note:set(nil); view:set("edit") end, { width = 110 }),
				barButton(tr("Start transfer"), function()
					amounts:set(onlyGood(src, cargo))
					-- a destination from before that has no room for this good doesn't show as chosen here
					if dst and planner.roomFor(dst, cargo) == 0 then dest:set(nil) end
					overwrite:set(nil)
					copyTo:set(nil)
					skipped:set({})
					note:set(nil)
					view:set("edit")
					log.info("find a good: start from " .. tostring(srcEntity) .. " to " .. tostring(dstEntity))
				end, { enabled = canStart, primary = true, width = 170 }),
			})
			return frame(body)
		end

		-- settings view, for games without K247 Control Panel: the same page it shows -------------------------------------
		if view:old() == "settings" then
			local page = panelPage.PAGE
			local problem = page.problem()
			local list = { heading(tr("Settings")), gap(1, 10) }
			if problem then
				list[#list + 1] = text(wrap(problem, 104), AMBER)
				list[#list + 1] = gap(1, 10)
			end
			for _i, group in ipairs(page.groups()) do
				list[#list + 1] = heading(group.name)
				list[#list + 1] = gap(1, 4)
				for _j, setting in ipairs(group.settings) do
					local values = {}
					for k, option in ipairs(setting.options) do
						if k > 1 then values[#values + 1] = gap(4, 1) end
						values[#values + 1] = button(option.label, function()
							setting.set(option.value)
							redraw:set(redraw:old() + 1)
						end, { width = 90, middle = true, primary = option.value == setting.get(), enabled = problem == nil,
							tooltip = setting.description })
					end
					local children = { block({ size = { WIN_W - 510, -1 }, middle = true }, vbox({
						text(setting.name, WHITE, setting.description),
						text(wrap(setting.help, 48), MUTED, setting.description),
					})) }
					for _k, v in ipairs(values) do children[#children + 1] = v end
					list[#list + 1] = block({ size = { WIN_W - 60, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, hbox(children))
				end
			end
			return frame({
				block({ size = { WIN_W - 32, -1 }, padding = { 6, 6, 6, 6 } }, vbox(list)),
				gap(1, 12),
				bar(WIN_W - 32, text(""), 200, { barButton(tr("Back"), function() note:set(nil); view:set("edit") end, { width = 140 }) }),
			})
		end

		local editHeight = bodyHeight() - BUTTON_H - 10 -- without the row of buttons at the top
		-- edit view: left column -----------------------------------------------------------------
		local left = {}
		if src == nil then
			left[#left + 1] = heading(tr("MOVE GOODS FROM"))
			left[#left + 1] = gap(1, 6)
			left[#left + 1] = text(tr("Choose the warehouse to move goods from."), MUTED)
			left[#left + 1] = gap(1, 8)
			left[#left + 1] = button(picking:old() == "source" and tr("Picking: click a warehouse (click here to stop)") or tr("Pick source on map"),
				function() picking:set(picking:old() == "source" and nil or "source"); note:set(nil) end, { width = LEFT_W - 24 })
			left[#left + 1] = gap(1, 8)
			local entities = {}
			for _i, e in ipairs(owned) do if matches(e, needle) then entities[#entities + 1] = e end end
			sortByName(entities, function(e) return model.entityName(e) or "" end)
			left[#left + 1] = fit(warehouseList(entities, function(e) source:set(e); amounts:set({}) end, function(m)
				local n = #planner.sourceGoods(m).goods
				return tr("{n} good(s) that can move", { n = n })
			end, LEFT_W - 40), LEFT_W, #entities * WAREHOUSE_ROW_H, editHeight - 130)
		else
			local goods = planner.sourceGoods(src)
			local list = {}
			for _i, g in ipairs(goods.goods) do list[#list + 1] = g end
			sortByName(list, function(g) return model.cargoName(g.cargo) end)
			local current = amounts:old()
			local ow = overwrite:old()
			local owCargos = (ow and ow.dest == dstEntity) and ow.cargos or {}
			local requests = requestsOf(list, current, owCargos)
			local plan = dst and planner.plan(src, dst, requests) or nil
			local planByCargo = {}
			if plan then for _i, g in ipairs(plan.goods) do planByCargo[g.cargo] = g end end

			local function setAmount(cargo, n)
				local copy = {}
				for k, v in pairs(amounts:old()) do copy[k] = v end
				copy[cargo] = n
				amounts:set(copy)
			end

			left[#left + 1] = hbox({
				-- 15 more than the numbers say: the row below has two button frames (measured in the game),
				-- so the right edges line up
				block({ size = { LEFT_W - 255, -1 } }, vbox({ text(tr("FROM"), AMBER), text(src.name) })),
				button(tr("Empty This Warehouse"), function()
					picking:set(nil)
					note:set(nil)
					view:set("empty")
				end, { width = 240, middle = true, enabled = #list > 0,
					tooltip = tr("Move everything out, to one or more of your other warehouses.") }),
			})
			left[#left + 1] = gap(1, 10)
			left[#left + 1] = hbox({
				block({ size = { LEFT_W - 300, -1 } }, heading(tr("GOODS TO MOVE"))),
				button(tr("All goods"), function() amounts:set({}) end, { width = 130 }),
				gap(8, 1),
				button(tr("Clear"), function()
					local none = {}
					for _i, g in ipairs(list) do none[g.cargo] = 0 end
					amounts:set(none)
				end, { width = 130 }),
			})
			left[#left + 1] = gap(1, 8)
			local goodRows = {}
			local goodsH = 0
			if #list == 0 then
				goodRows[#goodRows + 1] = text(tr("This warehouse holds no goods the mod can move."), MUTED)
			end
			for _i, g in ipairs(list) do
				local cargo = g.cargo
				local value = amountOf(g, current)
				local row = {
					hbox({
						block({ size = { 190, -1 }, middle = true }, withIcon(cargo, vbox({ text(model.cargoName(cargo)), text(tr("{n} in stock", { n = fmt(g.amount) }), MUTED) }))),
						block({ size = { 130, 36 }, middle = true }, builtin.TextInputField{
							meta = { tooltip = tr("Amount to move") },
							value = tostring(value),
							placeholderText = "0",
							maxLength = 10,
							acceptOnFocusLoss = true,
							onValueChange = function(v)
								if type(v) == "string" then setAmount(cargo, parseAmount(v, g.amount)) end
							end,
						}),
						gap(10, 1),
						button(tr("All"), function() setAmount(cargo, g.amount) end, { width = 80, middle = true }),
						gap(6, 1),
						button(tr("None"), function() setAmount(cargo, 0) end, { width = 80, middle = true }),
					}),
				}
				if value > 0 then
					row[#row + 1] = gap(1, 4)
					if plan and planByCargo[cargo] then
						row[#row + 1] = goodStatus(planByCargo[cargo], dst.name, {
							fit = function(n) setAmount(cargo, n) end,
							overwrite = function(stockId, on)
								local copy = {}
								for k, v in pairs(owCargos) do copy[k] = v end
								local slots = {}
								for k, v in pairs(copy[cargo] or {}) do slots[k] = v end
								slots[stockId] = on or nil
								copy[cargo] = next(slots) and slots or nil
								overwrite:set({ dest = dstEntity, cargos = copy })
							end,
						})
					else
						row[#row + 1] = text(tr("Pick a destination to check."), MUTED)
					end
				else
					row[#row + 1] = gap(1, 4)
					row[#row + 1] = text(tr("Not moving."), MUTED)
				end
				goodsH = goodsH + rowHeight(value > 0 and planByCargo[cargo] or nil)
				if #goodRows > 0 then goodRows[#goodRows + 1] = gap(1, 6) end
				goodRows[#goodRows + 1] = block({ size = { LEFT_W - 20, -1 }, backgroundColor = PANEL, padding = { 8, 10, 8, 10 } }, vbox(row))
			end
			local stuck = {}
			for cargo, n in pairs(goods.stuck) do stuck[#stuck + 1] = { cargo = cargo, n = n } end
			table.sort(stuck, function(a, b) return a.cargo < b.cargo end)
			for _i, s in ipairs(stuck) do
				goodRows[#goodRows + 1] = gap(1, 6)
				goodRows[#goodRows + 1] = text(wrap(tr("{n} {good} sit in a shared slot. The mod can't move goods from shared slots.",
					{ n = fmt(s.n), good = model.cargoName(s.cargo) }), WRAP), MUTED)
			end
			left[#left + 1] = fit(vbox(goodRows), LEFT_W, goodsH + #stuck * 2 * LINE_H, editHeight - 104)

			rows.plan = plan
			rows.requests = requests
		end

		-- edit view: right column ----------------------------------------------------------------
		-- first the list to choose from; once a warehouse is chosen, only that one and its slots
		local right = { heading(tr("TO")), gap(1, 6) }
		local function describe(m)
			local s = planner.slotSummary(m)
			local line = tr("{free} of {all} slots free", { free = s.free, all = s.usable })
			local requests = rows.requests or {}
			if #requests > 0 then
				local p = planner.plan(src, m, requests)
				line = line .. " · " .. tr("{ok} of {n} fit fully", { ok = #p.goods - p.problems, n = #p.goods })
			end
			return line
		end
		local function searchBox()
			return block({ size = { RIGHT_W, 36 } }, builtin.TextInputField{
				meta = { tooltip = tr("Search warehouses") },
				value = search:old() or "",
				placeholderText = tr("Search warehouses"),
				onValueChange = function(v) if type(v) == "string" then search:set(v) end end,
				onTyping = function(v) if type(v) == "string" then search:set(v) end end,
			})
		end
		if src == nil then
			right[#right + 1] = searchBox()
			right[#right + 1] = gap(1, 8)
			right[#right + 1] = text(wrap(tr("Choose the source first."), 40), MUTED)
		elseif dst then
			right[#right + 1] = text(dst.name, GREEN)
			right[#right + 1] = text(describe(dst), MUTED)
			right[#right + 1] = gap(1, 8)
			right[#right + 1] = button(tr("Change Warehouse"), function()
				dest:set(nil)
				picking:set(nil)
				note:set(nil)
			end, { width = RIGHT_W - 12 })
			right[#right + 1] = gap(1, 8)
			right[#right + 1] = button(copying and tr("Don't copy slot setup") or tr("Copy Slot Setup"), function()
				note:set(nil)
				if copying then copyTo:set(nil) return end
				-- from the warehouse itself: nothing is copied yet here
				local p = planner.planSlots(src, dst)
				if p.wanted == 0 then
					note:set({ text = tr("No slot of {src} is set to a good.", { src = src.name }), color = AMBER })
				elseif #p.changes == 0 and #p.missing == 0 then
					note:set({ text = tr("{dest} already has these slots.", { dest = dst.name }), color = GREEN })
				elseif #p.changes == 0 then
					note:set({ text = tr("{dest} has no empty slot that can be set like the slots of {src}.", { dest = dst.name, src = src.name }), color = AMBER })
				else
					copyTo:set(dstEntity)
				end
			end, { width = RIGHT_W - 12, tooltip = tr("Set the empty slots here to the same goods as in {src}, as part of the transfer.", { src = src.name }) })
			local noteH = 0
			if #slotPlan.changes > 0 then
				local lines = wrap(tr("Slots in amber change when you confirm the transfer, not before."), 40)
				right[#right + 1] = gap(1, 4)
				right[#right + 1] = text(lines, AMBER)
				noteH = 4 + 2 * LINE_H
			end
			for _i, m in ipairs(slotPlan.missing) do
				right[#right + 1] = text(wrap(tr("{good}: no empty slot left for it (missing: {n}).",
					{ good = model.cargoName(m.cargo), n = m.slots }), 40), RED)
				noteH = noteH + 2 * LINE_H
			end
			right[#right + 1] = gap(1, 12)
			right[#right + 1] = heading(tr("SLOTS IN {dest}", { dest = dst.name }))
			right[#right + 1] = gap(1, 6)
			local summary, summaryH = slotSummary(dst, RIGHT_W - 24, slotPlan.changes)
			right[#right + 1] = fit(summary, RIGHT_W, summaryH, editHeight - 218 - noteH)
		else
			right[#right + 1] = button(picking:old() == "dest" and tr("Picking: click a warehouse (click here to stop)") or tr("Pick on map"),
				function() picking:set(picking:old() == "dest" and nil or "dest"); note:set(nil) end, { width = RIGHT_W - 12 })
			right[#right + 1] = gap(1, 8)
			right[#right + 1] = searchBox()
			right[#right + 1] = gap(1, 8)
			local entities = {}
			for _i, e in ipairs(owned) do
				if e ~= src.entity and matches(e, needle) then entities[#entities + 1] = e end
			end
			sortByName(entities, function(e) return model.entityName(e) or "" end)
			right[#right + 1] = fit(warehouseList(entities, function(e)
				dest:set(e)
				picking:set(nil)
				note:set(nil)
			end, describe, RIGHT_W - 24), RIGHT_W, #entities * WAREHOUSE_ROW_H, editHeight - 118)
		end

		left[#left + 1] = verticalSpacer()
		right[#right + 1] = verticalSpacer()

		-- footer -----------------------------------------------------------------------------------
		local plan = rows.plan
		local summaryText = ""
		if plan and #plan.goods > 0 then
			summaryText = tr("{ok} good(s) fit · {bad} have problems",
				{ ok = #plan.goods - plan.problems, bad = plan.problems })
		elseif src and dst then
			summaryText = tr("Nothing selected")
		end
		local footerLines = { text(summaryText, MUTED) }
		if plan then
			local units = 0
			for _i, g in ipairs(plan.goods) do units = units + g.moved end
			local cost = costOf(units)
			if cost > 0 then footerLines[2] = text(tr("Cost: {cost}", { cost = model.money(cost) }), MUTED) end
		end
		local canReview = commandProblem == nil and plan ~= nil and (#plan.goods > 0 or #slotPlan.changes > 0)
		local footer = bar(WIN_W - 32, vbox(footerLines), 420, {
			barButton(tr("Cancel"), closeWindow, { width = 140 }),
			barButton(tr("Review transfer"), function()
				confirmed:set({ plan = plan, requests = rows.requests, slots = slotPlan })
				picking:set(nil)
				note:set(nil)
				view:set("confirm")
			end, { enabled = canReview, primary = true, width = 180,
				tooltip = (not canReview and commandProblem) and tr(COMMAND_PROBLEMS[commandProblem] or commandProblem) or nil }),
		})

		local tools = bar(WIN_W - 32, hbox({
			button(tr("Find a Good"), function()
				picking:set(nil)
				note:set(nil)
				finding:set({ here = srcEntity })
				view:set("find")
			end, { width = 220, tooltip = tr("See which of your warehouses hold a good, and which have room for it.") }),
			gap(BUTTON_GAP, 1),
			button(tr("Undo Last Transfer"), openUndo, { width = 220, enabled = undo.last() ~= nil,
				tooltip = tr("Bring the goods of your last transfer back. Loading a game forgets it.") }),
		}), 480, {
			barButton(tr("Settings"), function()
				-- K247 Control Panel, when it runs, opens at once on this mod's page; this window stays as it is
				if client.open() then return end
				picking:set(nil)
				note:set(nil)
				view:set("settings")
			end, { width = 140 }),
		})
		local body = {
			tools,
			gap(1, 10),
			hbox({
				block({ size = { LEFT_W, -1 } }, vbox(left)),
				gap(24, 1),
				block({ size = { RIGHT_W, -1 } }, vbox(right)),
			}),
		}
		for _i, b in ipairs(banner()) do body[#body + 1] = b end
		body[#body + 1] = gap(1, 12)
		body[#body + 1] = footer
		return frame(body)
	end)
	-- a recipe must return a layout ("Recipe child must be a layout"); frame() is a Component
	if ok then return hbox({ node }) end
	log.info("window render failed: " .. tostring(node))
	return vbox({ text(tr("Warehouse Transfer hit an error. See stdout.txt."), RED), text(wrap(tostring(node), 90), MUTED) })
end)

TransferWindow = react.RegisterWrapperRecipe("Kesso247WarehouseTransferWindow", builtin.Window, function()
	local place = session.place or { x = 0.2, y = 0.12 }
	return builtin.Window{
		id = WINDOW_ID,
		title = tr("Warehouse Transfer"),
		closable = true,
		movable = true,
		pinnable = true,
		initialX = place.x,
		initialY = place.y,
		onClose = closeWindow,
		content = builtin.BoxLayout{
			orientation = builtin.type.Orientation.Vertical,
			meta = { localKey = "kesso247-wt-" .. tostring(session.nonce) },
			children = { TransferContent({}) },
		},
	}
end)

-- the card in the warehouse window ------------------------------------------------------------------

--- The inside of the card: one button, in the look of the game's own card buttons
-- ("Show Cargo Input Flow" in the warehouse window).
local CardBody = react.RegisterRecipe("Kesso247WarehouseTransferCardBody", function(params)
	local ok, node = pcall(function()
		local entity = params and params.entityId or nil
		return builtin.BoxLayout{
			orientation = builtin.type.Orientation.Horizontal,
			children = {
				builtin.Button{
					meta = { tooltip = tr("Move goods to another of your warehouses.") },
					content = builtin.TextView{ meta = { class = "font-scale-body" }, text = tr("Transfer Stock to Another Warehouse") },
					onClick = function()
						local okOpen, err = pcall(openWindow, model.resolveWarehouse(entity) or entity)
						if not okOpen then log.info("open failed: " .. tostring(err)) end
					end,
				},
			},
		}
	end)
	if ok then return node end
	log.info("card body failed: " .. tostring(node))
	return builtin.BoxLayout{}
end)

local function cardFn(params)
	local ok, node = pcall(function()
		if type(params) == "table" and params.ownershipState == "Foreign" then return builtin.BoxLayout{} end
		local entity = type(params) == "table" and params.entityId or nil
		local body = { entityId = entity }
		-- loaded here, when a warehouse window draws, not when the module loads: requiring it while
		-- the game UI starts broke the mod's loading (revision 2, seen in game)
		local contentCard = optional("::/gui/main/content_card.tl")
		if contentCard and contentCard.ContentCard and contentCard.makeRecipeAndParam then
			return builtin.BoxLayout{ children = {
				contentCard.ContentCard{
					meta = { localKey = "kesso247WarehouseTransfer" },
					title = tr("Transfer Stock"),
					initialCalloutTextPermanent = "",
					recipeAndParamPermanent = contentCard.makeRecipeAndParam(CardBody, body),
					hasPermanentFocusables = true,
					gameCtx = params.gameCtx,
					showOnRightSide = params.showCalloutOnRightSide,
				},
			} }
		end
		log.once("content card module not found; showing the plain button")
		return builtin.BoxLayout{ children = { CardBody(body) } }
	end)
	if ok then return node end
	log.info("card failed: " .. tostring(node))
	return builtin.BoxLayout{}
end

local Card
if warehouseEow and warehouseEow.WarehouseEowExtensionPoint then
	Card = react.RegisterPluginRecipe(warehouseEow.WarehouseEowExtensionPoint, "Kesso247WarehouseTransferCard", cardFn)
else
	log.once("warehouse window extension point not found; use the button in the mod button area")
	Card = react.RegisterRecipe("Kesso247WarehouseTransferCard", cardFn)
end

return { Card = Card, TransferWindow = TransferWindow, openWindow = openWindow, wrap = wrap }
