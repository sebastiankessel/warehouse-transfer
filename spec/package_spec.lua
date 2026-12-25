-- Guards for the shipped folder: the rules of the TF3 manual and of Seb's other mods.
local json = require("json")
require("mock_game") -- ug_require, for loading the scripts in a strict environment

local DIR = "src/" .. MOD_ID
local function load_json(p) return json.decode(read_file(DIR .. "/" .. p)) end
local function lines(s)
	local t = {}
	for l in s:gmatch("[^\n]+") do t[#t + 1] = l end
	return t
end

describe("mod.json", function()
	local mod = load_json("mod.json")
	it("names the folder as modId and has an integer revision", function()
		assert.equal(MOD_ID, mod.modId)
		assert.truthy(mod.modId:match("^[a-z0-9_]+$"))
		assert.equal("number", type(mod.revision))
		assert.equal(mod.revision, math.floor(mod.revision))
	end)
	it("sets both severities", function()
		assert.truthy(mod.severityAdd)
		assert.truthy(mod.severityRemove)
	end)
end)

describe("modinfo.json", function()
	local info = load_json("_metadata/modinfo.json")
	local entries = { en = info }
	for lang, l in pairs(info.localization) do entries[lang] = l end

	it("has the four languages", function()
		for _, lang in ipairs({ "es", "de", "zh_CN" }) do assert.truthy(info.localization[lang], lang) end
	end)
	it("keeps names, summaries and descriptions within the rules", function()
		for lang, e in pairs(entries) do
			assert.truthy(#e.name <= 32, lang .. " name too long")
			assert.truthy(e.name:match(" %d+%.%d+$"), lang .. " name lacks X.Y")
			assert.truthy(utf8.len(e.summary) <= 100, lang .. " summary too long")
			assert.falsy(e.summary:find("\n"), lang .. " summary has a line break")
			assert.falsy(e.description:find("\n"), lang .. " description has a line break")
			assert.truthy(e.description:sub(-17) == "<p>----------</p>", lang .. " description lacks the divider")
			for href in e.description:gmatch('href="([^"]+)"') do
				assert.truthy(href:match("^https://"), lang .. " link " .. href)
				assert.falsy(href:find("#", 1, true), lang .. " link has an anchor: " .. href)
			end
		end
	end)
	-- Seb's rules (2026-12-21): the name shows only X.Y (2026-12-25: no "v", no parentheses), the full vX.Y.Z is only in the changelogs,
	-- and the first release (vX.0.0) has no changelog entry, so no changelog until a later version.
	-- 2026-12-24: only the latest version, with its type: vX.Y.Z (patch).
	it("shows vX.Y in the name, and only the latest version with its type in the changelogs", function()
		local headings = { en = "CHANGELOG", es = "REGISTRO DE CAMBIOS", de = "ÄNDERUNGEN", zh_CN = "更新日志" }
		local types = { -- major, minor, patch
			en = { "major", "minor", "patch" }, es = { "mayor", "menor", "parche" },
			de = { "Major", "Minor", "Patch" }, zh_CN = { "主版本", "次版本", "补丁" },
		}
		local shown = info.name:match(" (%d+%.%d+)$")
		local newest = read_file("CHANGELOG.md"):match("\n## (v[1-9]%d*%.%d+%.%d+)")
		assert.truthy(newest or shown == "1.0", "CHANGELOG.md lacks an entry for " .. tostring(shown))
		local kind = newest and (newest:match("%.0%.0$") and 1 or newest:match("%.0$") and 2 or 3)
		local _s, count = read_file("CHANGELOG.md"):gsub("\n## ", "")
		assert.equal(newest and 1 or 0, count, "versions in CHANGELOG.md")
		if newest then assert.truthy(read_file("CHANGELOG.md"):find("## " .. newest .. " (" .. types.en[kind] .. ")", 1, true)) end
		for lang, e in pairs(entries) do
			assert.equal(shown, e.name:match(" ([%d%.]+)$"), lang .. " name")
			assert.falsy(e.description:find("<strong>v1.0.0</strong>", 1, true), lang .. " lists the first release")
			local listed = e.description:match("<h4>" .. headings[lang] .. "</h4><p><strong>(v[^<]+)</strong></p><ul>")
			assert.equal(newest and newest .. " (" .. types[lang][kind] .. ")", listed, lang .. " changelog")
			local _d, versions = e.description:gsub("<strong>v%d", "")
			assert.equal(newest and 1 or 0, versions, lang .. " versions listed")
			if newest then assert.equal(shown, newest:match("^v(%d+%.%d+)")) end
		end
	end)
	it("has spaces around parentheses in the texts", function()
		for lang, e in pairs(entries) do
			local plain = e.description:gsub("<[^>]*>", " ")
			for _, s in ipairs({ e.name, e.summary, plain }) do
				assert.falsy(s:find("[^%s]%("), lang .. ": no space before (")
				assert.falsy(s:find("%)[^%s%.,;:!%?]"), lang .. ": no space after )")
			end
		end
	end)
	it("ends German and Chinese with the AI translation note, Spanish without it", function()
		assert.truthy(info.localization.de.description:find("Mit KI übersetzt", 1, true))
		assert.truthy(info.localization.zh_CN.description:find("AI 翻译", 1, true))
		assert.falsy(info.localization.es.description:find("IA", 1, true))
	end)
	it("has at most three tags, Script Mod among them", function()
		assert.truthy(#info.tags <= 3)
		local found = false
		for _, t in ipairs(info.tags) do if t == "Script Mod" then found = true end end
		assert.truthy(found)
	end)
	it("names Kesso247 as creator", function()
		assert.equal("Kesso247", info.authors[1].name)
		assert.equal("CREATOR", info.authors[1].role)
	end)
end)

describe("files", function()
	local files = lines(list_files(DIR))
	it("uses lowercase names without spaces, and no BOM", function()
		for _, f in ipairs(files) do
			assert.truthy(f:match("^[a-z0-9_./]+$") or f:match("^[a-z0-9_./]+@2x%.tga$") or f:match("^_metadata/[0-9]+%.png$"), "bad file name " .. f)
			local head = read_file(DIR .. "/" .. f):sub(1, 3)
			assert.falsy(head == "\239\187\191", "BOM in " .. f)
		end
	end)
	it("lists every content file in _content.json", function()
		local listed = load_json("_content.json").files
		local actual = lines(list_files(DIR .. "/content"))
		table.sort(listed)
		assert.same(actual, listed)
	end)
	it("ships no scripts or executables", function()
		for _, f in ipairs(files) do
			assert.falsy(f:match("%.sh$") or f:match("%.py$") or f:match("%.exe$") or f:match("%.js$"), f)
		end
	end)
	it("points the res files at recipes the script exports", function()
		for _, f in ipairs({ "card.res.lua", "button.res.lua" }) do
			local code = read_file(DIR .. "/content/warehouse_transfer/" .. f)
			local script, field = code:match('warehouse_transfer/([%w_]+%.script)@(%w+)')
			assert.truthy(script, f)
			local M = require(MOD_ID .. "::/warehouse_transfer/" .. script .. ".lua")
			assert.truthy(M[field], f .. " -> " .. tostring(script) .. "@" .. tostring(field))
		end
	end)
end)

describe("lua", function()
	it("declares no globals but data()", function()
		for _, f in ipairs(lines(list_files(DIR .. "/content"))) do if f:match("%.lua$") then
			local code = read_file(DIR .. "/content/" .. f)
			local env = setmetatable({}, {
				__index = _G,
				__newindex = function(t, k, v)
					if k ~= "data" then error("global '" .. tostring(k) .. "' in " .. f, 2) end
					rawset(t, k, v)
				end,
			})
			local chunk = assert(load(code, "@" .. f, "t", env))
			local ok, err = pcall(chunk)
			assert.truthy(ok, tostring(err))
		end end
	end)
	it("has every window text in strings.json", function()
		local strings = load_json("strings.json").en
		for _, f in ipairs({ "window.lua", "button.script.lua", "panel_page.lua" }) do
			local src = read_file(DIR .. "/content/warehouse_transfer/" .. f)
			for key in src:gmatch('tr%("([^"]+)"') do
				assert.truthy(strings[key], "missing in strings.json: " .. key .. " (" .. f .. ")")
			end
		end
	end)
end)

describe("strings.json", function()
	local strings = load_json("strings.json")
	local LOCALES = { "en", "de", "fr", "it", "es", "nl", "ja", "ko", "pl", "pt_BR", "ru", "zh_CN", "zh_TW" }
	local function placeholders(s)
		local t = {}
		for p in s:gmatch("{%w+}") do t[#t + 1] = p end
		table.sort(t)
		return t
	end
	it("has every text in every game language, with the same placeholders", function()
		for _, lang in ipairs(LOCALES) do
			assert.truthy(strings[lang], lang .. " is missing")
			for key in pairs(strings.en) do
				local value = strings[lang][key]
				assert.truthy(value and value ~= "", lang .. " lacks: " .. key)
				assert.same(placeholders(key), placeholders(value))
			end
		end
	end)
	it("names the buttons in the descriptions as the window does", function()
		local info = load_json("_metadata/modinfo.json")
		for _, lang in ipairs({ "es", "de", "zh_CN" }) do
			local description = info.localization[lang].description
			for _, key in ipairs({ "Transfer Stock to Another Warehouse", "Transfer", "All", "All goods", "Pick on map", "Transfer what fits",
				"Empty This Warehouse", "Copy Slot Setup", "Skip", "Find a Good", "Undo Last Transfer", "Settings", "Transfer cost" }) do
				assert.truthy(description:find(strings[lang][key], 1, true), lang .. " description lacks: " .. strings[lang][key])
				if key ~= "All" and key ~= "Transfer" then
					assert.falsy(description:find(key, 1, true), lang .. " description has the English: " .. key)
				end
			end
		end
	end)
end)

describe("wrap", function()
	local wrap = require(MOD_ID .. "::/warehouse_transfer/window.lua").wrap
	it("breaks at spaces and counts letters, not bytes", function()
		assert.equal("one two\nthree", wrap("one two three", 8))
		assert.equal("один два\nтри", wrap("один два три", 8))
	end)
	it("breaks Chinese and Japanese without spaces, two columns a character", function()
		assert.equal("一二三四\n五六", wrap("一二三四五六", 8))
	end)
	it("never starts a line with closing punctuation or ends one with an opening bracket", function()
		assert.equal("一二三\n四。五", wrap("一二三四。五", 8))
		assert.equal("一二三\n（四）", wrap("一二三（四）", 8))
	end)
	it("keeps Korean words and Latin names whole", function()
		assert.equal("창고를\n선택", wrap("창고를 선택", 8))
		assert.equal("已将\nstdout.txt\n复制", wrap("已将stdout.txt复制", 8))
	end)
	it("loses no text in any language", function()
		for lang, texts in pairs(load_json("strings.json")) do
			for key, value in pairs(texts) do
				assert.equal((value:gsub("%s", "")), (wrap(value, 40):gsub("%s", "")), lang .. ": " .. key)
			end
		end
	end)
end)
