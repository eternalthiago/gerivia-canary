-- Gerivia: lucro por hora e histórico das sessões do bot (pedido do Thiago, 05/12/2026).
-- Lucro = valor do loot que caiu (preço de venda no NPC; moedas pelo valor) - supplies gastos
-- (preço da compra automática). O histórico guarda as últimas sessões de cada personagem em
-- memória (o site continua com o histórico completo em gerivia_bot_sessions).

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local COINS = { [3031] = 1, [3035] = 100, [3043] = 10000 }
local MAX_HISTORY = 5
Bot.history = Bot.history or {}

function Bot.supplyPrice(name)
	local e = Bot.catalogEntry and Bot.catalogEntry(name)
	return e and tonumber(e.price) or 0
end

local function itemValue(item)
	local count = item.getCount and item:getCount() or 1
	local coin = COINS[item:getId()]
	if coin then
		return coin * count
	end
	local price = Bot.sellPriceOf and Bot.sellPriceOf(item) or 0
	return (tonumber(price) or 0) * count
end

function Bot.corpseValue(corpse)
	if not corpse or not corpse.getItems then
		return 0
	end
	local ok, items = pcall(function()
		return corpse:getItems(true)
	end)
	if not ok or type(items) ~= "table" then
		return 0
	end
	local total = 0
	for _, item in ipairs(items) do
		local okV, v = pcall(itemValue, item)
		if okV then
			total = total + v
		end
	end
	return total
end

function Bot.sessionStats(player, state)
	local elapsed = math.max(1, os.time() - (state.startedAt or os.time()))
	local loot = state.lootDropped or 0
	local cost = state.supplyCost or 0
	local profit = loot - cost
	return {
		lootDropped = loot,
		supplyCost = cost,
		profit = profit,
		profitPerHour = math.floor(profit * 3600 / elapsed),
		lootPerHour = math.floor(loot * 3600 / elapsed),
	}
end

function Bot.recordSession(player, state, reason)
	local st = Bot.sessionStats(player, state)
	local guid = player:getGuid()
	local list = Bot.history[guid] or {}
	table.insert(list, 1, {
		endedAt = os.time(),
		seconds = math.max(0, os.time() - (state.startedAt or os.time())),
		xp = math.max(0, player:getExperience() - (state.startXp or player:getExperience())),
		kills = state.kills or 0,
		profit = st.profit,
		loot = st.lootDropped,
		cost = st.supplyCost,
		reason = reason,
	})
	while #list > MAX_HISTORY do
		table.remove(list)
	end
	Bot.history[guid] = list
end

-- status de cada segundo: lucro e lucro por hora
local previousStatus = Gerivia.BotHud and Gerivia.BotHud.status
if previousStatus and not Bot.statsWrapped then
	Bot.statsWrapped = true
	Gerivia.BotHud.status = function(player)
		local out = previousStatus(player)
		local state = Bot.active[player:getId()]
		if state then
			for k, v in pairs(Bot.sessionStats(player, state)) do
				out[k] = v
			end
		end
		return out
	end
end

Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.stats = {
	settings = function(player)
		return { history = Bot.history[player:getGuid()] or {} }
	end,
}
