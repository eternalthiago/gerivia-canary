-- Bot aim uses the actual registered spell masks (north orientation).
-- Directional spell variants are anchored one tile ahead, as in InstantSpell.
-- Gerivia: a mesma área também diz quantos monstros ela pega e se algum jogador
-- (ou summon de jogador) está dentro dela; runas de área usam a área centrada no alvo.
Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot
local profiles = {
	["exevo dis flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo frigo hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo gran flam hur"] = { area = "AREA_WAVE7", directional = true },
	["exevo gran frigo hur"] = { area = "AREA_SHORTWAVE3", directional = true },
	["exevo gran mas flam"] = { area = "AREA_CIRCLE5X5", directional = false },
	["exevo gran mas frigo"] = { area = "AREA_CIRCLE5X5", directional = false },
	["exevo gran mas tera"] = { area = "AREA_CIRCLE6X6", directional = false },
	["exevo gran mas vis"] = { area = "AREA_CIRCLE6X6", directional = false },
	["exevo gran vis lux"] = { area = "AREA_BEAM8", directional = true },
	["exevo infir flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo infir frigo hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo mas san"] = { area = "AREA_CIRCLE3X3", directional = false },
	["exevo max mort"] = { area = "AREA_BEAM6", directional = true },
	["exevo tera hur"] = { area = "AREA_SQUAREWAVE5", directional = true },
	["exevo ulus frigo"] = { area = "AREA_RING1_BURST3", directional = false },
	["exevo ulus tera"] = { area = "AREA_RING1_BURST3", directional = false },
	["exevo vis hur"] = { area = "AREA_SQUAREWAVE5", directional = true },
	["exevo vis lux"] = { area = "AREA_BEAM5", directional = true },
	["exori"] = { area = "AREA_SQUARE1X1", directional = false },
	["exori gran"] = { area = "AREA_SQUARE1X1", directional = false },
	["exori gran mas pug"] = { area = "AREA_GREATER_FLURRY_OF_BLOWS", directional = true },
	["exori infir min"] = { area = "AREA_WAVE6", directional = true },
	["exori mas"] = { area = "AREA_CIRCLE3X3", directional = false },
	["exori mas nia"] = { area = "AREA_SWEEPING_CENTER", directional = true },
	["exori mas pug"] = { area = "AREA_FLURRY_OF_BLOWS", directional = true },
	["exori min"] = { area = "AREA_WAVE6", directional = true },
}
-- Runas de área: a área fica centrada no alvo (data/scripts/runes).
local runeProfiles = {
	["avalanche rune"] = { area = "AREA_CIRCLE3X3" },
	["explosion rune"] = { area = "AREA_CIRCLE1X1" },
	["great fireball rune"] = { area = "AREA_CIRCLE3X3" },
	["stone shower rune"] = { area = "AREA_CIRCLE3X3" },
	["thunderstorm rune"] = { area = "AREA_CIRCLE3X3" },
}
Bot.AREA_RUNES = runeProfiles

local masks = {}
local function buildMask(profile)
	local area = profile and _G[profile.area]
	if type(area) ~= "table" then return nil end
	local cx, cy
	for y, row in ipairs(area) do
		for x, value in ipairs(row) do if value == 2 or value == 3 then cx, cy = x, y end end
	end
	if not cx then return nil end
	local mask = { radius = 1, directional = profile.directional, turns = {} }
	for direction = 0, 3 do
		local offsets = {}
		for y, row in ipairs(area) do
			for x, value in ipairs(row) do
				if value == 1 or value == 3 then
					local dx, dy = x - cx, y - cy - (profile.directional and 1 or 0)
					if direction == 1 then dx, dy = -dy, dx
					elseif direction == 2 then dx, dy = -dx, -dy
					elseif direction == 3 then dx, dy = dy, -dx end
					if dx == 0 then dx = 0 end
					if dy == 0 then dy = 0 end
					offsets[dx .. "," .. dy] = true
					mask.radius = math.max(mask.radius, math.abs(dx), math.abs(dy))
				end
			end
		end
		mask.turns[direction] = offsets
	end
	return mask
end

local function maskFor(words)
	if masks[words] then return masks[words] end
	local mask = buildMask(profiles[words]) or buildMask(runeProfiles[words])
	masks[words] = mask
	return mask
end

-- Magia ou runa com área conhecida (o painel só mostra "x+ bichos" e "jogador na área" para essas).
function Bot.hasAreaShape(words)
	return profiles[words] ~= nil or runeProfiles[words] ~= nil
end

local function ownerPlayer(c)
	if c:isPlayer() then return c end
	local master = c.getMaster and c:getMaster()
	if master and master:isPlayer() then return master end
	return nil
end

-- Jogador (ou summon de jogador) que a área não pode pegar. No modo Guerra os inimigos
-- podem ser pegos; amigos, party, guild, líder e jogadores neutros nunca.
-- O alvo atual (escolhido pela Guerra ou pelo combo) e os summons dele também podem.
function Bot.areaBlocker(player, s, c, target)
	local owner = ownerPlayer(c)
	if not owner or owner:getId() == player:getId() then return nil end
	if target and owner:getId() == target:getId() then return nil end
	if owner.isInGhostMode and owner:isInGhostMode() then return nil end
	-- companheiro da hunt em party: a área não o acerta lá (party_hunt.lua), então não trava
	local PH = Gerivia.PartyHunt
	if PH and PH.sameHunt and PH.sameHunt(player, owner) then return nil end
	local War = Bot.War
	if War and War.enabled(s) and War.isEnemy(player, s, owner) then return nil end
	return owner
end

-- Conta quem está nas posições (offsets relativos a origin): monstros que interessam
-- e, no modo Guerra, inimigos; devolve também o primeiro jogador que trava a área.
local function scanArea(player, s, offsets, origin, radius, others, target)
	local wanted = {}
	for name in (s.targets or ""):gmatch("[^;]+") do wanted[name:match("^%s*(.-)%s*$"):lower()] = true end
	local hits, blocker = 0, nil
	local War = Bot.War
	local war = War and War.enabled(s)
	for _, c in ipairs(Game.getSpectators(origin, false, false, radius, radius, radius, radius)) do
		local cp = c:getPosition()
		if c:getHealth() > 0 and cp.z == origin.z and offsets[(cp.x - origin.x) .. "," .. (cp.y - origin.y)] then
			local who = Bot.areaBlocker(player, s, c, target)
			if who then
				blocker = blocker or who
			elseif c:isMonster() and not c:getMaster() then
				if (next(wanted) == nil or wanted[c:getName():lower()]) and not Bot.isTakenByOther(player, c, others or {})
					and origin:isSightClear(cp) then
					hits = hits + 1
				end
			elseif c:isPlayer() and c:getId() ~= player:getId() and ((target and c:getId() == target:getId()) or (war and War.isEnemy(player, s, c))) then
				hits = hits + 1 -- o alvo ou um inimigo da Guerra (quem não pode levar dano já travou acima)
			end
		end
	end
	return hits, blocker
end

-- Beam (exevo vis lux, exevo gran vis lux, exevo max mort): linha reta de 1 sqm de largura.
-- 16/12 (Thiago: "os magos devem usar magias de beam também, se posicionar e atacar").
function Bot.isBeamSpell(words)
	local profile = profiles[words or ""]
	return profile ~= nil and profile.area:find("BEAM", 1, true) ~= nil
end

-- Direção que o jogo usa para mirar a magia direcional no alvo (a vertical ganha no empate).
local function aimDirection(dx, dy)
	if math.abs(dx) > math.abs(dy) then return dx > 0 and 1 or 3 end
	return dy > 0 and 2 or 0
end

-- Quantos a magia pegaria lançada de origin, virada para o alvo (sem lançar nem virar).
-- nil = magia sem formato conhecido ou o alvo fica fora da área a partir dali.
-- Segundo retorno: jogador que trava a área; terceiro: a direção.
function Bot.spellHitsFrom(player, words, target, origin, others)
	local mask = profiles[words] and maskFor(words)
	if not mask or not target or target:getHealth() <= 0 then return nil end
	local tp = target:getPosition()
	if origin.z ~= tp.z or not origin:isSightClear(tp) then return nil end
	local dx, dy = tp.x - origin.x, tp.y - origin.y
	local dir = mask.directional and aimDirection(dx, dy) or 0
	local offsets = mask.turns[dir]
	if not offsets[dx .. "," .. dy] then return nil end
	local hits, blocker = scanArea(player, Bot.getSettings(player), offsets, origin, mask.radius, others, target)
	return hits, blocker, dir
end

-- Returns hit count only when the primary target is in the actual footprint.
-- No cast or turn happens for a distant/blocked target or an unknown directional shape.
-- avoidPlayers: com jogador (que não seja inimigo da Guerra) na área, não usa;
-- o terceiro retorno é esse jogador.
function Bot.aimAttackSpell(player, words, target, others, minimum, avoidPlayers)
	local mask = profiles[words] and maskFor(words)
	if not mask then
		local spell = (Gerivia.Bot and Gerivia.Bot.spell or Spell)(words) -- cache (07/12)
		if spell and spell.needDirection and spell:needDirection() then return false, 0 end
		-- magia de alvo (exori vis...): só com o alvo selecionado, no alcance e à vista. Antes ia
		-- para a magia nativa e o personagem falava as palavras sem acertar nada (14/12, Thiago)
		if spell and ((spell.needTarget and spell:needTarget()) or (spell.needCasterTargetOrDirection and spell:needCasterTargetOrDirection())) then
			if not target or target:getHealth() <= 0 then return false, 0 end
			local cur = player:getTarget()
			if not cur or cur:getId() ~= target:getId() then return false, 0 end
			local pos, tp = player:getPosition(), target:getPosition()
			local okR, range = pcall(function() return spell.range and spell:range() end)
			range = okR and tonumber(range) or 0
			if range <= 0 then range = 3 end
			if pos.z ~= tp.z or pos:getDistance(tp) > range or not pos:isSightClear(tp) then return false, 0 end
		end
		return true, nil -- Targeted spells retain native range/target checks.
	end
	if not target or target:getHealth() <= 0 then return false, 0 end
	local pos, tp = player:getPosition(), target:getPosition()
	if pos.z ~= tp.z or not pos:isSightClear(tp) then return false, 0 end
	local settings = Bot.getSettings(player)
	local current = player:getDirection()
	if current < 0 or current > 3 then current = 0 end
	-- Match the native auto-aim direction too, so a player's aim preference cannot
	-- redirect the spell away from the footprint checked here. Vertical wins ties.
	local dx, dy = tp.x-pos.x, tp.y-pos.y
	local best = mask.directional and aimDirection(dx, dy) or 0
	-- Support preserves the player's direction; directional spells wait for alignment.
	if settings.walkEnabled == 0 and mask.directional and current ~= best then return false,0 end
	local offsets = mask.turns[best]
	if not offsets[dx .. "," .. dy] then return false, 0 end
	local bestCount, blocker = scanArea(player, settings, offsets, pos, mask.radius, others, target)
	if avoidPlayers and blocker then return false, bestCount, blocker end
	if bestCount < (minimum or 1) then return false, bestCount end
	if mask.directional and current ~= best then player:setDirection(best) end
	return true, bestCount
end

-- Runa de área no alvo: mesma conta, com a área centrada no alvo.
-- Runa sem área conhecida (sudden death etc.) devolve true, nil.
function Bot.aimAttackRune(player, name, target, others, minimum, avoidPlayers)
	local mask = runeProfiles[name] and maskFor(name)
	if not mask then return true, nil end
	if not target or target:getHealth() <= 0 then return false, 0 end
	local settings = Bot.getSettings(player)
	local hits, blocker = scanArea(player, settings, mask.turns[0], target:getPosition(), mask.radius, others, target)
	if avoidPlayers and blocker then return false, hits, blocker end
	if hits < (minimum or 1) then return false, hits end
	return true, hits
end

-- Runa de área sem o mínimo no alvo atual (16/12, Thiago: "tive que trocar a runa em área pra 2+ se
-- não fica tacando só magias individuais"): o alvo pode estar fora do bolo que o tanque segura.
-- Procura na tela o monstro que, no centro da runa, pega mais monstros (ao menos minimum) sem pegar
-- jogador. Devolve o monstro e quantos pega, ou nil.
function Bot.bestRuneTarget(player, name, current, others, minimum, avoidPlayers)
	if not runeProfiles[name] then return nil end
	local pos = player:getPosition()
	local best, bestHits = nil, (minimum or 1) - 1
	for _, c in ipairs(Game.getSpectators(pos, false, false, 7, 7, 5, 5)) do
		if c:isMonster() and not c:getMaster() and c:getHealth() > 0 and (not current or c:getId() ~= current:getId()) then
			local cp = c:getPosition()
			if cp.z == pos.z and pos:isSightClear(cp) then
				local ok, hits = Bot.aimAttackRune(player, name, c, others, minimum, avoidPlayers)
				if ok and (hits or 0) > bestHits then
					best, bestHits = c, hits
				end
			end
		end
	end
	return best, best and bestHits or nil
end
