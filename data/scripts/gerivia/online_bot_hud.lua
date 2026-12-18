-- Gerivia: canal entre o bot do servidor e o HUD do cliente web.
-- O servidor continua sendo o dono do bot e das configurações (kv "gerivia-bot");
-- o HUD só mostra o estado e manda pedidos. Tudo que chega é validado aqui.
-- Formato das mensagens: gerivia/docs/bot-hud-protocolo.md

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
local Hud = Gerivia.BotHud
local Bot = Gerivia.Bot
Hud.extra = Hud.extra or {}

local PROTOCOL_VERSION = 1

local function cfg()
	return Gerivia.BotConfig
end

local function hudCfg()
	return cfg().hud
end

local function combatCfg()
	return cfg().combat or {}
end

local function nowMs()
	return systemTime()
end

local MAX_MESSAGE = 60000

function Hud.send(player, msg)
	if not hudCfg().enabled or not player.sendExtendedOpcode then
		return false
	end
	local json = Gerivia.toJson(msg)
	-- o Canary só manda até ~65 KB por mensagem; acima disso o cliente não recebe nada.
	-- No state, tira as listas maiores (o painel continua funcionando sem elas).
	if #json > MAX_MESSAGE and msg.t == "state" and type(msg.options) == "table" then
		for _, k in ipairs({ "sellable", "trainSpells", "supplyStatus", "itemIds", "attackSpells" }) do
			if msg.options[k] ~= nil then
				msg.options[k] = nil
				json = Gerivia.toJson(msg)
				if #json <= MAX_MESSAGE then
					break
				end
			end
		end
	end
	if #json > MAX_MESSAGE then
		logger.error(string.format("[Bot HUD] mensagem %s de %d bytes para %s passou do limite", tostring(msg.t), #json, player:getName()))
		if msg.t ~= "error" then
			return Hud.send(player, { t = "error", text = "Painel do bot: dados grandes demais. Avise o suporte." })
		end
		return false
	end
	return player:sendExtendedOpcode(hudCfg().opcode, json)
end

local function sendError(player, text, action)
	Hud.send(player, { t = "error", text = text, action = action })
end

-- Sugestão de cura e ataque (online_bot_presets.lua): {"t":"preset"} com a hunt, a lista
-- de hunts para o jogador trocar e o que seria aplicado.
-- Bless (07/12): quantas faltam e o preço de todas (lib/gerivia_bless.lua).
-- O painel mostra no aviso "Sem bless" e compra com "bless_buy" (sem comando de chat).
function Hud.blessQuote(player)
	return Gerivia.Bless and Gerivia.Bless.quote(player) or nil
end

function Hud.sendPreset(player, huntId)
	if not Bot.preset then
		return sendError(player, "Sugestões indisponíveis.", "preset")
	end
	if huntId ~= nil and (type(huntId) ~= "string" or #huntId > 40) then
		huntId = nil
	end
	local preset, err = Bot.preset(player, huntId)
	if not preset then
		return sendError(player, err, "preset")
	end
	local hunts = {}
	for _, h in ipairs(Bot.presetHunts()) do
		hunts[#hunts + 1] = { id = h.id, name = h.name, minLevel = h.minLevel }
	end
	preset.t = "preset"
	preset.hunts = hunts
	preset.checks = Bot.presetChecks and Bot.presetChecks(player, preset.hunt) or {}
	if Bot.presetRefillCards and preset.cards then
		for _, c in ipairs(Bot.presetRefillCards(player, preset)) do
			preset.cards[#preset.cards + 1] = c
		end
	end
	preset.suggested = Bot.presetDefaultHunt(player)
	return Hud.send(player, preset)
end

-- Opções que o HUD pode oferecer (só o que o jogador consegue usar) ---------------

-- a magia é da vocação do personagem? (spell:vocation() = { "Sorcerer;true", ... })
local function spellForVocation(spell, player)
	local ok, vocs = pcall(function() return spell:vocation() end)
	if not ok or type(vocs) ~= "table" then
		return true
	end
	local voc = player:getVocation()
	local names = {}
	local v = voc
	for _ = 1, 3 do
		if not v then
			break
		end
		names[#names + 1] = v:getName():lower()
		v = v.getDemotion and v:getDemotion() or nil
	end
	local any = false
	for _, entry in pairs(vocs) do
		any = true
		local name = tostring(entry):lower():gsub(";.*$", "")
		for _, n in ipairs(names) do
			if name == n then
				return true
			end
		end
	end
	return not any
end

local function knownSpells(player, group)
    local out, seen, known = {}, {}, {}
    local learned=player:getInstantSpells() or {}
    for _,sp in ipairs(learned) do known[sp.words]=true end
    local function add(name)
        local spell=Spell(name)
        if not spell or (group~=nil and spell:group()~=group) then return end
        local words=spell:words()
        if not words or words=='' or seen[words] then return end
        seen[words]=true
        local available=Bot.canUseSpell(player,words,known)
        -- o estado tem limite de 64 KB: magia de outra vocação fica de fora e o texto do
        -- motivo não vai mais (o cliente mostra "Indisponivel agora; pode configurar")
        if not available and not spellForVocation(spell, player) then return end
        local spellName=spell:name()
        out[#out+1]={name=spellName~=words and spellName or nil,words=words,level=spell:level() or 0,
            available=available or nil}
    end
    for _,name in ipairs(Gerivia.AutoSpells and Gerivia.AutoSpells.names or {}) do add(name) end
    for _,sp in ipairs(learned) do add(sp.words) end
    table.sort(out,function(a,b) if a.level~=b.level then return a.level<b.level end return a.words<b.words end)
    return out
end

local function sortedKeys(t)
	local out = {}
	for k in pairs(t) do
		out[#out + 1] = k
	end
	table.sort(out)
	return out
end

-- Venda (VIP): a tabela tem ~1400 itens, então o estado só leva os itens com preço
-- que estão na mochila agora (count > 0, mais valiosos primeiro) e os já escolhidos
-- nas listas (count = 0 se não estiverem na mochila). O resto vem por sell_search.
-- keep = true: supply do personagem, que o modo all nunca vende.
local function sellableOptions(player)
	local vip = cfg().vip
	local out, seen = {}, {}
	local s = Bot.getSettings(player)
	local keeps = Bot.sellKeeps(s)
	for _, e in ipairs(Bot.sellableInBackpack(player, vip.maxSellBackpack)) do
		e.keep = keeps[e.item] or nil -- supply: o modo all não vende
		out[#out + 1] = e
		seen[e.item] = true
	end
	for _, list in ipairs({ s.sellList, s.sellExcept or "" }) do
		for _, name in ipairs(Bot.split(list)) do
			local price = Bot.sellPriceByName(name)
			if price and not seen[name] then
				seen[name] = true
				out[#out + 1] = { item = name, price = price, count = 0 }
			end
		end
	end
	return out
end

-- Compra automática: só o que o personagem consegue usar, na ordem do catálogo
-- (poções, runas, munição). category vai junto para o cliente poder agrupar.
local function usableSupplies(player)
	local out = {}
	for _, e in ipairs(Bot.usableSupplies(player)) do
		out[#out + 1] = { item = e.item, price = e.price, category = e.category }
	end
	return out
end

-- Respawn privado (VIP): salas que o personagem pode escolher e a escolhida.
local function privateRooms(player)
	local PH = Gerivia.PrivateHunt
	if not PH or not player:isVip() then
		return {}
	end
	local out = {}
	for _, r in ipairs(PH.availableFor(player)) do
		-- name leva os monstros por dificuldade para o painel mostrar sem mudar o cliente
		local card = Bot.huntCard and Bot.huntCard(r.id) or {}
		out[#out + 1] = { id = r.id, name = r.countsText and (r.name .. " · " .. r.countsText) or r.name, minLevel = r.minLevel, free = r.free, total = r.total, dynamic = r.dynamic and true or false, counts = r.counts,
			-- cartão no celular (cliente 0041): nome sem os números, monstros com aparência e loot que mais vale
			label = r.name, countsText = r.countsText, monsters = card.monsters, loot = card.loot }
	end
	return out
end

-- Guilds dos jogadores na tela (menos a sua): o painel oferece "marcar como inimiga".
local function nearbyGuilds(player)
	if not player.getGuild or not Game or not Game.getSpectators then
		return {}
	end
	local mine = player:getGuild()
	local mineId = mine and mine:getId() or 0
	local out, seen = {}, {}
	local cx, cy = cfg().targetRangeX or 7, cfg().targetRangeY or 5
	for _, c in ipairs(Game.getSpectators(player:getPosition(), false, true, cx, cx, cy, cy) or {}) do
		local g = c ~= player and c:isPlayer() and c.getGuild and c:getGuild()
		if g and g:getId() ~= mineId then
			local name = g:getName():lower()
			if not seen[name] then
				seen[name] = true
				out[#out + 1] = name
			end
		end
	end
	table.sort(out)
	return out
end

-- Ids dos itens (o cliente desenha o ícone na barra do bot).
local function itemIds()
	local out = {}
	local function add(name)
		if name and name ~= "" and out[name] == nil then
			local it = ItemType(name)
			local id = it and it:getId() or 0
			if id > 0 then
				out[name] = id
			end
		end
	end
	for name in pairs(cfg().healthPotions) do
		add(name)
	end
	for name in pairs(cfg().manaPotions) do
		add(name)
	end
	for _, name in ipairs(cfg().attackRunes or {}) do
		add(name)
	end
	for _, name in ipairs((cfg().war or {}).friendHealRunes or {}) do
		add(name)
	end
	for _, name in ipairs((cfg().war or {}).paralyzeRunes or {}) do
		add(name)
	end
	for _, name in ipairs(cfg().healRunes or {}) do
		add(name)
	end
	for _, f in ipairs((cfg().eat or {}).foods or {}) do
		out[f.name] = f.id
	end
	return out
end

-- vender/comprar no NPC pelo cavebot vale para todos (cavebot.tradeForAll); o resto é VIP
local function tradeAllowed(player)
	return player:isVip() or (((cfg().cavebot or {}).tradeForAll) and true or false)
end
Hud.tradeAllowed = tradeAllowed

local function options(player)
	local vip = player:isVip()
	local trade = tradeAllowed(player)
	return {
		healthPotions = sortedKeys(cfg().healthPotions),
		manaPotions = sortedKeys(cfg().manaPotions),
		attackSpells = knownSpells(player, 1),
		healSpells = knownSpells(player, 2),
		maxAttackSpells = cfg().maxAttackSpells,
		attackRunes = cfg().attackRunes,
		healRunes = cfg().healRunes or {}, -- runas das regras de cura (kind "rune")
        supplyStatus = (function()
            local out={}
            for _,names in ipairs({sortedKeys(cfg().healthPotions),sortedKeys(cfg().manaPotions),cfg().attackRunes or {},cfg().healRunes or {}}) do
                for _,name in ipairs(names) do out[name]={count=Bot.supplyCount(player,name) or 0,problem=Bot.supplyProblem(player,name)} end
            end
            return out
        end)(),
		privateRooms = nil, -- vai separado em {"t":"rooms"} (limite de 64 KB por mensagem)
		privateRoom = Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosen(player) and Gerivia.PrivateHunt.chosen(player).id or "",
		privateDifficulty = (function()
			local PH = Gerivia.PrivateHunt
			local d = PH and PH.difficulty and player:isVip() and PH.difficulty(player)
			return d and d.id or ""
		end)(),
		difficulties = (function()
			local out = {}
			for _, d in ipairs(((Gerivia.PrivateHuntConfig or {}).difficulties) or {}) do
				out[#out + 1] = { id = d.id, name = d.name }
			end
			return out
		end)(),
		nearbyGuilds = nearbyGuilds(player),
		itemIds = itemIds(),
		foods = (function()
			local out = {}
			for _, f in ipairs((cfg().eat or {}).foods or {}) do
				out[#out + 1] = f.name
			end
			return out
		end)(),
		maxWaypoints = cfg().maxWaypoints,
		maxTargets = hudCfg().maxTargets,
		walkModes = { "auto", "route", "explore", "stay", "cave" },
		exploreRadius = { min = 3, max = cfg().walk.maxExploreRadius, default = cfg().walk.exploreRadius },
		fightModes = { "", "offensive", "balanced", "defensive" },
		chaseModes = Bot.CHASE_MODES,
		autoChaseMode = Bot.chaseModeNow(player, { chaseMode = "auto" }),
		keepDistance = { min = combatCfg().minDistance or 2, max = combatCfg().maxDistance or 5, default = Bot.keepDistanceNow(player, { keepDistance = 0 }) },
		chaseLowHp = { min = 0, max = 60, step = 5 },
		safeHp = { min = 0, max = 90, step = 5 },
		areaMinMonsters = { min = 1, max = combatCfg().maxAreaMinMonsters or 8 },
		-- magias e runas com área conhecida: o painel mostra "x+ bichos" e "jogador na área"
		areaKeys = (function()
			local out = {}
			for _, sp in ipairs(knownSpells(player, 1)) do
				if Bot.hasAreaShape(sp.words) then
					out[#out + 1] = sp.words
				end
			end
			for name in pairs(Bot.AREA_RUNES or {}) do
				out[#out + 1] = name
			end
			table.sort(out)
			return out
		end)(),
		-- runas sem área: o painel mostra "x+ bichos na tela" (sem a opção de jogador)
		screenKeys = (function()
			local out = {}
			for _, name in ipairs(cfg().attackRunes or {}) do
				if not Bot.hasAreaShape(name) then
					out[#out + 1] = name
				end
			end
			table.sort(out)
			return out
		end)(),
		avoidPlayersDefault = combatCfg().avoidPlayers ~= false,
		trainSpells = knownSpells(player, nil),
		trainManaUnits = { "percent", "points" },
		maxMana = player:getMaxMana(),
		enemyModes = { "off", "list", "all" },
		friendHealSpells = (function()
			local out = {}
			for _, w in ipairs((cfg().war or {}).friendHealSpells or {}) do
				if Bot.canUseSpell(player, w) then
					out[#out + 1] = w
				end
			end
			return out
		end)(),
		friendHealRunes = (cfg().war or {}).friendHealRunes or {},
		paralyzeRunes = (cfg().war or {}).paralyzeRunes or {},
		maxNames = (cfg().war or {}).maxNames or 50,
		maxPercent = 95,
		vip = vip,
		sellable = trade and sellableOptions(player) or {},
		sellTotal = trade and #(select(2, Bot.sellIndex())) or 0,
		maxSellList = cfg().vip.maxSellList,
		maxSellSearch = cfg().vip.maxSellSearch,
		supplies = trade and usableSupplies(player) or {},
		tradeAllowed = trade,
		maxRefillPerItem = cfg().vip.maxRefillPerItem,
	}
end

local function settings(player)
	local s = Bot.getSettings(player)
	local refill = {}
	for name, qty in pairs(Bot.refillTargets(s)) do
		refill[#refill + 1] = { item = name, amount = qty }
	end
	table.sort(refill, function(a, b)
		return a.item < b.item
	end)
	local route = {}
	for i, p in ipairs(Bot.parseRoute(s.route)) do
		route[i] = { x = p.x, y = p.y, z = p.z }
	end
	return {
		healAt = s.healAt,
		healPotion = s.healPotion,
		manaAt = s.manaAt,
		manaPotion = s.manaPotion,
		healSpellAt = s.healSpellAt,
		healSpell = s.healSpell,
        healRules = Bot.parseHealRules(s.healRules),
		attackSpells = Bot.split(s.attackSpells),
		eatEnabled = s.eatEnabled ~= 0,
		attackRune = s.attackRune,
		targets = Bot.split(s.targets),
		targetMode = s.targetMode == "lowest" and "lowest" or "nearest",
		lineMode = (s.lineMode == "beam" or s.lineMode == "always") and s.lineMode or "off",
		-- vida do alvo por magia/runa: [{k, hp}] com hp "le30" (até 30%) ou "ge60" (a partir de 60%)
		spellHp = (function()
			local out = {}
			for k, hp in pairs(Bot.parseSpellHp(s.spellHp)) do
				out[#out + 1] = { k = k, hp = hp }
			end
			table.sort(out, function(a, b)
				return a.k < b.k
			end)
			return out
		end)(),
		sellList = Bot.split(s.sellList),
		sellMode = Bot.sellMode(s),
		sellExcept = Bot.split(s.sellExcept or ""),
		refillList = refill,
		route = route,
		walkEnabled = s.walkEnabled,
		walkMode = s.walkMode,
		exploreRadius = Bot.exploreRadius(s),
		fightMode = s.fightMode,
		chaseMode = s.chaseMode,
		keepDistance = Bot.keepDistanceNow(player, s),
		chaseLowHp = tonumber(s.chaseLowHp) or 0,
		safeHp = tonumber(s.safeHp) or 0,
		areaSpell = s.areaSpell,
		areaMinMonsters = s.areaMinMonsters,
		-- regra de cada magia/runa de área escolhida: mínimo de monstros na área e evitar jogador
		spellOpts = (function()
			local out, seen = {}, {}
			local keys = Bot.split(s.attackSpells)
			keys[#keys + 1] = s.areaSpell
			keys[#keys + 1] = s.attackRune
			for _, k in ipairs(keys) do
				if k ~= "" and not seen[k] and (Bot.hasAreaShape(k) or Bot.isAttackRune(k)) then
					seen[k] = true
					local minimum, avoid = Bot.spellRule(s, k)
					out[#out + 1] = { k = k, min = minimum, avoid = avoid }
				end
			end
			return out
		end)(),
		trainSpell = s.trainSpell,
		trainManaAt = s.trainManaAt,
		trainManaUnit = s.trainManaUnit,
		warEnabled = (tonumber(s.warEnabled) or 0) ~= 0,
		friends = Bot.split(s.friends),
		enemies = Bot.split(s.enemies),
		enemyGuilds = Bot.split(s.enemyGuilds),
		enemyMode = s.enemyMode,
		leader = s.leader,
		followLeader = (tonumber(s.followLeader) or 0) ~= 0,
		combo = (tonumber(s.combo) or 0) ~= 0,
		healFriendAt = s.healFriendAt,
		healFriendSpell = s.healFriendSpell,
		healFriendRune = s.healFriendRune,
		paralyzeRune = s.paralyzeRune,
		enemyAlert = (tonumber(s.enemyAlert) or 1) ~= 0,
		fleeAt = s.fleeAt,
	}
end

local function round(n)
	return math.floor(n + 0.5)
end

-- Barra do bot (07/12): munição do paladino para o quadrado da barra. Flecha/bolt no slot de
-- munição ou arma de arremesso na mão; sem nada equipado, a primeira da reposição que serve na
-- arma. count = total com o personagem (mochila + slot). nil = não usa munição.
function Hud.ammoStatus(player, s)
	if not (Bot.ammoWeapon and Bot.ammoFits) then
		return nil
	end
	local want, weapon = Bot.ammoWeapon(player)
	local function entry(t)
		local id = t:getId()
		return {
			name = t:getName():lower(),
			id = t.getClientId and t:getClientId() or id,
			count = player:getItemCount(id),
		}
	end
	for _, slot in ipairs({ CONST_SLOT_AMMO, CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
		local item = player:getSlotItem(slot)
		local t = item and ItemType(item:getId())
		if t and t.getName and Bot.ammoFits(t:getName():lower(), want) then
			return entry(t)
		end
	end
	if want == 0 and not weapon then
		-- sem arco/besta e sem arremesso na mão: só mostra se a reposição tem arremesso
		local found
		for name, qty in pairs(Bot.refillTargets(s)) do
			if qty > 0 and Bot.ammoFits(name, 0) then
				found = found or name
			end
		end
		local t = found and ItemType(found)
		return t and t.getName and entry(t) or nil
	end
	for name, qty in pairs(Bot.refillTargets(s)) do
		if qty > 0 and Bot.ammoFits(name, want) then
			local t = ItemType(name)
			return t.getName and entry(t) or nil
		end
	end
	return { name = "", id = 0, count = 0, weapon = weapon }
end

-- Mercenários (VIP, mercenaries.lua) para quem a hunt em party está liberada.
function Hud.mercsAvailable(player)
	local mc = Gerivia.Config and Gerivia.Config.mercs
	if not mc or not mc.enabled or not player:isVip() then
		return false
	end
	return not Gerivia.PartyAccess or Gerivia.PartyAccess.allowed(player)
end

function Hud.status(player)
	local state = Bot.active[player:getId()]
	local s = Bot.getSettings(player)
	local out = {
		t = "status",
		on = state ~= nil,
		healOff = state == nil and Bot.guarding ~= nil and Bot.guarding[player:getId()] ~= nil or nil, -- bot desligado, cura ligada
		minutesLeft = math.floor(Bot.minutesLeftToday(player)),
		unlimited = Bot.isUnlimited(),
		vip = player:isVip(),
		-- 16/12: hunt em party e mercenários no menu do cliente só para quem está liberado
		-- (fase de teste: Gerivia.Config.party.access; "todos" libera para todo mundo)
		party = (Gerivia.PartyHunt ~= nil and (not Gerivia.PartyAccess or Gerivia.PartyAccess.allowed(player))) or nil,
		-- 18/12: mercenários ligados/desligados para o assistente da hunt (só VIP liberado; nil = sem a opção)
		mercs = Hud.mercsAvailable(player) and (tonumber(s.mercs) or 0) ~= 0 or nil,
		mercsOk = Hud.mercsAvailable(player) or nil,
		hp = round(Bot.healthPercent(player)),
		mana = round(player:getMana() * 100 / math.max(1, player:getMaxMana())),
		cap = math.floor(player:getFreeCapacity() / 100),
		healPotions = Bot.supplyCount(player, s.healPotion),
		manaPotions = Bot.supplyCount(player, s.manaPotion),
		runes = s.attackRune ~= "" and Bot.supplyCount(player, s.attackRune) or nil,
		food = (function()
			local n = 0
			for _, f in ipairs((cfg().eat or {}).foods or {}) do
				n = n + player:getItemCount(f.id)
			end
			return n
		end)(),
		foodSeconds = Bot.foodSecondsLeft and Bot.foodSecondsLeft(player) or nil,
		bless = Hud.blessQuote and Hud.blessQuote(player) or nil,
		ammo = Hud.ammoStatus(player, s),
	}
	if Gerivia.Rotation and Gerivia.Rotation.statusOf then
		out.rotation = Gerivia.Rotation.statusOf(player)
	end
	if not state then
		out.lastStop = Bot.lastStop and Bot.lastStop[player:getId()] or nil
		return out
	end
	local elapsed = math.max(1, os.time() - state.startedAt)
	local xp = math.max(0, player:getExperience() - state.startXp)
	out.mode = state.mode
	out.elapsed = elapsed
	out.xp = xp
	out.xpPerHour = math.floor(xp * 3600 / elapsed)
	out.kills = state.kills or 0
	out.lootValue = state.lootValue or 0
	out.suppliesSpent = state.suppliesSpent or 0
	-- lucro da hunt (07/12): loot que CAIU (moedas pelo valor + itens pelo preço do NPC) menos
	-- poções e runas usadas. lootValue/suppliesSpent acima só contam venda e compra do bot.
	if Bot.sessionStats then
		local st = Bot.sessionStats(player, state)
		out.lootDropped = st.lootDropped
		out.supplyCost = st.supplyCost
		out.profit = st.profit
		out.profitPerHour = st.profitPerHour
	end
	out.potionsUsed = state.potionsUsed or 0
	out.privateRoom = state.privateRoom ~= nil
	-- barra do bot (07/12): pausa, nome da hunt e quanto falta para a próxima venda/reposição VIP
	out.paused = state.paused == true
	out.hunt = state.privateRoom and state.privateRoom.name or nil
	if player:isVip() and cfg().vip.autoRefill and next(Bot.refillTargets(s)) ~= nil and not state.defense then
		out.refillIn = math.max(0, math.floor(((state.nextService or 0) - nowMs()) / 1000))
	end
	out.combatMode = state.combatMode
	out.trainCasts = state.trainCasts or 0
	out.areaBlocked = state.areaBlocked -- nome do jogador que impediu a última magia/runa de área
	if state.war then
		out.war = { enemies = state.war.enemies or 0, friends = state.war.friends or 0, leader = state.war.leader and state.war.leader:getName() or nil, friendHeals = state.friendHeals or 0 }
	end
	local target = player:getTarget()
	if target and target:isMonster() then
		out.target = { id = target:getId(), name = target:getName(), hp = round(Bot.healthPercent(target)) }
	end
	if state.mode == "route" then
		local route = state.privateRoom and state.privateRoom.route or Bot.parseRoute(s.route)
		out.waypoint = { index = state.waypoint, total = #route }
	elseif state.mode == "explore" and state.exploreGoal then
		local g = state.exploreGoal
		out.goal = { x = g.x, y = g.y, z = g.z }
	end
	return out
end

function Hud.sendState(player)
	local msg = Hud.status(player)
	msg.t = "state"
	msg.v = PROTOCOL_VERSION
	msg.settings = settings(player)
	msg.options = options(player)
	-- módulos do bot acrescentam as próprias chaves (Hud.extra[nome] = { settings, options, apply })
	for _, ext in pairs(Hud.extra) do
		if ext.settings then
			for k, v in pairs(ext.settings(player, Bot.getSettings(player)) or {}) do
				msg.settings[k] = v
			end
		end
		if ext.options then
			for k, v in pairs(ext.options(player) or {}) do
				msg.options[k] = v
			end
		end
	end
	Hud.sendRooms(player, msg.options)
	return Hud.send(player, msg)
end

-- salas privadas com os cartões (monstros e loot), fora do state por causa do tamanho.
-- Só manda de novo quando mudou (vagas, sala escolhida, dificuldade).
Hud.lastRooms = Hud.lastRooms or {}
Hud.caps = Hud.caps or {}

-- O cliente avisou no hello que sabe fazer isso (lista de strings em msg.caps)?
function Hud.hasCap(player, cap)
	for _, c in ipairs(Hud.caps[player:getId()] or {}) do
		if c == cap then
			return true
		end
	end
	return false
end

-- Hunt em party (14/12): antes de entrar, cada um passa pelo assistente da hunt (loot, cura e ataque)
-- igual à hunt sozinho. mode "call" = o líder vai chamar; "invite" = convite de um membro.
-- Devolve false se o cliente não tem o assistente de party (o chamador usa a janela antiga).
function Hud.partyWizard(player, info)
	if not Hud.clients[player:getId()] or not Hud.hasCap(player, "partyWizard") then
		return false
	end
	return Hud.send(player, { t = "party_wizard", mode = info.mode, hunt = info.hunt, name = info.name, minLevel = info.minLevel,
		leader = info.leader, leaderName = info.leaderName, role = info.role, seconds = info.seconds }) ~= false
end
function Hud.sendRooms(player, options)
	local msg = {
		t = "rooms",
		rooms = privateRooms(player),
		privateRoom = options and options.privateRoom or "",
		privateDifficulty = options and options.privateDifficulty or "",
		difficulties = options and options.difficulties or {},
	}
	local json = Gerivia.toJson(msg)
	if Hud.lastRooms[player:getId()] == json then
		return true
	end
	Hud.lastRooms[player:getId()] = json
	return Hud.send(player, msg)
end

-- Ganchos chamados pelo online_bot.lua ------------------------------------------

function Bot.onTick(player, state)
	if not Hud.clients[player:getId()] then
		return
	end
	if nowMs() < (state.nextHudStatus or 0) then
		return
	end
	state.nextHudStatus = nowMs() + hudCfg().statusEveryMs
	Hud.send(player, Hud.status(player))
end

function Bot.onChange(player)
	if Hud.clients[player:getId()] then
		Hud.sendState(player)
	end
end

function Bot.onAlert(player, kind, text)
	if Hud.clients[player:getId()] then
		Hud.send(player, { t = "alert", kind = kind, text = text })
	end
end

-- Validação das configurações --------------------------------------------------

local function percent(v)
	v = tonumber(v)
	if not v or v ~= v then
		return nil
	end
	return math.max(0, math.min(95, math.floor(v)))
end

local function stringList(v, max)
	if type(v) ~= "table" then
		return nil
	end
	local out, seen = {}, {}
	for _, x in ipairs(v) do
		if type(x) ~= "string" then
			return nil
		end
		x = x:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub(";", "")
		if x ~= "" and not seen[x] then
			seen[x] = true
			out[#out + 1] = x
		end
		if #out > max then
			return nil
		end
	end
	return out
end

local function monsterExists(name)
	if not MonsterType then
		return true
	end
	return MonsterType(name) ~= nil
end

-- Devolve true ou false, "motivo". Usado pelo HUD; o !bot continua com as regras dele.
function Hud.apply(player, key, value)
	local c = cfg()
	if key == "healRules" then
        local encoded=Bot.validateHealRules(value)
        if encoded==nil then return false,"Regras de cura invalidas (ate 8 regras, 1 a 95%)." end
        Bot.set(player,key,encoded)
    elseif key == "healAt" or key == "manaAt" or key == "healSpellAt" then
		local pct = percent(value)
		if not pct then
			return false, "Porcentagem inválida."
		end
		Bot.set(player, key, pct)
	elseif key == "healPotion" or key == "manaPotion" then
		local list = key == "healPotion" and c.healthPotions or c.manaPotions
		value = type(value) == "string" and value:lower() or nil
		if value == nil or (value ~= "" and not list[value]) then
			return false, "Poção desconhecida."
		end
		Bot.set(player, key, value)
	elseif key == "healSpell" then
		value = type(value) == "string" and value:lower() or nil
		if value == nil or (value ~= "" and not Bot.configurableSpell(value, 2)) then
			return false, "Você não consegue usar essa magia."
		end
		Bot.set(player, key, value)
	elseif key == "mercs" then
		-- 18/12: ligar/desligar no assistente da hunt (antes só pelo menu Bot > Mercenários)
		if not Hud.mercsAvailable(player) then
			return false, "Mercenários são VIP."
		end
		if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
			return false, "Valor inválido."
		end
		Bot.set(player, key, (value == true or value == 1) and 1 or 0)
	elseif key == "eatEnabled" then
		if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
			return false, "Valor inválido."
		end
		Bot.set(player, key, (value == true or value == 1) and 1 or 0)
	elseif key == "attackSpells" then
		local list = stringList(value, c.maxAttackSpells)
		if not list then
			return false, "Máximo de " .. c.maxAttackSpells .. " magias de ataque."
		end
		for _, w in ipairs(list) do
			if not Bot.configurableSpell(w, 1) then
				return false, "Você não consegue usar a magia " .. w .. "."
			end
		end
		Bot.set(player, key, table.concat(list, ";"))
	elseif key == "attackRune" then
		value = type(value) == "string" and value:lower() or nil
		if value == nil or (value ~= "" and not Bot.isAttackRune(value)) then
			return false, "Runa desconhecida."
		end
		Bot.set(player, key, value)
	elseif key == "targets" then
		local list = stringList(value, hudCfg().maxTargets)
		if not list then
			return false, "Lista de alvos inválida (máximo " .. hudCfg().maxTargets .. ")."
		end
		for _, n in ipairs(list) do
			if not monsterExists(n) then
				return false, "Criatura desconhecida: " .. n .. "."
			end
		end
		Bot.set(player, key, table.concat(list, ";"))
	elseif key == "sellList" or key == "sellExcept" then
		if not tradeAllowed(player) then
			return false, "Vender loot na hunt é benefício VIP."
		end
		local max = c.vip.maxSellList or 200
		local list = stringList(value, max)
		if not list then
			return false, "Lista inválida (máximo " .. max .. " itens)."
		end
		for _, n in ipairs(list) do
			if not Bot.sellPriceByName(n) then
				return false, "O bot não vende " .. n .. "."
			end
		end
		Bot.set(player, key, table.concat(list, ";"))
	elseif key == "sellMode" then
		if not tradeAllowed(player) then
			return false, "Vender loot na hunt é benefício VIP."
		end
		if value ~= "list" and value ~= "all" then
			return false, "Use list ou all."
		end
		Bot.set(player, key, value)
	elseif key == "refillList" then
		if not tradeAllowed(player) then
			return false, "Repor supplies na hunt é benefício VIP."
		end
		if type(value) ~= "table" then
			return false, "Lista inválida."
		end
		local targets = {}
		for _, e in ipairs(value) do
			local name = type(e) == "table" and type(e.item) == "string" and e.item:lower()
			local amount = type(e) == "table" and tonumber(e.amount)
			if not name or not amount or not c.vip.supplyPrices[name] then
				return false, "Item de reposição inválido."
			end
			targets[name] = math.max(0, math.min(c.vip.maxRefillPerItem, math.floor(amount)))
		end
		Bot.set(player, key, Bot.encodeRefill(targets))
		Bot.set(player, "refillAmount", 0)
	elseif key == "fightMode" then
		if value ~= "" and not Bot.FIGHT_MODES[value] then
			return false, "Modo de ataque inválido."
		end
		Bot.set(player, key, value)
	elseif key == "chaseMode" then
		local ok = false
		for _, m in ipairs(Bot.CHASE_MODES) do
			ok = ok or m == value
		end
		if not ok then
			return false, "Modo de perseguir inválido."
		end
		Bot.set(player, key, value)
	elseif key == "keepDistance" then
		local d = tonumber(value)
		if not d then
			return false, "Distância inválida."
		end
		local cc = combatCfg()
		Bot.set(player, key, d <= 0 and 0 or math.max(cc.minDistance or 2, math.min(cc.maxDistance or 5, math.floor(d))))
	elseif key == "chaseLowHp" then
		local n = tonumber(value)
		if not n then
			return false, "Valor inválido."
		end
		Bot.set(player, key, math.max(0, math.min(60, math.floor(n / 5 + 0.5) * 5)))
	elseif key == "safeHp" then
		local n = tonumber(value)
		if not n then
			return false, "Valor inválido."
		end
		Bot.set(player, key, math.max(0, math.min(90, math.floor(n / 5 + 0.5) * 5)))
	elseif key == "areaSpell" or key == "trainSpell" then
		value = type(value) == "string" and value:lower() or nil
		if value == nil or (value ~= "" and not Bot.configurableSpell(value, key=="areaSpell" and 1 or nil)) then
			return false, "Você não consegue usar essa magia."
		end
		Bot.set(player, key, value)
	elseif key == "areaMinMonsters" then
		local n = tonumber(value)
		if not n then
			return false, "Quantidade inválida."
		end
		Bot.set(player, key, math.max(1, math.min(combatCfg().maxAreaMinMonsters or 8, math.floor(n))))
	elseif key == "lineMode" then
		if value ~= "off" and value ~= "beam" and value ~= "always" then
			return false, "Posição inválida."
		end
		Bot.set(player, key, value)
	elseif key == "targetMode" then
		if value ~= "nearest" and value ~= "lowest" then
			return false, "Modo de alvo inválido."
		end
		Bot.set(player, key, value)
	elseif key == "spellHp" then
		-- { k = palavras ou runa, hp = "" | "le<5..95>" | "ge<5..95>" }
		if type(value) ~= "table" or type(value.k) ~= "string" or type(value.hp) ~= "string" then
			return false, "Valor inválido."
		end
		local k = value.k:lower()
		if not (Bot.isAttackRune(k) or Bot.configurableSpell(k, 1)) then
			return false, "Você não consegue usar essa magia."
		end
		local hp = value.hp
		if hp ~= "" then
			local op, n = hp:match("^([lg]e)(%d+)$")
			n = tonumber(n)
			if not op or not n or n < 5 or n > 95 or n % 5 ~= 0 then
				return false, "Vida do alvo inválida."
			end
		end
		local map = {}
		for name, rule in pairs(Bot.parseSpellHp(Bot.getSettings(player).spellHp)) do
			map[name] = rule
		end
		map[k] = hp ~= "" and hp or nil
		Bot.set(player, key, Bot.encodeSpellHp(map))
	elseif key == "spellOpt" then
		-- { k = palavras ou runa, min = número (opcional), avoid = true/false (opcional) }
		if type(value) ~= "table" or type(value.k) ~= "string" then
			return false, "Valor inválido."
		end
		local k = value.k:lower()
		if not Bot.isAttackRune(k) and not (Bot.hasAreaShape(k) and Bot.configurableSpell(k, 1)) then
			return false, "Essa magia não tem área."
		end
		local s = Bot.getSettings(player)
		local map = {}
		for name, rule in pairs(Bot.parseSpellOpts(s.spellOpts)) do
			map[name] = { min = rule.min, avoid = rule.avoid }
		end
		local minimum, avoid = Bot.spellRule(s, k)
		if value.min ~= nil then
			local n = tonumber(value.min)
			if not n then
				return false, "Quantidade inválida."
			end
			minimum = math.max(1, math.min(combatCfg().maxAreaMinMonsters or 8, math.floor(n)))
		end
		if value.avoid ~= nil then
			if value.avoid ~= true and value.avoid ~= false then
				return false, "Valor inválido."
			end
			avoid = value.avoid
		end
		if k == s.areaSpell then
			-- a magia de área guarda o mínimo no areaMinMonsters (o mesmo do !bot e do menu)
			Bot.set(player, "areaMinMonsters", minimum)
		end
		map[k] = { min = minimum, avoid = avoid }
		Bot.set(player, "spellOpts", Bot.encodeSpellOpts(map))
	elseif key == "trainManaAt" then
		local n = tonumber(value)
		if not n or n < 0 then
			return false, "Valor de mana inválido."
		end
		local unit = Bot.getSettings(player).trainManaUnit
		n = math.floor(n)
		if unit ~= "points" then
			n = math.min(100, n)
		end
		Bot.set(player, key, n)
	elseif key == "trainManaUnit" then
		if value ~= "percent" and value ~= "points" then
			return false, "Use percent ou points."
		end
		local s = Bot.getSettings(player)
		if s.trainManaUnit ~= value then
			-- converte o valor para a nova unidade, para não usar 90 pontos no lugar de 90%
			local maxMana = math.max(1, player:getMaxMana())
			local at = tonumber(s.trainManaAt) or 0
			Bot.set(player, "trainManaAt", value == "points" and math.floor(at * maxMana / 100) or math.min(100, math.floor(at * 100 / maxMana)))
		end
		Bot.set(player, key, value)
	elseif key == "warEnabled" or key == "followLeader" or key == "combo" or key == "enemyAlert" then
		if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
			return false, "Valor inválido."
		end
		Bot.set(player, key, (value == true or value == 1) and 1 or 0)
	elseif key == "friends" or key == "enemies" or key == "enemyGuilds" then
		local max = (c.war or {}).maxNames or 50
		local list = stringList(value, max)
		if not list then
			return false, "Lista inválida (máximo " .. max .. " nomes)."
		end
		Bot.set(player, key, table.concat(list, ";"))
	elseif key == "enemyMode" then
		if value ~= "off" and value ~= "list" and value ~= "all" then
			return false, "Modo de inimigos inválido."
		end
		Bot.set(player, key, value)
	elseif key == "leader" then
		if type(value) ~= "string" or #value > 30 or value:find("[;\"]") then
			return false, "Nome do líder inválido."
		end
		Bot.set(player, key, (value:gsub("^%s+", ""):gsub("%s+$", "")))
	elseif key == "healFriendAt" or key == "fleeAt" then
		local pct = percent(value)
		if not pct then
			return false, "Porcentagem inválida."
		end
		Bot.set(player, key, pct)
	elseif key == "healFriendSpell" then
		value = type(value) == "string" and value:lower() or nil
		local okSpell = value == ""
		for _, w in ipairs((c.war or {}).friendHealSpells or {}) do
			okSpell = okSpell or w == value
		end
		if value == nil or not okSpell or (value ~= "" and not Bot.canUseSpell(player, value)) then
			return false, "Você não consegue usar essa magia."
		end
		Bot.set(player, key, value)
	elseif key == "healFriendRune" or key == "paralyzeRune" then
		value = type(value) == "string" and value:lower() or nil
		local list = key == "healFriendRune" and (c.war or {}).friendHealRunes or (c.war or {}).paralyzeRunes
		local okRune = value == ""
		for _, r in ipairs(list or {}) do
			okRune = okRune or r == value
		end
		if value == nil or not okRune then
			return false, "Runa inválida."
		end
		local problem = value ~= "" and Bot.supplyProblem and Bot.catalogEntry(value) and Bot.supplyProblem(player, value)
		if problem then
			return false, problem
		end
		Bot.set(player, key, value)
	elseif key == "walkEnabled" then
		if value ~= 0 and value ~= 1 then return false,"Movimento invalido." end
		Bot.set(player,key,value)
	elseif key == "walkMode" then
		if value ~= "auto" and value ~= "route" and value ~= "explore" and value ~= "stay" and value ~= "cave" then
			return false, "Modo de andar inválido."
		end
		Bot.set(player, key, value)
	elseif key == "exploreRadius" then
		local r = tonumber(value)
		if not r then
			return false, "Raio inválido."
		end
		Bot.set(player, key, math.max(3, math.min(c.walk.maxExploreRadius, math.floor(r))))
	else
		for _, ext in pairs(Hud.extra) do
			if ext.keys and ext.keys[key] then
				return ext.apply(player, key, value)
			end
		end
		return false, "Configuração desconhecida."
	end
	return true
end

-- Rota ----------------------------------------------------------------------

local function setRoute(player, points)
	local parts = {}
	for i, p in ipairs(points) do
		parts[i] = string.format("%d,%d,%d", p.x, p.y, p.z)
	end
	Bot.set(player, "route", table.concat(parts, ";"))
end

local function routeAction(player, msg)
	local route = Bot.parseRoute(Bot.getSettings(player).route)
	if msg.a == "route_add" then
		if #route >= cfg().maxWaypoints then
			return false, "Máximo de " .. cfg().maxWaypoints .. " pontos na rota."
		end
		local p = player:getPosition()
		route[#route + 1] = Position(p.x, p.y, p.z)
	elseif msg.a == "route_remove" then
		local i = tonumber(msg.index)
		if not i or not route[i] then
			return false, "Ponto inexistente."
		end
		table.remove(route, i)
	elseif msg.a == "route_clear" then
		route = {}
	end
	setRoute(player, route)
	return true
end

-- Mensagens do cliente -----------------------------------------------------------

local function allowed(player)
	local id = player:getId()
	local second = math.floor(nowMs() / 1000)
	local r = Hud.rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		Hud.rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= hudCfg().maxMessagesPerSecond
end

function Hud.handle(player, buffer)
	if not hudCfg().enabled or not cfg().enabled then
		return
	end
	if not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return sendError(player, "Mensagem inválida.")
	end
	local a = msg.a
	if a == "hello" or a == "get" then
		Hud.clients[player:getId()] = true
		if a == "hello" then
			Hud.lastRooms[player:getId()] = nil
			Hud.caps[player:getId()] = type(msg.caps) == "table" and msg.caps or nil
		end
		local r = Hud.sendState(player)
		-- resumo da volta guardado até o HUD existir (lib/gerivia_text.lua)
		if a == "hello" and Gerivia.Summary then
			Gerivia.Summary.flush(player, msg.caps)
		end
		-- resumo de parada guardado: o celular volta ao personagem online sem novo login
		if a == "hello" and Bot.showSavedSummary then
			Bot.showSavedSummary(player)
		end
		return r
	elseif a == "bye" then
		Hud.clients[player:getId()] = nil
		Hud.caps[player:getId()] = nil
		return
	elseif a == "manual" then
		return Bot.manualInput(player)
	elseif a == "sell_search" then
		-- só responde a busca (sem state): o cliente digita e pede de novo
		if not tradeAllowed(player) then
			return sendError(player, "Vender loot na hunt é benefício VIP.", a)
		end
		local q = type(msg.q) == "string" and msg.q:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
		if #q < 2 or #q > 40 then
			return sendError(player, "Digite de 2 a 40 letras.", a)
		end
		local items, more = Bot.searchSellable(q, cfg().vip.maxSellSearch or 40)
		return Hud.send(player, { t = "sell_search", q = q, items = items, more = more })
	elseif a == "preset" then
		-- sugestão de cura e ataque para uma hunt (online_bot_presets.lua); só responde
		Hud.clients[player:getId()] = true
		return Hud.sendPreset(player, msg.hunt)
	elseif (a == "loot_hunt" or a == "loot_set" or a == "loot_bulk") and Bot.lootMessage then
		-- loot por hunt (online_bot_loot.lua): o que dropa e vender/guardar/não lootear; responde "loot"
		Hud.clients[player:getId()] = true
		local hunt = type(msg.hunt) == "string" and #msg.hunt <= 40 and msg.hunt or nil
		local lok, lerr = true, nil
		if a == "loot_set" then
			lok, lerr = Bot.setLootStatus(player, msg.name, msg.status)
		elseif a == "loot_bulk" then
			lok, lerr = Bot.lootBulk(player, hunt, msg.what)
		end
		if not lok then
			sendError(player, lerr, a)
		end
		Hud.send(player, Bot.lootMessage(player, hunt))
		if a ~= "loot_hunt" then
			Hud.sendState(player)
		end
		return
	elseif a:sub(1, 5) == "cave_" and Bot.Cave then
		-- cavebot (online_bot_cavebot.lua): hunts salvas e trajeto; responde com "cavebot"
		Hud.clients[player:getId()] = true
		local cok, cerr = Bot.Cave.handle(player, msg)
		if not cok then
			sendError(player, cerr, a)
		end
		return Hud.send(player, Bot.Cave.message(player))
	elseif a:sub(1, 4) == "rot_" then
		-- revezamento de personagens (bot_rotation.lua); responde com "rotation"
		Hud.clients[player:getId()] = true
		Hud.rotationOpen[player:getId()] = true
		local Rot = Gerivia.Rotation
		if not Rot then
			return sendError(player, "Revezamento indisponível.", a)
		end
		local ok, err = Rot.handle(player, msg)
		if not ok then
			sendError(player, err, a)
		end
		if Player(player:getId()) then
			Hud.send(player, Rot.stateMsg(player:getAccountId(), player))
		end
		return
	end
	Hud.clients[player:getId()] = true

	local ok, err = true, nil
	if a == "on" or (a == "toggle" and not Bot.active[player:getId()]) then
		ok, err = Bot.start(player)
	elseif a == "off" or a == "toggle" then
		if Bot.active[player:getId()] then
			Bot.stop(player, "desligado pelo jogador")
		end
		return -- Bot.stop já manda o estado
	elseif a == "support" then
		Bot.support(player)
	elseif a == "party_menu" or a == "mercs_menu" then
		-- menu do cliente (Caçar > Hunt em party, Bot > Mercenários): as janelas checam a liberação
		local M = Gerivia.Menu
		if not M or not M.partyHunt or not M.botMercs then
			ok, err = false, "Indisponível."
		elseif a == "party_menu" then
			M.partyHunt(player)
		else
			M.botMercs(player)
		end
	elseif a == "pause" then
		-- barra do bot: pausa só o andar e o ataque (cura e mana seguem); v ausente = alterna
		local state = Bot.active[player:getId()]
		if not state then
			ok, err = false, "O bot está desligado."
		elseif msg.v ~= nil and type(msg.v) ~= "boolean" then
			ok, err = false, "Valor inválido."
		else
			local want = msg.v
			if want == nil then
				want = not state.paused
			end
			Bot.pause(player, want)
		end
	elseif a == "set" then
		if type(msg.k) ~= "string" then
			ok, err = false, "Configuração desconhecida."
		else
			ok, err = Hud.apply(player, msg.k, msg.v)
		end
	elseif a == "set_many" then
		if type(msg.values) ~= "table" then
			ok, err = false, "Mensagem inválida."
		else
			for k, v in pairs(msg.values) do
				ok, err = Hud.apply(player, k, v)
				if not ok then
					break
				end
			end
		end
	elseif a == "preset_apply" then
		local hunt = type(msg.hunt) == "string" and #msg.hunt <= 40 and msg.hunt or nil
		if not Bot.applyPreset then
			ok, err = false, "Sugestões indisponíveis."
		else
			-- part "refill" (08/12): só a reposição da sugestão, com o botão dela no alto do painel
			if msg.part == "refill" then
				if Bot.applyPresetRefill then
					ok, err = Bot.applyPresetRefill(player, hunt)
				else
					ok, err = false, "Sugestões indisponíveis."
				end
			else
				ok, err = Bot.applyPreset(player, hunt, msg.part)
			end
			if ok then
				Hud.sendPreset(player, hunt)
				Hud.send(player, { t = "alert", text = msg.part == "refill" and "Reposição sugerida aplicada." or (msg.part == "heal" and "Cura sugerida aplicada." or (msg.part == "attack" and "Ataque sugerido aplicado." or "Cura e ataque sugeridos aplicados.")) })
			end
		end
	elseif a == "bless_buy" then
		-- compra todas as bless que faltam (mesmo preço do NPC/!bless; mochila e banco). Sempre avisa:
		-- no HUD e também na tela do jogo (o aviso do HUD não aparece no PC com o painel fechado).
		local text
		if not Gerivia.Bless then
			ok, text = false, "Compra de bless indisponível."
		else
			ok, text = Gerivia.Bless.buy(player)
		end
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, text)
		if ok then
			Hud.send(player, { t = "alert", text = text, action = a })
		else
			err = text
		end
	elseif a == "preset_fix" then
		-- conferências do assistente (presetChecks): repor poções/runas usadas, % da poção de mana
		local hunt = type(msg.hunt) == "string" and #msg.hunt <= 40 and msg.hunt or nil
		if msg.fix == "gear" and Bot.presetGearFix then
			-- 14/12: equipamento melhor (loja ou drop na mochila); VIP compra, sem VIP só equipa o da mochila
			local text
			ok, text = Bot.presetGearFix(player, hunt)
			if ok then
				Hud.sendPreset(player, hunt)
				Hud.send(player, { t = "alert", text = text })
			else
				err = text
			end
		elseif not Bot.presetFix or (msg.fix ~= "refill" and msg.fix ~= "mana") then
			ok, err = false, "Correção indisponível."
		else
			ok, err = Bot.presetFix(player, msg.fix)
			if ok then
				Hud.sendPreset(player, hunt)
				Hud.send(player, { t = "alert", text = msg.fix == "refill" and "Poções e runas usadas entram na reposição automática." or "Poção de mana ajustada." })
			end
		end
	elseif a == "route_add" or a == "route_remove" or a == "route_clear" then
		ok, err = routeAction(player, msg)
	elseif a == "private_choose" then
		-- respawn privado (VIP): id da hunt ou "public" (mapa aberto); PH.choose valida tudo
		if type(msg.id) ~= "string" or #msg.id > 40 or not Gerivia.PrivateHunt then
			ok, err = false, "Hunt desconhecida."
		else
			local PH = Gerivia.PrivateHunt
			if type(msg.difficulty) == "string" and #msg.difficulty <= 10 and PH.chooseWith then
				-- cliente novo: dificuldade escolhida no cartão, entra direto com ela
				ok, err = PH.chooseWith(player, msg.id, msg.difficulty)
				-- assistente da hunt (07/12): "Entrar" já liga o bot, só depois de a escolha dar certo
				if ok and msg.start == true and not Bot.active[player:getId()] then
					ok, err = Bot.start(player)
				end
			elseif msg.id ~= "public" and player:isVip() and Gerivia.Menu and Gerivia.Menu.botDifficulty then
				-- cliente antigo: pergunta a dificuldade ANTES de trocar de sala
				Gerivia.Menu.botDifficulty(player, function() end, msg.id)
				ok = true
			else
				ok, err = PH.choose(player, msg.id)
			end
		end
	elseif a == "party_ready" or a == "party_decline" then
		-- fim do assistente da hunt em party: o líder chama; o membro responde ao convite
		local P = Gerivia.PartyHunt
		local leader = math.floor(tonumber(msg.leader) or 0)
		if not P or leader <= 0 then
			ok, err = false, "Convite desconhecido."
		elseif leader == player:getGuid() then
			if a == "party_ready" then
				ok, err = P.call(player, type(msg.hunt) == "string" and msg.hunt:sub(1, 40) or "")
			else
				ok = true
			end
		else
			ok = true
			P.answer(player, leader, a == "party_ready")
		end
	elseif a == "sell_list" or a == "sell_now" then
		-- 16/12: etapa "Vender" do assistente de entrar na hunt
		if a == "sell_now" then
			if not tradeAllowed(player) then
				return sendError(player, "Vender pelo bot é VIP.", a)
			end
			-- só uma lista (array) de nomes do que vender; qualquer outra coisa não vende nada
			local chosen = {}
			for i, name in ipairs(type(msg.sell) == "table" and msg.sell or {}) do
				if i <= 100 and type(name) == "string" and #name <= 60 then
					chosen[name:lower()] = true
				end
			end
			Bot.sellNow(player, chosen)
		end
		return Hud.send(player, { t = "sell_list", items = Bot.wizardSellable(player), canSell = tradeAllowed(player) })
	elseif a == "lobby" or a == "lobby_invite" or a == "lobby_mercs" or a == "party_hunts" or a == "party_call" then
		-- 16/12: sala de espera da hunt em party (party_lobby.lua)
		local L = Gerivia.PartyLobby
		if not L then
			return sendError(player, "Indisponível.", a)
		end
		local okL, errL = L.handle(player, msg)
		if not okL then
			sendError(player, errL, a)
		end
		return
	elseif a == "private_difficulty" then
		if type(msg.id) ~= "string" or #msg.id > 10 or not Gerivia.PrivateHunt or not Gerivia.PrivateHunt.setDifficulty then
			ok, err = false, "Dificuldade desconhecida."
		else
			ok, err = Gerivia.PrivateHunt.setDifficulty(player, msg.id)
		end
	else
		ok, err = false, "Ação desconhecida."
	end
	if not ok then
		sendError(player, err, a)
	end
	Hud.sendState(player)
end

local opcodeEvent = CreatureEvent("GeriviaBotHud")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == hudCfg().opcode then
		Hud.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaBotHudLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaBotHud")
	-- avisa o cliente que o servidor tem o bot; o HUD responde com "hello"
	Hud.send(player, { t = "hello", v = PROTOCOL_VERSION })
	if Bot.showSavedSummary then
		Bot.showSavedSummary(player)
	end
	return true
end
login:register()

local logout = CreatureEvent("GeriviaBotHudLogout")
function logout.onLogout(player)
	Hud.clients[player:getId()] = nil
	Hud.rate[player:getId()] = nil
	Hud.rotationOpen[player:getId()] = nil
	Hud.lastRooms[player:getId()] = nil
	if Gerivia.Summary then
		Gerivia.Summary.clear(player:getId())
	end
	return true
end
logout:register()
