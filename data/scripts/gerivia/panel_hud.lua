-- Gerivia: painel do cliente web (telas com botões no lugar do !menu e dos comandos).
-- Canal JSON no extended opcode 203. O cliente pede uma tela ({"a":"open","s":"missions"})
-- e recebe o estado dela ({"t":"screen","s":"missions","d":{...}}); as ações
-- ({"a":"do","s":"missions","op":"claim",...}) são validadas aqui e chamam as mesmas
-- funções dos menus antigos. Depois de cada ação vem um "result" e a tela de novo.
-- Formato completo: gerivia/docs/painel-protocolo.md

Gerivia = Gerivia or {}
Gerivia.Panel = Gerivia.Panel or { clients = {}, rate = {} }
local P = Gerivia.Panel

P.Config = {
	enabled = true,
	opcode = 203,
	maxMessagesPerSecond = 8,
	maxPrice = 10000000000, -- 10 bi de gold: acima disso é erro de digitação
}

local MARKET_MODES = {
	{ id = "fixed7", label = "Preço fixo por 7 dias", mode = "fixed", days = 7 },
	{ id = "fixed30", label = "Preço fixo por 30 dias", mode = "fixed", days = 30 },
	{ id = "auction1", label = "Leilão de 1 dia", mode = "auction", days = 1 },
	{ id = "auction3", label = "Leilão de 3 dias", mode = "auction", days = 3 },
	{ id = "auction7", label = "Leilão de 7 dias", mode = "auction", days = 7 },
	-- Em reais: só aparece com brl_enabled; o comprador paga por PIX no site e o valor cai na
	-- conta Mercado Pago do vendedor (VIP com Mercado Pago conectado no site).
	{ id = "brl7", label = "Em reais (PIX) por 7 dias: preço em R$, ex.: 25,00", mode = "fixed", days = 7, currency = "brl" },
	{ id = "brl30", label = "Em reais (PIX) por 30 dias: preço em R$, ex.: 25,00", mode = "fixed", days = 30, currency = "brl" },
}
P.MARKET_MODES = MARKET_MODES

-- Tipos de anúncio que valem agora (em reais só com o mercado em reais ligado).
local function marketModes(cfg)
	if (cfg.brl_enabled or 0) == 1 then
		return MARKET_MODES
	end
	local out = {}
	for _, m in ipairs(MARKET_MODES) do
		if m.currency ~= "brl" then
			out[#out + 1] = m
		end
	end
	return out
end

function P.send(player, msg)
	if not P.Config.enabled or not player.sendExtendedOpcode then
		return false
	end
	return player:sendExtendedOpcode(P.Config.opcode, Gerivia.toJson(msg))
end

function P.hasClient(player)
	return P.clients[player:getId()] == true
end

local function isGm(player)
	local t = player.getAccountType and player:getAccountType() or 0
	return (ACCOUNT_TYPE_GAMEMASTER and t >= ACCOUNT_TYPE_GAMEMASTER) or (player.getGroup and player:getGroup():getId() >= 4) or false
end

local function enabled(sys)
	return sys and (sys.Config == nil or sys.Config.enabled ~= false)
end

-- Telas ---------------------------------------------------------------------------------

local S = {}

function S.home(player, msg)
	local Tu = Gerivia.Tutorial
	local d = {
		name = player:getName(),
		level = player:getLevel(),
		vip = player:isVip(),
		vipDays = player.getPremiumDays and player:getPremiumDays() or 0,
		bank = player:getBankBalance(),
		systems = {},
	}
	if Gerivia.isNewbie and Gerivia.isNewbie(player) then
		d.newbieLeft = Gerivia.newbieSecondsLeft(player)
	end
	local ev = Gerivia.Events and Gerivia.Events.current
	if ev and (ev.xp > 0 or ev.loot > 0) and ev.active and ev.active[1] then
		d.event = { name = ev.active[1].name, xp = ev.xp, loot = ev.loot, left = math.max(0, ev.active[1].endsAt - os.time()) }
	end
	-- selos dos botões (prêmios para resgatar, boosts guardados)
	local badges = {}
	if enabled(Gerivia.Missions) then
		local ok, views = pcall(Gerivia.Missions.refresh, player, true)
		if ok and views then
			local n = 0
			for _, scope in ipairs({ "daily", "weekly" }) do
				for _, e in ipairs(views[scope].list) do
					if e.done and e.claimedAt == 0 then
						n = n + 1
					end
				end
			end
			badges.missions = n
		end
	end
	if enabled(Gerivia.Tasks) then
		local ok, view = pcall(Gerivia.Tasks.refresh, player, true)
		if ok and view then
			local n = 0
			for _, task in ipairs(view.tasks) do
				if task.done and task.claimedAt == 0 then
					n = n + 1
				end
			end
			badges.tasks = n
		end
	end
	if enabled(Gerivia.Boosts) then
		local n = 0
		for _, it in ipairs(Gerivia.Boosts.inventory(player:getAccountId())) do
			n = n + it.count
		end
		badges.boosts = n
		d.boostsActive = Gerivia.Boosts.statusLines(player)
	end
	local list = {
		{ id = "bot", label = "Bot de hunt", hint = "Ligar, cura, magias, rota" },
		{ id = "idle", label = "Hunts idle", hint = "Caçar offline" },
	}
	if Gerivia.Training and Gerivia.Training.cfg().enabled ~= false then
		-- 09/12: treino offline pelo painel (VIP), sem ir até as estátuas
		list[#list + 1] = { id = "training", label = "Treino offline", hint = player:isVip() and "Treinar skill fora do jogo" or "Só VIP" }
	end
	if Gerivia.Guild then
		list[#list + 1] = { id = "guild", label = "Guilda", hint = "Membros, guerra e aliança" }
		local ok, n = pcall(Gerivia.Guild.badge, player)
		badges.guild = ok and n or 0
	end
	list[#list + 1] = { id = "market", label = "Mercado", hint = "Itens e personagens" }
	if enabled(Gerivia.Missions) then
		list[#list + 1] = { id = "missions", label = "Missões", hint = "Diárias e semanais" }
	end
	if enabled(Gerivia.Tasks) then
		list[#list + 1] = { id = "tasks", label = "Tasks de caça", hint = "3 por dia + baú" }
	end
	if enabled(Gerivia.Boosts) then
		list[#list + 1] = { id = "boosts", label = "Boosts", hint = "XP, loot, idle" }
	end
	if enabled(Gerivia.Events) then
		list[#list + 1] = { id = "events", label = "Eventos", hint = "XP e loot em dobro" }
	end
	if enabled(Gerivia.Achievements) then
		list[#list + 1] = { id = "achievements", label = "Conquistas", hint = "Pontos e prêmios" }
		list[#list + 1] = { id = "ranking", label = "Ranking", hint = "Premiações e melhores" }
		list[#list + 1] = { id = "tournament", label = "Torneio de guildas", hint = "Pontos da semana" }
	end
	if Tu and enabled(Tu) then
		local active = Tu.isActive and Tu.isActive(player)
		local entry = { id = "tutorial", label = "Primeiros passos", hint = active and ("Tutorial " .. Tu.progressText(Tu.doneMap(player))) or "Tutorial" }
		if active then
			table.insert(list, 1, entry)
			badges.tutorial = 1
		else
			list[#list + 1] = entry
		end
	end
	for _, s in ipairs(list) do
		s.badge = badges[s.id] or 0
	end
	d.systems = list
	return d
end

-- Hunt idle --------------------------------------------------------------------------------

local function areaLocked(player, area)
	return player:getLevel() < math.max(Gerivia.Config.idle.minLevel, area.minLevel)
end

-- Cartão da área (07/12, igual aos das hunts do bot): aparência das criaturas e ids dos itens
-- de destaque. Não muda com o jogador: fica guardado.
local idleCardCache = {}
local function idleCard(area)
	local cached = idleCardCache[area.id]
	if cached then
		return cached
	end
	local monsters = {}
	for _, name in ipairs(area.creatures or {}) do
		local mt = MonsterType and MonsterType(name)
		local o = mt and mt.getOutfit and mt:getOutfit() or {}
		monsters[#monsters + 1] = {
			name = name,
			look = { t = o.lookType or 0, h = o.lookHead or 0, b = o.lookBody or 0, l = o.lookLegs or 0, f = o.lookFeet or 0, a = o.lookAddons or 0, x = o.lookTypeEx or 0 },
		}
	end
	local best = {}
	for _, l in ipairs(area.loot or {}) do
		best[#best + 1] = l
	end
	table.sort(best, function(x, y)
		return x.value > y.value
	end)
	local names, ids = {}, {}
	local Bot = Gerivia.Bot or {}
	for i = 1, math.min(4, #best) do
		local name = best[i].name
		names[i] = name
		-- itemIdsByName: o menor id do nome ("sword" 3264, não o decorativo 5857)
		local list = not best[i].id and Bot.itemIdsByName and Bot.itemIdsByName(name)
		local id = best[i].id or (type(list) == "table" and list[1] or nil)
		if not id then
			local t = ItemType and ItemType(name)
			id = t and t.getId and t:getId() or 0
		end
		ids[i] = id
	end
	cached = { monsters = monsters, loot = names, lootIds = ids }
	idleCardCache[area.id] = cached
	return cached
end

-- Dificuldade para o jogador: arriscada (pode recuar cedo), puxada (abaixo do nível
-- recomendado ou rende pouco) ou tranquila.
local function idleDifficulty(player, area, efficiency, risky)
	if risky then
		return "hard"
	elseif player:getLevel() < (area.recLevel or 0) or efficiency < 75 then
		return "medium"
	end
	return "easy"
end

-- Loot da área para o assistente (passo "Loot"): todos os itens, com a chance por abate.
local function idleDetail(area, player)
	-- 13/12: VIP escolhe aqui o que vende e o que vai para o DP (sell = vai vender; price = do NPC)
	local I = Gerivia.Idle
	local canSell = player and I and I.canSell and I.canSell(player) or false
	local selling = canSell and I.sellChoice(player, area) or {}
	local Bot = Gerivia.Bot or {}
	local loot = {}
	for _, l in ipairs(area.loot or {}) do
		local id = l.id
		if not id then
			local Bot = Gerivia.Bot or {}
			local list = Bot.itemIdsByName and Bot.itemIdsByName(l.name)
			id = type(list) == "table" and list[1] or 0
		end
		local price = canSell and Bot.sellPriceByName and Bot.sellPriceByName(tostring(l.name):lower()) or nil
		loot[#loot + 1] = { id = id, name = l.name, chance = l.chance, value = l.value, rare = l.rare and true or nil,
			price = price, sell = price and selling[tostring(l.name):lower()] ~= nil or nil }
	end
	table.sort(loot, function(x, y)
		return x.chance * x.value > y.chance * y.value
	end)
	return { id = area.id, loot = loot, killsPerHour = area.killsPerHour, xpPerKill = area.xpPerKill, canSell = canSell or nil,
		vip = player and player:isVip() or nil }
end

function S.idle(player, msg)
	if Gerivia.ensureIdleAreas then
		Gerivia.ensureIdleAreas()
	end
	local c = Gerivia.Config.idle
	local snap = Gerivia.Idle.snapshot(player)
	local rate = Gerivia.Idle.xpRate(player)
	local areas = {}
	for _, area in ipairs(Gerivia.IdleAreas) do
		local card = idleCard(area)
		local a = { id = area.id, name = area.name, minLevel = math.max(c.minLevel, area.minLevel), recLevel = area.recLevel, creatures = area.creatures, suppliesPerHour = area.suppliesPerHour, monsters = card.monsters }
		if areaLocked(player, area) then
			a.locked = true
		else
			local e = Gerivia.IdleCalc.estimate(area, snap, 1, Gerivia.Config, rate)
			a.xpPerHour = math.floor(e.xp)
			a.goldPerHour = math.floor(e.gold)
			a.itemsPerHour = math.floor(e.itemsValue)
			a.efficiency = math.floor(e.efficiency * 100)
			a.risky = e.risky and true or false
			a.difficulty = idleDifficulty(player, area, a.efficiency, a.risky)
			a.loot = card.loot
			a.lootIds = card.lootIds
		end
		areas[#areas + 1] = a
	end
	local d = {
		areas = areas,
		level = player:getLevel(),
		maxHours = player:isVip() and c.vipMaxSessionHours or c.maxSessionHours,
		inPz = player:getTile():hasFlag(TILESTATE_PROTECTIONZONE) and not player:isPzLocked(),
		money = player:getMoney() + player:getBankBalance(),
		stamina = player:getStamina(),
		boost = Gerivia.Boosts and Gerivia.Boosts.idlePending(player) or 0,
	}
	-- 09/12: o assistente pede o loot de uma hunt (open com id): só dela, para a mensagem não crescer
	local want = msg and type(msg.id) == "string" and #msg.id <= 40 and Gerivia.getIdleArea(msg.id)
	if want then
		d.detail = idleDetail(want, player)
	end
	local G = Gerivia.GroupHunt
	if G and c.group.enabled then
		local party = player:getParty()
		local leader = party and party:getLeader():getGuid() == player:getGuid()
		local n = leader and math.min(#(G.partyMembers(player) or {}), c.group.maxMembers) or 0
		local gx, gl = G.bonus(math.max(n, 1), false)
		d.group = { leader = leader and true or false, members = n, xp = gx, loot = gl, minMembers = c.group.minMembers, sameGuildXp = c.group.sameGuildXp }
	end
	return d
end

-- Missões ------------------------------------------------------------------------------

function S.missions(player)
	local M = Gerivia.Missions
	local views = M.refresh(player, true)
	if not views then
		return { unavailable = "Missões indisponíveis para este personagem." }
	end
	local d = { scopes = {} }
	for _, scope in ipairs({ "daily", "weekly" }) do
		local v = views[scope]
		local list = {}
		for _, e in ipairs(v.list) do
			list[#list + 1] = {
				id = e.def.id,
				name = e.def.name,
				description = e.def.description,
				cur = e.cur,
				goal = e.goal,
				done = e.done and true or false,
				claimed = e.claimedAt > 0,
				gold = e.rewardGold,
				xp = e.rewardXp,
			}
		end
		d.scopes[#d.scopes + 1] = { id = scope, label = scope == "daily" and "Diárias" or "Semanais", left = math.max(0, v.endsAt - os.time()), list = list }
	end
	return d
end

-- Tasks ------------------------------------------------------------------------------------

local function chestText(streak)
	local T = Gerivia.Tasks
	local r = T.streakReward(streak)
	local parts = {}
	if r.gold and r.gold > 0 then
		parts[#parts + 1] = Gerivia.Menu.fmt(r.gold) .. " gp"
	end
	if r.boost and Gerivia.Boosts and Gerivia.Boosts.product(r.boost) then
		parts[#parts + 1] = Gerivia.Boosts.product(r.boost).name
	end
	return table.concat(parts, " + ")
end

function S.tasks(player)
	local T = Gerivia.Tasks
	local view = T.refresh(player, true)
	if not view then
		return { unavailable = "Tasks indisponíveis para este personagem." }
	end
	local list = {}
	for _, task in ipairs(view.tasks) do
		list[#list + 1] = {
			slot = task.slot,
			tier = task.tierName,
			creature = task.creature,
			description = T.description(task),
			progress = task.progress,
			goal = task.goal,
			online = task.onlineKills,
			idle = task.idleKills,
			area = task.areaName,
			gold = task.rewardGold,
			xp = task.rewardXp,
			done = task.done and true or false,
			claimed = task.claimedAt > 0,
		}
	end
	return {
		tasks = list,
		left = math.max(0, view.dayEnd - os.time()),
		rerollsLeft = view.rerollsLeft,
		streak = view.streak,
		chestOpened = view.chestOpenedToday and true or false,
		chest = chestText(view.chestOpenedToday and math.max(1, view.streak) or view.streak + 1),
	}
end

-- Boosts -------------------------------------------------------------------------------------

function S.boosts(player)
	local GB = Gerivia.Boosts
	local inv = {}
	for _, it in ipairs(GB.inventory(player:getAccountId())) do
		inv[#inv + 1] = { id = it.product.id, kind = it.product.kind, name = it.product.name, count = it.count, description = GB.describe(it.product), blocked = GB.cannotUse(player, it.product) }
	end
	local active = {}
	local state = GB.activeState(player)
	for _, kind in ipairs({ "xp", "loot" }) do
		local left = state[kind] and math.max(0, state[kind].untilTs - os.time()) or 0
		if left > 0 then
			active[#active + 1] = { kind = kind, label = (kind == "xp" and "XP" or "Loot") .. " +" .. state[kind].pct .. "%", left = left }
		end
	end
	local idle = GB.idlePending(player)
	if idle > 0 then
		active[#active + 1] = { kind = "idle", label = "Próxima hunt idle +" .. idle .. "%" }
	end
	local extra = GB.botExtraSeconds(player)
	if extra >= 60 then
		active[#active + 1] = { kind = "bot", label = "Horas extras de bot", left = extra, frozen = true }
	end
	return { inventory = inv, active = active }
end

-- Eventos ------------------------------------------------------------------------------------

function S.events(player)
	local E = Gerivia.Events
	local now = os.time()
	local list = {}
	for _, w in ipairs(E.upcoming(8)) do
		list[#list + 1] = {
			name = w.name,
			xp = w.xpPercent,
			loot = w.lootPercent,
			now = w.startsAt <= now,
			startsIn = math.max(0, w.startsAt - now),
			left = math.max(0, w.endsAt - now),
			starts = E.localTime(w.startsAt, true),
			ends = E.localTime(w.endsAt),
			duration = Gerivia.formatDuration(w.endsAt - w.startsAt),
		}
	end
	return { list = list, note = "Horários de Brasília. Vale na hunt ativa, no bot e na parte da hunt idle que coincidir. Eventos ao mesmo tempo não somam: vale o maior." }
end

-- Conquistas e rankings ----------------------------------------------------------------------

function S.achievements(player)
	local A = Gerivia.Achievements
	local guid = player:getGuid()
	A.check(player)
	local stats = A.loadStats(guid)
	local unlocked = A.loadUnlocked(guid)
	local list, done = {}, 0
	for _, a in ipairs(A.List) do
		local cur, goal = A.progress(stats, a)
		local e = {
			id = a.id,
			name = a.name,
			description = a.description,
			category = A.CategoryNames[a.category] or a.category,
			points = a.points,
			cur = math.min(cur, goal),
			goal = goal,
		}
		if unlocked[a.id] then
			done = done + 1
			e.unlockedAt = os.date("%d/%m/%Y", unlocked[a.id])
		end
		local prize = A.rewardText and A.rewardText(a) or ""
		if A.Config.rewardsEnabled and prize ~= "" then
			e.prize = prize
		end
		list[#list + 1] = e
	end
	return {
		points = A.totalPoints(unlocked),
		maxPoints = A.maxPoints(),
		done = done,
		total = #A.List,
		stats = { idleHunts = stats.idleHunts, idleHours = stats.idleHours, botHours = stats.botHours, botKills = stats.botKills },
		list = list,
	}
end

function S.ranking(player)
	local A = Gerivia.Achievements
	local function rows(top, suffix)
		local out = {}
		for i, r in ipairs(top) do
			out[i] = { pos = i, name = r.name, value = r.value, me = r.name == player:getName() }
		end
		return out
	end
	local boards = {}
	local note = "Ranking completo no site, em Conquistas."
	-- Premiações: vencedores do último dia e da última semana fechados
	local W = Gerivia.Awards
	if W and W.Config.enabled and W.lastResults then
		local me = player:getName()
		for _, part in ipairs({ { "daily", "Melhores de ontem" }, { "weekly", "Destaques da semana passada" } }) do
			local out = {}
			for i, r in ipairs(W.lastResults(part[1]).list) do
				local hours = r.category.unit == "h"
				out[i] = { pos = i, name = r.title .. ": " .. r.name, value = hours and math.floor(r.value / 3600) or r.value, unit = r.category.unit, me = r.name == me }
			end
			boards[#boards + 1] = { title = part[2], unit = "", rows = out }
		end
		local titles = W.titles(player:getGuid())
		note = (#titles > 0 and ("Seus títulos: " .. table.concat(titles, ", ") .. ". ") or "")
			.. "Premiações fecham às 00:00 (Brasília); prêmio em Boosts e título no look. Pódio completo no site, em Premiações."
	end
	boards[#boards + 1] = { title = "Pontos de conquista", unit = "pts", rows = rows(A.topPoints(10)) }
	boards[#boards + 1] = { title = "Horas de hunt (7 dias, idle + bot)", unit = "h", rows = rows(A.topHours(os.time() - 7 * 86400, 10)) }
	return { boards = boards, note = note }
end

function S.tournament(player)
	local G = Gerivia.Tournament
	local d = { note = "Crie ou entre numa guilda em Mundo > Minha guilda (ou pelo site). Hunt idle em grupo da mesma guilda ganha XP extra." }
	if G and G.Config.enabled then
		local week, _, weekEnd = Gerivia.Missions.period("weekly", os.time())
		G.update(player)
		d.enabled = true
		d.left = math.max(0, weekEnd - os.time())
		d.rows = {}
		local gid = G.guildOf(player:getGuid())
		for _, r in ipairs(G.standings(week, 10)) do
			d.rows[#d.rows + 1] = { pos = r.rank, name = r.name, value = r.points, members = r.members }
		end
		d.inGuild = gid > 0
		if gid > 0 then
			d.myPoints = G.myPoints(player:getGuid(), gid, week)
		end
		d.rules = string.format("10 pts por hora de hunt (idle + bot), %d por task de caça, %d por missão diária.", G.Config.pointsPerTask, G.Config.pointsPerMission)
		local prizes = {}
		for _, pz in ipairs(G.Prizes) do
			local prod = Gerivia.Boosts and Gerivia.Boosts.product(pz.boost)
			prizes[#prizes + 1] = string.format("%dº %s", pz.place, prod and prod.name or pz.boost)
		end
		d.prizes = string.format("Prêmio para cada membro com %d+ pts: %s.", G.Config.minPointsForPrize, table.concat(prizes, "; "))
		local last = G.results(week - 1)
		if #last > 0 and last[1].place > 0 then
			local names = {}
			for _, r in ipairs(last) do
				names[#names + 1] = string.format("%dº %s", r.place, r.name)
			end
			d.lastWeek = table.concat(names, ", ")
		end
	else
		d.rows = {}
		for i, r in ipairs(Gerivia.Achievements.topGuildHours(os.time() - 7 * 86400, 10)) do
			d.rows[i] = { pos = i, name = r.name, value = r.value, unit = "h" }
		end
	end
	return d
end

-- Tutorial -----------------------------------------------------------------------------------

function S.tutorial(player)
	local Tu = Gerivia.Tutorial
	local state = Tu.state(player)
	local done = Tu.doneMap(player)
	local cur, n = Tu.current(done)
	local steps = {}
	for i, s in ipairs(Tu.Steps) do
		steps[i] = { id = s.id, name = s.name, text = Tu.text(s), gold = s.gold or 0, done = done[s.id] == true, current = state == "active" and cur ~= nil and cur.id == s.id }
	end
	local d = { state = state or "active", done = n, total = #Tu.Steps, steps = steps, finalGold = Tu.Config.finalGold or 0 }
	if cur and cur.id == "kills" then
		d.kills = math.min(Tu.killsDone and Tu.killsDone(player) or 0, Tu.Config.killsGoal)
		d.killsGoal = Tu.Config.killsGoal
	end
	return d
end

-- Mercado ------------------------------------------------------------------------------------

local function listingView(l)
	return {
		id = l.id,
		kind = l.kind,
		title = l.title,
		count = l.item_count,
		mode = l.mode,
		price = l.price,
		bid = l.bid,
		bids = l.bids,
		currency = l.currency,
		left = math.max(0, l.ends_at - os.time()),
		status = l.status,
		soldPrice = l.sold_price,
	}
end

local function otherCharacters(player)
	local chars = {}
	local res = db.storeQuery(string.format("SELECT `id`, `name`, `level` FROM `players` WHERE `account_id` = %d AND `id` <> %d AND `deletion` = 0 ORDER BY `level` DESC", player:getAccountId(), player:getGuid()))
	if res then
		repeat
			chars[#chars + 1] = { id = Result.getNumber(res, "id"), name = Result.getString(res, "name"), level = Result.getNumber(res, "level") }
		until not Result.next(res)
		Result.free(res)
	end
	return chars
end

-- view: "home" | "items" | "characters" | "mine" | "sell" | "listing"
function S.market(player, msg)
	local M = Gerivia.Market
	local view = type(msg.view) == "string" and msg.view or "home"
	local cfg = M.config()
	local d = {
		view = view,
		wallet = M.wallet(player:getAccountId()),
		bank = player:getBankBalance(),
		fee = math.floor((cfg.fee_gold_bp or 0) / 100),
		modes = marketModes(cfg),
		maxStack = M.MAX_STACK,
	}
	if view == "items" or view == "characters" then
		local search = type(msg.q) == "string" and msg.q:sub(1, 40):gsub("^%s+", ""):gsub("%s+$", "") or ""
		d.q = search
		d.list = {}
		for _, l in ipairs(M.activeListings(view == "items" and "item" or "character", search ~= "" and search or nil, 40)) do
			d.list[#d.list + 1] = listingView(l)
		end
	elseif view == "mine" then
		d.list = {}
		for _, l in ipairs(M.myListings(player:getAccountId(), 30)) do
			d.list[#d.list + 1] = listingView(l)
		end
	elseif view == "sell" then
		d.items = {}
		for _, g in ipairs(M.sellableItems(player)) do
			d.items[#d.items + 1] = { id = g.id, tier = g.tier, count = g.count, name = g.name, stackable = ItemType(g.id):isStackable() }
		end
		d.characters = otherCharacters(player)
	elseif view == "listing" then
		local l = M.getListing(tonumber(msg.id) or 0)
		if l and l.status == "active" then
			d.listing = listingView(l)
			if l.mode == "auction" then
				d.listing.minBid = M.minBid(l, cfg)
			end
		else
			d.view = "home"
			d.notice = M.errorText("not_active")
		end
	end
	return d
end

-- Bot: a tela do bot é o painel do opcode 201; aqui só diz ao cliente para abri-lo.
-- Suporte: Meus chamados, abrir chamado e conversa (data/scripts/gerivia/support.lua).
-- msg.view: "home" (lista), "new" (formulário) ou "ticket" (msg.id). Abrir a conversa marca como lida.
-- Guilda: criar, convites, membros e cargos, guerra e aliança (data/scripts/lib/gerivia_guild.lua)
function S.guild(player)
	return Gerivia.Guild.state(player)
end

function S.support(player, msg)
	local Sup = Gerivia.Support
	local acc = player:getAccountId()
	local view = (msg.view == "new" or msg.view == "ticket") and msg.view or "home"
	local d = { view = view, categories = Sup.CATEGORIES, maxBody = Sup.Config.maxBody }
	if view == "ticket" then
		local id = tonumber(msg.id)
		local t = id and id >= 1 and id < 2 ^ 31 and id == math.floor(id) and Sup.get(acc, id) or nil
		if not t then
			d.view = "home"
		else
			if t.unread then
				Sup.markRead(acc, t.id)
			end
			t.statusText = Sup.STATUS[t.status] or t.status
			d.ticket = t
		end
	end
	if d.view == "home" then
		d.tickets, d.sending = Sup.list(acc)
		d.canOpen = Sup.openCount(acc) < Sup.Config.maxOpen
	end
	return d
end

-- Treino offline (VIP): skills, recomendação e tempo guardado (lib/gerivia_training.lua)
function S.training(player)
	return Gerivia.Training.view(player)
end

function S.bot(player)
	return { opcode = Gerivia.BotConfig and Gerivia.BotConfig.hud.opcode or 201 }
end

P.Screens = S

local SCREEN_GUARD = {
	guild = function()
		return Gerivia.Guild ~= nil
	end,
	support = function()
		return Gerivia.Support ~= nil and Gerivia.Support.Config.enabled
	end,
	missions = function()
		return enabled(Gerivia.Missions)
	end,
	tasks = function()
		return enabled(Gerivia.Tasks)
	end,
	boosts = function()
		return enabled(Gerivia.Boosts)
	end,
	events = function()
		return enabled(Gerivia.Events)
	end,
	achievements = function()
		return enabled(Gerivia.Achievements)
	end,
	ranking = function()
		return enabled(Gerivia.Achievements)
	end,
	tournament = function()
		return enabled(Gerivia.Achievements)
	end,
	tutorial = function()
		return Gerivia.Tutorial and enabled(Gerivia.Tutorial)
	end,
	idle = function()
		return Gerivia.Config and Gerivia.Config.idle and Gerivia.Config.idle.enabled ~= false and Gerivia.Idle ~= nil
	end,
	market = function()
		return Gerivia.Market ~= nil
	end,
	training = function()
		return Gerivia.Training ~= nil and Gerivia.Training.cfg().enabled ~= false
	end,
}

function P.sendScreen(player, name, msg)
	local fn = S[name]
	if not fn then
		return P.send(player, { t = "error", text = "Tela desconhecida." })
	end
	if SCREEN_GUARD[name] and not SCREEN_GUARD[name]() then
		return P.send(player, { t = "screen", s = name, d = { unavailable = "Este sistema está desligado no servidor." } })
	end
	local ok, d = pcall(fn, player, msg or {})
	if not ok then
		logger.error("[GeriviaPanel] tela {} de {}: {}", name, player:getName(), tostring(d))
		return P.send(player, { t = "screen", s = name, d = { unavailable = "Não deu para carregar agora. Tente de novo." } })
	end
	return P.send(player, { t = "screen", s = name, d = d })
end

-- Ações ----------------------------------------------------------------------------------------

-- valor de gold digitado: número ou texto ("150k", "1,5kk"); inteiro, positivo e finito
local function money(v)
	local n
	if type(v) == "number" then
		n = v
	elseif type(v) == "string" and #v <= 20 then
		n = Gerivia.Market.parseAmount(v)
	end
	if not n or n ~= n or n == math.huge or n <= 0 or n ~= math.floor(n) or n > P.Config.maxPrice then
		return nil
	end
	return n
end

local function int(v, min, max)
	v = tonumber(v)
	if not v or v ~= v or v ~= math.floor(v) or v < min or v > max then
		return nil
	end
	return v
end

local A = {}

-- 13/12: vender ou mandar para o DP um item do loot da hunt idle. Grava na mesma escolha do loot
-- do bot (modo "tudo": tira/põe nas exceções; modo "lista": põe/tira da lista), então vale nos dois.
function P.idleLootChoice(player, area, name, sell)
	local I, Bot = Gerivia.Idle, Gerivia.Bot
	if not (I and I.canSell and I.canSell(player)) then
		return false, "Vender o loot da hunt idle é benefício VIP."
	end
	name = type(name) == "string" and name:lower() or ""
	local inArea = false
	for _, l in ipairs(area.loot or {}) do
		if tostring(l.name):lower() == name then
			inArea = true
			break
		end
	end
	if not inArea or not Bot.sellPriceByName(name) then
		return false, "Este item não tem venda."
	end
	local s = Bot.getSettings(player)
	local all = Bot.sellMode(s) == "all"
	local key = all and "sellExcept" or "sellList"
	local list, has = {}, false
	for _, n in ipairs(Bot.split(s[key] or "")) do
		if n == name then
			has = true
		else
			list[#list + 1] = n
		end
	end
	-- no modo "tudo", estar nas exceções = não vende; no modo "lista", estar na lista = vende
	local keep = (all and not sell) or (not all and sell)
	if keep then
		local max = ((Gerivia.BotConfig or {}).vip or {}).maxSellList or 200
		if not has and #list >= max then
			return false, "Lista de venda cheia (máximo " .. max .. " itens)."
		end
		list[#list + 1] = name
	end
	Bot.set(player, key, table.concat(list, ";"))
	if all and sell and Bot.sellKeeps and Bot.sellKeeps(s)[name] then
		return true, "Este item é supply do bot: no modo vender tudo ele não é vendido."
	end
	return true, sell and ("Vai vender " .. name .. ".") or (name .. " vai para o DP.")
end

-- idle: start / group (area, hours)
function A.idle(player, msg)
	local area = type(msg.area) == "string" and Gerivia.getIdleArea(msg.area)
	if not area then
		return false, "Área desconhecida."
	end
	local c = Gerivia.Config.idle
	if msg.op == "loot" then
		return P.idleLootChoice(player, area, msg.name, msg.sell == true)
	end
	local hours = int(msg.hours, 1, player:isVip() and c.vipMaxSessionHours or c.maxSessionHours)
	if not hours then
		return false, "Escolha por quanto tempo."
	end
	if msg.op == "start" then
		local okArea, why = Gerivia.Idle.check(player, area.id, hours)
		if not okArea then
			return false, why
		end
		Gerivia.Idle.start(player, area.id, hours)
		return true, "Partindo para " .. area.name .. "...", true
	elseif msg.op == "group" then
		if not Gerivia.GroupHunt or not c.group.enabled then
			return false, "Hunt em grupo desligada."
		end
		Gerivia.GroupHunt.invite(player, area.id, hours)
		return true, "Convite enviado para a party."
	end
	return false, "Ação desconhecida."
end

-- treino offline: start (skill). Gerivia.Training.start confere VIP, combate e tempo guardado.
function A.training(player, msg)
	if msg.op ~= "start" then
		return false, "Ação desconhecida."
	end
	if type(msg.skill) ~= "string" or not Gerivia.Training.skillByKey(msg.skill) then
		return false, "Escolha a skill."
	end
	local ok, text = Gerivia.Training.start(player, msg.skill)
	return ok, text, ok -- saindo do jogo: sem tela nova
end

-- convite de hunt em grupo (aceitar/recusar)
function A.invite(player, msg)
	local leader = int(msg.leader, 1, 2 ^ 31)
	if not leader or not Gerivia.GroupHunt then
		return false, "Convite inválido."
	end
	Gerivia.GroupHunt.answer(player, leader, msg.op == "accept")
	return true, msg.op == "accept" and "Você aceitou a hunt em grupo." or "Convite recusado.", true
end

local function text(v, max)
	return type(v) == "string" and #v <= max and v or ""
end

function A.guild(player, msg)
	local Gd = Gerivia.Guild
	local op = msg.op
	local id = int(msg.id, 1, 2 ^ 31)
	if op == "create" then
		return Gd.create(player, text(msg.name, 60))
	elseif op == "invite" then
		return Gd.invite(player, text(msg.name, 60))
	elseif op == "cancelInvite" and id then
		return Gd.cancelInvite(player, id)
	elseif (op == "accept" or op == "decline") and id then
		return Gd.answerInvite(player, id, op == "accept")
	elseif op == "leave" then
		return Gd.leave(player)
	elseif op == "kick" and id then
		return Gd.kick(player, id)
	elseif op == "rank" and id then
		return Gd.setRank(player, id, int(msg.level, 1, 3) or 0)
	elseif op == "motd" then
		return Gd.setMotd(player, text(msg.text, 400))
	elseif op == "disband" then
		if msg.confirm ~= true then
			return false, "Confirme para desfazer a guilda."
		end
		return Gd.disband(player)
	elseif op == "war" then
		return Gd.declareWar(player, text(msg.name, 60), int(msg.frags, 0, 100000) or 0, int(msg.days, 0, 1000) or 0)
	elseif op == "warAnswer" and id and (msg.action == "accept" or msg.action == "reject" or msg.action == "cancel") then
		return Gd.answerWar(player, id, msg.action)
	elseif op == "surrender" and id then
		if msg.confirm ~= true then
			return false, "Confirme a rendição."
		end
		return Gd.surrender(player, id)
	elseif op == "ally" then
		return Gd.proposeAlliance(player, text(msg.name, 60))
	elseif op == "allyAnswer" and id and (msg.action == "accept" or msg.action == "reject" or msg.action == "cancel" or msg.action == "end") then
		return Gd.answerAlliance(player, id, msg.action)
	end
	return false, "Ação desconhecida."
end

function A.missions(player, msg)
	if msg.op ~= "claim" or (msg.scope ~= "daily" and msg.scope ~= "weekly") or type(msg.id) ~= "string" then
		return false, "Ação desconhecida."
	end
	return Gerivia.Missions.claim(player, msg.scope, msg.id)
end

function A.tasks(player, msg)
	local slot = int(msg.slot, 1, 10)
	if not slot then
		return false, "Task inválida."
	end
	if msg.op == "claim" then
		return Gerivia.Tasks.claim(player, slot)
	elseif msg.op == "reroll" then
		return Gerivia.Tasks.reroll(player, slot)
	end
	return false, "Ação desconhecida."
end

function A.boosts(player, msg)
	if msg.op ~= "use" or type(msg.id) ~= "string" or not Gerivia.Boosts.product(msg.id) then
		return false, "Boost desconhecido."
	end
	local ok, err = Gerivia.Boosts.use(player, msg.id)
	if not ok then
		return false, err
	end
	return true, Gerivia.Boosts.product(msg.id).name .. " ativado."
end

function A.tutorial(player, msg)
	local Tu = Gerivia.Tutorial
	if msg.op == "restart" and Tu.restart then
		Tu.restart(player)
		return true, "Tutorial recomeçado."
	elseif msg.op == "skip" and Tu.skip then
		Tu.skip(player)
		return true, "Tutorial pulado. Dá para recomeçar aqui mesmo."
	end
	return false, "Ação desconhecida."
end

-- suporte: create (category, subject, body, client) e reply (id, body)
function A.support(player, msg)
	local Sup = Gerivia.Support
	local str = function(v)
		return type(v) == "string" and v or ""
	end
	if msg.op == "create" then
		local ok, text = Sup.create(player, str(msg.category), str(msg.subject), str(msg.body), str(msg.client))
		if ok then
			msg.view = "home" -- volta para a lista, com o chamado "Enviando..."
		end
		return ok, text
	elseif msg.op == "reply" then
		local id = int(msg.id, 1, 2 ^ 31)
		if not id then
			return false, "Chamado não encontrado."
		end
		msg.view = "ticket"
		return Sup.reply(player, id, str(msg.body))
	end
	return false, "Ação desconhecida."
end

local function marketResult(r, okText, extra)
	local M = Gerivia.Market
	if r == "ok" then
		return true, okText
	end
	local text = M.errorText(r)
	if r == "bid_too_low" and extra and extra > 0 then
		text = text .. " Mínimo: " .. M.fmt(extra) .. " gp."
	end
	return false, text
end

local function modeById(id)
	for _, m in ipairs(marketModes(Gerivia.Market.config())) do
		if m.id == id then
			return m
		end
	end
	return nil
end

function A.market(player, msg)
	local M = Gerivia.Market
	local op = msg.op
	if op == "buy" then
		local id = int(msg.id, 1, 2 ^ 31)
		local l = id and M.getListing(id)
		if not l or l.status ~= "active" or l.mode ~= "fixed" then
			return false, M.errorText("not_active")
		end
		if l.currency == "brl" then
			return false, "Anúncio em reais: compre pelo site, com PIX."
		end
		-- o cliente manda o preço que mostrou: se mudou, não compra
		if tonumber(msg.price) ~= l.price then
			return false, "O preço mudou. Confira de novo."
		end
		local what = l.kind == "item" and string.format("%dx %s", l.item_count, l.title) or ("o personagem " .. l.title)
		local ok, text = marketResult(M.buy(player, l.id), "Compra feita: " .. what .. ".")
		if ok then
			if l.kind == "item" then
				M.deliverTo(player)
				text = text .. " Está na caixa de entrada do depot."
			else
				M.tick()
				text = text .. " Saia e entre de novo para ver o personagem na lista."
			end
		end
		return ok, text
	elseif op == "bid" then
		local id = int(msg.id, 1, 2 ^ 31)
		local amount = money(msg.amount)
		if not id or not amount then
			return false, "Valor inválido. Exemplo: 150k"
		end
		local r, _, minimum = M.bid(player, id, amount)
		return marketResult(r, string.format("Lance de %s gp no anúncio #%d.", M.fmt(amount), id), minimum)
	elseif op == "cancel" then
		local id = int(msg.id, 1, 2 ^ 31)
		if not id then
			return false, "Anúncio inválido."
		end
		local ok, text = marketResult(M.cancel(player, id), "Anúncio #" .. id .. " cancelado.")
		if ok then
			M.deliverTo(player)
		end
		return ok, text
	elseif op == "deposit" or op == "withdraw" then
		local amount
		if msg.amount == "all" then
			amount = op == "deposit" and player:getBankBalance() or M.wallet(player:getAccountId())
			if amount <= 0 then
				return false, op == "deposit" and "Seu banco está vazio." or "Sua carteira está vazia."
			end
		else
			amount = money(msg.amount)
		end
		if not amount then
			return false, "Valor inválido. Exemplo: 150k"
		end
		if op == "deposit" then
			return marketResult(M.deposit(player, amount), M.fmt(amount) .. " gp depositados na carteira.")
		end
		return marketResult(M.withdraw(player, amount), M.fmt(amount) .. " gp sacados para o banco.")
	elseif op == "sell_item" or op == "sell_character" then
		local m = modeById(msg.mode)
		if not m then
			return false, "Escolha o tipo de anúncio."
		end
		local brl = m.currency == "brl"
		local price
		if brl then
			price = type(msg.price) == "string" and #msg.price <= 20 and M.parseBrl(msg.price) or nil
			if price and price > 10000000 then
				price = nil
			end
		else
			price = money(msg.price)
		end
		if not price then
			return false, brl and "Preço inválido. Exemplo: 25,00" or "Preço inválido. Exemplo: 150k"
		end
		local priceText = brl and string.format("R$ %s,%02d", M.fmt(math.floor(price / 100)), price % 100) or (M.fmt(price) .. " gp")
		local tail = m.mode == "auction" and " (lance inicial)" or (brl and "; o comprador paga por PIX no site" or "")
		local seconds = m.days * 86400
		if op == "sell_item" then
			local id, tier, count = int(msg.id, 1, 2 ^ 31), int(msg.tier, 0, 10), int(msg.count, 1, M.MAX_STACK)
			if not id or not tier or not count then
				return false, "Item inválido."
			end
			local found
			for _, g in ipairs(M.sellableItems(player)) do
				if g.id == id and g.tier == tier then
					found = g
				end
			end
			if not found or count > found.count or (count > 1 and not ItemType(id):isStackable()) then
				return false, "Esse item não está mais na mochila nessa quantidade."
			end
			local r, lid = M.listItem(player, id, tier, count, m.mode, price, seconds, m.currency)
			return marketResult(r, string.format("Anúncio #%d criado: %dx %s por %s%s.", lid or 0, count, found.name, priceText, tail))
		end
		local pid = int(msg.id, 1, 2 ^ 31)
		local char
		for _, c in ipairs(otherCharacters(player)) do
			if c.id == pid then
				char = c
			end
		end
		if not char then
			return false, "Escolha outro personagem desta conta."
		end
		local r, lid = M.listCharacter(player, char.id, m.mode, price, seconds, m.currency)
		return marketResult(r, string.format("Anúncio #%d criado: %s por %s%s.", lid or 0, char.name, priceText, tail))
	end
	return false, "Ação desconhecida."
end

P.Actions = A

-- Mensagens do cliente -------------------------------------------------------------------------

local function allowed(player)
	local id = player:getId()
	local second = os.time()
	local r = P.rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		P.rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= P.Config.maxMessagesPerSecond
end

function P.handle(player, buffer)
	if not P.Config.enabled or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return P.send(player, { t = "error", text = "Mensagem inválida." })
	end
	local id = player:getId()
	if msg.a == "hello" then
		P.clients[id] = true
		return P.send(player, { t = "hello", v = 1, badges = P.badges(player) })
	elseif msg.a == "bye" then
		P.clients[id] = nil
		return
	end
	P.clients[id] = true
	local screen = type(msg.s) == "string" and msg.s or ""
	if msg.a == "badges" then
		return P.send(player, { t = "badges", badges = P.badges(player) })
	elseif msg.a == "open" then
		-- tutorial "Abrir o painel": vale qualquer tela do menu (no PC o menu no alto abre
		-- direto Missões, Tasks, Eventos... sem passar pela tela inicial)
		local Tu = Gerivia.Tutorial
		if Tu and Tu.mark and S[screen] then
			pcall(Tu.mark, player, "menu")
		end
		return P.sendScreen(player, screen, msg)
	elseif msg.a == "do" then
		local fn = A[screen]
		if not fn or type(msg.op) ~= "string" then
			return P.send(player, { t = "result", s = screen, ok = false, text = "Ação desconhecida." })
		end
		if SCREEN_GUARD[screen] and not SCREEN_GUARD[screen]() then
			return P.send(player, { t = "result", s = screen, ok = false, text = "Este sistema está desligado no servidor." })
		end
		local ok, okFlag, text, leaving = pcall(fn, player, msg)
		if not ok then
			logger.error("[GeriviaPanel] ação {}/{} de {}: {}", screen, msg.op, player:getName(), tostring(okFlag))
			okFlag, text = false, "Não deu certo agora. Tente de novo."
		end
		P.send(player, { t = "result", s = screen, op = msg.op, ok = okFlag and true or false, text = text or "" })
		if leaving then
			return -- personagem saindo (hunt idle): sem tela nova
		end
		-- a tela volta atualizada (o mercado volta para a mesma vista)
		if screen == "market" then
			local back = { view = type(msg.back) == "string" and msg.back or "home", id = msg.id, q = msg.q }
			return P.sendScreen(player, "market", back)
		elseif S[screen] then
			return P.sendScreen(player, screen, msg)
		end
		return
	end
	return P.send(player, { t = "error", text = "Ação desconhecida." })
end

-- Selos dos botões (prêmios para resgatar, boosts guardados). total não conta os boosts.
function P.badges(player)
	local out = { total = 0 }
	pcall(function()
		local d = S.home(player, { quiet = true })
		for _, s in ipairs(d.systems) do
			if (s.badge or 0) > 0 then
				out[s.id] = s.badge
				if s.id ~= "boosts" then
					out.total = out.total + s.badge
				end
			end
		end
		-- respostas novas nos chamados (selo na engrenagem > Abrir chamado; não entra no total)
		local Sup = Gerivia.Support
		if Sup and Sup.Config.enabled and Sup.unreadCount then
			local n = Sup.unreadCount(player:getAccountId())
			if n > 0 then
				out.support = n
			end
		end
	end)
	return out
end

-- Abrir uma tela a partir do servidor (comandos antigos, avisos).
function P.open(player, name, extra)
	local msg = extra or {}
	P.send(player, { t = "open", s = name })
	return P.sendScreen(player, name, msg)
end

-- Comandos e menus antigos -------------------------------------------------------------------
-- Com o painel no cliente, !menu, !bot, !idle, !missoes... abrem a tela nova. GM sem painel
-- continua com as janelas antigas (depuração); jogador sem painel recebe o aviso.

local REDIRECT = {
	main = "home",
	bot = "bot",
	idle = "idle",
	market = "market",
	missions = "missions",
	tasks = "tasks",
	boosts = "boosts",
	events = "events",
	achievements = "achievements",
	ranking = "ranking",
	guildRanking = "tournament",
}

P.NO_PANEL_TEXT = "Tudo do Gerivia agora fica no painel do jogo: no computador, botão Gerivia em cima do mapa; no celular, aba Mais. Entre pelo site em gerivia.com/play."

local function redirect(original, screen)
	return function(player, ...)
		if not player then
			return
		end
		if P.hasClient(player) then
			return P.open(player, screen)
		end
		if isGm(player) then
			return original(player, ...)
		end
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, P.NO_PANEL_TEXT)
	end
end

function P.installRedirects()
	local Menu = Gerivia.Menu
	if not Menu or Menu._panelRedirects then
		return
	end
	Menu._panelRedirects = true
	for name, screen in pairs(REDIRECT) do
		if type(Menu[name]) == "function" then
			Menu[name] = redirect(Menu[name], screen)
		end
	end
	local Tu = Gerivia.Tutorial
	if Tu and type(Tu.show) == "function" then
		Tu.show = redirect(Tu.show, "tutorial")
	end
	-- convite da hunt em grupo: no painel, com botões; sem painel, a janela de sempre
	if type(Menu.groupInvite) == "function" then
		local original = Menu.groupInvite
		Menu.groupInvite = function(player, leaderName, leaderGuid, area, hours)
			if not P.hasClient(player) then
				return original(player, leaderName, leaderGuid, area, hours)
			end
			local c = Gerivia.Config.idle
			P.send(player, {
				t = "invite",
				leader = leaderGuid,
				leaderName = leaderName,
				area = area.name,
				hours = hours,
				supplies = area.suppliesPerHour * hours,
				seconds = c.group.inviteSeconds,
			})
		end
	end
end

-- Eventos --------------------------------------------------------------------------------------

local opcodeEvent = CreatureEvent("GeriviaPanel")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == P.Config.opcode then
		P.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaPanelLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaPanel")
	-- avisa o cliente que o servidor tem o painel; ele responde com "hello"
	P.send(player, { t = "hello", v = 1 })
	return true
end
login:register()

local logout = CreatureEvent("GeriviaPanelLogout")
function logout.onLogout(player)
	P.clients[player:getId()] = nil
	P.rate[player:getId()] = nil
	return true
end
logout:register()

-- depois que todos os scripts carregaram (a ordem do diretório muda entre máquinas)
local startup = GlobalEvent("GeriviaPanelSetup")
function startup.onStartup()
	P.installRedirects()
	return true
end
startup:register()
