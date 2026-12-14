-- Gerivia: loot por hunt no bot (pedido do Thiago, 05/12/2026).
-- A tela mostra o que dropa na hunt escolhida (loot dos monstros dela) e o jogador marca item a
-- item: vender, guardar ou não lootear. "Não lootear" vira a lista de pular do loot automático
-- (player:setQuickLootSkipList, C++). Vender usa sellList/sellExcept de sempre.
-- Capacidade: com a cap abaixo da reserva (o peso que a reposição precisa + loot.capReserveOz)
-- o bot (1) vende na hora o que está marcado para vender, se puder, e (2) deixa de lootear o que
-- vale pouco por oz, até a cap voltar. Assim sobra cap para as poções.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local function cfg()
	return (Gerivia.BotConfig or {}).loot or {}
end

local function nowMs()
	return systemTime()
end

local function toSet(list)
	local out = {}
	for _, x in ipairs(list) do
		out[x] = true
	end
	return out
end

local function without(list, name)
	local out = {}
	for _, x in ipairs(list) do
		if x ~= name then
			out[#out + 1] = x
		end
	end
	return out
end

local function withItem(list, name)
	for _, x in ipairs(list) do
		if x == name then
			return list
		end
	end
	local out = {}
	for i, x in ipairs(list) do
		out[i] = x
	end
	out[#out + 1] = name
	return out
end

-- Loot da hunt -------------------------------------------------------------------------------

local function findHunt(id)
	for _, h in ipairs(Bot.presetHunts and Bot.presetHunts() or {}) do
		if h.id == id then
			return h
		end
	end
	return nil
end

local lootCache = {}

local function addLoot(out, seen, list, monsterName)
	for _, l in ipairs(list or {}) do
		local id = tonumber(l.itemId) or 0
		if id > 0 then
			local it = ItemType(id)
			local name = it and it:getName() or ""
			name = name:lower()
			if name ~= "" and not (it.isContainer and it:isContainer() and l.childLoot and #l.childLoot > 0) then
				local e = seen[name]
				if not e then
					e = { name = name, id = id, weight = it.getWeight and math.floor(it:getWeight()) / 100 or 0, chance = 0, monsters = {} }
					seen[name] = e
					out[#out + 1] = e
				end
				e.chance = math.max(e.chance, (tonumber(l.chance) or 0) / 1000) -- %
				e.monsters[monsterName] = true
			end
			if l.childLoot then
				addLoot(out, seen, l.childLoot, monsterName)
			end
		end
	end
end

-- itens que os monstros da hunt dropam: { name, id, weight (oz), chance (%), price (gp ou nil) }
function Bot.huntLoot(huntId)
	if lootCache[huntId] then
		return lootCache[huntId]
	end
	local h = findHunt(huntId)
	if not h then
		return nil
	end
	local out, seen = {}, {}
	for _, m in ipairs(h.monsters or {}) do
		local mt = MonsterType(m)
		if mt and mt.getLoot then
			addLoot(out, seen, mt:getLoot(), m)
		end
	end
	for _, e in ipairs(out) do
		e.price = Bot.sellPriceByName(e.name)
		local ms = {}
		for name in pairs(e.monsters) do
			ms[#ms + 1] = name
		end
		table.sort(ms)
		e.monsters = ms
	end
	-- o que vende primeiro (mais caro), depois o resto pelo nome
	table.sort(out, function(a, b)
		if (a.price ~= nil) ~= (b.price ~= nil) then
			return a.price ~= nil
		end
		if a.price and b.price and a.price ~= b.price then
			return a.price > b.price
		end
		return a.name < b.name
	end)
	lootCache[huntId] = out
	return out
end

-- cartão da hunt no painel: aparência dos monstros e os itens que mais valem
local cardCache = {}
function Bot.huntCard(huntId)
	if cardCache[huntId] then
		return cardCache[huntId]
	end
	local h = findHunt(huntId)
	if not h then
		return nil
	end
	local monsters = {}
	for _, m in ipairs(h.monsters or {}) do
		local mt = MonsterType(m)
		local o = mt and mt.getOutfit and mt:getOutfit() or {}
		monsters[#monsters + 1] = {
			name = m,
			look = { t = o.lookType or 0, h = o.lookHead or 0, b = o.lookBody or 0, l = o.lookLegs or 0, f = o.lookFeet or 0, a = o.lookAddons or 0, x = o.lookTypeEx or 0 },
		}
	end
	local loot = {}
	for _, e in ipairs(Bot.huntLoot(huntId) or {}) do
		if e.price and #loot < 6 and e.name ~= "gold coin" and e.name ~= "platinum coin" then
			loot[#loot + 1] = e.id
		end
	end
	cardCache[huntId] = { monsters = monsters, loot = loot }
	return cardCache[huntId]
end

local function isMoney(name)
	return name == "gold coin" or name == "platinum coin" or name == "crystal coin"
end

-- status de cada item: sell | depot (VIP, vai para o depot) | keep (fica na mochila) | skip
function Bot.lootStatus(s, name)
	if toSet(Bot.split(s.lootSkip or ""))[name] then
		return "skip"
	end
	if toSet(Bot.split(s.lootDepot or ""))[name] then
		return "depot"
	end
	if Bot.sellMode(s) == "all" then
		if Bot.sellPriceByName(name) and not toSet(Bot.split(s.sellExcept or ""))[name] and not (Bot.sellKeeps(s))[name] then
			return "sell"
		end
		return "keep"
	end
	return toSet(Bot.split(s.sellList or ""))[name] and "sell" or "keep"
end

-- Lista de pular do loot automático -----------------------------------------------------------

-- Todos os ids de um nome. Há itens com o mesmo nome (ex.: "burst arrow" 3449, o que o dragon
-- dropa, e 22119), e ItemType(nome) devolve só um deles: a arrow do dragon continuava sendo
-- pega mesmo marcada como "não lootear" (06/12). O índice é montado uma vez, na primeira vez.
local nameIndex
function Bot.itemIdsByName(name)
	name = tostring(name or ""):lower()
	if not nameIndex then
		nameIndex = {}
		for id = 100, 65000 do
			local it = ItemType(id)
			local real = it and it:getId() or 0
			if real == id then
				local n = (it:getName() or ""):lower()
				if n ~= "" then
					local list = nameIndex[n]
					if not list then
						list = {}
						nameIndex[n] = list
					end
					list[#list + 1] = id
				end
			end
		end
	end
	local list = nameIndex[name]
	if list then
		return list
	end
	local it = ItemType(name)
	local id = it and it:getId() or 0
	return id > 0 and { id } or {}
end

-- Comida na mochila, em segundos de estômago (cada comida do bot vale o tempo que dá ao comer).
function Bot.foodStockSeconds(player)
	local total = 0
	for _, f in ipairs((Gerivia.BotConfig.eat or {}).foods or {}) do
		total = total + player:getItemCount(f.id) * (f.seconds or 0)
	end
	return total
end

-- Já tem comida bastante (loot.foodCarryMaxSeconds): para de pegar comida dos corpos, para não
-- encher a cap em hunt que dropa muita comida. Volta a pegar quando o estoque baixa.
function Bot.foodFull(player)
	local max = cfg().foodCarryMaxSeconds or 0
	return max > 0 and Bot.foodStockSeconds(player) >= max
end

local function skipIds(player, s, lowCap, foodFull)
	local ids, seen = {}, {}
	local function add(name)
		for _, id in ipairs(Bot.itemIdsByName(name)) do
			if id > 0 and not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
	end
	for _, name in ipairs(Bot.split(s.lootSkip or "")) do
		add(name)
	end
	if foodFull then
		for _, f in ipairs((Gerivia.BotConfig.eat or {}).foods or {}) do
			if not seen[f.id] then
				seen[f.id] = true
				ids[#ids + 1] = f.id
			end
		end
	end
	if lowCap and (tonumber(s.lootLowCap) or 0) ~= 0 then
		-- cap baixa: só pega o que vale a pena por oz (moedas sempre, vão para o banco)
		local hunt = Bot.presetDefaultHunt and Bot.presetDefaultHunt(player)
		local minPerOz = cfg().lowCapMinGpPerOz or 20
		local keep = Bot.sellKeeps(s)
		for _, e in ipairs((hunt and Bot.huntLoot(hunt)) or {}) do
			if not isMoney(e.name) and not keep[e.name] and e.weight > 0 and (e.price or 0) / e.weight < minPerOz then
				add(e.name)
			end
		end
	end
	return ids
end

-- ids que o jogador não quer pegar agora (lista do loot + comida cheia + cap baixa); a party usa
-- para recolher os corpos com a mesma escolha do assistente (14/12)
function Bot.lootSkipIds(player, state)
	local s = Bot.getSettings(player)
	local set = {}
	for _, id in ipairs(skipIds(player, s, state and state.capLow, Bot.foodFull(player))) do
		set[id] = true
	end
	return set
end

function Bot.applyLootSkip(player, lowCap)
	if not player.setQuickLootSkipList then
		return false
	end
	local s = Bot.getSettings(player)
	return player:setQuickLootSkipList(skipIds(player, s, lowCap, Bot.foodFull(player)))
end

-- Capacidade -------------------------------------------------------------------------------

-- quanto de cap (oz) a reposição precisa para completar as poções e runas
function Bot.refillWeight(player, s)
	local need = 0
	for name, target in pairs(Bot.refillTargets(s)) do
		local it = ItemType(name)
		local id = it and it:getId() or 0
		if id > 0 then
			local missing = math.max(0, target - player:getItemCount(id))
			need = need + missing * ((it.getWeight and it:getWeight() or 0) / 100)
		end
	end
	return need
end

function Bot.capReserve(player, s)
	return (cfg().capReserveOz or 100) + Bot.refillWeight(player, s)
end

-- chamado a cada tick do bot, antes do serviço VIP
function Bot.lootTick(player, state, s)
	if nowMs() < (state.nextLootCheck or 0) then
		return
	end
	state.nextLootCheck = nowMs() + (cfg().checkMs or 3000)
	local free = player:getFreeCapacity() / 100
	local reserve = Bot.capReserve(player, s)
	local low = free < reserve
	if state.capLow and free >= reserve + (cfg().capHysteresisOz or 50) then
		low = false
	elseif state.capLow then
		low = true
	end
	local foodFull = Bot.foodFull(player)
	if foodFull ~= (state.foodFull or false) then
		state.foodFull = foodFull
		state.nextSkipApply = 0
	end
	if low ~= (state.capLow or false) then
		state.capLow = low
		state.nextSkipApply = nowMs() + (cfg().skipReapplyMs or 30000)
		Bot.applyLootSkip(player, low)
		if low then
			Bot.alert(player, "low-capacity", string.format("Capacidade %d oz (reserva para poções: %d oz). Pegando só loot que vale a pena.", math.floor(free), math.floor(reserve)), state)
		end
	end
	-- a janela de quick loot do cliente também troca a lista: com o bot ligado, vale a do bot
	if nowMs() >= (state.nextSkipApply or 0) then
		state.nextSkipApply = nowMs() + (cfg().skipReapplyMs or 30000)
		Bot.applyLootSkip(player, low)
	end
	if not low then
		return
	end
	-- VIP: o que vai para o depot sai da mochila já (libera cap)
	if player:isVip() and Bot.depotLoot and nowMs() >= (state.nextCapDepot or 0) then
		state.nextCapDepot = nowMs() + (cfg().capSellEveryMs or 15000)
		Bot.depotLoot(player, s)
	end
	-- VIP: vende na hora, sem esperar o ciclo de 1 minuto, e repõe com a cap liberada
	local c = Gerivia.BotConfig
	if player:isVip() and c.vip.autoSell and Bot.sellEnabled(s) and nowMs() >= (state.nextCapSell or 0) then
		state.nextCapSell = nowMs() + (cfg().capSellEveryMs or 15000)
		local earned = Bot.sellLoot(player, s)
		if earned > 0 then
			state.lootValue = (state.lootValue or 0) + earned
			if c.vip.autoRefill then
				state.suppliesSpent = (state.suppliesSpent or 0) + Bot.refill(player, s, state)
			end
		end
	end
end

-- Painel (opcode 201) ------------------------------------------------------------------------

function Bot.lootMessage(player, huntId)
	if not findHunt(huntId or "") then
		huntId = Bot.presetDefaultHunt and Bot.presetDefaultHunt(player) or nil
	end
	local s = Bot.getSettings(player)
	local items = {}
	for _, e in ipairs((huntId and Bot.huntLoot(huntId)) or {}) do
		if not isMoney(e.name) then
			items[#items + 1] = {
				name = e.name, id = e.id, weight = e.weight, chance = e.chance, price = e.price,
				monsters = e.monsters, status = Bot.lootStatus(s, e.name),
			}
		end
	end
	local hunts = {}
	for _, h in ipairs(Bot.presetHunts and Bot.presetHunts() or {}) do
		hunts[#hunts + 1] = { id = h.id, name = h.name, minLevel = h.minLevel }
	end
	local h = huntId and findHunt(huntId)
	local Hud = Gerivia.BotHud
	return {
		t = "loot",
		hunt = huntId,
		huntName = h and h.name or nil,
		hunts = hunts,
		items = items,
		canSell = Hud and Hud.tradeAllowed and Hud.tradeAllowed(player) or player:isVip(),
		canDepot = player:isVip() and true or false,
		vip = player:isVip(),
		sellMode = Bot.sellMode(s),
		lowCap = (tonumber(s.lootLowCap) or 0) ~= 0,
		freeCap = math.floor(player:getFreeCapacity() / 100),
		capReserve = math.floor(Bot.capReserve(player, s)),
	}
end

local MAX_SKIP = 200

-- muda um item: status = sell | depot | keep | skip
function Bot.setLootStatus(player, name, status)
	if type(name) ~= "string" or #name > 60 then
		return false, "Item inválido."
	end
	name = name:lower()
	local it = ItemType(name)
	if not it or it:getId() == 0 then
		return false, "Item desconhecido."
	end
	local s = Bot.getSettings(player)
	local sell, except, skip = Bot.split(s.sellList or ""), Bot.split(s.sellExcept or ""), Bot.split(s.lootSkip or "")
	local depot = without(Bot.split(s.lootDepot or ""), name)
	local Hud = Gerivia.BotHud
	local canSell = Hud and Hud.tradeAllowed and Hud.tradeAllowed(player) or player:isVip()
	if status == "sell" then
		if not canSell then
			return false, "Vender loot é benefício VIP."
		end
		if not Bot.sellPriceByName(name) then
			return false, "O bot não vende " .. name .. "."
		end
		if Bot.sellMode(s) == "all" then
			except = without(except, name)
		else
			sell = withItem(sell, name)
		end
		skip = without(skip, name)
	elseif status == "keep" or status == "depot" then
		if status == "depot" then
			if not player:isVip() then
				return false, "Mandar loot direto para o depot é benefício VIP."
			end
			depot = withItem(depot, name)
		end
		sell = without(sell, name)
		skip = without(skip, name)
		if Bot.sellMode(s) == "all" and Bot.sellPriceByName(name) then
			except = withItem(except, name)
		end
	elseif status == "skip" then
		sell = without(sell, name)
		except = without(except, name)
		skip = withItem(skip, name)
		if #skip > MAX_SKIP then
			return false, "Máximo de " .. MAX_SKIP .. " itens sem lootear."
		end
	else
		return false, "Escolha vender, DP, BP ou não lootear."
	end
	local max = (Gerivia.BotConfig.vip or {}).maxSellList or 200
	if #sell > max or #except > max or #depot > max then
		return false, "Lista cheia (máximo " .. max .. " itens)."
	end
	Bot.set(player, "sellList", table.concat(sell, ";"))
	Bot.set(player, "sellExcept", table.concat(except, ";"))
	Bot.set(player, "lootSkip", table.concat(skip, ";"))
	if table.concat(depot, ";") ~= (s.lootDepot or "") then
		Bot.set(player, "lootDepot", table.concat(depot, ";"))
	end
	local state = Bot.active[player:getId()]
	Bot.applyLootSkip(player, state and state.capLow)
	return true
end

-- vários de uma vez: what = "junk" (não lootear o que não vende) | "sellAll" (vender tudo que vende)
-- | "reset" (guardar tudo da hunt)
function Bot.lootBulk(player, huntId, what)
	local list = Bot.huntLoot(huntId or "")
	if not list then
		return false, "Hunt desconhecida."
	end
	local s = Bot.getSettings(player)
	local keep = Bot.sellKeeps(s)
	for _, e in ipairs(list) do
		if not isMoney(e.name) and not keep[e.name] then
			local want
			if what == "junk" and not e.price then
				want = "skip"
			elseif what == "sellAll" and e.price then
				want = "sell"
			elseif what == "reset" then
				want = "keep"
			end
			if want and Bot.lootStatus(Bot.getSettings(player), e.name) ~= want then
				local ok, err = Bot.setLootStatus(player, e.name, want)
				if not ok then
					return false, err
				end
			end
		end
	end
	return true
end

Gerivia.BotHud = Gerivia.BotHud or {}
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.loot = {
	keys = { lootLowCap = true },
	settings = function(player, s)
		return { lootSkip = Bot.split(s.lootSkip or ""), lootLowCap = (tonumber(s.lootLowCap) or 0) ~= 0 }
	end,
	apply = function(player, key, value)
		if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
			return false, "Valor inválido."
		end
		Bot.set(player, key, (value == true or value == 1) and 1 or 0)
		return true
	end,
}

-- ao desligar o bot volta a lista normal (sem o corte da cap baixa)
local previousStop = Bot.stop
if previousStop and not Bot.lootStopWrapped then
	Bot.lootStopWrapped = true
	Bot.stop = function(player, ...)
		local state = player and Bot.active[player:getId()]
		local r = { previousStop(player, ...) }
		if state and state.capLow then
			Bot.applyLootSkip(player, false)
		end
		return (unpack or table.unpack)(r)
	end
end

-- a lista de pular não fica salva no Canary: aplica de novo ao entrar. O cliente (OTClient,
-- game_quickloot) manda a lista de quick loot dele ao começar o jogo e ela substitui a nossa:
-- a cada entrada ou reconexão o "não pegar" do bot sumia (08/12, Eternal Lyst). Por isso aplica
-- de novo depois que o cliente terminou de entrar.
local function reapplyLater(playerId)
	local p = Player(playerId)
	if p then
		local state = Bot.active[playerId]
		Bot.applyLootSkip(p, state and state.capLow or false)
	end
end
Bot.lootReapplyLater = reapplyLater

local login = CreatureEvent("GeriviaBotLootLogin")
function login.onLogin(player)
	Bot.applyLootSkip(player, false)
	for _, ms in ipairs(cfg().skipReapplyAfterLoginMs or { 3000, 10000 }) do
		addEvent(reapplyLater, ms, player:getId())
	end
	return true
end
login:register()
