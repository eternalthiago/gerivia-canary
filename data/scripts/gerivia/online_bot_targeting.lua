-- Gerivia: regras por monstro e magia pelo elemento do alvo (pedido do Thiago, 05/12/2026).
-- Regras: "nome=prioridade;..." na chave monsterRules. Prioridade 1 a 5 (5 ataca primeiro);
-- 0 = não atacar. Monstro sem regra = 1. A prioridade vem antes de "mais perto"/"menor vida".
-- smartElement: entre as magias escolhidas, usa primeiro a que o monstro da vez menos resiste
-- (e pula a que ele é imune). Elementos das magias: lib/gerivia_bot_presets.lua.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local MAX_RULES = 30

function Bot.parseMonsterRules(str)
	local out = {}
	for name, prio in string.gmatch(str or "", "([^=;]+)=(%d)") do
		out[name:lower()] = math.max(0, math.min(5, tonumber(prio)))
	end
	return out
end

function Bot.encodeMonsterRules(map)
	local names = {}
	for name in pairs(map) do
		names[#names + 1] = name
	end
	table.sort(names)
	local parts = {}
	for _, n in ipairs(names) do
		parts[#parts + 1] = n .. "=" .. map[n]
	end
	return table.concat(parts, ";")
end

local rulesCache, current = {}, {}
function Bot.useMonsterRules(s)
	local str = s.monsterRules or ""
	local r = rulesCache[str]
	if not r then
		r = Bot.parseMonsterRules(str)
		rulesCache[str] = r
	end
	current = r
end

function Bot.monsterPriority(name)
	local p = current[(name or ""):lower()]
	return p == nil and 1 or p
end

-- elemento de cada magia e runa (dos presets)
local elementOf
local function elements()
	if elementOf then
		return elementOf
	end
	elementOf = {}
	local P = Gerivia.BotPresets or {}
	for _, group in ipairs({ P.single or {}, P.area or {} }) do
		for _, list in pairs(group) do
			for _, c in ipairs(list) do
				elementOf[c.w] = c.el
			end
		end
	end
	for _, r in ipairs(P.runes or {}) do
		elementOf[r.name] = r.el
	end
	return elementOf
end
Bot.spellElement = function(words)
	return elements()[words]
end

-- devolve as magias reordenadas pelo dano que chega no alvo (ordem do jogador como desempate)
function Bot.orderByElement(spells, target)
	if not Bot.presetElementFactor or #spells < 2 then
		return spells
	end
	local name = target:getName()
	local ranked = {}
	for i, w in ipairs(spells) do
		local el = elements()[w]
		local f = el and Bot.presetElementFactor({ name }, el) or 1
		if f > 0 then
			ranked[#ranked + 1] = { w = w, f = f, i = i }
		end
	end
	if #ranked == 0 then
		return spells
	end
	table.sort(ranked, function(a, b)
		if math.abs(a.f - b.f) > 0.05 then
			return a.f > b.f
		end
		return a.i < b.i
	end)
	local out = {}
	for i, r in ipairs(ranked) do
		out[i] = r.w
	end
	return out
end

-- Painel -----------------------------------------------------------------------------------

Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.targeting = {
	keys = { monsterRule = true, smartElement = true },
	settings = function(player, s)
		local list = {}
		for name, prio in pairs(Bot.parseMonsterRules(s.monsterRules)) do
			list[#list + 1] = { name = name, prio = prio }
		end
		table.sort(list, function(a, b)
			if a.prio ~= b.prio then
				return a.prio > b.prio
			end
			return a.name < b.name
		end)
		return { monsterRules = list, smartElement = (tonumber(s.smartElement) or 0) ~= 0 }
	end,
	options = function()
		return { maxMonsterRules = MAX_RULES }
	end,
	apply = function(player, key, value)
		if key == "smartElement" then
			if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
				return false, "Valor inválido."
			end
			Bot.set(player, key, (value == true or value == 1) and 1 or 0)
			return true
		end
		-- monsterRule: { name = "dragon", prio = 0..5 | nil (tira a regra) }
		if type(value) ~= "table" or type(value.name) ~= "string" then
			return false, "Regra inválida."
		end
		local name = value.name:lower():gsub("^%s+", ""):gsub("%s+$", "")
		if name == "" or #name > 40 or name:find("[=;]") then
			return false, "Nome de monstro inválido."
		end
		if MonsterType and not MonsterType(name) then
			return false, "Monstro desconhecido: " .. name .. "."
		end
		local map = Bot.parseMonsterRules(Bot.getSettings(player).monsterRules)
		if value.prio == nil then
			map[name] = nil
		else
			local p = tonumber(value.prio)
			if not p or p < 0 or p > 5 or p % 1 ~= 0 then
				return false, "Prioridade de 0 a 5."
			end
			local count = 0
			for _ in pairs(map) do
				count = count + 1
			end
			if map[name] == nil and count >= MAX_RULES then
				return false, "Máximo de " .. MAX_RULES .. " regras."
			end
			map[name] = p
		end
		Bot.set(player, "monsterRules", Bot.encodeMonsterRules(map))
		return true
	end,
}
