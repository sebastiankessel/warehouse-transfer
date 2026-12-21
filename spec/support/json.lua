--- A small JSON decoder for the package checks (objects, arrays, strings with \u escapes, numbers,
-- true/false/null). null decodes to json.null.
local json = { null = setmetatable({}, { __tostring = function() return "null" end }) }

local function utf8char(cp)
	if cp < 0x80 then return string.char(cp) end
	if cp < 0x800 then return string.char(0xC0 | (cp >> 6), 0x80 | (cp & 0x3F)) end
	if cp < 0x10000 then return string.char(0xE0 | (cp >> 12), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F)) end
	return string.char(0xF0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3F), 0x80 | ((cp >> 6) & 0x3F), 0x80 | (cp & 0x3F))
end

function json.decode(s)
	local i = 1
	local function ws() i = s:find("[^ \t\r\n]", i) or #s + 1 end
	local value
	local function str()
		local out = {}
		i = i + 1
		while true do
			local c = s:sub(i, i)
			if c == "" then error("unterminated string") end
			if c == '"' then i = i + 1 break end
			if c == "\\" then
				local e = s:sub(i + 1, i + 1)
				local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
				if e == "u" then
					local cp = tonumber(s:sub(i + 2, i + 5), 16)
					i = i + 6
					if cp >= 0xD800 and cp <= 0xDBFF and s:sub(i, i + 1) == "\\u" then
						local lo = tonumber(s:sub(i + 2, i + 5), 16)
						cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
						i = i + 6
					end
					out[#out + 1] = utf8char(cp)
				else
					out[#out + 1] = map[e] or e
					i = i + 2
				end
			else
				out[#out + 1] = c
				i = i + 1
			end
		end
		return table.concat(out)
	end
	function value()
		ws()
		local c = s:sub(i, i)
		if c == "{" then
			local t = {}
			i = i + 1
			ws()
			if s:sub(i, i) == "}" then i = i + 1 return t end
			while true do
				ws()
				local k = str()
				ws()
				i = i + 1 -- :
				t[k] = value()
				ws()
				local d = s:sub(i, i)
				i = i + 1
				if d == "}" then return t end
			end
		elseif c == "[" then
			local t = {}
			i = i + 1
			ws()
			if s:sub(i, i) == "]" then i = i + 1 return t end
			while true do
				t[#t + 1] = value()
				ws()
				local d = s:sub(i, i)
				i = i + 1
				if d == "]" then return t end
			end
		elseif c == '"' then return str()
		elseif s:sub(i, i + 3) == "true" then i = i + 4 return true
		elseif s:sub(i, i + 4) == "false" then i = i + 5 return false
		elseif s:sub(i, i + 3) == "null" then i = i + 4 return json.null
		else
			local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
			i = i + #num
			return tonumber(num)
		end
	end
	return value()
end

return json
