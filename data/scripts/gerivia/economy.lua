-- Gerivia: economia de dinheiro rápido (aprovada pelo Thiago em 05/12/2026).
--   * Moedas dos monstros x Gerivia.Config.economy.goldMultiplier (rolagens extras só de moedas).
--     A chance dos itens é dobrada pelo rateLoot = 2 do config.lua; as moedas já caem quase
--     sempre (~90%), então o rateLoot quase não mexe nelas e o multiplicador fica aqui.
--   * 20.000 gp no banco no primeiro login de um personagem novo (até 3 personagens por conta).

local COIN_IDS = { [3031] = true, [3035] = true, [3043] = true } -- gold, platinum, crystal

local function thousands(n)
	local s = tostring(math.floor(n)):reverse():gsub("(%d%d%d)", "%1."):reverse()
	return (s:gsub("^%.", ""))
end

local function economy()
	return Gerivia.Config.economy or {}
end

local function onlyCoins(itemType)
	return COIN_IDS[itemType:getId()] == true
end

local goldDrop = EventCallback("GeriviaEconomyGold")

function goldDrop.monsterOnDropLoot(monster, corpse)
	if not monster or not corpse then
		return
	end
	local extra = math.floor((tonumber(economy().goldMultiplier) or 1) - 1)
	if extra <= 0 then
		return
	end
	local player = Player(corpse:getCorpseOwner())
	if not player or not player:canReceiveLoot() then
		return
	end
	local mType = monster:getType()
	if not mType or mType:isRewardBoss() then
		return
	end
	for _ = 1, extra do
		corpse:addLoot(mType:generateLootRoll({ factor = 1.0, gut = false, filter = onlyCoins }, {}, player))
	end
end

goldDrop:register()

-- Dinheiro inicial: uma vez por personagem, no máximo N personagens por conta.
-- Personagem que já existia antes desta regra (já tem XP ou já logou antes) não ganha.
local startGold = CreatureEvent("GeriviaStartingGold")

function startGold.onLogin(player)
	local cfg = economy()
	local amount = tonumber(cfg.startingGold) or 0
	if amount <= 0 then
		return true
	end
	local charKv = player:kv():scoped("gerivia")
	if charKv:get("starting-gold") then
		return true
	end
	-- só personagem novo: primeiro login e nível baixo
	local isNew = player:getLastLoginSaved() == 0 and player:getLevel() <= 8
	charKv:set("starting-gold", os.time())
	if not isNew then
		return true
	end
	local accountKv = kv:scoped("gerivia-account"):scoped(tostring(player:getAccountId()))
	local given = tonumber(accountKv:get("starting-gold-count")) or 0
	if given >= (tonumber(cfg.startingGoldPerAccount) or 3) then
		return true
	end
	accountKv:set("starting-gold-count", given + 1)
	player:setBankBalance(player:getBankBalance() + amount)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Bem-vindo ao Gerivia! Você começa com %s gp no banco.", thousands(amount)))
	logger.info("[GeriviaEconomia] {} ganhou {} gp iniciais (conta {}: {}/{})", player:getName(), amount, player:getAccountId(), given + 1, cfg.startingGoldPerAccount or 3)
	return true
end

startGold:register()
