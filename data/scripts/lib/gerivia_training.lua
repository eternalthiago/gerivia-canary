-- Gerivia: treino offline pelo painel (VIP), sem ir até as estátuas de treino.
-- O treino é o mesmo do Canary (data/scripts/creaturescripts/player/offline_training.lua): o
-- personagem sai do jogo com a skill marcada e, no próximo login, ganha o que treinou (no máximo o
-- tempo guardado, até 12 h; menos de 10 min fora não conta). Aqui ficam a lista de skills, a
-- recomendação e a saída de propósito (o cliente web não reconecta e vai para o app do site).
-- Tela do painel: panel_hud.lua (S.training / A.training). Números em Gerivia.Config.training.

Gerivia = Gerivia or {}
Gerivia.Training = Gerivia.Training or {}
local T = Gerivia.Training

-- skills das estátuas (skill_trainer.lua). A constante do Canary é lida na hora (o teste não tem).
T.SKILLS = {
	{ key = "sword", const = "SKILL_SWORD", label = "Espada" },
	{ key = "axe", const = "SKILL_AXE", label = "Machado" },
	{ key = "club", const = "SKILL_CLUB", label = "Clava" },
	{ key = "distance", const = "SKILL_DISTANCE", label = "Distância" },
	{ key = "magic", const = "SKILL_MAGLEVEL", label = "Nível mágico" },
	{ key = "fist", const = "SKILL_FIST", label = "Punhos" },
}

function T.cfg()
	return (Gerivia.Config and Gerivia.Config.training) or {}
end

function T.skillByKey(key)
	for _, s in ipairs(T.SKILLS) do
		if s.key == key then
			return s
		end
	end
	return nil
end

function T.skillById(id)
	for _, s in ipairs(T.SKILLS) do
		if _G[s.const] ~= nil and _G[s.const] == id then
			return s
		end
	end
	return nil
end

-- vocação base (baseid do vocations.xml): 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk
local BASE = { [1] = "mage", [2] = "mage", [3] = "paladin", [4] = "knight", [9] = "monk" }
T.BASE = BASE

local MELEE = { sword = true, axe = true, club = true }

-- Recomendação (regra pura, testada sem o Canary).
-- info = { base = "mage"|"paladin"|"knight"|"monk"|"none", weapon = "sword"|"axe"|"club"|"distance"|"wand"|"fist"|nil,
--          skills = { sword = 10, axe = 10, ... } }
-- Devolve a chave da skill e o motivo (texto curto para o jogador).
function T.recommend(info)
	local base = info.base or "none"
	local weapon = info.weapon
	local skills = info.skills or {}
	if base == "mage" then
		return "magic", "Para magos o nível mágico aumenta o dano das magias, das runas e da cura."
	elseif base == "paladin" then
		return "distance", "Paladinos atacam à distância. O escudo também treina junto."
	elseif base == "monk" then
		return "fist", "Monges lutam com os punhos."
	end
	-- knight e sem vocação: a arma na mão; sem arma corpo a corpo, a melhor skill de corpo a corpo
	if weapon and MELEE[weapon] then
		return weapon, "É o tipo da arma que você está usando. O escudo também treina junto."
	end
	if base == "none" and weapon == "distance" then
		return "distance", "É o tipo da arma que você está usando."
	end
	local best, bestLevel = "sword", -1
	for _, key in ipairs({ "sword", "axe", "club" }) do
		local lvl = tonumber(skills[key]) or 0
		if lvl > bestLevel then
			best, bestLevel = key, lvl
		end
	end
	return best, "É a sua melhor skill de corpo a corpo. O escudo também treina junto."
end

-- arma nas mãos do personagem -> chave do tipo
local function weaponKey(player)
	local map = {}
	if WEAPON_SWORD then
		map[WEAPON_SWORD] = "sword"
		map[WEAPON_AXE] = "axe"
		map[WEAPON_CLUB] = "club"
		map[WEAPON_DISTANCE] = "distance"
		map[WEAPON_WAND] = "wand"
		if WEAPON_FIST then
			map[WEAPON_FIST] = "fist"
		end
	end
	for _, slot in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
		local item = slot and player:getSlotItem(slot)
		if item then
			local it = ItemType(item:getId())
			local key = it and it.getWeaponType and map[it:getWeaponType()]
			if key then
				return key
			end
		end
	end
	return nil
end

local function skillLevel(player, s)
	local id = _G[s.const]
	if s.key == "magic" then
		return player.getBaseMagicLevel and player:getBaseMagicLevel() or player:getMagicLevel()
	end
	return player.getSkillLevel and player:getSkillLevel(id) or 0
end

-- Pode sair para treinar agora? Devolve true ou false e o motivo.
-- opts.fromApp: saída pelo app com o bot ligado (gerivia_app_leave.lua): monstro atacando não impede.
function T.check(player, opts)
	local c = T.cfg()
	if c.enabled == false then
		return false, "Treino offline pelo painel está desligado."
	end
	if c.vipOnly ~= false and not player:isVip() then
		return false, "Treino offline pelo painel é só para VIP. Sem VIP, use as estátuas de treino."
	end
	if player:isPzLocked() or (not (opts and opts.fromApp) and player:getCondition(CONDITION_INFIGHT, CONDITIONID_DEFAULT)) then
		return false, "Saia do combate antes de ir treinar."
	end
	if Gerivia.Idle and Gerivia.Idle.activeHunt and Gerivia.Idle.activeHunt(player:getGuid()) then
		return false, "Este personagem está em hunt idle."
	end
	local left = math.floor((player:getOfflineTrainingTime() or 0) / 1000)
	if left < 600 then
		return false, "Sem tempo de treino guardado agora. Ele volta a encher enquanto você fica fora do jogo sem treinar."
	end
	return true
end

-- 13/12: treino pedido pelo app com o personagem já fora do jogo (app_remote.lua, Game.getOfflinePlayer).
-- O login do Canary somaria ao tempo guardado o tempo fora até agora (estava sem skill marcada); faz isso
-- aqui, marca a skill e devolve true. Quem chama grava e põe lastlogout = agora: o treino conta daqui.
function T.startOffline(player, key, nowTs)
	local s = type(key) == "string" and T.skillByKey(key) or nil
	local id = s and _G[s.const]
	if not s or id == nil then
		return false, "Escolha a skill do treino."
	end
	local c = T.cfg()
	if c.enabled == false then
		return false, "Treino offline pelo painel está desligado."
	end
	if c.vipOnly ~= false and not player:isVip() then
		return false, "Treino offline pelo app é só para VIP. Sem VIP, use as estátuas de treino no jogo."
	end
	if Gerivia.Idle and Gerivia.Idle.activeHunt and Gerivia.Idle.activeHunt(player:getGuid()) then
		return false, "Este personagem está em hunt idle."
	end
	if (player:getOfflineTrainingSkill() or -1) ~= (SKILL_NONE or -1) then
		return false, "Este personagem já está treinando."
	end
	local lastLogout = player:getLastLogout() or 0
	local away = lastLogout ~= 0 and math.max(0, math.min(nowTs - lastLogout, 86400 * 21)) or 0
	if away > 0 then
		player:addOfflineTrainingTime(away * 1000) -- o Canary limita a 12 h
	end
	local bank = math.floor(math.min(43200, (player:getOfflineTrainingTime() or 0) / 1000))
	if bank < 600 then
		return false, "Sem tempo de treino guardado agora. Ele volta a encher enquanto você fica fora do jogo sem treinar."
	end
	player:setOfflineTrainingSkill(id)
	logger.info("[Gerivia] treino offline pelo app (fora do jogo): {} treina {}", player:getName(), s.key)
	return true, string.format("%s foi treinar %s (até %d h). Entre no jogo depois de pelo menos 10 min para receber o treino; entrar antes cancela.", player:getName(), s.label, math.max(1, math.floor(bank / 3600)))
end

-- Skill indicada para o personagem (vocação e arma na mão).
function T.recommendFor(player)
	local voc = player:getVocation()
	local skills = {}
	for _, s in ipairs(T.SKILLS) do
		skills[s.key] = skillLevel(player, s)
	end
	return (T.recommend({ base = BASE[voc and voc.getBaseId and voc:getBaseId() or 0] or "none", weapon = weaponKey(player), skills = skills }))
end

-- 19/12 (Thiago: "sempre quem não está caçando fica treinando off"): o revezamento marca o treino
-- da skill indicada antes de tirar o personagem do jogo. Na próxima vez dele o login entrega o treino
-- (pelo menos 10 min fora). A stamina recupera do mesmo jeito. Devolve a skill ou nil.
function T.markForRotation(player)
	local c = T.cfg()
	if c.rotation == false or (player:getOfflineTrainingSkill() or -1) ~= (SKILL_NONE or -1) then
		return nil
	end
	if not T.check(player, { fromApp = true }) then
		return nil
	end
	local s = T.skillByKey(T.recommendFor(player) or "")
	local id = s and _G[s.const]
	if id == nil then
		return nil
	end
	player:setOfflineTrainingSkill(id)
	return s
end

-- Estado para a tela do painel.
function T.view(player)
	local c = T.cfg()
	local voc = player:getVocation()
	local base = BASE[voc and voc.getBaseId and voc:getBaseId() or 0] or "none"
	local weapon = weaponKey(player)
	local skills, list = {}, {}
	for _, s in ipairs(T.SKILLS) do
		skills[s.key] = skillLevel(player, s)
	end
	local rec, why = T.recommend({ base = base, weapon = weapon, skills = skills })
	for _, s in ipairs(T.SKILLS) do
		list[#list + 1] = { key = s.key, label = s.label, level = skills[s.key], recommended = s.key == rec or nil }
	end
	local ok, reason = T.check(player)
	local bank = math.floor((player:getOfflineTrainingTime() or 0) / 1000)
	return {
		vip = player:isVip() and true or false,
		canStart = ok and true or false,
		reason = reason,
		skills = list,
		recommended = rec,
		why = why,
		bankSeconds = bank,
		maxSeconds = 43200,
		minSeconds = 600,
		appUrl = (Gerivia.Config.app and Gerivia.Config.app.url) or nil,
	}
end

-- Aviso ao cliente web antes de tirar o personagem de propósito: não reconectar e ir para o app
-- (kind = "training", "idle", "market"...). Protocolo: gerivia/docs/bot-hud-protocolo.md
function T.leaveNotice(kind)
	local app = Gerivia.Config and Gerivia.Config.app
	local msg = { t = "noreconnect", kind = kind }
	-- só nas saídas que o jogador pediu (hunt idle, treino); a idle automática do celular e o
	-- personagem vendido no mercado não levam ao app
	if app and app.url and app.redirectOnLeave ~= false and (kind == "idle" or kind == "training") then
		msg.go = app.url
	end
	return msg
end

-- Marca a skill e tira o personagem do jogo (como a estátua). Devolve true ou false e o motivo.
function T.start(player, key)
	local s = type(key) == "string" and T.skillByKey(key) or nil
	local id = s and _G[s.const]
	if not s or id == nil then
		return false, "Skill desconhecida."
	end
	local ok, why = T.check(player)
	if not ok then
		return false, why
	end
	player:setOfflineTrainingSkill(id)
	local hours = math.floor(math.min(43200, player:getOfflineTrainingTime() / 1000) / 3600)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Você foi treinar %s offline (até %d h). Entre de novo depois de pelo menos 10 min para receber o treino.", s.label, math.max(1, hours)))
	logger.info("[Gerivia] treino offline pelo painel: {} treina {}", player:getName(), s.key)
	if Gerivia.BotHud and Gerivia.BotHud.send then
		pcall(Gerivia.BotHud.send, player, T.leaveNotice("training"))
	end
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p and p:getOfflineTrainingSkill() == id then
			p:remove(false)
		end
	end, 1500)
	return true, "Indo treinar " .. s.label .. "..."
end
