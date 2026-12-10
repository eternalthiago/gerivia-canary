-- Gerivia: suporte automático do bot (pedido do Thiago, 05/12/2026, comparação com ElfBot/MageBot).
-- Haste, mana shield (utamo vita), curar paralyze e condições (veneno, fogo, eletrificado,
-- sangramento, maldição), buffs (utura, utito tempo...) e troca de anel e amuleto por % de vida.
-- Roda a cada tick do bot (Bot.supportTick, chamado depois da cura). Configuração em
-- Gerivia.BotConfig.support; opções por personagem nas chaves hasteSpell, manaShieldAt,
-- antiParalyze, cureConditions, buffSpells, ringNormal/ringLow/ringLowAt e amuletNormal/amuletLow/amuletLowAt.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local function cfg()
	return (Gerivia.BotConfig or {}).support or {}
end

local function nowMs()
	return systemTime()
end

local function hpPercent(p)
	return p:getHealth() * 100 / math.max(1, p:getMaxHealth())
end

local function has(player, conditionName)
	local c = _G[conditionName]
	return c ~= nil and player.hasCondition and player:hasCondition(c) or false
end

local function inProtectionZone(player)
	local tile = player:getTile()
	return tile and tile:hasFlag(TILESTATE_PROTECTIONZONE) or false
end

local function monstersNear(player)
	if not Bot.nearbyMonsters then
		return false
	end
	local list = Bot.nearbyMonsters(player, 7)
	return list and #list > 0 or false
end

-- tenta uma magia de suporte (o jogo confere mana, cooldown e exaustão); true = lançou
local function cast(player, state, words)
	if not words or words == "" or not player.castSpellByWords or not Bot.canUseSpell(player, words) then
		return false
	end
	if nowMs() < (state.nextSupportSpell or 0) then
		return false
	end
	state.nextSupportSpell = nowMs() + (cfg().attemptMs or 1000)
	return Bot.cast(player, words) and true or false
end

-- magia de cura que o personagem usa (para tirar o paralyze)
function Bot.paralyzeCureSpell(player, s)
	for _, rule in ipairs(Bot.parseHealRules(s.healRules)) do
		if rule.kind == "spell" and Bot.canUseSpell(player, rule.name) then
			return rule.name
		end
	end
	if (s.healSpell or "") ~= "" and Bot.canUseSpell(player, s.healSpell) then
		return s.healSpell
	end
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	for _, w in ipairs((((Gerivia.BotPresets or {}).healSpells) or {})[base] or {}) do
		if Bot.canUseSpell(player, w) then
			return w
		end
	end
	return nil
end

-- Anel e amuleto ------------------------------------------------------------------------

local function slotName(player, slot)
	local item = player:getSlotItem(slot)
	if not item then
		return nil, nil
	end
	local it = ItemType(item:getId())
	return it and it:getName():lower() or "", item
end

local function findInBackpack(player, name)
	local it = ItemType(name)
	local id = it and it:getId() or 0
	if id == 0 then
		return nil
	end
	return player:getItemById(id, true)
end

-- coloca `name` no slot; o que estava lá volta para a mochila. true = trocou.
local function equip(player, slot, name)
	local current, currentItem = slotName(player, slot)
	if current == name then
		return false
	end
	local item = findInBackpack(player, name)
	if not item or not item.moveToSlot then
		return false
	end
	if currentItem then
		local bp = player:getSlotItem(CONST_SLOT_BACKPACK)
		if not bp or not currentItem:moveTo(bp) then
			return false
		end
	end
	return item:moveToSlot(player, slot) and true or false
end

function Bot.swapGear(player, state, s, slot, normal, low, lowAt)
	normal, low, lowAt = normal or "", low or "", tonumber(lowAt) or 0
	local hp = hpPercent(player)
	local current = slotName(player, slot)
	if low ~= "" and lowAt > 0 and hp < lowAt then
		if current ~= low and equip(player, slot, low) then
			return "low"
		end
		return nil
	end
	local back = low ~= "" and lowAt > 0 and current == low and hp < lowAt + (cfg().swapBackMargin or 15)
	if normal ~= "" and current ~= normal and not back then
		if equip(player, slot, normal) then
			return "normal"
		end
	end
	return nil
end

-- Munição (07/12) ---------------------------------------------------------------------------
-- Acabou a pilha (flecha/bolt no slot de munição, spear/estrela na mão): põe a da mochila que
-- está na reposição, a de mais ataque. Arremesso só com a mão vazia e nenhuma outra arma na mão.
-- Paladino também usa a munição que veio do loot (ex.: spear de orc) mesmo fora da reposição.
local function reloadCandidates(player, s)
	local names = {}
	for name, qty in pairs(Bot.refillTargets(s)) do
		if qty > 0 then
			names[name] = true
		end
	end
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	if ((Gerivia.BotPresets or {}).ammoVocations or {})[base] and Bot.usableSupplies then
		for _, e in ipairs(Bot.usableSupplies(player, "ammo")) do
			names[e.item] = true
		end
	end
	return names
end

-- 09/12: a sugestão pode escolher uma munição que não está equipada (ex.: assassin star com
-- spear na mão). A reposição compra; quando ela chega na mochila, sai a munição que não está na
-- reposição (a do loot, a antiga) e entra a da reposição. Só troca munição por munição.
local function upgradeAmmo(player, s, want)
	local targets = {}
	for name, qty in pairs(Bot.refillTargets(s)) do
		if qty > 0 and Bot.ammoFits(name, want) then
			targets[name] = true
		end
	end
	if next(targets) == nil then
		return false
	end
	local slots = want ~= 0 and { CONST_SLOT_AMMO } or { CONST_SLOT_LEFT, CONST_SLOT_RIGHT }
	for _, slot in ipairs(slots) do
		local name, cur = slotName(player, slot)
		if cur and name ~= "" and not targets[name] and Bot.ammoFits(name, want) then
			local best, bestAtk
			for target in pairs(targets) do
				local item = findInBackpack(player, target)
				local t = ItemType(target)
				local atk = tonumber(t.getAttack and t:getAttack()) or 0
				if item and (not best or atk > bestAtk) then
					best, bestAtk = item, atk
				end
			end
			if not best then
				return false
			end
			local bp = player:getSlotItem(CONST_SLOT_BACKPACK)
			if not bp or not cur:moveTo(bp) then
				return false
			end
			return best:moveToSlot(player, slot) and true or false
		end
	end
	return false
end

function Bot.reloadAmmo(player, s)
	local want = Bot.ammoWeapon(player)
	if upgradeAmmo(player, s, want) then
		return true
	end
	local slot
	if want ~= 0 then
		if player:getSlotItem(CONST_SLOT_AMMO) then
			return false
		end
		slot = CONST_SLOT_AMMO
	else
		for _, hand in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
			local item = player:getSlotItem(hand)
			local t = item and ItemType(item:getId())
			local wt = t and t.getWeaponType and t:getWeaponType() or WEAPON_NONE
			if item and wt ~= WEAPON_SHIELD and wt ~= WEAPON_NONE then
				return false -- já tem arma na mão (spear que ainda não acabou, espada...)
			end
			if not item and not slot then
				slot = hand
			end
		end
		if not slot then
			return false
		end
	end
	local best, bestAtk
	for name in pairs(reloadCandidates(player, s)) do
		if Bot.ammoFits(name, want) then
			local item = findInBackpack(player, name)
			local t = ItemType(name)
			local atk = tonumber(t.getAttack and t:getAttack()) or 0
			if item and (not best or atk > bestAtk) then
				best, bestAtk = item, atk
			end
		end
	end
	return best and best:moveToSlot(player, slot) and true or false
end

-- Tick ------------------------------------------------------------------------------------

function Bot.supportTick(player, state, s)
	if nowMs() < (state.nextSupport or 0) then
		return
	end
	state.nextSupport = nowMs() + (cfg().checkMs or 500)

	-- 1. paralyze: a magia de cura tira (vale também na zona protegida)
	if (tonumber(s.antiParalyze) or 0) ~= 0 and has(player, "CONDITION_PARALYZE") then
		local w = Bot.paralyzeCureSpell(player, s)
		if w and cast(player, state, w) then
			state.supportLast = "anti-paralyze"
			return
		end
	end
	-- 2. condições
	if (tonumber(s.cureConditions) or 0) ~= 0 then
		for _, cure in ipairs(cfg().cures or {}) do
			if has(player, cure.condition) and cast(player, state, cure.words) then
				state.supportLast = cure.words
				return
			end
		end
	end
	-- 3. anel e amuleto (não gasta magia)
	-- (com o bot desligado, Bot.startGuard, não troca anel/amuleto nem munição)
	if not state.guard and nowMs() >= (state.nextGearSwap or 0) then
		state.nextGearSwap = nowMs() + 1000
		Bot.swapGear(player, state, s, CONST_SLOT_RING, s.ringNormal, s.ringLow, s.ringLowAt)
		Bot.swapGear(player, state, s, CONST_SLOT_NECKLACE, s.amuletNormal, s.amuletLow, s.amuletLowAt)
		if (cfg().reloadAmmo ~= false) and Bot.reloadAmmo(player, s) then
			state.supportLast = "munição"
		end
	end
	if inProtectionZone(player) then
		return
	end
	-- 4. mana shield
	local msAt = tonumber(s.manaShieldAt) or 0
	if msAt > 0 and (msAt >= 100 or hpPercent(player) < msAt) and not has(player, "CONDITION_MANASHIELD") then
		if cast(player, state, cfg().manaShieldSpell or "utamo vita") then
			state.supportLast = "mana-shield"
			return
		end
	end
	-- 5. haste (com o bot andando)
	if (s.hasteSpell or "") ~= "" and s.walkEnabled ~= 0 and not has(player, "CONDITION_HASTE") and not has(player, "CONDITION_PARALYZE") then
		if cast(player, state, s.hasteSpell) then
			state.supportLast = "haste"
			return
		end
	end
	-- 6. buffs, só com monstro perto
	if (s.buffSpells or "") ~= "" and monstersNear(player) then
		state.buffAt = state.buffAt or {}
		for _, w in ipairs(Bot.split(s.buffSpells)) do
			local secs = (cfg().buffs or {})[w]
			if secs and nowMs() >= (state.buffAt[w] or 0) and cast(player, state, w) then
				state.buffAt[w] = nowMs() + secs * 1000 - 500
				state.supportLast = w
				return
			end
		end
	end
end

-- Painel (opcode 201): chaves, opções e validação --------------------------------------------

Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}

local function inList(list, v)
	for _, x in ipairs(list or {}) do
		if x == v then
			return true
		end
	end
	return false
end

local function usableSpells(player, list)
	local out = {}
	for _, w in ipairs(list or {}) do
		out[#out + 1] = { words = w, available = Bot.canUseSpell(player, w) }
	end
	return out
end

local function pct(v, max)
	v = tonumber(v)
	if not v or v ~= v then
		return nil
	end
	return math.max(0, math.min(max or 95, math.floor(v)))
end

local function itemChoices(player, names)
	local out = {}
	for _, n in ipairs(names or {}) do
		local it = ItemType(n)
		local id = it and it:getId() or 0
		out[#out + 1] = { name = n, id = id, count = id > 0 and player:getItemCount(id) or 0 }
	end
	return out
end

Gerivia.BotHud.extra.support = {
	keys = {
		hasteSpell = true, manaShieldAt = true, antiParalyze = true, cureConditions = true, buffSpells = true, healWhenOff = true,
		ringNormal = true, ringLow = true, ringLowAt = true, amuletNormal = true, amuletLow = true, amuletLowAt = true,
	},
	settings = function(player, s)
		return {
			hasteSpell = s.hasteSpell,
			manaShieldAt = tonumber(s.manaShieldAt) or 0,
			antiParalyze = (tonumber(s.antiParalyze) or 0) ~= 0,
			cureConditions = (tonumber(s.cureConditions) or 0) ~= 0,
			healWhenOff = (tonumber(s.healWhenOff) or 1) ~= 0,
			buffSpells = Bot.split(s.buffSpells),
			ringNormal = s.ringNormal, ringLow = s.ringLow, ringLowAt = tonumber(s.ringLowAt) or 0,
			amuletNormal = s.amuletNormal, amuletLow = s.amuletLow, amuletLowAt = tonumber(s.amuletLowAt) or 0,
		}
	end,
	options = function(player)
		local c = cfg()
		local buffs = {}
		for w in pairs(c.buffs or {}) do
			buffs[#buffs + 1] = w
		end
		table.sort(buffs)
		return {
			hasteSpells = usableSpells(player, c.hasteSpells),
			buffSpellList = usableSpells(player, buffs),
			maxBuffs = c.maxBuffs or 3,
			manaShield = { words = c.manaShieldSpell or "utamo vita", available = Bot.canUseSpell(player, c.manaShieldSpell or "utamo vita") },
			paralyzeCure = Bot.paralyzeCureSpell(player, Bot.getSettings(player)) or "",
			rings = itemChoices(player, c.rings),
			amulets = itemChoices(player, c.amulets),
		}
	end,
	apply = function(player, key, value)
		local c = cfg()
		if key == "antiParalyze" or key == "cureConditions" or key == "healWhenOff" then
			if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
				return false, "Valor inválido."
			end
			Bot.set(player, key, (value == true or value == 1) and 1 or 0)
			-- ligou "curar com o bot desligado" com o bot parado: já começa a curar
			if key == "healWhenOff" and (value == true or value == 1) and Bot.startGuard and not (Bot.guarding or {})[player:getId()] then
				Bot.startGuard(player)
			end
		elseif key == "hasteSpell" then
			value = type(value) == "string" and value:lower() or nil
			if value == nil or (value ~= "" and not inList(c.hasteSpells, value)) then
				return false, "Magia de haste inválida."
			end
			Bot.set(player, key, value)
		elseif key == "manaShieldAt" then
			local n = pct(value, 100)
			if not n then
				return false, "Porcentagem inválida."
			end
			Bot.set(player, key, n)
		elseif key == "ringLowAt" or key == "amuletLowAt" then
			local n = pct(value, 95)
			if not n then
				return false, "Porcentagem inválida."
			end
			Bot.set(player, key, n)
		elseif key == "buffSpells" then
			if type(value) ~= "table" then
				return false, "Lista inválida."
			end
			local out = {}
			for _, w in ipairs(value) do
				w = type(w) == "string" and w:lower() or ""
				if not (c.buffs or {})[w] then
					return false, "Buff inválido: " .. tostring(w) .. "."
				end
				if not inList(out, w) then
					out[#out + 1] = w
				end
			end
			if #out > (c.maxBuffs or 3) then
				return false, "Máximo de " .. (c.maxBuffs or 3) .. " buffs."
			end
			Bot.set(player, key, table.concat(out, ";"))
		else
			-- ringNormal, ringLow, amuletNormal, amuletLow
			value = type(value) == "string" and value:lower() or nil
			local list = key:sub(1, 4) == "ring" and c.rings or c.amulets
			if value == nil or (value ~= "" and not inList(list, value)) then
				return false, "Item inválido."
			end
			Bot.set(player, key, value)
		end
		return true
	end,
}
