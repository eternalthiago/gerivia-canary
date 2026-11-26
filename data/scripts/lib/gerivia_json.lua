-- Gerivia: codificador JSON mínimo (para salvar snapshot e relatório da hunt idle).

Gerivia = Gerivia or {}

local function esc(s)
	return (s:gsub('[%c"\\]', function(c)
		local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
		return map[c] or string.format("\\u%04x", c:byte())
	end))
end

local function isArray(t)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
	end
	return n == #t
end

function Gerivia.toJson(v)
	local t = type(v)
	if t == "nil" then
		return "null"
	elseif t == "boolean" then
		return v and "true" or "false"
	elseif t == "number" then
		if v ~= v or v == math.huge or v == -math.huge then
			return "null"
		end
		if v == math.floor(v) then
			return string.format("%d", v)
		end
		return string.format("%.4f", v)
	elseif t == "string" then
		return '"' .. esc(v) .. '"'
	elseif t == "table" then
		local out = {}
		if isArray(v) then
			for i = 1, #v do
				out[i] = Gerivia.toJson(v[i])
			end
			return "[" .. table.concat(out, ",") .. "]"
		end
		local keys = {}
		for k in pairs(v) do
			keys[#keys + 1] = tostring(k)
		end
		table.sort(keys)
		for _, k in ipairs(keys) do
			out[#out + 1] = '"' .. esc(k) .. '":' .. Gerivia.toJson(v[k])
		end
		return "{" .. table.concat(out, ",") .. "}"
	end
	return "null"
end

-- Decodificador JSON mínimo (mensagens do HUD do bot). Devolve nil, erro se o texto for inválido.
function Gerivia.fromJson(str)
	if type(str) ~= "string" or #str > 8192 then
		return nil, "texto inválido"
	end
	local pos = 1
	local value

	local function skip()
		pos = str:find("[^ \t\r\n]", pos) or #str + 1
	end

	local function fail(msg)
		error({ json = msg .. " (posição " .. pos .. ")" }, 0)
	end

	local function readString()
		local out = {}
		pos = pos + 1
		while true do
			local c = str:sub(pos, pos)
			if c == "" then
				fail("texto sem fim")
			elseif c == '"' then
				pos = pos + 1
				return table.concat(out)
			elseif c == "\\" then
				local e = str:sub(pos + 1, pos + 1)
				local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
				if map[e] then
					out[#out + 1] = map[e]
					pos = pos + 2
				elseif e == "u" then
					local hex = str:sub(pos + 2, pos + 5)
					local code = tonumber(hex, 16)
					if not code then
						fail("\\u inválido")
					end
					if code < 0x80 then
						out[#out + 1] = string.char(code)
					elseif code < 0x800 then
						out[#out + 1] = string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
					else
						out[#out + 1] = string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
					end
					pos = pos + 6
				else
					fail("escape inválido")
				end
			else
				local j = str:find('["\\]', pos) or #str + 1
				out[#out + 1] = str:sub(pos, j - 1)
				pos = j
			end
		end
	end

	function value(depth)
		if depth > 20 then
			fail("profundidade demais")
		end
		skip()
		local c = str:sub(pos, pos)
		if c == "{" then
			local t = {}
			pos = pos + 1
			skip()
			if str:sub(pos, pos) == "}" then
				pos = pos + 1
				return t
			end
			while true do
				skip()
				if str:sub(pos, pos) ~= '"' then
					fail("esperava chave")
				end
				local k = readString()
				skip()
				if str:sub(pos, pos) ~= ":" then
					fail("esperava :")
				end
				pos = pos + 1
				t[k] = value(depth + 1)
				skip()
				local d = str:sub(pos, pos)
				pos = pos + 1
				if d == "}" then
					return t
				elseif d ~= "," then
					fail("esperava , ou }")
				end
			end
		elseif c == "[" then
			local t = {}
			pos = pos + 1
			skip()
			if str:sub(pos, pos) == "]" then
				pos = pos + 1
				return t
			end
			while true do
				t[#t + 1] = value(depth + 1)
				skip()
				local d = str:sub(pos, pos)
				pos = pos + 1
				if d == "]" then
					return t
				elseif d ~= "," then
					fail("esperava , ou ]")
				end
			end
		elseif c == '"' then
			return readString()
		elseif str:sub(pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif str:sub(pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif str:sub(pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		else
			local num = str:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
			if not num or num == "" or not tonumber(num) then
				fail("valor inválido")
			end
			pos = pos + #num
			return tonumber(num)
		end
	end

	local ok, result = pcall(function()
		local v = value(0)
		skip()
		if pos <= #str then
			fail("sobrou texto")
		end
		return v
	end)
	if ok then
		return result
	end
	return nil, type(result) == "table" and result.json or tostring(result)
end
