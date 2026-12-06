-- Gerivia: presets de cura e ataque sugeridos pelo bot (pedido do Thiago, 05/12/2026).
-- Para cada hunt e vocação o bot monta uma sugestão com o que o personagem consegue usar
-- agora: magia de cura e poções com as % certas, magias de ataque na ordem, magia de área
-- e runa, escolhendo o elemento que os monstros da hunt menos resistem.
-- Dados (magias, tiers, %): data/scripts/lib/gerivia_bot_presets.lua.
-- O painel (opcode 201) pede {"a":"preset","hunt":id} e aplica com {"a":"preset_apply",...}.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local function P()
	return Gerivia.BotPresets or {}
end

local function botCfg()
	return Gerivia.BotConfig or {}
end

local ELEMENTS = {
	physical = "COMBAT_PHYSICALDAMAGE",
	energy = "COMBAT_ENERGYDAMAGE",
	earth = "COMBAT_EARTHDAMAGE",
	fire = "COMBAT_FIREDAMAGE",
	ice = "COMBAT_ICEDAMAGE",
	holy = "COMBAT_HOLYDAMAGE",
	death = "COMBAT_DEATHDAMAGE",
}
local ELEMENT_PT = {
	physical = "físico",
	energy = "energia",
	earth = "terra",
	fire = "fogo",
	ice = "gelo",
	holy = "sagrado",
	death = "morte",
}

local function vocationBase(player)
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	if base == 0 and voc and voc.getId then
		base = voc:getId()
	end
	return base
end

-- Hunts conhecidas (as do respawn privado: valem como referência para todos) ---------

function Bot.presetHunts()
	local out = {}
	for _, h in ipairs(((Gerivia.PrivateHuntConfig or {}).hunts) or {}) do
		if type(h.id) == "string" and type(h.monsters) == "table" and #h.monsters > 0 then
			out[#out + 1] = { id = h.id, name = h.name or h.id, minLevel = tonumber(h.minLevel) or 1, monsters = h.monsters, spawnPoints = h.spawnPoints }
		end
	end
	table.sort(out, function(a, b)
		if a.minLevel ~= b.minLevel then
			return a.minLevel < b.minLevel
		end
		return a.id < b.id
	end)
	return out
end

local function findHunt(id)
	for _, h in ipairs(Bot.presetHunts()) do
		if h.id == id then
			return h
		end
	end
	return nil
end

-- Hunt sugerida: a sala privada escolhida; senão a de maior nível mínimo que o personagem já tem.
function Bot.presetDefaultHunt(player)
	local PH = Gerivia.PrivateHunt
	local chosen = PH and PH.chosen and PH.chosen(player)
	if chosen and chosen.id and findHunt(chosen.id) then
		return chosen.id
	end
	local level, best = player:getLevel(), nil
	for _, h in ipairs(Bot.presetHunts()) do
		if h.minLevel <= level then
			best = h
		end
	end
	best = best or Bot.presetHunts()[1]
	return best and best.id or nil
end

-- Quanto do dano de cada elemento chega nos monstros da hunt (1 = tudo, 0 = imune) ------

local function bitIndex(value)
	for i = 0, 31 do
		if 2 ^ i == value then
			return i
		end
	end
	return nil
end

local factorCache = {}
local function elementFactor(monsters, el)
	local key = table.concat(monsters, ";") .. "|" .. el
	if factorCache[key] then
		return factorCache[key]
	end
	local combat = _G[ELEMENTS[el] or ""]
	local total, count = 0, 0
	for _, name in ipairs(monsters) do
		local mt = MonsterType and MonsterType(name)
		if mt and combat then
			local f = 1
			local ok, list = pcall(function()
				return mt:getElementList()
			end)
			if ok and type(list) == "table" and tonumber(list[combat]) then
				f = (100 - tonumber(list[combat])) / 100
			end
			local okI, imm = pcall(function()
				return mt:combatImmunities()
			end)
			local idx = bitIndex(combat)
			if okI and type(imm) == "table" and idx and (imm[idx] == 1 or imm[idx] == true) then
				f = 0
			end
			total, count = total + math.max(0, f), count + 1
		end
	end
	local result = count > 0 and total / count or 1
	factorCache[key] = result
	return result
end
Bot.presetElementFactor = elementFactor

-- Monta a sugestão ------------------------------------------------------------------------

local function bestPotion(player, list, value)
	local best, bestValue = nil, -1
	for name, range in pairs(list or {}) do
		local v = (tonumber(range[1]) or 0) + (tonumber(range[2]) or 0)
		if v > bestValue and not Bot.potionProblem(player, name) then
			best, bestValue = name, v
		elseif v == bestValue and best and name < best and not Bot.potionProblem(player, name) then
			best = name
		end
	end
	return best
end

local function rank(player, candidates, monsters, usable)
	local out = {}
	for _, c in ipairs(candidates or {}) do
		if usable(c) then
			local f = elementFactor(monsters, c.el)
			out[#out + 1] = { key = c.w or c.name, el = c.el, factor = f, score = (c.tier or 1) * f, tier = c.tier or 1 }
		end
	end
	table.sort(out, function(a, b)
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.key < b.key
	end)
	-- tira o que o monstro resiste muito, se sobrar outra opção
	local minF = P().minElementFactor or 0.5
	local good = {}
	for _, r in ipairs(out) do
		if r.factor >= minF then
			good[#good + 1] = r
		end
	end
	if #good > 0 then
		return good
	end
	-- tudo resistido: fica o menos ruim, mas nada com imunidade total
	local any = {}
	for _, r in ipairs(out) do
		if r.factor > 0 then
			any[#any + 1] = r
		end
	end
	return any
end

local function pct(n)
	return math.max(1, math.min(P().maxPercent or 90, math.floor(n + 0.5)))
end

local function elementNote(r)
	if r.el == "physical" or math.abs(r.factor - 1) < 0.05 then
		return ""
	end
	local diff = math.floor((r.factor - 1) * 100 + 0.5)
	return string.format(" (%s %s%d%%)", ELEMENT_PT[r.el] or r.el, diff > 0 and "+" or "", diff)
end

function Bot.preset(player, huntId)
	local hunt = huntId and findHunt(huntId) or findHunt(Bot.presetDefaultHunt(player) or "")
	if not hunt then
		return nil, "Hunt desconhecida."
	end
	local voc = vocationBase(player)
	local p = P()
	local level = player:getLevel()
	local margin = level - hunt.minLevel
	local hard = margin < (p.hardMargin or 15)
	local base = (p.heal or {})[voc] or { spell = 80, potion = 50, mana = 40 }
	local extra = hard and (p.hardExtra or 10) or 0

	local notes = {}
	if margin < 0 then
		notes[#notes + 1] = string.format("Hunt para nível %d+: você é nível %d. Cuidado.", hunt.minLevel, level)
	elseif hard then
		notes[#notes + 1] = "Hunt puxada para o seu nível: cura mais cedo e ataque balanceado."
	end

	-- Cura -------------------------------------------------------------------------------
	local function firstUsable(list)
		for _, w in ipairs(list or {}) do
			if Bot.canUseSpell(player, w) then
				return w
			end
		end
		return nil
	end
	-- cura em camadas: forte = a melhor que o personagem tem; leve = a mais barata da lista leve
	local healSpell = firstUsable((p.healSpells or {})[voc])
	local lightSpell = firstUsable((p.lightHealSpells or {})[voc])
	if lightSpell == healSpell then
		lightSpell = nil
	end
	local healthPotion = bestPotion(player, botCfg().healthPotions, "health")
	local manaPotion = bestPotion(player, botCfg().manaPotions, "mana")
	local spellAt, potionAt, manaAt = pct(base.spell + extra), pct(base.potion + extra), pct(base.mana + (hard and 5 or 0))
	local heavyAt = pct(((p.heavyHeal or {})[voc] or 50) + extra)
	if not healSpell then
		-- sem magia de cura: a poção vira a cura principal
		potionAt = pct(base.potion + 15 + extra)
	end
	if healSpell and not lightSpell then
		heavyAt = spellAt -- só uma magia: ela cura desde o limite de cima
	end
	potionAt = math.min(potionAt, math.max(1, heavyAt - 5))
	-- ordem das regras = prioridade: poção (emergência), magia forte, magia leve
	local rules, healLines = {}, {}
	if healthPotion then
		rules[#rules + 1] = { kind = "health", name = healthPotion, pct = potionAt, enabled = true }
	end
	if healSpell then
		rules[#rules + 1] = { kind = "spell", name = healSpell, pct = heavyAt, enabled = true }
	end
	if lightSpell then
		rules[#rules + 1] = { kind = "spell", name = lightSpell, pct = spellAt, enabled = true }
		healLines[#healLines + 1] = string.format("Magia %s com vida abaixo de %d%%", lightSpell, spellAt)
	end
	if healSpell then
		healLines[#healLines + 1] = string.format("Magia %s com vida abaixo de %d%%", healSpell, heavyAt)
	end
	if healthPotion then
		healLines[#healLines + 1] = string.format("%s com vida abaixo de %d%%", healthPotion, potionAt)
	end
	if manaPotion then
		rules[#rules + 1] = { kind = "mana", name = manaPotion, pct = manaAt, enabled = true }
		healLines[#healLines + 1] = string.format("%s com mana abaixo de %d%%", manaPotion, manaAt)
	end
	local heal = {
		healRules = rules,
		healSpell = lightSpell or healSpell or "",
		healSpellAt = (lightSpell or healSpell) and spellAt or 0,
		healPotion = healthPotion or "",
		healAt = healthPotion and potionAt or 0,
		manaPotion = manaPotion or "",
		manaAt = manaPotion and manaAt or 0,
	}

	-- Ataque ------------------------------------------------------------------------------
	local function spellOk(c)
		return Bot.canUseSpell(player, c.w)
	end
	local singles = rank(player, (p.single or {})[voc], hunt.monsters, spellOk)
	-- magia de iniciante (tier 1) só entra se não houver outra de verdade
	if singles[1] and singles[1].tier >= 2.5 then
		local kept = {}
		for _, r in ipairs(singles) do
			if r.tier > 1.5 then
				kept[#kept + 1] = r
			end
		end
		singles = kept
	end
	local max = math.min(p.maxSingle or 3, botCfg().maxAttackSpells or 3)
	local attackSpells, attackLines = {}, {}
	for i = 1, math.min(max, #singles) do
		attackSpells[i] = singles[i].key
	end
	if #attackSpells > 0 then
		local parts = {}
		for i = 1, #attackSpells do
			parts[i] = singles[i].key .. elementNote(singles[i])
		end
		attackLines[#attackLines + 1] = "Magias: " .. table.concat(parts, ", ")
	else
		attackLines[#attackLines + 1] = "Sem magia de ataque ainda: ataca com a arma."
	end
	local areas = rank(player, (p.area or {})[voc], hunt.monsters, spellOk)
	local areaSpell = areas[1] and areas[1].key or ""
	local areaMin = (p.areaMin or {})[voc] or 3
	-- spawn pequeno: área menor pode sair com 2; as grandes (UE e afins, tier 5+) só com 3+
	if (tonumber(hunt.spawnPoints) or 99) <= 3 and not (areas[1] and (areas[1].tier or 0) >= 5) then
		areaMin = math.max(2, areaMin - 1)
	end
	if areaSpell ~= "" then
		attackLines[#attackLines + 1] = string.format("Área: %s%s com %d+ monstros", areaSpell, elementNote(areas[1]), areaMin)
	end
	local attackRune = ""
	if (p.runeVocations or {})[voc] then
		local runes = rank(player, p.runes, hunt.monsters, function(c)
			return Bot.isAttackRune == nil or Bot.isAttackRune(c.name)
		end)
		for _, r in ipairs(runes) do
			if not (Bot.supplyProblem and Bot.supplyProblem(player, r.key)) then
				attackRune = r.key
				attackLines[#attackLines + 1] = "Runa: " .. r.key .. elementNote(r)
				break
			end
		end
	end
	local fightMode = hard and "balanced" or "offensive"
	attackLines[#attackLines + 1] = "Modo " .. (hard and "balanceado" or "ofensivo") .. ", movimento automático pela vocação"
	local attack = {
		attackSpells = attackSpells,
		areaSpell = areaSpell,
		areaMinMonsters = areaMin,
		attackRune = attackRune,
		fightMode = fightMode,
		chaseMode = "auto",
	}

	return {
		hunt = hunt.id,
		huntName = hunt.name,
		minLevel = hunt.minLevel,
		hard = hard,
		heal = heal,
		attack = attack,
		healLines = healLines,
		attackLines = attackLines,
		notes = notes,
	}
end

-- Aplica a sugestão (part = "heal", "attack" ou "all") pelas mesmas validações do painel.
function Bot.applyPreset(player, huntId, part)
	if part ~= "heal" and part ~= "attack" and part ~= "all" then
		return false, "Parte inválida."
	end
	local preset, err = Bot.preset(player, huntId)
	if not preset then
		return false, err
	end
	local Hud = Gerivia.BotHud
	local function apply(values, order)
		for _, k in ipairs(order) do
			local ok, e = Hud.apply(player, k, values[k])
			if not ok then
				return false, e
			end
		end
		return true
	end
	if part ~= "attack" then
		local ok, e = apply(preset.heal, { "healSpell", "healSpellAt", "healPotion", "healAt", "manaPotion", "manaAt", "healRules" })
		if not ok then
			return false, e
		end
		Bot.set(player, "healEnabled", 1)
		Bot.set(player, "manaEnabled", 1)
	end
	if part ~= "heal" then
		local ok, e = apply(preset.attack, { "attackSpells", "areaSpell", "areaMinMonsters", "attackRune", "fightMode", "chaseMode" })
		if not ok then
			return false, e
		end
		Bot.set(player, "attackEnabled", 1)
	end
	return true, preset
end
