-- Teste do painel do cliente (panel_hud.lua, opcode 203) com uma imitação mínima do Canary.
-- Uso: luajit gerivia/tests/panel_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now = 1800000000
os.time = function()
	return now
end
logger = { info = function() end, error = function(...) print("logger.error", ...) end }
MESSAGE_EVENT_ADVANCE = 1
TILESTATE_PROTECTIONZONE = 1
ACCOUNT_TYPE_GAMEMASTER = 4

local handlers = {}
local function reg(kind)
	return function(n)
		local e = { n = n }
		function e:register()
			handlers[self.n] = self
		end
		function e:interval() end
		return e
	end
end
CreatureEvent = reg("ev")
GlobalEvent = reg("global")

function ItemType(id)
	return { isStackable = function()
		return id == 3031 -- gold coin: empilha
	end }
end

function MonsterType(name)
	return { getOutfit = function()
		return { lookType = name == "wolf" and 27 or 34 }
	end }
end

dofile(root .. "/lib/gerivia_json.lua")

-- sistemas imitados --------------------------------------------------------------------
local calls = {}
local function record(name)
	return function(...)
		calls[#calls + 1] = { name = name, args = { ... } }
		return true, name .. " ok"
	end
end

Gerivia.Menu = {
	fmt = function(n)
		return tostring(n)
	end,
}
local menuCalls = {}
for _, n in ipairs({ "main", "bot", "idle", "market", "missions", "tasks", "boosts", "events", "achievements", "ranking", "guildRanking" }) do
	Gerivia.Menu[n] = function(p)
		menuCalls[#menuCalls + 1] = n
	end
end
Gerivia.Menu.groupInvite = function()
	menuCalls[#menuCalls + 1] = "groupInvite"
end

Gerivia.Config = { idle = { enabled = true, minLevel = 8, maxSessionHours = 8, vipMaxSessionHours = 12, group = { enabled = true, maxMembers = 5, minMembers = 2, sameGuildXp = 10, inviteSeconds = 30 } } }
Gerivia.IdleAreas = { { id = "bosque", name = "Bosque", minLevel = 8, recLevel = 10, creatures = { "wolf" }, loot = { { name = "wolf paw", value = 70 } }, suppliesPerHour = 100 }, { id = "dragoes", name = "Dragões", minLevel = 100, recLevel = 120, creatures = { "dragon" }, loot = {}, suppliesPerHour = 900 } }
function Gerivia.getIdleArea(id)
	for _, a in ipairs(Gerivia.IdleAreas) do
		if a.id == id then
			return a
		end
	end
end
Gerivia.IdleCalc = { estimate = function()
	return { xp = 1000, gold = 200, itemsValue = 300, efficiency = 0.9, risky = false }
end }
local idleChecks = {}
Gerivia.Idle = {
	snapshot = function()
		return {}
	end,
	xpRate = function()
		return 1
	end,
	check = function(p, area, hours)
		idleChecks[#idleChecks + 1] = { area, hours }
		return { id = area }, hours, 100
	end,
	start = record("idle.start"),
}
Gerivia.GroupHunt = {
	partyMembers = function()
		return {}
	end,
	bonus = function()
		return 10, 5
	end,
	invite = record("group.invite"),
	answer = record("group.answer"),
}
Gerivia.Missions = {
	Config = { enabled = true },
	refresh = function()
		return {
			daily = { endsAt = now + 3600, list = { { def = { id = "presenca", name = "Presença", description = "Entre no jogo" }, cur = 1, goal = 1, done = true, claimedAt = 0, rewardGold = 100, rewardXp = 50 } } },
			weekly = { endsAt = now + 86400, list = {} },
		}
	end,
	claim = record("missions.claim"),
	period = function()
		return 10, now, now + 86400
	end,
}
Gerivia.Tasks = {
	Config = { enabled = true },
	refresh = function()
		return { dayEnd = now + 7200, rerollsLeft = 1, streak = 2, chestOpenedToday = false, tasks = { { slot = 1, tierName = "Fácil", creature = "wolf", progress = 5, goal = 20, onlineKills = 5, idleKills = 0, areaName = "Bosque", rewardGold = 300, rewardXp = 0, done = false, claimedAt = 0 } } }
	end,
	description = function()
		return "Derrote 20 wolf"
	end,
	streakReward = function()
		return { gold = 1000 }
	end,
	claim = record("tasks.claim"),
	reroll = record("tasks.reroll"),
}
local products = { xp50 = { id = "xp50", name = "XP +50% (1 h)", kind = "xp" } }
Gerivia.Boosts = {
	Config = { enabled = true },
	product = function(id)
		return products[id]
	end,
	inventory = function()
		return { { product = products.xp50, count = 2 } }
	end,
	describe = function(p)
		return p.name
	end,
	cannotUse = function()
		return nil
	end,
	activeState = function()
		return { xp = { untilTs = now + 600, pct = 50 }, loot = { untilTs = 0, pct = 0 } }
	end,
	idlePending = function()
		return 0
	end,
	botExtraSeconds = function()
		return 0
	end,
	statusLines = function()
		return { "XP +50%: 10 min restantes" }
	end,
	use = record("boosts.use"),
}
local tutorialMarks = {}
Gerivia.Tutorial = {
	Config = { enabled = true, killsGoal = 10, finalGold = 1000 },
	Steps = { { id = "menu", name = "Abrir o painel", text = "abra", gold = 300 } },
	state = function()
		return "active"
	end,
	isActive = function()
		return true
	end,
	doneMap = function()
		return {}
	end,
	progressText = function()
		return "0 de 1"
	end,
	current = function()
		return Gerivia.Tutorial.Steps[1], 0
	end,
	text = function(s)
		return s.text
	end,
	mark = function(p, id)
		tutorialMarks[#tutorialMarks + 1] = id
	end,
	show = function()
		menuCalls[#menuCalls + 1] = "tutorial.show"
	end,
	restart = record("tutorial.restart"),
	skip = record("tutorial.skip"),
}

local listings = {
	[7] = { id = 7, kind = "item", title = "magic plate armor", item_count = 1, mode = "fixed", price = 500000, bid = 0, bids = 0, currency = "gold", ends_at = now + 999, status = "active" },
	[8] = { id = 8, kind = "item", title = "demon helmet", item_count = 1, mode = "auction", price = 100000, bid = 0, bids = 0, currency = "gold", ends_at = now + 999, status = "active" },
}
local marketCalls = {}
local function mrec(name, ret)
	return function(...)
		marketCalls[#marketCalls + 1] = { name = name, args = { ... } }
		return ret or "ok", 99
	end
end
-- o parser de valores é o de verdade; o resto do mercado é imitado
dofile(root .. "/lib/gerivia_market.lua")
local parse = Gerivia.Market.parseAmount
do
	local fake = { parseAmount = parse, MAX_STACK = 100 }
	fake.config = function()
		return { fee_gold_bp = 500 }
	end
	fake.wallet = function()
		return 250000
	end
	fake.errorText = function(code)
		return "erro " .. tostring(code)
	end
	fake.fmt = function(n)
		return tostring(n)
	end
	fake.getListing = function(id)
		return listings[id]
	end
	fake.minBid = function()
		return 110000
	end
	fake.activeListings = function()
		return { listings[7], listings[8] }
	end
	fake.myListings = function()
		return {}
	end
	fake.sellableItems = function()
		return { { id = 3031, tier = 0, count = 50, name = "gold coin" }, { id = 3366, tier = 0, count = 1, name = "magic plate armor" } }
	end
	for _, n in ipairs({ "buy", "bid", "cancel", "deposit", "withdraw", "listItem", "listCharacter" }) do
		fake[n] = mrec(n)
	end
	fake.deliverTo = function() end
	fake.tick = function() end
	Gerivia.Market = fake
end

db = { storeQuery = function()
	return false
end }

-- jogador imitado ------------------------------------------------------------------------
local function newPlayer(id, accountType)
	local p = { id = id, sent = {}, texts = {} }
	function p:getId()
		return self.id
	end
	function p:getGuid()
		return self.id + 1000
	end
	function p:getName()
		return "Jogador" .. self.id
	end
	function p:getLevel()
		return 50
	end
	function p:isVip()
		return true
	end
	function p:getPremiumDays()
		return 10
	end
	function p:getBankBalance()
		return 77777
	end
	function p:getMoney()
		return 10
	end
	function p:getStamina()
		return 2520
	end
	function p:getAccountId()
		return 1
	end
	function p:getAccountType()
		return accountType or 1
	end
	function p:getGroup()
		return { getId = function()
			return 1
		end }
	end
	function p:getParty()
		return nil
	end
	function p:getTile()
		return { hasFlag = function()
			return true
		end }
	end
	function p:isPzLocked()
		return false
	end
	function p:registerEvent() end
	function p:sendExtendedOpcode(op, buf)
		self.sent[#self.sent + 1] = { op = op, msg = Gerivia.fromJson(buf) }
		return true
	end
	function p:sendTextMessage(_, text)
		self.texts[#self.texts + 1] = text
	end
	return p
end

dofile(root .. "/gerivia/panel_hud.lua")
local P = Gerivia.Panel

local passed, failed = 0, 0
local function check(name, cond)
	if cond then
		passed = passed + 1
		print("ok    " .. name)
	else
		failed = failed + 1
		print("FALHOU: " .. name)
	end
end

local function say(p, t)
	p.sent = {}
	now = now + 1 -- outro segundo: o limite de mensagens não atrapalha
	handlers.GeriviaPanel.onExtendedOpcode(p, 203, Gerivia.toJson(t))
	return p.sent
end
local function lastOf(sent, t)
	for i = #sent, 1, -1 do
		if sent[i].msg and sent[i].msg.t == t then
			return sent[i].msg
		end
	end
end

local p = newPlayer(1)
handlers.GeriviaPanelLogin.onLogin(p)
check("login avisa o cliente (hello)", p.sent[1] and p.sent[1].op == 203 and p.sent[1].msg.t == "hello")
check("sem hello o jogador não tem painel", not P.hasClient(p))

local sent = say(p, { a = "hello" })
local hello = lastOf(sent, "hello")
check("hello registra o painel", P.hasClient(p))
check("hello traz os selos (missão + task para resgatar + tutorial)", hello and hello.badges and hello.badges.total == 2 and hello.badges.missions == 1 and hello.badges.boosts == 2)
check("selos não marcam o passo 'menu' do tutorial", #tutorialMarks == 0)

sent = say(p, { a = "open", s = "missions" })
check("abrir qualquer tela do painel cumpre o passo 'menu'", tutorialMarks[1] == "menu")
tutorialMarks[1] = nil
sent = say(p, { a = "open", s = "nao_existe" })
check("tela desconhecida não cumpre o passo", #tutorialMarks == 0)

sent = say(p, { a = "open", s = "home" })
local home = lastOf(sent, "screen")
check("tela inicial", home and home.s == "home" and home.d.vip == true and #home.d.systems >= 7)
check("abrir a tela inicial cumpre o passo 'menu'", tutorialMarks[1] == "menu")
local missionsEntry
for _, s in ipairs(home.d.systems) do
	if s.id == "missions" then
		missionsEntry = s
	end
end
check("selo de missões com 1 prêmio", missionsEntry and missionsEntry.badge == 1)
check("tutorial ativo vem primeiro", home.d.systems[1].id == "tutorial")

sent = say(p, { a = "open", s = "missions" })
local ms = lastOf(sent, "screen")
check("missões com diárias e semanais e tempo restante", ms and #ms.d.scopes == 2 and ms.d.scopes[1].left > 0 and ms.d.scopes[1].list[1].done == true)

calls = {}
sent = say(p, { a = "do", s = "missions", op = "claim", scope = "mensal", id = "presenca" })
check("resgate com escopo inválido é recusado", lastOf(sent, "result").ok == false and #calls == 0)
sent = say(p, { a = "do", s = "missions", op = "claim", scope = "daily", id = "presenca" })
check("resgate válido chama Missions.claim", calls[1] and calls[1].name == "missions.claim" and calls[1].args[2] == "daily" and calls[1].args[3] == "presenca")
check("depois da ação vem o resultado e a tela de novo", lastOf(sent, "result").ok == true and lastOf(sent, "screen").s == "missions")

calls = {}
say(p, { a = "do", s = "tasks", op = "claim", slot = 1.5 })
say(p, { a = "do", s = "tasks", op = "claim", slot = 0 })
check("task com slot inválido não chama nada", #calls == 0)
say(p, { a = "do", s = "tasks", op = "reroll", slot = 1 })
check("trocar task", calls[1] and calls[1].name == "tasks.reroll" and calls[1].args[2] == 1)

calls = {}
sent = say(p, { a = "do", s = "boosts", op = "use", id = "naoexiste" })
check("boost desconhecido recusado", lastOf(sent, "result").ok == false and #calls == 0)
say(p, { a = "do", s = "boosts", op = "use", id = "xp50" })
check("usar boost", calls[1] and calls[1].name == "boosts.use" and calls[1].args[2] == "xp50")
sent = say(p, { a = "open", s = "boosts" })
local bs = lastOf(sent, "screen")
check("tela de boosts mostra o ativo com tempo restante", bs.d.active[1] and bs.d.active[1].left > 0 and bs.d.inventory[1].count == 2)

-- hunt idle
calls, idleChecks = {}, {}
sent = say(p, { a = "do", s = "idle", op = "start", area = "bosque", hours = 13 })
check("idle: horas acima do máximo VIP recusadas", lastOf(sent, "result").ok == false and #calls == 0)
sent = say(p, { a = "do", s = "idle", op = "start", area = "naoexiste", hours = 2 })
check("idle: área desconhecida recusada", lastOf(sent, "result").ok == false and #calls == 0)
sent = say(p, { a = "do", s = "idle", op = "start", area = "bosque", hours = 2 })
check("idle: início chama Idle.start e não manda tela nova (personagem sai)", calls[1] and calls[1].name == "idle.start" and calls[1].args[3] == 2 and not lastOf(sent, "screen"))
sent = say(p, { a = "open", s = "idle" })
local idle = lastOf(sent, "screen")
check("idle: área sem nível vem trancada", idle.d.areas[2].locked == true and idle.d.areas[1].xpPerHour == 1000 and idle.d.maxHours == 12)
local a1, a2 = idle.d.areas[1], idle.d.areas[2]
check("idle: cartão com a aparência das criaturas (também trancada)", a1.monsters[1].name == "wolf" and a1.monsters[1].look.t == 27 and a2.monsters[1].look.t == 34)
check("idle: cartão com id do loot de destaque e dificuldade", #a1.lootIds == 1 and a1.loot[1] == "wolf paw" and (a1.difficulty == "easy" or a1.difficulty == "medium" or a1.difficulty == "hard") and a2.difficulty == nil)
check("idle: nível do personagem para o filtro e sem detalhe sem pedir", idle.d.level == p:getLevel() and idle.d.detail == nil)
idle = lastOf(say(p, { a = "open", s = "idle", id = "bosque" }), "screen")
check("idle: detalhe do loot só da hunt pedida", idle.d.detail and idle.d.detail.id == "bosque" and idle.d.detail.loot[1].name == "wolf paw")
idle = lastOf(say(p, { a = "open", s = "idle", id = { "x" } }), "screen")
check("idle: id inválido não traz detalhe", idle.d.detail == nil and #idle.d.areas == 2)

-- 13/12: VIP escolhe no loot da hunt idle o que vende e o que vai para o DP (mesma escolha do bot)
do
	local oldBot, oldBC, oldIdle = Gerivia.Bot, Gerivia.BotConfig, { sellChoice = Gerivia.Idle.sellChoice, canSell = Gerivia.Idle.canSell }
	local st = { sellMode = "list", sellList = "" }
	local function split(x) local t = {} for n in tostring(x):gmatch("[^;]+") do t[#t + 1] = n end return t end
	Gerivia.BotConfig = { vip = { autoSell = true, maxSellList = 200 } }
	Gerivia.Bot = {
		getSettings = function() return st end,
		set = function(_, k, v) st[k] = v end,
		split = split,
		sellMode = function(x) return x.sellMode == "all" and "all" or "list" end,
		sellPriceByName = function(n) return n == "wolf paw" and 70 or nil end,
		sellKeeps = function() return {} end,
	}
	local vipNow = true
	Gerivia.Idle.canSell = function() return vipNow end
	Gerivia.Idle.sellChoice = function(_, area)
		local out, want = {}, {}
		for _, n in ipairs(split(st.sellList)) do want[n] = true end
		for _, l in ipairs(area.loot) do if want[l.name] then out[l.name] = 70 end end
		return out
	end
	local function loot(name, sell)
		local sent = say(p, { a = "do", s = "idle", op = "loot", area = "bosque", id = "bosque", name = name, sell = sell })
		return lastOf(sent, "result"), lastOf(sent, "screen")
	end
	local r, scr = loot("wolf paw", true)
	check("idle loot: VIP marca para vender (vai para a lista do bot)", r.ok and st.sellList == "wolf paw")
	check("idle loot: a tela volta com o item marcado", scr and scr.d.detail and scr.d.detail.loot[1].sell == true and scr.d.detail.loot[1].price == 70 and scr.d.detail.canSell)
	r = loot("wolf paw", false)
	check("idle loot: VIP manda para o DP (sai da lista)", r.ok and st.sellList == "")
	st.sellMode, st.sellExcept = "all", ""
	r = loot("wolf paw", false)
	check("idle loot: modo vender tudo, DP vira exceção", r.ok and st.sellExcept == "wolf paw")
	r = loot("wolf paw", true)
	check("idle loot: modo vender tudo, vender tira da exceção", r.ok and st.sellExcept == "")
	r = loot("dragon scale", true)
	check("idle loot: item fora da hunt recusado", r.ok == false)
	vipNow = false
	r = loot("wolf paw", true)
	check("idle loot: grátis não escolhe venda", r.ok == false)
	Gerivia.Bot, Gerivia.BotConfig = oldBot, oldBC
	Gerivia.Idle.sellChoice, Gerivia.Idle.canSell = oldIdle.sellChoice, oldIdle.canSell
end

-- mercado
local function market(t)
	marketCalls = {}
	t.a, t.s = "do", "market"
	return lastOf(say(p, t), "result")
end
for _, bad in ipairs({ "abc", -5, 0, 1.5, "1e999", "inf", "nan", 1e20, "99999999999k", "" }) do
	local r = market({ op = "sell_item", id = 3031, tier = 0, count = 10, mode = "fixed7", price = bad })
	check("mercado: preço inválido recusado (" .. tostring(bad) .. ")", r.ok == false and #marketCalls == 0)
end
local r = market({ op = "sell_item", id = 3031, tier = 0, count = 10, mode = "fixed99", price = "15k" })
check("mercado: tipo de anúncio inválido", r.ok == false and #marketCalls == 0)
r = market({ op = "sell_item", id = 3031, tier = 0, count = 51, mode = "fixed7", price = "15k" })
check("mercado: mais do que tem na mochila", r.ok == false and #marketCalls == 0)
r = market({ op = "sell_item", id = 3366, tier = 0, count = 2, mode = "fixed7", price = "15k" })
check("mercado: item que não empilha só 1 por anúncio", r.ok == false and #marketCalls == 0)
r = market({ op = "sell_item", id = 9999, tier = 0, count = 1, mode = "fixed7", price = "15k" })
check("mercado: item fora da mochila", r.ok == false and #marketCalls == 0)
r = market({ op = "sell_item", id = 3031, tier = 0, count = 10, mode = "auction3", price = "1,5k" })
local li = marketCalls[1]
check("mercado: anúncio válido", r.ok == true and li and li.name == "listItem" and li.args[2] == 3031 and li.args[4] == 10 and li.args[5] == "auction" and li.args[6] == 1500 and li.args[7] == 3 * 86400)
r = market({ op = "sell_character", id = 5, mode = "fixed7", price = "1kk" })
check("mercado: personagem que não é da conta recusado", r.ok == false and #marketCalls == 0)
r = market({ op = "buy", id = 7, price = 400000 })
check("mercado: preço diferente do anúncio não compra", r.ok == false and #marketCalls == 0)
r = market({ op = "buy", id = 8, price = 100000 })
check("mercado: leilão não se compra por preço fixo", r.ok == false and #marketCalls == 0)
r = market({ op = "buy", id = 7, price = 500000 })
check("mercado: compra válida", r.ok == true and marketCalls[1].name == "buy" and marketCalls[1].args[2] == 7)
r = market({ op = "bid", id = 8, amount = "120k" })
check("mercado: lance", r.ok == true and marketCalls[1].name == "bid" and marketCalls[1].args[3] == 120000)
r = market({ op = "deposit", amount = "all" })
check("mercado: depositar todo o banco", r.ok == true and marketCalls[1].name == "deposit" and marketCalls[1].args[2] == 77777)
r = market({ op = "withdraw", amount = -1 })
check("mercado: saque negativo recusado", r.ok == false and #marketCalls == 0)
sent = say(p, { a = "do", s = "market", op = "bid", id = 8, amount = "120k", back = "listing" })
local mv = lastOf(sent, "screen")
check("mercado: volta para o mesmo anúncio com lance mínimo", mv.d.view == "listing" and mv.d.listing.id == 8 and mv.d.listing.minBid == 110000)
sent = say(p, { a = "open", s = "market", view = "sell" })
mv = lastOf(sent, "screen")
check("mercado: itens da mochila para vender", #mv.d.items == 2 and mv.d.items[1].stackable == true and #mv.d.modes == 5)

sent = say(p, { a = "badges" })
check("pedido de selos", lastOf(sent, "badges") and lastOf(sent, "badges").badges.tasks == nil and lastOf(sent, "badges").badges.tutorial == 1)

-- tutorial
calls = {}
say(p, { a = "do", s = "tutorial", op = "skip" })
check("tutorial: pular", calls[1] and calls[1].name == "tutorial.skip")

-- mensagens ruins e limite por segundo
sent = say(p, { a = "open", s = "naoexiste" })
check("tela desconhecida vira erro", lastOf(sent, "error") ~= nil)
p.sent = {}
handlers.GeriviaPanel.onExtendedOpcode(p, 203, "{isso não é json")
check("JSON inválido vira erro", p.sent[1] and p.sent[1].msg.t == "error")
p.sent = {}
now = now + 1
for _ = 1, 12 do
	handlers.GeriviaPanel.onExtendedOpcode(p, 203, '{"a":"open","s":"events"}')
end
check("limite de 8 mensagens por segundo", #p.sent == 8)
p.sent = {}
handlers.GeriviaPanel.onExtendedOpcode(p, 201, '{"a":"open","s":"events"}')
check("outro opcode é ignorado", #p.sent == 0)

-- comandos antigos -------------------------------------------------------------------------
handlers.GeriviaPanelSetup.onStartup()
menuCalls = {}
p.sent = {}
Gerivia.Menu.main(p)
check("!menu com painel abre a tela inicial", lastOf(p.sent, "open") and lastOf(p.sent, "open").s == "home" and #menuCalls == 0)
p.sent = {}
Gerivia.Menu.bot(p)
check("!bot com painel abre o painel do bot", lastOf(p.sent, "open").s == "bot")
Gerivia.Tutorial.show(p)
check("!tutorial com painel abre a tela do tutorial", lastOf(p.sent, "open").s == "tutorial" and #menuCalls == 0)

local semPainel = newPlayer(2)
Gerivia.Menu.main(semPainel)
check("jogador sem painel recebe o aviso, sem janela antiga", #menuCalls == 0 and semPainel.texts[1] and semPainel.texts[1]:find("painel") ~= nil)
local gm = newPlayer(3, 5)
Gerivia.Menu.main(gm)
Gerivia.Menu.bot(gm)
check("GM sem painel continua com as janelas antigas", menuCalls[1] == "main" and menuCalls[2] == "bot")

p.sent = {}
Gerivia.Menu.groupInvite(p, "Lider", 1234, Gerivia.IdleAreas[1], 3)
local inv = lastOf(p.sent, "invite")
check("convite de hunt em grupo vai para o painel", inv and inv.leader == 1234 and inv.supplies == 300 and inv.seconds == 30)
Gerivia.Menu.groupInvite(semPainel, "Lider", 1234, Gerivia.IdleAreas[1], 3)
check("sem painel o convite usa a janela antiga", menuCalls[#menuCalls] == "groupInvite")
calls = {}
sent = say(p, { a = "do", s = "invite", op = "accept", leader = 1234 })
check("aceitar convite chama GroupHunt.answer", calls[1] and calls[1].name == "group.answer" and calls[1].args[2] == 1234 and calls[1].args[3] == true)
handlers.GeriviaPanelSetup.onStartup()
p.sent = {}
Gerivia.Menu.main(p)
check("instalar duas vezes não embrulha de novo", #p.sent == 2)

handlers.GeriviaPanelLogout.onLogout(p)
check("logout esquece o painel", not P.hasClient(p))

-- suporte: a tela e as ações chamam Gerivia.Support (o SQL é testado em support_db.lua)
local supCalls = {}
Gerivia.Support = {
	Config = { enabled = true, maxOpen = 5, maxBody = 2000 },
	CATEGORIES = { { id = "bug", label = "Bug" } },
	STATUS = { open = "Esperando a equipe", answered = "Respondido" },
	openCount = function() return 1 end,
	list = function() return { { id = 55, subject = "Porta", statusText = "Respondido", unread = true } }, {} end,
	get = function(acc, id) supCalls[#supCalls + 1] = "get " .. id; return id == 55 and { id = 55, status = "answered", unread = true, messages = {} } or nil end,
	markRead = function(acc, id) supCalls[#supCalls + 1] = "read " .. id end,
	create = function(pl, cat, subject, body, client) supCalls[#supCalls + 1] = "create " .. cat .. "/" .. client; return true, "Chamado enviado." end,
	reply = function(pl, id, body) supCalls[#supCalls + 1] = "reply " .. id; return true, "Mensagem enviada." end,
	unreadCount = function() return 2 end,
}
p = newPlayer(4)
say(p, { a = "hello" })
sent = say(p, { a = "open", s = "support" })
local sup = lastOf(sent, "screen")
check("tela de chamados lista os da conta", sup and sup.s == "support" and sup.d.view == "home" and sup.d.tickets[1].id == 55 and sup.d.canOpen == true)
sent = say(p, { a = "open", s = "support", view = "ticket", id = 55 })
sup = lastOf(sent, "screen")
check("abrir a conversa marca como lida", sup.d.view == "ticket" and sup.d.ticket.statusText == "Respondido" and supCalls[#supCalls] == "read 55")
sent = say(p, { a = "open", s = "support", view = "ticket", id = "1e99" })
check("id inválido volta para a lista", lastOf(sent, "screen").d.view == "home")
sent = say(p, { a = "do", s = "support", op = "create", view = "new", category = "bug", subject = "Porta", body = "Não abre a porta.", client = "web" })
check("abrir chamado responde e volta para a lista", lastOf(sent, "result").ok and lastOf(sent, "screen").d.view == "home" and supCalls[#supCalls] == "create bug/web")
sent = say(p, { a = "do", s = "support", op = "reply", id = 55, body = "Obrigado!" })
check("responder volta para a conversa", lastOf(sent, "result").text == "Mensagem enviada." and lastOf(sent, "screen").d.view == "ticket")
sent = say(p, { a = "do", s = "support", op = "reply", id = "x", body = "Obrigado!" })
check("responder sem id é recusado", lastOf(sent, "result").ok == false)
sent = say(p, { a = "badges" })
check("selo de respostas novas nos chamados", lastOf(sent, "badges").badges.support == 2)
Gerivia.Support.Config.enabled = false
sent = say(p, { a = "open", s = "support" })
check("suporte desligado avisa", lastOf(sent, "screen").d.unavailable ~= nil)
Gerivia.Support.Config.enabled = true

print(string.format("%d/%d verificações do painel passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
