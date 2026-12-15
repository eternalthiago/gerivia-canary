-- Gerivia: Natal. Presentes nos corpos durante a época "natal" (Gerivia.Config.natal).
-- A decoração das salas e a hunt de época ficam em private_hunt_rooms.lua e na config das hunts.
Gerivia = Gerivia or {}
Gerivia.Natal = Gerivia.Natal or {}
local N = Gerivia.Natal

local function cfg()
	return Gerivia.Config.natal
end

-- Textos em português: o cliente traduz pelas tabelas de idioma (en/es).
local TEXT_PRESENT = "Presente de Natal! Um embrulho caiu no corpo de %s."
local TEXT_BOOST = " E um boost de XP de 30 min foi guardado na sua conta."

function N.active(now)
	local c = cfg()
	if not c or not c.enabled then
		return false
	end
	local s = Gerivia.privateHuntSeason and Gerivia.privateHuntSeason(now)
	return s ~= nil and s.id == c.season
end

-- Sorteio de um abate. rand(): 0..1 (os testes passam outro). Devolve bundleId, comBoost.
function N.roll(rand)
	local c = cfg()
	rand = rand or math.random
	if rand() >= c.presentChance then
		return nil
	end
	local bundle = c.bundles[math.floor(rand() * #c.bundles) + 1] or c.bundles[1]
	return bundle, rand() < c.boostShare
end

function N.onKill(monster, corpse, rand)
	if not N.active(N.now) or not monster or not corpse or monster:getMaster() then
		return false
	end
	local player = Player(corpse:getCorpseOwner())
	if not player then
		return false
	end
	local bundle, withBoost = N.roll(rand)
	if not bundle then
		return false
	end
	if not corpse:addItem(bundle, 1) then
		return false
	end
	local text = string.format(TEXT_PRESENT, monster:getName())
	if withBoost and Gerivia.Boosts and Gerivia.Boosts.grant then
		if Gerivia.Boosts.grant(player:getAccountId(), cfg().boostProduct, 1, "natal", player:getGuid()) then
			text = text .. TEXT_BOOST
		end
	end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, text)
	monster:getPosition():sendMagicEffect(CONST_ME_GIFT_WRAPS)
	return true
end

if EventCallback then
	local kill = EventCallback("GeriviaNatalPresents")
	function kill.monsterPostDropLoot(monster, corpse)
		N.onKill(monster, corpse)
	end
	kill:register()
end
