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
			out[#out + 1] = { id = h.id, name = h.name or h.id, minLevel = tonumber(h.minLevel) or 1, monsters = h.monsters, spawnPoints = h.spawnPoints, partyOnly = h.partyOnly }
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

-- Cartões da sugestão (07/12, pedido do Thiago: "está tudo texto"): o painel desenha cada
-- magia, poção, runa e munição com ícone, nome e um número em destaque.
-- { g = "heal"|"attack"|"refill", k = "spell"|"item"|"info", w = palavras, id = item,
--   name = nome, v = número em destaque, s = legenda do número, el = elemento, tip = papel }
local function itemIdOf(name)
	local ids = Bot.itemIdsByName and Bot.itemIdsByName(name)
	if type(ids) == "table" and ids[1] then
		return ids[1]
	end
	local t = ItemType and ItemType(name)
	return t and t.getId and t:getId() or 0
end
Bot.presetItemId = itemIdOf

local function elementTag(r)
	if not r or r.el == "physical" or math.abs((r.factor or 1) - 1) < 0.05 then
		return nil
	end
	local diff = math.floor((r.factor - 1) * 100 + 0.5)
	return string.format("%s %s%d%%", ELEMENT_PT[r.el] or r.el, diff > 0 and "+" or "", diff)
end

-- Munição (07/12): a de mais dano (ataque físico + elemento, pelo que os monstros da hunt
-- resistem) entre as que servem para a arma na mão e o nível. Empate: a mais barata.
local ELEMENT_BY_COMBAT
local function elementOf(combat)
	if not ELEMENT_BY_COMBAT then
		ELEMENT_BY_COMBAT = {}
		for el, c in pairs(ELEMENTS) do
			if _G[c] then
				ELEMENT_BY_COMBAT[_G[c]] = el
			end
		end
	end
	return ELEMENT_BY_COMBAT[combat]
end

function Bot.presetAmmo(player, monsters)
	local want, weapon = Bot.ammoWeapon(player)
	local best
	for _, e in ipairs(Bot.usableSupplies(player, "ammo")) do
		if not e.presetSkip and Bot.ammoFits(e.item, want) then
			local t = ItemType(e.item)
			local f = elementFactor(monsters, "physical")
			local r = { key = e.item, el = "physical", factor = f, price = e.price or 0 }
			r.score = (tonumber(t.getAttack and t:getAttack()) or 0) * f
			local elDmg = tonumber(t.getElementDamage and t:getElementDamage()) or 0
			local el = elDmg > 0 and elementOf(t:getElementType())
			if el then
				r.el, r.factor = el, elementFactor(monsters, el)
				r.score = r.score + elDmg * r.factor
			end
			if not best or r.score > best.score or (r.score == best.score and r.price < best.price) then
				best = r
			end
		end
	end
	return best, weapon, want
end

-- Cura calculada ----------------------------------------------------------------------------

-- Dano dos monstros a cada 2 s: médio (chance x média de cada ataque) e de um turno ruim
-- (mordida e o maior ataque acertando juntos). Fica o do monstro mais perigoso da hunt.
local dangerCache = {}
function Bot.huntDanger(monsters)
	local key = table.concat(monsters or {}, ";")
	if dangerCache[key] then
		return dangerCache[key]
	end
	local avg, bad = 0, 0
	for _, name in ipairs(monsters or {}) do
		local mt = MonsterType and MonsterType(name)
		local ok, list = pcall(function()
			return mt and mt:getAttackList()
		end)
		if ok and type(list) == "table" then
			local a, melee, biggest = 0, 0, 0
			for _, atk in ipairs(list) do
				local lo, hi = math.abs(tonumber(atk.minCombatValue) or 0), math.abs(tonumber(atk.maxCombatValue) or 0)
				local maxv = math.max(lo, hi)
				if (tonumber(atk.maxCombatValue) or 0) < 0 or (tonumber(atk.minCombatValue) or 0) < 0 then
					local every = 2000 / math.max(1000, tonumber(atk.speed) or 2000)
					local chance = math.min(100, math.max(0, tonumber(atk.chance) or 100)) / 100
					a = a + chance * (lo + hi) / 2 * every
					if (tonumber(atk.isMelee) or 0) == 1 or atk.isMelee == true then
						melee = math.max(melee, maxv)
					else
						biggest = math.max(biggest, maxv)
					end
				end
			end
			avg, bad = math.max(avg, a), math.max(bad, melee + biggest)
		end
	end
	local r = { avg = avg, bad = bad }
	dangerCache[key] = r
	return r
end

local function healAmount(f, level, ml)
	local lo = (f.lv or 0) * level + f.min[1] * ml + f.min[2]
	local hi = (f.lv or 0) * level + f.max[1] * ml + f.max[2]
	return math.floor(lo), math.floor(hi)
end
Bot.presetHealAmount = healAmount

local function spellMana(words)
	local sp = words and words ~= "" and Spell(words)
	local m = sp and sp.mana and tonumber(sp:mana()) or 0
	return m or 0, sp
end

-- Poção de mana (08/12, Thiago): "sempre acima de 50% idealmente, desde que a poção não deixe a
-- mana em 100%" e "sem deixar sem mana para recuperar vida". Devolve o % e a reserva em %.
-- reserva = healCasts magias principais + 1 de emergência, ou cura + o ataque mais caro, o maior.
-- 11/12 (Thiago, knight 125 com strong mana em 87%): o "não encher" vence a reserva. O bot só bebe
-- quando falta a média da poção (Bot.manaPotionNeed), então um % acima disso não adianta nada.
-- minPct: mínimo da sugestão (hunt em party: 70%, Gerivia.Config.party.partyManaAt)
function Bot.presetManaAt(player, manaPotion, base, plan, atkCost, minPct)
	local mm = P().manaMath or {}
	local maxMana = math.max(1, player:getMaxMana())
	local pot = (botCfg().manaPotions or {})[manaPotion or ""]
	local potAvg = pot and ((pot[1] + pot[2]) / 2) or 0
	local want = math.max(minPct or mm.min or 50, (base and base.mana) or 0)
	if mm.highLevel and player:getLevel() >= mm.highLevel then
		want = math.max(want, mm.highMin or 70)
	end
	local at = math.min(want, 100 - 100 * potAvg / maxMana)
	local noWaste = pot and Bot.manaNoWastePct(player, manaPotion) or 100
	local main, emergency = plan and plan.main, plan and plan.emergency
	local heal = main and main.mana or 0
	local reserve = heal * (mm.healCasts or 2) + (emergency and emergency.mana or 0)
	-- a conferência do assistente usa a cura mais cara + o ataque mais caro: a sugestão não pode falhar nela
	local dearest = heal
	for _, c in ipairs({ emergency or false, plan and plan.light or false }) do
		if c then dearest = math.max(dearest, c.mana or 0) end
	end
	reserve = math.max(reserve, dearest + (atkCost or 0))
	local reservePct = math.ceil(reserve * 100 / maxMana)
	at = math.min(math.max(at, reservePct), noWaste)
	return math.max(1, math.min(mm.max or 95, math.floor(at))), reservePct
end

-- Escolhe as magias de cura pela conta: principal = a de mais vida por mana que cobre o dano
-- médio; leve = mais barata para dano pequeno; emergência = a mais forte, no ponto em que um
-- turno ruim ainda não mata.
function Bot.presetHealPlan(player, hunt, voc, hard)
	local p, m = P(), (P().healMath or {})
	local level, ml = player:getLevel(), player:getMagicLevel()
	local maxHp = math.max(1, player:getMaxHealth())
	local attackers = (m.attackers or 2) + (hard and 1 or 0)
	local d = Bot.huntDanger(hunt.monsters)
	local need = d.avg > 0 and d.avg * attackers or maxHp * 0.05
	local burst = d.bad > 0 and (d.bad + (attackers - 1) * d.avg) or need * 2
	local seen, cands = {}, {}
	for _, list in ipairs({ (p.healSpells or {})[voc] or {}, (p.lightHealSpells or {})[voc] or {} }) do
		for _, w in ipairs(list) do
			local f = (p.healFormulas or {})[w]
			if not seen[w] and f and Bot.canUseSpell(player, w) then
				seen[w] = true
				local lo, hi = healAmount(f, level, ml)
				local spell = Spell(w)
				local mana = math.max(1, tonumber(spell and spell.mana and spell:mana()) or 1)
				local avg = (lo + hi) / 2
				cands[#cands + 1] = { w = w, min = lo, avg = math.floor(avg), mana = mana, ratio = math.min(avg, maxHp) / mana, long = (f.cooldownMs or 0) > 2000 }
			end
		end
	end
	local plan = { maxHp = maxHp, attackers = attackers, need = math.floor(need), burst = math.floor(burst), dangerPct = math.floor(burst * 100 / maxHp + 0.5) }
	-- 19/12 (Thiago: "healing pra magos, exura com 90%, exura gran com 70% e exura vita com 50%,
	-- os que já tiverem level pra essas magias"): sorcerer e druid usam os % fixos de mageFixedHeal
	local fixed = (voc == 1 or voc == 2) and m.mageFixedHeal
	if fixed then
		local got = {}
		for _, c in ipairs(cands) do
			if fixed[c.w] then
				c.pct = fixed[c.w]
				got[#got + 1] = c
			end
		end
		if #got > 0 then
			table.sort(got, function(a, b) return a.pct < b.pct end)
			if #got == 1 then
				plan.main = got[1]
			elseif #got == 2 then
				plan.main, plan.light = got[1], got[2]
			else
				plan.emergency, plan.main, plan.light = got[1], got[2], got[#got]
			end
			if plan.emergency then plan.emergency.role = "emergency" end
			plan.main.role = "main"
			if plan.light then plan.light.role = "light" end
			return plan
		end
	end
	local main
	for _, c in ipairs(cands) do
		if not c.long and c.avg >= need and (not main or c.ratio > main.ratio or (c.ratio == main.ratio and c.mana < main.mana)) then
			main = c
		end
	end
	if not main then
		for _, c in ipairs(cands) do
			if not c.long and (not main or c.avg > main.avg) then
				main = c
			end
		end
	end
	if not main then
		return plan
	end
	-- 13/12: o teto pode vir quebrado (limite do "não desperdiçar") e o % saía 30.007 para a
	-- exura gran ico; o % é sempre inteiro (as regras de cura gravam só dígitos)
	local function clamp(v, lo, hi)
		return math.floor(math.max(lo, math.min(hi, math.floor(v + 0.5))))
	end
	local noWaste = m.noWaste or 0.8
	local hardUp = hard and (p.hardExtra or 5) or 0
	-- mago com exura/exura infir: cura barata e pouca vida, mantém a vida cheia (exceção do Thiago)
	local mage = Bot.spellHealVocation and Bot.spellHealVocation(player)
	local function early(c)
		return mage and (m.mageLight or {})[c.w] and true or false
	end
	-- limite que não desperdiça: entra quando falta noWaste x a cura (em % da vida)
	local function noWasteAt(c, nw)
		return 100 - (nw or noWaste) * 100 * math.min(c.avg, maxHp) / maxHp
	end
	main.role = "main"
	if early(main) then
		main.pct = clamp(noWasteAt(main, m.mageLightNoWaste or 0.5) + hardUp, m.mainMin or 55, m.mageLightMax or 90)
	else
		main.pct = clamp(noWasteAt(main) + hardUp, m.mainMin or 55, m.mainMax or 80)
	end
	local emergency
	for _, c in ipairs(cands) do
		if c ~= main and c.avg >= main.avg * (m.emergencyRatio or 1.25) and (not emergency or c.avg > emergency.avg) then
			emergency = c
		end
	end
	if emergency then
		emergency.role = "emergency"
		-- não desperdiçar também na emergência; mas a magia que cura mais que o espaço todo
		-- (conta abaixo do piso) fica pelo perigo: sobrecurar aqui é melhor que morrer
		local nw = noWasteAt(emergency)
		if nw < (m.emergencyMin or 25) then
			nw = 100
		end
		local top = math.min(m.emergencyMax or 50, main.pct - (m.gap or 10), nw)
		emergency.pct = clamp(plan.dangerPct + 5, m.emergencyMin or 25, math.max(m.emergencyMin or 25, top))
		if main.pct < emergency.pct + (m.gap or 10) then
			main.pct = math.min(early(main) and (m.mageLightMax or 90) or (m.mainMax or 80), emergency.pct + (m.gap or 10))
		end
	end
	local light
	for _, c in ipairs(cands) do
		if c ~= main and c ~= emergency and not c.long and c.mana < main.mana and c.ratio > main.ratio
			and c.avg * 100 / maxHp >= (m.lightMinPct or 5) and (not light or c.ratio > light.ratio) then
			light = c
		end
	end
	-- 13/12 (Thiago, paladin 76 só com exura gran san): quando a principal já é a mais eficiente,
	-- nenhuma magia rende mais por mana e a cura ficava numa camada só. Camada intermediária: a
	-- mais forte entre as mais baratas que ainda curam o mínimo (ex.: exura san antes da gran san).
	if not light and not emergency then
		for _, c in ipairs(cands) do
			if c ~= main and not c.long and c.mana < main.mana and c.avg < main.avg
				and c.avg * 100 / maxHp >= (m.lightMinPct or 5) and (not light or c.avg > light.avg) then
				light = c
			end
		end
	end
	if light then
		light.role = "light"
		if early(light) then
			light.pct = clamp(noWasteAt(light, m.mageLightNoWaste or 0.5), main.pct + 5, m.mageLightMax or 90)
		else
			light.pct = clamp(noWasteAt(light), main.pct + 5, m.lightMax or 85)
		end
		if light.pct <= main.pct then
			light = nil
		end
	end
	plan.main, plan.light, plan.emergency = main, light, emergency
	return plan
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
	local extra = hard and (p.hardExtra or 5) or 0

	local notes = {}
	if margin < 0 then
		notes[#notes + 1] = string.format("Hunt para nível %d+: você é nível %d. Cuidado.", hunt.minLevel, level)
	elseif hard then
		notes[#notes + 1] = "Hunt puxada para o seu nível: cura mais cedo e ataque balanceado."
	end

	-- Cura -------------------------------------------------------------------------------
	local healthPotion = bestPotion(player, botCfg().healthPotions, "health")
	-- 16/12 (Thiago: "pra magos, uh não é melhor do que health potion? qnd já for x level e y magic
	-- level que vá recuperar mais"): druid e sorcerer trocam a poção de vida pela UH quando ela cura
	-- mais (cura da UH sobe com nível e magic level; a poção do mago é fixa)
	local healKind = "health"
	if (voc == 1 or voc == 2) and (p.mageUh ~= false) then
		local uh = p.mageUhRune or "ultimate healing rune"
		local pot = (botCfg().healthPotions or {})[healthPotion or ""]
		local potAvg = pot and ((pot[1] + pot[2]) / 2) or 0
		local uhAvg = player:getLevel() * 0.2 + player:getMagicLevel() * 9.85 + 66
		if not (Bot.supplyProblem and Bot.supplyProblem(player, uh)) and uhAvg > potAvg then
			healthPotion, healKind = uh, "rune"
		end
	end
	local manaPotion = bestPotion(player, botCfg().manaPotions, "mana")
	local plan = Bot.presetHealPlan(player, hunt, voc, hard)
	local main, light, emergency = plan.main, plan.light, plan.emergency
	local mage = Bot.spellHealVocation and Bot.spellHealVocation(player)
	local potionAt
	if not main then
		potionAt = pct(base.potion + 15 + extra) -- sem magia de cura: a poção vira a cura principal
	elseif mage then
		-- mago: poção só sem mana para a magia (o bot já pula); fica no limite da emergência
		potionAt = emergency and emergency.pct or math.max(1, main.pct - 15)
		potionAt = math.max((P().healMath or {}).potionMin or 25, potionAt)
	else
		local pot = (botCfg().healthPotions or {})[healthPotion or ""]
		local potAvg = pot and ((pot[1] + pot[2]) / 2) or 0
		-- 08/12: o "não desperdiçar" é teto, não piso (antes math.max: paladin com pouca vida e
		-- poção forte ia a 85%). Poção forte para pouca vida fica em potionMin.
		local hm = P().healMath or {}
		potionAt = pct(math.min(base.potion + extra, 100 - (hm.noWaste or 0.8) * 100 * potAvg / plan.maxHp))
		potionAt = math.max(hm.potionMin or 25, math.min(potionAt, math.max(1, main.pct - 5)))
	end
	if plan.dangerPct >= ((P().healMath or {}).dangerNotePct or 60) then
		notes[#notes + 1] = string.format("Hunt perigosa para a sua vida: um turno ruim de %d monstros tira até %d%% (%d de %d). Cura forte mais cedo.",
			plan.attackers, plan.dangerPct, plan.burst, plan.maxHp)
	end
	-- ordem das regras = prioridade: poção, emergência, principal, leve
	local rules, healLines = {}, {}
	if healthPotion then
		rules[#rules + 1] = { kind = healKind, name = healthPotion, pct = potionAt, enabled = true }
	end
	local byPriority, byLine = {}, {}
	local tiers = { emergency or false, main or false, light or false }
	for i = 1, 3 do
		if tiers[i] then byPriority[#byPriority + 1] = tiers[i] end
	end
	for i = #byPriority, 1, -1 do byLine[#byLine + 1] = byPriority[i] end
	for _, sp in ipairs(byPriority) do
		rules[#rules + 1] = { kind = "spell", name = sp.w, pct = sp.pct, enabled = true }
	end
	local ROLE = { emergency = "emergência", main = "cura principal", light = "dano pequeno" }
	local cards = {}
	for _, sp in ipairs(byLine) do
		healLines[#healLines + 1] = string.format("Magia %s com vida abaixo de %d%% (%s, cura ~%d por %d de mana)", sp.w, sp.pct, ROLE[sp.role], sp.avg, sp.mana)
		cards[#cards + 1] = { g = "heal", k = "spell", w = sp.w, name = sp.w, v = sp.pct .. "%", s = "vida", tip = ROLE[sp.role] }
	end
	if healthPotion then
		healLines[#healLines + 1] = string.format("%s com vida abaixo de %d%%%s", healthPotion, potionAt, healKind == "rune" and " (cura mais que a poção no seu nível)" or ((mage and main) and " (só sem mana para magia)" or ""))
		cards[#cards + 1] = { g = "heal", k = "item", id = itemIdOf(healthPotion), name = healthPotion, v = potionAt .. "%", s = "vida", tip = healKind == "rune" and "runa" or ((mage and main) and "sem mana" or "poção") }
	end
	-- poção de mana: o % sai depois do ataque (a reserva conta a magia de ataque mais cara)
	local manaRule, manaCard, manaLine
	if manaPotion then
		manaRule = { kind = "mana", name = manaPotion, pct = 0, enabled = true }
		rules[#rules + 1] = manaRule
		healLines[#healLines + 1] = ""
		manaLine = #healLines
		manaCard = { g = "heal", k = "item", id = itemIdOf(manaPotion), name = manaPotion, s = "mana", tip = "poção" }
		cards[#cards + 1] = manaCard
	end
	local heal = {
		healRules = rules,
		healSpell = main and main.w or "",
		healSpellAt = main and main.pct or 0,
		healPotion = healKind == "health" and healthPotion or "",
		healAt = (healKind == "health" and healthPotion) and potionAt or 0,
		manaPotion = manaPotion or "",
		manaAt = 0,
	}

	-- Ataque ------------------------------------------------------------------------------
	local function spellOk(c)
		return Bot.canUseSpell(player, c.w)
	end
	local singles = rank(player, (p.single or {})[voc], hunt.monsters, spellOk)
	-- magia de iniciante (tier 1) vem depois das de verdade; 08/12 (Thiago): mas entra para completar
	-- as vagas, porque mais magias sobem o magic level e poupam runa
	if singles[1] and singles[1].tier >= 2.5 then
		local strong, weak = {}, {}
		for _, r in ipairs(singles) do
			if r.tier > 1.5 then
				strong[#strong + 1] = r
			else
				weak[#weak + 1] = r
			end
		end
		for _, r in ipairs(weak) do
			strong[#strong + 1] = r
		end
		singles = strong
	end
	local max = math.min(p.maxSingle or 3, botCfg().maxAttackSpells or 3)
	local areas = rank(player, (p.area or {})[voc], hunt.monsters, spellOk)
	-- 13/12 (Thiago, knight Lac só com exori gran): a segunda magia de área entra na lista de
	-- ataque, na frente. O bot só usa área da lista com 2+ monstros (Bot.spellRule), e ela tem
	-- recarga própria: com o grupo junto sai exori gran e exori, sozinho segue nas de alvo único.
	-- Lista cheia: troca a última de alvo único se a área for mais forte.
	local areaMin = (p.areaMin or {})[voc] or 3
	-- spawn pequeno: área menor pode sair com 2; as grandes (UE e afins, tier 5+) só com 3+
	if (tonumber(hunt.spawnPoints) or 99) <= 3 and not (areas[1] and (areas[1].tier or 0) >= 5) then
		areaMin = math.max(2, areaMin - 1)
	end
	local area2 = areas[2]
	if area2 and (area2.tier or 0) < (p.secondAreaMinTier or 3) then
		area2 = nil
	end
	if area2 and math.min(max, #singles) >= max then
		local last = singles[max]
		if last and (last.score or 0) >= (area2.score or 0) then
			area2 = nil
		end
	end
	-- Beam (16/12, Thiago: "os magos devem usar magias de beam também, se posicionar e atacar"):
	-- só a área principal (a UE) ficava e o beam nunca entrava. O melhor beam que o mago tem entra
	-- na frente da lista (o bot só usa com 2+ monstros na reta e dá um passo para enfileirar).
	-- Se a área principal ou a extra já é um beam, não entra outro. Precisa sobrar uma de alvo único.
	local isBeam = Bot.isBeamSpell or function() return false end
	local beam
	if not (areas[1] and isBeam(areas[1].key)) and not (area2 and isBeam(area2.key)) then
		for i = 2, #areas do
			if isBeam(areas[i].key) then
				beam = areas[i]
				break
			end
		end
	end
	if beam and max - (area2 and 1 or 0) - 1 < 1 then
		beam = nil
	end
	local picked = {}
	if beam then
		picked[#picked + 1] = beam
	end
	if area2 then
		picked[#picked + 1] = area2
	end
	for i = 1, #singles do
		if #picked >= max then
			break
		end
		picked[#picked + 1] = singles[i]
	end
	singles = picked
	local attackSpells, attackLines = {}, {}
	for i = 1, #singles do
		attackSpells[i] = singles[i].key
	end
	if #attackSpells > 0 then
		local parts = {}
		for i = 1, #attackSpells do
			parts[i] = singles[i].key .. elementNote(singles[i])
		end
		attackLines[#attackLines + 1] = "Magias: " .. table.concat(parts, ", ")
		local order = 0
		for i = 1, #attackSpells do
			if singles[i] == beam or (singles[i] == area2 and isBeam(area2.key)) then
				local b = singles[i]
				local n = math.max(2, areaMin)
				attackLines[#attackLines + 1] = string.format("Beam: %s%s com %d+ monstros na linha (dá um passo para enfileirar)", b.key, elementNote(b), n)
				cards[#cards + 1] = { g = "attack", k = "spell", w = b.key, name = b.key, v = n .. "+", s = "na linha", el = elementTag(b), tip = "beam" }
			elseif singles[i] == area2 then
				local n = math.max(2, areaMin)
				attackLines[#attackLines + 1] = string.format("Área extra: %s com %d+ monstros, junto com a área principal", area2.key, n)
				cards[#cards + 1] = { g = "attack", k = "spell", w = area2.key, name = area2.key, v = n .. "+", s = "monstros", el = elementTag(area2), tip = "área" }
			else
				order = order + 1
				cards[#cards + 1] = { g = "attack", k = "spell", w = singles[i].key, name = singles[i].key, v = order .. "º", s = "na ordem", el = elementTag(singles[i]) }
			end
		end
	else
		attackLines[#attackLines + 1] = "Sem magia de ataque ainda: ataca com a arma."
		cards[#cards + 1] = { g = "attack", k = "info", name = "Ataca com a arma", s = "sem magia de ataque ainda" }
	end
	local areaSpell = areas[1] and areas[1].key or ""
	if areaSpell ~= "" and isBeam(areaSpell) then
		attackLines[#attackLines + 1] = string.format("Beam: %s%s com %d+ monstros na linha (dá um passo para enfileirar)", areaSpell, elementNote(areas[1]), areaMin)
		cards[#cards + 1] = { g = "attack", k = "spell", w = areaSpell, name = areaSpell, v = areaMin .. "+", s = "na linha", el = elementTag(areas[1]), tip = "beam" }
	elseif areaSpell ~= "" then
		attackLines[#attackLines + 1] = string.format("Área: %s%s com %d+ monstros", areaSpell, elementNote(areas[1]), areaMin)
		cards[#cards + 1] = { g = "attack", k = "spell", w = areaSpell, name = areaSpell, v = areaMin .. "+", s = "monstros", el = elementTag(areas[1]), tip = "área" }
	end
	local attackRune = ""
	if (p.runeVocations or {})[voc] then
		local runes = rank(player, p.runes, hunt.monsters, function(c)
			return Bot.isAttackRune == nil or Bot.isAttackRune(c.name)
		end)
		-- 08/12 (Thiago): runa vale pela área; a de alvo único só para quem ainda tem pouca magia
		-- (as magias sobem o magic level e não gastam runa à toa)
		local ordered = {}
		for _, r in ipairs(runes) do
			if Bot.hasAreaShape and Bot.hasAreaShape(r.key) then ordered[#ordered + 1] = r end
		end
		if #attackSpells <= (p.singleRuneMaxSpells or 1) then
			for _, r in ipairs(runes) do
				if not (Bot.hasAreaShape and Bot.hasAreaShape(r.key)) then ordered[#ordered + 1] = r end
			end
		end
		for _, r in ipairs(ordered) do
			if not (Bot.supplyProblem and Bot.supplyProblem(player, r.key)) then
				attackRune = r.key
				local single = not (Bot.hasAreaShape and Bot.hasAreaShape(r.key))
				local n = single and (((botCfg().combat or {}).presetSingleRuneMin) or 3) or areaMin
				attackLines[#attackLines + 1] = "Runa: " .. r.key .. elementNote(r) .. (n > 1 and string.format(single and " com %d+ bichos na tela" or " com %d+ monstros na área", n) or "")
				cards[#cards + 1] = { g = "attack", k = "item", id = itemIdOf(r.key), name = r.key, v = n > 1 and (n .. "+") or nil,
					s = n > 1 and (single and "na tela" or "na área") or nil, el = elementTag(r), tip = single and "runa" or "runa de área" }
				break
			end
		end
	end
	local ammo = ""
	if (p.ammoVocations or {})[voc] then
		local a, weapon = Bot.presetAmmo(player, hunt.monsters)
		if a then
			ammo = a.key
			attackLines[#attackLines + 1] = string.format("Munição: %s%s (%s; vai para a reposição)", a.key, elementNote(a),
				weapon and ("para o seu " .. weapon) or "de arremesso")
			cards[#cards + 1] = { g = "attack", k = "item", id = itemIdOf(a.key), name = a.key, el = elementTag(a), tip = "munição" }
		end
	end
	local fightMode = hard and "balanced" or "offensive"
	local modeName = hard and "balanceado" or "ofensivo"
	if (p.defensiveVocations or {})[voc] then
		fightMode, modeName = "defensive", "defesa" -- mago: magia e wand não perdem dano no modo defesa
	end
	attackLines[#attackLines + 1] = "Modo " .. modeName .. ", movimento automático pela vocação"
	cards[#cards + 1] = { g = "attack", k = "info", name = "Modo " .. modeName, s = "movimento automático pela vocação" }
	-- Posição (06/12): monstro da hunt que solta beam/onda -> sai da linha; quem luta de longe
	-- (mago/paladino) fica também na diagonal do alvo. Sem esses monstros, desligado.
	local lineNames = {}
	for _, name in ipairs(hunt.monsters or {}) do
		if (Gerivia.BotLineMonsters or {})[tostring(name):lower()] then
			lineNames[#lineNames + 1] = name
		end
	end
	local lineMode = "off"
	if #lineNames > 0 then
		lineMode = ((p.diagonalVocations or {})[voc]) and "always" or "beam"
		local who = table.concat(lineNames, ", ", 1, math.min(3, #lineNames)) .. (#lineNames > 3 and "..." or "")
		attackLines[#attackLines + 1] = lineMode == "always"
			and string.format("Posição: na diagonal do alvo e fora da linha de beams e ondas (%s)", who)
			or string.format("Posição: sai da linha de beams e ondas (%s)", who)
		cards[#cards + 1] = { g = "attack", k = "info", name = lineMode == "always" and "Na diagonal do alvo" or "Fora da linha de beams",
			s = "por causa de " .. who }
	end
	-- Perseguir quem foge (13/12, pedido do Thiago): só liga se a hunt tem monstro que foge
	-- com a vida baixa (runHealth > 0, ex.: dragon). Sem eles (cyclops), desligado.
	local runNames = {}
	for _, name in ipairs(hunt.monsters or {}) do
		local mt = MonsterType and MonsterType(name)
		local ok, run = pcall(function()
			return mt and mt.runHealth and mt:runHealth() or 0
		end)
		if ok and (tonumber(run) or 0) > 0 then
			runNames[#runNames + 1] = name
		end
	end
	local chaseLowHp = 0
	if #runNames > 0 then
		chaseLowHp = (botCfg().combat or {}).presetChaseLowHp or 30
		local who = table.concat(runNames, ", ", 1, math.min(3, #runNames)) .. (#runNames > 3 and "..." or "")
		attackLines[#attackLines + 1] = string.format("Persegue quem foge com vida abaixo de %d%% (%s)", chaseLowHp, who)
		cards[#cards + 1] = { g = "attack", k = "info", name = "Persegue quem foge", s = "com vida abaixo de " .. chaseLowHp .. "%: " .. who }
	end
	if manaPotion then
		local atkCost = spellMana(areaSpell)
		for _, w in ipairs(attackSpells) do
			atkCost = math.max(atkCost, (spellMana(w)))
		end
		local partyMin = hunt.partyOnly and Gerivia.Config.party
			and (Gerivia.partyManaAt and Gerivia.partyManaAt(voc) or Gerivia.Config.party.partyManaAt) or nil
		local manaAt = Bot.presetManaAt(player, manaPotion, base, plan, atkCost, partyMin)
		manaRule.pct, heal.manaAt, manaCard.v = manaAt, manaAt, manaAt .. "%"
		healLines[manaLine] = string.format("%s com mana abaixo de %d%%", manaPotion, manaAt)
	end
	-- 15/12 (Thiago: "para magos e paladins vamos sugerir utani hur nas hunts, facilita bastante"):
	-- mais velocidade para recuar e manter a distância. Só sugere se ainda não tem haste escolhida.
	local haste
	local hasteWords = p.hasteSpell or "utani hur"
	if (p.hasteVocations or { [1] = true, [2] = true, [3] = true })[voc] and Bot.canUseSpell and Bot.canUseSpell(player, hasteWords) then
		haste = hasteWords
		attackLines[#attackLines + 1] = string.format("Velocidade: %s fora da zona protegida (recua e mantém a distância melhor)", haste)
		cards[#cards + 1] = { g = "attack", k = "spell", w = haste, name = haste, v = "", s = "velocidade", tip = "suporte" }
	end
	local attack = {
		hasteSpell = haste,
		attackSpells = attackSpells,
		areaSpell = areaSpell,
		areaMinMonsters = areaMin,
		attackRune = attackRune,
		fightMode = fightMode,
		chaseMode = "auto",
		chaseLowHp = chaseLowHp,
		lineMode = lineMode,
		ammo = ammo,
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
		cards = cards,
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
		-- poção antiga que a cura nova não usa sai da reposição (a nova herda a quantidade)
		Bot.presetSwapRefill(player)
	end
	if part ~= "heal" then
		local ok, e = apply(preset.attack, { "attackSpells", "areaSpell", "areaMinMonsters", "attackRune", "fightMode", "chaseMode", "chaseLowHp", "lineMode" })
		if not ok then
			return false, e
		end
		-- runa sem área: o mínimo de bichos na tela vai junto (só se ainda não houver regra dela)
		local rune = preset.attack.attackRune or ""
		local n = ((botCfg().combat or {}).presetSingleRuneMin) or 3
		local area = rune ~= "" and Bot.hasAreaShape(rune)
		if area then
			-- runa de área: o mesmo mínimo de monstros da magia de área
			n = tonumber(preset.attack.areaMinMonsters) or n
		end
		-- 19/12 (Thiago: "era pra ser 2+ avalanche e UE"): usar o sugerido troca tamb�m o m�nimo da runa
		-- (antes s� gravava se a runa ainda n�o tinha regra, e ficava o 3+ de uma sugest�o antiga)
		if rune ~= "" and n > 1 then
			Hud.apply(player, "spellOpt", { k = rune, min = n })
		end
		Bot.set(player, "attackEnabled", 1)
		-- runa de ataque da hunt anterior sai da reposição (11/12: GFB dos scarabs nos dragões)
		Bot.presetDropOldRunes(player)
		if (preset.attack.ammo or "") ~= "" then
			Bot.presetAmmoRefill(player, preset.attack.ammo)
		end
		-- haste sugerida (15/12): só quando o jogador ainda não escolheu uma
		if preset.attack.hasteSpell and (Bot.getSettings(player).hasteSpell or "") == "" then
			Hud.apply(player, "hasteSpell", preset.attack.hasteSpell)
		end
	end
	Bot.presetMark(player, huntId)
	return true, preset
end

-- Sugest�o aplicada sozinha ao entrar numa hunt (19/12, Thiago: Masakrowiec entrou nos dragons pelo
-- revezamento e "ficou repondo runa de fogo, tive que trocar manual"). Aplica cura, ataque e
-- reposi��o da sugest�o quando a hunt � outra que a da �ltima sugest�o usada; na mesma hunt os
-- ajustes do jogador ficam.
local function presetStore(player)
	return player.kv and player:kv():scoped("gerivia-bot") or nil
end

function Bot.presetMark(player, huntId)
	local store = presetStore(player)
	if store and huntId and huntId ~= "" then
		store:set("presetHunt", huntId)
	end
end

function Bot.presetAutoApply(player, huntId)
	local store = presetStore(player)
	if not store or not huntId or huntId == "" or huntId == "public" or store:get("presetHunt") == huntId then
		return false
	end
	local ok = Bot.applyPreset(player, huntId, "all")
	if ok and Bot.applyPresetRefill then
		Bot.applyPresetRefill(player, huntId) -- s� VIP; sem reposi��o liberada n�o faz nada
	end
	if ok then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Cura, ataque e reposi��o ajustados para esta hunt (sugest�o do bot).")
	end
	return ok
end

-- Conferências do assistente da hunt (06/12, pedido do Thiago) -------------------------------
-- Sobre a configuração ATUAL do bot (o que ele vai usar ao entrar):
--  refill: poção ou runa usada que não está na reposição automática (acaba e o bot para);
--  mana:   a poção de mana entra tarde demais para a magia de cura mais cara + um ataque.
-- Cada uma volta com { kind, text, fix, label } e o painel mostra um botão que chama presetFix.


-- Segundo retorno: papel de cada poção usada ({ [nome] = { health = true, mana = true } }).
local function usedSupplies(s, player)
	local out, seen, roles = {}, {}, {}
	local function add(name, role)
		if name and name ~= "" and not seen[name] then
			seen[name] = true
			out[#out + 1] = name
		end
		if role and name and name ~= "" then
			roles[name] = roles[name] or {}
			roles[name][role] = true
		end
	end
	local rules = Bot.parseHealRules(s.healRules)
	if #rules > 0 then
		for _, r in ipairs(rules) do
			if r.enabled and (r.kind == "health" or r.kind == "mana" or r.kind == "rune") then
				-- UH/IH na regra de cura faz o papel da poção de vida (16/12: mago com UH)
				add(r.name, r.kind ~= "rune" and r.kind or ((Bot.isHealRune and Bot.isHealRune(r.name)) and "health" or nil))
			end
		end
	else
		add(s.healPotion, "health")
		add(s.manaPotion, "mana")
	end
	if (tonumber(s.attackEnabled) or 1) ~= 0 then
		add(s.attackRune)
	end
	-- munição equipada do paladino (spear na mão, flecha/bolt no slot de munição)
	if player and (P().ammoVocations or {})[vocationBase(player)] then
		local prices = ((botCfg().vip or {}).supplyPrices) or {}
		local want = Bot.ammoWeapon(player)
		for _, slot in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT, CONST_SLOT_AMMO }) do
			local item = player:getSlotItem(slot)
			local t = item and ItemType(item:getId())
			local name = t and t.getName and t:getName():lower()
			if name and prices[name] and Bot.ammoFits(name, want) then
				add(name)
			end
		end
	end
	return out, roles
end

-- Troca de poção na reposição (10/12, bug do "Sorcerer Gerivia": ficavam 2 de vida e 2 de mana),
-- como a munição em presetAmmoRefill: ao pôr `name` no papel `role` ("health" ou "mana"), sai a
-- outra poção do mesmo papel (tabelas healthPotions/manaPotions do bot) e `name` herda a
-- quantidade dela. `protect` = poções que continuam em uso (spirit cura vida e mana: a que ainda
-- faz o outro papel fica). Devolve true se mudou algo.
local function swapPotion(targets, name, role, protect)
	local list = (role == "health" and botCfg().healthPotions or botCfg().manaPotions) or {}
	local healRune = role == "health" and Bot.isHealRune and Bot.isHealRune(name)
	if not name or name == "" or not (list[name] or healRune) then
		return false
	end
	local keep, changed = targets[name] or 0, false
	for other, qty in pairs(targets) do
		if other ~= name and list[other] and not protect[other] then
			keep = math.max(keep, qty)
			targets[other] = nil
			changed = true
		end
	end
	if keep > 0 and keep ~= (targets[name] or 0) then
		targets[name] = keep
		changed = true
	end
	return changed
end

-- Depois de aplicar o ataque sugerido: runa na reposição que a configuração atual não usa mais
-- (nem no ataque, nem numa regra de cura) sai. Antes ficava a da hunt anterior e o bot seguia
-- comprando (11/12, Thiago: "great fireball dos scarabs repondo nos dragons"). Poção não entra
-- aqui: ela troca de papel em presetSwapRefill.
function Bot.presetDropOldRunes(player)
	local Hud = Gerivia.BotHud
	if not (Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)) then
		return false
	end
	local runes = {}
	for _, e in ipairs(((botCfg().vip or {}).supplyCatalog) or {}) do
		if e.category == "rune" then
			runes[e.item] = true
		end
	end
	local s = Bot.getSettings(player)
	local targets = Bot.refillTargets(s)
	local used = {}
	for _, name in ipairs((usedSupplies(s, player))) do
		used[name] = true
	end
	local changed = false
	for name in pairs(targets) do
		if runes[name] and not used[name] then
			targets[name] = nil
			changed = true
		end
	end
	if not changed then
		return false
	end
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local list = {}
	for name, qty in pairs(targets) do
		if qty > 0 and prices[name] then
			list[#list + 1] = { item = name, amount = qty }
		end
	end
	table.sort(list, function(a, b) return a.item < b.item end)
	return Hud.apply(player, "refillList", list)
end

-- Depois de aplicar a cura sugerida: na reposição (VIP), cada poção que a cura usa toma o lugar
-- da do mesmo papel que ela não usa mais. Sem VIP ou sem mudança não faz nada.
function Bot.presetSwapRefill(player)
	local Hud = Gerivia.BotHud
	if not (Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)) then
		return false
	end
	local s = Bot.getSettings(player)
	local targets = Bot.refillTargets(s)
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local used, roles = usedSupplies(s, player)
	local protect, changed = {}, false
	for _, name in ipairs(used) do
		protect[name] = true
	end
	for _, name in ipairs(used) do
		if prices[name] then
			for role in pairs(roles[name] or {}) do
				changed = swapPotion(targets, name, role, protect) or changed
			end
		end
	end
	if not changed then
		return false
	end
	local list = {}
	for name, qty in pairs(targets) do
		if qty > 0 and prices[name] then
			list[#list + 1] = { item = name, amount = qty }
		end
	end
	table.sort(list, function(a, b) return a.item < b.item end)
	return Hud.apply(player, "refillList", list)
end

local function manaPlan(player, s)
	local rules = Bot.parseHealRules(s.healRules)
	local manaRule, healCost, healName = nil, 0, nil
	local function heal(words)
		local c = spellMana(words)
		if c > healCost and Bot.canUseSpell(player, words) then
			healCost, healName = c, words
		end
	end
	if #rules > 0 then
		for _, r in ipairs(rules) do
			if r.enabled and r.kind == "mana" and not manaRule then
				manaRule = r
			elseif r.enabled and r.kind == "spell" then
				heal(r.name)
			end
		end
	else
		heal(s.healSpell)
		if s.manaPotion ~= "" then
			manaRule = { name = s.manaPotion, pct = tonumber(s.manaAt) or 0 }
		end
	end
	local atkCost, atkName = 0, nil
	if (tonumber(s.attackEnabled) or 1) ~= 0 then
		local list = Bot.split and Bot.split(s.attackSpells or "") or {}
		list[#list + 1] = s.areaSpell
		for _, w in ipairs(list) do
			local c = spellMana(w)
			if c > atkCost and Bot.canUseSpell(player, w) then
				atkCost, atkName = c, w
			end
		end
	end
	return manaRule, healCost, healName, atkCost, atkName
end

function Bot.presetChecks(player, huntId)
	local s = Bot.getSettings(player)
	local p, out = P(), {}
	local Hud = Gerivia.BotHud
	local vip = Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)
	local targets = Bot.refillTargets(s)
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local missing = {}
	for _, name in ipairs(usedSupplies(s, player)) do
		if (targets[name] or 0) <= 0 and prices[name] then
			missing[#missing + 1] = name
		end
	end
	if #missing > 0 then
		local list = table.concat(missing, ", ")
		if vip then
			out[#out + 1] = { kind = "refill", fix = "refill", label = "Repor automaticamente (pelo seu nível)",
				text = string.format("Fora da reposição automática: %s. Quando acabar, o bot volta para a cidade.", list) }
		else
			out[#out + 1] = { kind = "refill",
				text = string.format("Leve %s de sobra: a reposição automática é VIP.", list) }
		end
	end
	local maxMana = math.max(1, player:getMaxMana())
	local manaRule, healCost, healName, atkCost, atkName = manaPlan(player, s)
	local need = healCost + atkCost
	if need > 0 then
		local at = manaRule and math.floor(manaRule.pct * maxMana / 100) or 0
		local wantPct = math.min(90, math.ceil(need * 100 / maxMana) + (p.manaMarginPct or 5))
		local spells = healName and atkName and string.format("%s (%d) + %s (%d)", healName, healCost, atkName, atkCost)
			or string.format("%s (%d)", healName or atkName, need)
		if need > maxMana then
			out[#out + 1] = { kind = "mana", text = string.format("Sua mana máxima (%d) não paga %s ao mesmo tempo.", maxMana, spells) }
		elseif not manaRule then
			out[#out + 1] = { kind = "mana", text = string.format("Sem poção de mana configurada: %s gastam %d de mana. Ponha uma na aba Cura.", spells, need) }
		elseif at < need and manaRule.pct < Bot.manaNoWastePct(player, manaRule.name) then
			-- acima do "não encher" o bot espera faltar a média da poção: subir o % não adianta
			wantPct = math.min(wantPct, Bot.manaNoWastePct(player, manaRule.name))
			out[#out + 1] = { kind = "mana", fix = "mana", label = string.format("Poção de mana com %d%%", wantPct), pct = wantPct,
				text = string.format("A poção de mana entra com %d%% (%d de mana), menos que %s = %d. Sugerido: %d%%.", manaRule.pct, at, spells, need, wantPct) }
		end
	end
	-- equipamento melhor (loja ou drop na mochila) para o nível e a hunt: VIP compra e equipa
	local g = Bot.presetGear and Bot.presetGear(player, huntId)
	if g then
		-- 14/12: cards = um cartão por troca (passo "Equipamento" do assistente da hunt)
		local c = { kind = "gear", text = Bot.presetGearText(g), cost = g.cost, cards = Bot.presetGearCards(g) }
		if player:isVip() then
			c.fix = "gear"
			c.label = g.cost > 0 and string.format("Comprar e equipar (%s gp)", Bot.presetGold(g.cost)) or "Equipar"
		else
			if g.cost > 0 then
				c.text = c.text .. " Compre nas lojas da cidade. Com VIP, o assistente compra e equipa."
			end
			if g.ownedCount > 0 then
				c.fix = "gear"
				c.label = "Equipar o que está na mochila"
			end
		end
		out[#out + 1] = c
	end
	return out
end

-- Quanto repor de cada item novo: pelo nível, e o que cabe no bolso e no cap (divide o
-- orçamento entre eles). mult: munição gasta bem mais que poção.
local function refillQty(player, names, mult)
	local p, out = P(), {}
	local maxQ = ((botCfg().vip or {}).maxRefillPerItem) or 500
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local base = p.refillDefault or 100
	for _, tier in ipairs(p.refillByLevel or {}) do
		if player:getLevel() < tier[1] then
			base = tier[2]
			break
		end
	end
	base = base * (mult or 1)
	local gold = 0
	pcall(function() gold = (player:getBankBalance() or 0) + (player:getMoney() or 0) end)
	local freeCap = (player.getFreeCapacity and player:getFreeCapacity() or 0) / 100
	if freeCap <= 0 then freeCap = 1e9 end -- sem informação de cap: não limita
	for _, name in ipairs(names) do
		local q = base
		local price = prices[name] or 0
		if price > 0 then
			q = math.min(q, math.floor(gold * (p.refillBudgetPct or 40) / 100 / #names / price))
		end
		local it = ItemType(name)
		local w = it and it.getWeight and (it:getWeight() / 100) or 0
		if w > 0 then
			q = math.min(q, math.floor(freeCap * (p.refillCapPct or 50) / 100 / #names / w))
		end
		out[name] = math.min(maxQ, math.max(p.refillMin or 5, q))
	end
	return out
end

-- Comida da sugestão (09/12, Thiago): se nenhum monstro da hunt dropa comida (eat.foods), a
-- reposição sugerida leva foodRefillItem (brown mushroom, 10) para o bot não ficar com fome.
-- Devolve nome e quantidade, ou nil quando a hunt já dá comida.
function Bot.presetFood(preset)
	local p = P()
	local name, qty = p.foodRefillItem or "brown mushroom", tonumber(p.foodRefillQty) or 10
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	if qty <= 0 or not prices[name] or not preset or not preset.hunt or not Bot.huntLoot then
		return nil
	end
	local loot = Bot.huntLoot(preset.hunt)
	if not loot then
		return nil
	end
	local foods = {}
	for _, f in ipairs(((botCfg().eat or {}).foods) or {}) do
		foods[f.id] = true
	end
	for _, e in ipairs(loot) do
		if foods[e.id] then
			return nil
		end
	end
	return name, qty
end

-- Cartões "Reposição" da sugestão: poções, runa e munição que ela usa, com quanto o bot repõe
-- (o que já está na reposição automática, ou a quantidade que o botão de corrigir põe).
-- Sem VIP a reposição automática não existe: o número vira quanto levar.
function Bot.presetRefillCards(player, preset)
	local Hud = Gerivia.BotHud
	local vip = Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local targets = Bot.refillTargets(Bot.getSettings(player))
	local heal, attack = preset.heal or {}, preset.attack or {}
	local out, seen = {}, {}
	local function add(name, mult, fixed)
		if not name or name == "" or seen[name] or not prices[name] then
			return
		end
		seen[name] = true
		local have = targets[name] or 0
		local qty = have > 0 and have or fixed or refillQty(player, { name }, mult)[name]
		out[#out + 1] = { g = "refill", k = "item", id = itemIdOf(name), name = name, v = tostring(qty),
			s = not vip and "levar" or (have > 0 and "repõe" or "não repõe"), off = (vip and have <= 0) or nil }
	end
	add(heal.healPotion)
	add(heal.manaPotion)
	add(attack.attackRune)
	add(attack.ammo, P().ammoRefillMult or 3)
	local food, foodQty = Bot.presetFood(preset)
	add(food, nil, foodQty)
	return out
end

-- Munição do assistente na reposição (VIP): sai a munição antiga da mesma arma e entra a nova,
-- com a quantidade que já estava (ou a calculada). Sem VIP não faz nada (o painel só avisa).
function Bot.presetAmmoRefill(player, ammo)
	local Hud = Gerivia.BotHud
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	if not (Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)) or not prices[ammo] then
		return false
	end
	local targets = Bot.refillTargets(Bot.getSettings(player))
	local want = Bot.ammoWeapon(player)
	local keep = targets[ammo] or 0
	for name, qty in pairs(targets) do
		if name ~= ammo and Bot.ammoFits(name, want) then
			keep = math.max(keep, qty)
			targets[name] = nil
		end
	end
	if keep <= 0 then
		keep = refillQty(player, { ammo }, P().ammoRefillMult or 3)[ammo]
	end
	targets[ammo] = keep
	local list = {}
	for name, qty in pairs(targets) do
		if qty > 0 and prices[name] then
			list[#list + 1] = { item = name, amount = qty }
		end
	end
	table.sort(list, function(a, b) return a.item < b.item end)
	local ok, err = Hud.apply(player, "refillList", list)
	-- 09/12: a munição nova pode não estar equipada (ex.: assassin star com spear na mão):
	-- VIP compra já (sem esperar o ciclo do VIP); sem VIP a compra é no NPC pelo cavebot. Se a
	-- nova estiver na mochila, troca a da mão/slot por ela.
	if ok and Bot.reloadAmmo then
		local s = Bot.getSettings(player)
		if player:isVip() and Bot.refill then
			Bot.refill(player, s, Bot.active and Bot.active[player:getId()] or nil)
		end
		Bot.reloadAmmo(player, s)
	end
	return ok, err
end

-- Reposição da sugestão (08/12, Thiago: "já deixe os dois botões na tela"): põe na reposição
-- automática as poções, a runa e a munição que a sugestão usa (os cartões "Reposição"), sem
-- precisar aplicar a cura ou o ataque antes. Poção troca a antiga do mesmo papel (swapPotion);
-- munição troca a antiga da mesma arma (presetAmmoRefill); a runa só entra. Sem a reposição liberada (VIP) volta erro.
function Bot.applyPresetRefill(player, huntId)
	local Hud = Gerivia.BotHud
	if not (Hud and Hud.tradeAllowed and Hud.tradeAllowed(player)) then
		return false, "A reposição automática é VIP."
	end
	local preset, err = Bot.preset(player, huntId)
	if not preset then
		return false, err
	end
	local heal, attack = preset.heal or {}, preset.attack or {}
	local prices = ((botCfg().vip or {}).supplyPrices) or {}
	local targets = Bot.refillTargets(Bot.getSettings(player))
	-- poção antiga do mesmo papel sai e a da sugestão herda a quantidade (swapPotion);
	-- a runa não troca: a antiga pode ser de outra função (área x alvo único)
	-- a que a cura atual ainda usa fica (sem aplicar a cura, o bot ainda bebe a antiga;
	-- aplicar a cura sugerida tira a antiga depois, em presetSwapRefill)
	local protect, swapped = {}, false
	for _, name in ipairs((usedSupplies(Bot.getSettings(player), player))) do
		protect[name] = true
	end
	local healName, manaName = heal.healPotion or "", heal.manaPotion or ""
	for _, name in ipairs({ healName, manaName }) do
		protect[name] = true
	end
	if healName ~= "" and prices[healName] then
		swapped = swapPotion(targets, healName, "health", protect) or swapped
	end
	if manaName ~= "" and prices[manaName] then
		swapped = swapPotion(targets, manaName, "mana", protect) or swapped
	end
	local fresh, seen = {}, {}
	for _, name in ipairs({ heal.healPotion or "", heal.manaPotion or "", attack.attackRune or "" }) do
		if name ~= "" and prices[name] and not seen[name] and (targets[name] or 0) <= 0 then
			seen[name] = true
			fresh[#fresh + 1] = name
		end
	end
	-- quantidade muito abaixo da recomendada (menos de 1/4; ex.: assistente usado com pouco ouro, que
	-- deu o mínimo de 5) sobe até a recomendada; a escolha do jogador perto disso fica (15/12: o druida da party ficava sem
	-- poção de mana com 5 de reposição e 1 kk no banco)
	local raised = false
	local now = {}
	for _, name in ipairs({ heal.healPotion or "", heal.manaPotion or "", attack.attackRune or "" }) do
		if name ~= "" and prices[name] and not seen[name] and not now[name] then
			now[#now + 1] = name
			now[name] = true
		end
	end
	if #now > 0 then
		local all = {}
		for _, n in ipairs(fresh) do all[#all + 1] = n end
		for _, n in ipairs(now) do all[#all + 1] = n end
		for name, q in pairs(refillQty(player, all)) do
			if now[name] and (targets[name] or 0) * 4 < q then -- menos de 1/4 do recomendado
				targets[name] = q
				raised = true
			end
		end
	end
	local food, foodQty = Bot.presetFood(preset)
	local addFood = food and (targets[food] or 0) <= 0
	if #fresh > 0 or addFood or swapped or raised then
		-- mesma divisão do orçamento do botão de corrigir (refillQty com todos juntos)
		if #fresh > 0 then
			for name, q in pairs(refillQty(player, fresh)) do
				targets[name] = q
			end
		end
		if addFood then
			targets[food] = foodQty
		end
		local list = {}
		for name, qty in pairs(targets) do
			if qty > 0 and prices[name] then
				list[#list + 1] = { item = name, amount = qty }
			end
		end
		table.sort(list, function(a, b) return a.item < b.item end)
		local ok, e = Hud.apply(player, "refillList", list)
		if not ok then
			return false, e
		end
	end
	if (attack.ammo or "") ~= "" then
		Bot.presetAmmoRefill(player, attack.ammo)
	end
	return true
end

-- Corrige o que presetChecks apontou (pelas mesmas validações do painel).
function Bot.presetFix(player, fix)
	local Hud = Gerivia.BotHud
	local s = Bot.getSettings(player)
	if fix == "refill" then
		local targets = Bot.refillTargets(s)
		local prices = ((botCfg().vip or {}).supplyPrices) or {}
		local fresh, ammo = {}, {}
		local want = Bot.ammoWeapon(player)
		local used, roles = usedSupplies(s, player)
		-- poção usada que falta: sai a do mesmo papel que o bot não usa mais e ela herda a quantidade
		local protect = {}
		for _, name in ipairs(used) do
			protect[name] = true
		end
		for _, name in ipairs(used) do
			if (targets[name] or 0) <= 0 and prices[name] then
				for role in pairs(roles[name] or {}) do
					swapPotion(targets, name, role, protect)
				end
			end
		end
		for _, name in ipairs(used) do
			if (targets[name] or 0) <= 0 and prices[name] then
				local list = Bot.ammoFits(name, want) and ammo or fresh
				list[#list + 1] = name
			end
		end
		for name, q in pairs(refillQty(player, fresh)) do
			targets[name] = q
		end
		for name, q in pairs(refillQty(player, ammo, P().ammoRefillMult or 3)) do
			targets[name] = q
		end
		local list = {}
		for name, qty in pairs(targets) do
			if qty > 0 and (((botCfg().vip or {}).supplyPrices) or {})[name] then
				list[#list + 1] = { item = name, amount = qty }
			end
		end
		table.sort(list, function(a, b) return a.item < b.item end)
		return Hud.apply(player, "refillList", list)
	elseif fix == "mana" then
		for _, c in ipairs(Bot.presetChecks(player)) do
			if c.fix == "mana" then
				local rules = Bot.parseHealRules(s.healRules)
				if #rules > 0 then
					for _, r in ipairs(rules) do
						if r.kind == "mana" and r.enabled then
							r.pct = c.pct
							break
						end
					end
					local ok, e = Hud.apply(player, "healRules", rules)
					if not ok then
						return false, e
					end
				end
				return Hud.apply(player, "manaAt", c.pct)
			end
		end
		return true
	end
	return false, "Correção inválida."
end

-- Equipamento no assistente da hunt (14/12, Thiago) -----------------------------------------
-- Para cada parte da vocação (gear.parts: arma, escudo, capacete, armadura, calça, bota), o melhor
-- item que o personagem pode usar no nível: vendido em loja ou já na mochila (drop). Itens em
-- lib/gerivia_gear_items.lua (gerado do items.xml + lojas; só equipamento sem bônus escondido).
-- Pontos: wand/rod = dano médio x quanto do elemento chega nos monstros da hunt; arma = ataque;
-- escudo = defesa; o resto = armadura. Entre os que ficam a até gear.minGainPct do melhor, o mais
-- barato (o da mochila custa zero). Só troca se bater o equipado em gear.minGainPct. Item de loja só
-- até o teto de preço (gear.maxGoldPct do ouro do personagem, mínimo gear.minPriceCap). Item equipado fora da tabela (bônus, quest, loja de coins) fica.

function Bot.presetGold(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
	return (out:gsub("^%.", ""))
end

local function gearCfg()
	return P().gear or {}
end

local function gearItems()
	return Gerivia.GearItems or {}
end

local ARMOR_SLOT = { head = "CONST_SLOT_HEAD", body = "CONST_SLOT_ARMOR", legs = "CONST_SLOT_LEGS", feet = "CONST_SLOT_FEET" }
local WEAPON_PART = { wand = true, melee = true, fist = true }
local PART_NAME = { wand = "Arma", melee = "Arma", fist = "Arma", shield = "Escudo", head = "Capacete", body = "Armadura", legs = "Calça", feet = "Bota" }
local ELEMENT_NAME = { energy = "energia", earth = "terra", fire = "fogo", ice = "gelo", death = "morte", holy = "sagrado", physical = "físico" }

local function fitsVocation(e, base)
	if not e.vocs or #e.vocs == 0 then
		return true
	end
	for _, v in ipairs(e.vocs) do
		if v == base then
			return true
		end
	end
	return false
end

local function gearScore(e, part, monsters)
	if not e then
		return 0
	end
	if part == "wand" then
		return e.kind == "wand" and ((e.min or 0) + (e.max or 0)) / 2 * elementFactor(monsters, e.el) or 0
	elseif WEAPON_PART[part] then
		return (e.kind ~= "wand" and e.kind ~= "shield") and (e.atk or 0) or 0
	elseif part == "shield" then
		return e.kind == "shield" and (e.def or 0) or 0
	end
	return e.kind == part and (e.arm or 0) or 0
end

local function isShieldItem(item)
	local t = ItemType(item:getId())
	return t and t.getWeaponType and WEAPON_SHIELD ~= nil and t:getWeaponType() == WEAPON_SHIELD
end

-- Mãos: arma (e o slot) e escudo (e o slot). Spellbook conta como escudo.
local function hands(player)
	local h = {}
	for _, slot in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
		local item = player:getSlotItem(slot)
		local t = item and ItemType(item:getId())
		if item and not (t and t.isQuiver and t:isQuiver()) then
			if isShieldItem(item) then
				h.shield, h.shieldSlot = item, slot
			else
				h.weapon, h.weaponSlot = item, slot
			end
		end
	end
	return h
end

-- Arma de duas mãos na mão? Pela tabela, pela munição (arco, besta) ou pelo slot do ItemType.
local function twoHanded(player, item)
	if not item then
		return false
	end
	local e = gearItems()[item:getId()]
	if e then
		return e.two == true
	end
	if Bot.ammoWeapon and Bot.ammoWeapon(player) ~= 0 then
		return true
	end
	local t = ItemType(item:getId())
	if t and t.getSlotPosition and SLOTP_TWO_HAND and bit then
		return bit.band(t:getSlotPosition(), SLOTP_TWO_HAND) ~= 0
	end
	return false
end

-- Tipo de arma do knight: o da skill mais alta (empate: o da arma na mão).
local function meleeKind(player, cur)
	local best, bestLevel = nil, -1
	for _, k in ipairs({ { "sword", SKILL_SWORD }, { "axe", SKILL_AXE }, { "club", SKILL_CLUB } }) do
		local lv = k[2] and player:getSkillLevel(k[2]) or 0
		if lv > bestLevel or (lv == bestLevel and cur and cur.kind == k[1]) then
			best, bestLevel = k[1], lv
		end
	end
	return best
end

-- Tipos de item que servem numa parte e se ela fica só em arma de uma mão.
local function partKinds(player, part, curEntry)
	local kinds = {}
	if part == "melee" then
		kinds[meleeKind(player, curEntry)] = true
	else
		kinds[part] = true
	end
	-- knight com escudo (ou que vai usar um) fica na arma de uma mão, menos se já usa de duas
	return kinds, part == "melee" and not (curEntry and curEntry.two)
end

-- Melhor troca para uma parte, ou nil. ctx guarda o que as partes anteriores decidiram.
local function gearPart(player, part, hunt, ctx)
	local base, level, items = vocationBase(player), player:getLevel(), gearItems()
	local h = ctx.hands
	local cur, slot
	if ARMOR_SLOT[part] then
		slot = _G[ARMOR_SLOT[part]]
		cur = slot and player:getSlotItem(slot)
	elseif WEAPON_PART[part] then
		cur, slot = h.weapon, h.weaponSlot
	elseif part == "shield" then
		if ctx.twoHanded then
			return nil
		end
		cur, slot = h.shield, h.shieldSlot
	else
		return nil
	end
	local curEntry = cur and items[cur:getId()]
	if cur and not curEntry then
		return nil -- equipado fora da tabela: o bot não sabe se é melhor
	end
	local kinds, oneHandOnly = partKinds(player, part, curEntry)
	local drops = gearCfg().drops ~= false
	local minGain = gearCfg().minGainPct or 10
	local cands, top = {}, 0
	for id, e in pairs(items) do
		if kinds[e.kind] and e.level <= level and fitsVocation(e, base) and not (oneHandOnly and e.two)
			and (not cur or id ~= cur:getId()) and (e.price > 0 or drops) then
			local owned = drops and player:getItemCount(id) > 0
			if owned or (e.price > 0 and e.price <= ctx.priceCap) then
				local sc = gearScore(e, part, hunt.monsters)
				cands[#cands + 1] = { id = id, e = e, sc = sc, owned = owned, cost = owned and 0 or e.price }
				top = math.max(top, sc)
			end
		end
	end
	-- o mais barato que fica a até minGainPct do melhor (noble armor 11 por 8.000 não ganha da
	-- plate armor 10 por 1.200); empate: maior pontuação, depois o id
	local pick
	for _, c in ipairs(cands) do
		if c.sc > 0 and c.sc >= top * (1 - minGain / 100) then
			if not pick or c.cost < pick.cost or (c.cost == pick.cost and (c.sc > pick.sc or (c.sc == pick.sc and c.id < pick.id))) then
				pick = c
			end
		end
	end
	local best, bestScore, bestOwned
	if pick then
		best, bestScore, bestOwned = pick.e, pick.sc, pick.owned
		best.id = pick.id
	end
	if not best or bestScore <= 0 then
		return nil
	end
	local curScore = gearScore(curEntry, part, hunt.monsters)
	local gain
	if curScore > 0 then
		gain = math.floor((bestScore - curScore) * 100 / curScore)
		if bestScore <= curScore or gain < minGain then
			return nil
		end
	end
	return {
		part = part,
		item = best,
		current = curEntry,
		curItem = cur,
		slot = slot,
		owned = bestOwned,
		gain = gain,
		cost = bestOwned and 0 or best.price,
	}
end

-- Sugestão para o personagem nesta hunt: { changes = {...}, cost, ownedCount, hunt } ou nil.
function Bot.presetGear(player, huntId)
	local parts = (gearCfg().parts or {})[vocationBase(player)]
	if type(parts) ~= "table" or not next(gearItems()) then
		return nil
	end
	local hunt = (huntId and findHunt(huntId)) or findHunt(Bot.presetDefaultHunt(player) or "")
	if not hunt then
		return nil
	end
	local h = hands(player)
	local gold = player:getMoney() + player:getBankBalance()
	local ctx = { hands = h, twoHanded = twoHanded(player, h.weapon),
		priceCap = math.max(gearCfg().minPriceCap or 2000, math.floor(gold * (gearCfg().maxGoldPct or 50) / 100)) }
	local out = { changes = {}, cost = 0, ownedCount = 0, hunt = hunt }
	for _, part in ipairs(parts) do
		local c = gearPart(player, part, hunt, ctx)
		if c then
			out.changes[#out.changes + 1] = c
			out.cost = out.cost + c.cost
			out.ownedCount = out.ownedCount + (c.owned and 1 or 0)
			if WEAPON_PART[part] then
				ctx.twoHanded = c.item.two == true
			end
		end
	end
	if #out.changes == 0 then
		return nil
	end
	return out
end

local function changeText(c)
	local e = c.item
	local from
	if c.owned then
		from = "está na sua mochila"
	elseif e.kind == "wand" then
		from = string.format("nível %d, %s gp, %s", e.level, Bot.presetGold(e.price), ELEMENT_NAME[e.el] or e.el)
	else
		from = string.format("%s%s gp", e.level > 0 and string.format("nível %d, ", e.level) or "", Bot.presetGold(e.price))
	end
	local s = string.format("%s: %s (%s)", PART_NAME[c.part] or c.part, e.name, from)
	if c.current then
		s = s .. string.format(" no lugar de %s, +%d%%", c.current.name, c.gain or 0)
		if c.part == "wand" then
			s = s .. " nos monstros desta hunt"
		end
	else
		s = s .. ", você está sem"
	end
	return s
end

function Bot.presetGearText(g)
	local lines = {}
	for _, c in ipairs(g.changes) do
		lines[#lines + 1] = changeText(c)
	end
	return "Equipamento melhor para esta hunt: " .. table.concat(lines, "; ") .. "."
end

-- Cartões no formato do assistente (k, id, from, name, v, s, tip): ícone do item e do que sai, preço
-- ou "mochila", a parte do corpo (doc bot-hud-protocolo.md)
function Bot.presetGearCards(g)
	local out = {}
	for _, c in ipairs(g.changes) do
		local e = c.item
		local s = PART_NAME[c.part] or c.part
		if c.current then
			s = s .. string.format(": sai %s", c.current.name)
		end
		out[#out + 1] = {
			k = "item",
			id = e.id,
			from = c.curItem and c.curItem:getId() or 0, -- ícone do que sai (0 = parte vazia)
			name = e.name,
			v = c.owned and "mochila" or (Bot.presetGold(e.price) .. " gp"),
			s = s,
			tip = c.current and string.format("+%d%%", c.gain or 0) or "novo",
		}
	end
	return out
end

local function emptyHand(player, taken)
	for _, slot in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
		if not player:getSlotItem(slot) and slot ~= taken then
			return slot
		end
	end
	return nil
end

-- Uma troca: guarda o equipado na mochila, pega o novo (mochila ou loja) e equipa. true ou false, motivo.
local function applyChange(player, c, backpack)
	local e = c.item
	local slot = c.slot or emptyHand(player)
	if not slot then
		return false, string.format("%s: as duas mãos estão ocupadas", e.name)
	end
	if c.curItem and not c.curItem:moveTo(backpack) then
		return false, string.format("%s: não deu para guardar %s na mochila", e.name, c.curItem:getName())
	end
	if c.owned then
		-- o item de verdade (cópia equipada, original removido): mantém imbuement e o resto
		local it = player:getItemById(e.id, true)
		local copy = it and it:clone()
		if not copy then
			return false, string.format("%s: não achei na mochila", e.name)
		end
		if player:addItemEx(copy, false, slot) ~= (RETURNVALUE_NOERROR or 0) then
			return false, string.format("%s: não deu para equipar", e.name)
		end
		it:remove(1)
		return true
	end
	if not player:removeMoneyBank(e.price) then
		return false, string.format("%s: sem ouro para pagar", e.name)
	end
	if not player:addItem(e.id, 1, false, 1, slot) then
		player:setBankBalance(player:getBankBalance() + e.price)
		return false, string.format("%s: não deu para equipar, o ouro voltou para o banco", e.name)
	end
	return true
end

-- Faz as trocas sugeridas. VIP compra (mochila + banco); sem VIP só equipa o que já está na mochila.
-- Devolve true e o texto do que fez, ou false e o motivo.
function Bot.presetGearFix(player, huntId)
	local g = Bot.presetGear(player, huntId)
	if not g then
		return false, "Nada para trocar: seu equipamento já é o melhor que dá para esta hunt."
	end
	local vip = player:isVip()
	local list = {}
	for _, c in ipairs(g.changes) do
		if vip or c.owned then
			list[#list + 1] = c
		end
	end
	if #list == 0 then
		return false, "Comprar e equipar pelo assistente é VIP. Compre nas lojas da cidade."
	end
	local cost, weight, guard = 0, 0, 0
	for _, c in ipairs(list) do
		cost = cost + c.cost
		if not c.owned then
			local t = ItemType(c.item.id)
			weight = weight + (t and t:getWeight() or 0)
		end
		if c.curItem then
			guard = guard + 1
		end
	end
	local money = player:getMoney() + player:getBankBalance()
	if cost > money then
		return false, string.format("Sem ouro: custa %s gp e você tem %s (mochila + banco).", Bot.presetGold(cost), Bot.presetGold(money))
	end
	if weight > 0 and player:getFreeCapacity() < weight then
		return false, string.format("Sem capacidade: os itens novos pesam %.1f oz.", weight / 100)
	end
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if guard > 0 and not (backpack and backpack.getEmptySlots and backpack:getEmptySlots(true) >= guard) then
		return false, string.format("Sem espaço na mochila para guardar %d %s.", guard, guard == 1 and "item" or "itens")
	end
	local bought, equipped, fails, paid = {}, {}, {}, 0
	for _, c in ipairs(list) do
		local ok, why = applyChange(player, c, backpack)
		if ok then
			if c.owned then
				equipped[#equipped + 1] = c.item.name
			else
				bought[#bought + 1] = c.item.name
				paid = paid + c.item.price
			end
		else
			fails[#fails + 1] = why
		end
	end
	if #bought + #equipped == 0 then
		return false, "Não deu: " .. table.concat(fails, "; ") .. "."
	end
	logger.info("[Gerivia] Assistente: {} equipamento comprou [{}] equipou [{}] ({} gp)", player:getName(), table.concat(bought, ", "), table.concat(equipped, ", "), paid)
	local msg = {}
	if #bought > 0 then
		msg[#msg + 1] = string.format("Comprou e equipou %s por %s gp.", table.concat(bought, ", "), Bot.presetGold(paid))
	end
	if #equipped > 0 then
		msg[#msg + 1] = string.format("Equipou %s da mochila.", table.concat(equipped, ", "))
	end
	if guard > 0 then
		msg[#msg + 1] = "O que saiu ficou na mochila."
	end
	if #fails > 0 then
		msg[#msg + 1] = "Não deu: " .. table.concat(fails, "; ") .. "."
	end
	return true, table.concat(msg, " ")
end

-- Equipamento que cai na hunt (14/12, Thiago) ---------------------------------------------
-- Usado pelo bot (online_bot_loot.lua): na entrada da hunt monta a lista de itens do loot que
-- valem a troca e, no drop, só confere essa lista. Mesmas regras do assistente acima.

-- Onde entra um item da parte e o que está lá: { cur, slot, entry, score } ou nil quando não dá
-- para trocar (equipado fora da tabela, escudo com arma de duas mãos, mãos ocupadas).
-- Equipamentos Gerivia comprados (loja: Elmo do Guardião VIP etc.) nunca saem do corpo para um
-- drop (16/12, Thiago: "o bot trocou o item vip pelo royal helmet" — armadura 8 contra 9).
local paidGear, paidFrom
function Bot.isPaidGear(id)
	local catalog = Gerivia.EquipmentCatalog
	if not paidGear or paidFrom ~= catalog then
		paidGear, paidFrom = {}, catalog
		for _, prod in ipairs(((catalog or {}).products) or {}) do
			local rid = tonumber(prod.registeredItemId)
			if rid then
				paidGear[rid] = true
			end
		end
	end
	return paidGear[id] == true
end

function Bot.gearDropTarget(player, part, monsters)
	local items = gearItems()
	local cur, slot
	if ARMOR_SLOT[part] then
		slot = _G[ARMOR_SLOT[part]]
		cur = slot and player:getSlotItem(slot)
	elseif WEAPON_PART[part] or part == "shield" then
		local h = hands(player)
		if part == "shield" then
			if twoHanded(player, h.weapon) then
				return nil
			end
			cur, slot = h.shield, h.shieldSlot or emptyHand(player, h.weaponSlot)
		else
			cur, slot = h.weapon, h.weaponSlot or emptyHand(player, h.shieldSlot)
		end
	end
	if not slot then
		return nil
	end
	if cur and Bot.isPaidGear(cur:getId()) then
		return nil
	end
	local entry = cur and items[cur:getId()]
	if cur and not entry then
		return nil
	end
	return { cur = cur, slot = slot, entry = entry, score = gearScore(entry, part, monsters or {}) }
end

-- Pontos de um item numa parte para este personagem (0 = não serve: tipo, nível, vocação).
function Bot.gearDropScore(player, part, id, target, monsters)
	local e = gearItems()[id]
	if not e or e.level > player:getLevel() or not fitsVocation(e, vocationBase(player)) then
		return 0
	end
	local kinds, oneHandOnly = partKinds(player, part, target and target.entry)
	if not kinds[e.kind] or (oneHandOnly and e.two) then
		return 0
	end
	return gearScore(e, part, monsters or {})
end

-- { [itemId] = { part, score } }: itens de lootIds melhores que o equipado na parte.
function Bot.gearDropUpgrades(player, monsters, lootIds)
	local out = {}
	local parts = (gearCfg().parts or {})[vocationBase(player)]
	local items = gearItems()
	local cands = {}
	for _, id in ipairs(lootIds or {}) do
		if items[id] then
			cands[#cands + 1] = id
		end
	end
	if type(parts) ~= "table" or #cands == 0 then
		return out
	end
	for _, part in ipairs(parts) do
		local t = Bot.gearDropTarget(player, part, monsters)
		if t then
			for _, id in ipairs(cands) do
				if not (t.cur and t.cur:getId() == id) then
					local sc = Bot.gearDropScore(player, part, id, t, monsters)
					if sc > 0 and sc > t.score and (not out[id] or out[id].score < sc) then
						out[id] = { part = part, score = sc }
					end
				end
			end
		end
	end
	return out
end
