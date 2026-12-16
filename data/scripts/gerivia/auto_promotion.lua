-- Gerivia: promoção automática no nível 20 (15/12, Thiago: "todo personagem que pegar lvl 20 pegar
-- promotion automático"). Sem NPC e sem custo: ao subir para o nível 20 (ou ao logar já acima dele)
-- o personagem vira a vocação promovida, como o NPC faz (setVocation + kv "promoted").

Gerivia = Gerivia or {}
Gerivia.AutoPromotion = Gerivia.AutoPromotion or {}
local AP = Gerivia.AutoPromotion

AP.level = 20

local TEXT = {
	pt = "Você foi promovido a %s! A promoção é automática no nível %d.",
	en = "You were promoted to %s! Promotion is automatic at level %d.",
	es = "¡Fuiste promovido a %s! La promoción es automática en el nivel %d.",
}

-- Promove se já pode. Devolve a vocação nova ou nil.
function AP.check(player, level)
	if not player or not player.getVocation then
		return nil
	end
	level = level or player:getLevel()
	if level < AP.level then
		return nil
	end
	local voc = player:getVocation()
	local promotion = voc and voc:getPromotion()
	if not promotion or promotion:getId() == voc:getId() then
		return nil
	end
	local kv = player.kv and player:kv()
	if kv and kv:get("promoted") then
		return nil
	end
	if not player:setVocation(promotion) then
		return nil
	end
	if kv then
		kv:set("promoted", true)
	end
	if player.addMinorCharmEchoes then
		player:addMinorCharmEchoes(100) -- o mesmo que o NPC dá
	end
	local lang = Gerivia.playerLang and Gerivia.playerLang(player) or "pt"
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format(TEXT[lang] or TEXT.pt, promotion:getName(), AP.level))
	player:getPosition():sendMagicEffect(CONST_ME_HOLYAREA)
	logger.info("[Gerivia] Promoção automática: {} virou {}", player:getName(), promotion:getName())
	return promotion
end

local login = CreatureEvent("GeriviaAutoPromotionLogin")
function login.onLogin(player)
	AP.check(player)
	player:registerEvent("GeriviaAutoPromotionAdvance")
	return true
end
login:register()

local advance = CreatureEvent("GeriviaAutoPromotionAdvance")
function advance.onAdvance(player, skill, oldLevel, newLevel)
	if skill == SKILL_LEVEL and newLevel > oldLevel then
		AP.check(player, newLevel)
	end
	return true
end
advance:register()
