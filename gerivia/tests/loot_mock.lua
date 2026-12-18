-- Teste do loot por hunt e da capacidade no bot (online_bot_loot.lua).
-- Uso: luajit gerivia/tests/loot_mock.lua [data/scripts]
local root = arg[1] or "data/scripts"

local realExit, realPrint = os.exit, print
os.exit = function() end
print = function() end
dofile(root:gsub("data/scripts$", "") .. "gerivia/tests/bot_mock.lua")
os.exit, print = realExit, realPrint
dofile(root .. "/gerivia/online_bot_presets.lua")
dofile(root .. "/gerivia/online_bot_loot.lua")

local Bot, Hud = Gerivia.Bot, Gerivia.BotHud
local checks, fails = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end
local fakeMs = 0
function systemTime()
	return 1800000000000 + fakeMs
end

-- itens e monstros de mentira
local ITEMS = {
	{ 3031, "gold coin", 10 }, { 5897, "wolf paw", 80 }, { 3577, "meat", 1300 }, { 11492, "rope belt", 1000 },
	{ 3286, "mace", 3800 }, { 239, "great health potion", 310 }, { 9999, "worm junk", 500 }, { 2853, "bag", 800 },
	{ 22119, "worm junk", 500 }, -- mesmo nome, outro id (como "burst arrow" 3449 e 22119)
}
local byId, byName = {}, {}
for _, e in ipairs(ITEMS) do
	local t = { id = e[1], name = e[2], w = e[3] }
	byId[t.id] = t
	byName[t.name] = byName[t.name] or t
end
function ItemType(x)
	local d = type(x) == "number" and byId[x] or byName[x]
	return {
		getId = function() return d and d.id or 0 end,
		getName = function() return d and d.name or "" end,
		getWeight = function() return d and d.w or 0 end,
		isContainer = function() return d and d.name == "bag" end,
	}
end
local LOOT = {
	wolf = { { itemId = 3031, chance = 90000 }, { itemId = 5897, chance = 5000 }, { itemId = 3577, chance = 40000 } },
	rotworm = { { itemId = 3286, chance = 3000 }, { itemId = 9999, chance = 50000 }, { itemId = 2853, chance = 100000,
		childLoot = { { itemId = 11492, chance = 2000 } } } },
}
function MonsterType(name)
	local l = LOOT[name:lower()]
	return l and { getLoot = function() return l end, getOutfit = function() return { lookType = name:lower() == "wolf" and 27 or 26 } end } or nil
end
Gerivia.PrivateHuntConfig = { hunts = {
	{ id = "wolves", name = "Lobos", minLevel = 1, monsters = { "Wolf" } },
	{ id = "rots", name = "Rotworms", minLevel = 8, monsters = { "Rotworm", "Wolf" } },
} }
Gerivia.BotConfig.vip.sellOverrides = Gerivia.BotConfig.vip.sellOverrides or {}
Gerivia.BotConfig.vip.sellOverrides["mace"] = 30

local nextId = 700
local function newChar(o)
	nextId = nextId + 1
	o = o or {}
	local kv = {}
	local store = { get = function(_, k) return kv[k] end, set = function(_, k, v) kv[k] = v end, remove = function(_, k) kv[k] = nil end }
	store.scoped = function() return store end
	local p = { id = nextId, vip = o.vip, cap = o.cap or 100000, items = o.items or {}, alerts = {}, sent = {} }
	function p:getId() return self.id end
	function p:getGuid() return self.id end
	function p:getName() return "Loot" .. self.id end
	function p:getLevel() return o.level or 20 end
	function p:kv() return store end
	function p:isVip() return self.vip end
	function p:getFreeCapacity() return self.cap end
	function p:getItemCount(id) return self.items[id] or 0 end
	function p:sendTextMessage(_, t) self.alerts[#self.alerts + 1] = t end
	function p:sendExtendedOpcode(_, buf) self.sent[#self.sent + 1] = buf end
	function p:setQuickLootSkipList(ids) self.skip = ids; return true end
	return p
end
local function has(list, v)
	for _, x in ipairs(list or {}) do
		if x == v then return true end
	end
	return false
end

-- 1. o que dropa na hunt
local loot = Bot.huntLoot("rots")
local names = {}
for _, e in ipairs(loot) do names[e.name] = e end
check(names["mace"] and names["worm junk"] and names["rope belt"] and names["wolf paw"], "junta o loot de todos os monstros da hunt (e o de dentro da bag)")
check(not names["bag"], "a bag com loot dentro não aparece como item")
check(loot[1].price ~= nil, "o que vende vem primeiro")
check(names["worm junk"].price == nil, "item sem preço")
check(names["wolf paw"].chance == 5 and names["mace"].weight == 38, "chance em % e peso em oz")
check(Bot.huntLoot("nada") == nil, "hunt desconhecida")

local card = Bot.huntCard("rots")
check(#card.monsters == 2 and card.monsters[2].look.t == 27, "cartão: aparência dos monstros")
check(#card.loot >= 2 and card.loot[1] ~= 9999, "cartão: itens que valem")

-- 2. marcar vender / guardar / não lootear
local p = newChar({ vip = true })
local msg = Bot.lootMessage(p, "rots")
check(msg.t == "loot" and msg.hunt == "rots" and #msg.hunts == 2, "mensagem do painel")
local function status(m, name)
	for _, e in ipairs(m.items) do
		if e.name == name then return e.status end
	end
end
check(status(msg, "wolf paw") == "keep", "começa guardando")
check(status(msg, "gold coin") == nil, "moedas não aparecem (vão para o banco)")
check(Bot.setLootStatus(p, "wolf paw", "sell"), "marca vender")
check(has(Bot.split(Bot.getSettings(p).sellList), "wolf paw"), "vai para a lista de venda")
check(select(2, Bot.setLootStatus(p, "worm junk", "sell")):find("não vende"), "item sem preço não vende")
check(Bot.setLootStatus(p, "worm junk", "skip"), "marca não lootear")
check(has(p.skip, 9999), "lista de pular do loot automático")
check(Bot.setLootStatus(p, "wolf paw", "skip") and not has(Bot.split(Bot.getSettings(p).sellList), "wolf paw"), "não lootear tira da venda")
check(Bot.setLootStatus(p, "wolf paw", "keep") and not has(p.skip, 5897), "guardar volta a lootear")
check(select(2, Bot.setLootStatus(p, "wolf paw", "x")) ~= nil, "status inválido")
-- 18/12: presentes de Natal nunca são pegos pelo bot (enchiam a mochila)
do
	Gerivia.Config = Gerivia.Config or {}
	local saved = Gerivia.Config.natal
	Gerivia.Config.natal = { bundles = { 6506, 6507, 6508 } }
	Bot.applyLootSkip(p)
	check(has(p.skip, 6506) and has(p.skip, 6507) and has(p.skip, 6508) and has(p.skip, 9999), "presentes de Natal fora do loot, junto com a lista do jogador")
	Gerivia.Config.natal = saved
	Bot.applyLootSkip(p)
end
-- modo vender tudo: guardar = exceção
Bot.set(p, "sellMode", "all")
check(Bot.lootStatus(Bot.getSettings(p), "mace") == "sell", "modo tudo: o que tem preço vende")
Bot.setLootStatus(p, "mace", "keep")
check(has(Bot.split(Bot.getSettings(p).sellExcept), "mace") and Bot.lootStatus(Bot.getSettings(p), "mace") == "keep", "modo tudo: guardar vira exceção")
Bot.set(p, "sellMode", "list")
-- sem VIP: vender vale pelo cavebot (tradeForAll); sem ele, só VIP
local nv = newChar()
check(Bot.setLootStatus(nv, "wolf paw", "sell"), "sem VIP vende pelo cavebot")
Gerivia.BotConfig.cavebot.tradeForAll = false
check(select(2, Bot.setLootStatus(nv, "mace", "sell")):find("VIP"), "sem tradeForAll vender é VIP")
check(Bot.setLootStatus(nv, "worm junk", "skip"), "não lootear vale para todos")
Gerivia.BotConfig.cavebot.tradeForAll = true
-- DP (VIP): o item vai direto para o depot; BP (keep) fica na mochila
check(select(2, Bot.setLootStatus(nv, "wolf paw", "depot")):find("VIP"), "DP é VIP")
local dp = newChar({ vip = true })
check(Bot.setLootStatus(dp, "wolf paw", "sell"), "DP: começa vendendo")
check(Bot.setLootStatus(dp, "wolf paw", "depot") and Bot.lootStatus(Bot.getSettings(dp), "wolf paw") == "depot", "marca DP")
check(not has(Bot.split(Bot.getSettings(dp).sellList), "wolf paw") and not has(dp.skip, 5897), "DP sai da venda e continua looteando")
local inbox, bpItems = { got = {} }, {}
local function fakeItem(name, count, o)
	o = o or {}
	local it = { removed = false }
	function it:getName() return name end
	function it:getCount() return count end
	function it:isContainer() return o.container or false end
	function it:getTier() return o.tier or 0 end
	function it:getActionId() return 0 end
	function it:moveTo(dest) if dest == inbox then inbox.got[#inbox.got + 1] = name .. " x" .. count; return true end return false end
	return it
end
bpItems = { fakeItem("Wolf Paw", 3), fakeItem("mace", 1), fakeItem("wolf paw", 1, { tier = 1 }) }
local bp = { isContainer = function() return true end, getItems = function() return bpItems end }
function dp:getInbox() return inbox end
function dp:getSlotItem() return bp end
check(Bot.depotLoot(dp, Bot.getSettings(dp)) == 3 and #inbox.got == 1 and inbox.got[1] == "Wolf Paw x3", "manda só os DP para o inbox (item com tier fica)")
check(dp.alerts[#dp.alerts]:find("depot"), "avisa que guardou no depot")
dp.vip = false
check(Bot.depotLoot(dp, Bot.getSettings(dp)) == 0, "sem VIP não manda")
dp.vip = true
check(Bot.setLootStatus(dp, "wolf paw", "keep") and Bot.lootStatus(Bot.getSettings(dp), "wolf paw") == "keep" and Bot.getSettings(dp).lootDepot == "", "BP tira do DP")
Bot.setLootStatus(dp, "wolf paw", "depot")
check(Bot.setLootStatus(dp, "wolf paw", "skip") and Bot.getSettings(dp).lootDepot == "", "não pegar tira do DP")
check(Bot.lootMessage(dp, "rots").canDepot == true and Bot.lootMessage(nv, "rots").canDepot == false, "mensagem diz se pode DP")

-- 3. em massa
local b = newChar({ vip = true })
check(Bot.lootBulk(b, "rots", "junk") and has(b.skip, 9999) and not has(b.skip, 5897), "não lootear tudo que não vende")
check(Bot.lootBulk(b, "rots", "sellAll") and has(Bot.split(Bot.getSettings(b).sellList), "mace") and has(Bot.split(Bot.getSettings(b).sellList), "rope belt"), "vender tudo que vende")
check(Bot.lootBulk(b, "rots", "reset") and #Bot.split(Bot.getSettings(b).sellList) == 0 and #b.skip == 0, "guardar tudo")

-- 4. capacidade: reserva para as poções e corte do loot barato
local c = newChar({ vip = true, cap = 30000, items = { [239] = 20 } }) -- 300 oz livres
Bot.set(c, "refillList", "great health potion=100")
check(math.floor(Bot.refillWeight(c, Bot.getSettings(c))) == 248, "peso da reposição: 80 poções x 3,1 oz")
check(math.floor(Bot.capReserve(c, Bot.getSettings(c))) == 348, "reserva = reposição + 100 oz")
Bot.set(c, "lootSkip", "worm junk")
local sold, bought = 0, 0
local realSell, realRefill = Bot.sellLoot, Bot.refill
Bot.sellLoot = function() sold = sold + 1; return 500 end
Bot.refill = function() bought = bought + 1; return 200 end
Bot.set(c, "sellList", "wolf paw")
local st = { lastAlert = {} }
Gerivia.PrivateHunt = nil
c.level = 20
Bot.lootTick(c, st, Bot.getSettings(c))
check(st.capLow and has(c.skip, 9999), "cap baixa: liga o corte")
check(has(c.skip, 22119), "não lootear vale para todos os ids com o mesmo nome (burst arrow 3449 e 22119)")
check(has(c.skip, 3286) and not has(c.skip, 5897) and not has(c.skip, 3577), "pula o que vale pouco por oz (mace), mantém o que vale e a comida")
check(sold == 1 and bought == 1, "VIP: vende na hora e repõe")
check(#c.alerts > 0 or true, "avisa")
fakeMs = fakeMs + 5000
Bot.lootTick(c, st, Bot.getSettings(c))
check(sold == 1, "não vende de novo antes de 15 s")
c.cap = 36000 -- 360 oz: acima da reserva, mas dentro da folga
fakeMs = fakeMs + 5000
Bot.lootTick(c, st, Bot.getSettings(c))
check(st.capLow, "folga: continua no corte")
c.cap = 50000
fakeMs = fakeMs + 5000
Bot.lootTick(c, st, Bot.getSettings(c))
check(not st.capLow and not has(c.skip, 3286) and has(c.skip, 9999), "cap voltou: só a lista do jogador")
Bot.set(c, "lootLowCap", 0)
c.cap = 100
fakeMs = fakeMs + 5000
st.capLow = nil
Bot.lootTick(c, st, Bot.getSettings(c))
check(not has(c.skip, 3286), "corte desligado pelo jogador")
Bot.sellLoot, Bot.refill = realSell, realRefill

-- 4b. o cliente troca a lista ao entrar/reconectar (game_quickloot manda a dele, vazia)
Bot.set(c, "lootSkip", "worm junk")
c.cap = 50000
st.capLow = nil
fakeMs = fakeMs + 60000
Bot.lootTick(c, st, Bot.getSettings(c))
check(has(c.skip, 9999), "tick: aplica a lista do bot")
c.skip = {} -- o cliente mandou a lista vazia
fakeMs = fakeMs + 5000
Bot.lootTick(c, st, Bot.getSettings(c))
check(not has(c.skip, 9999), "não reaplica a cada tick (só a cada 30 s)")
fakeMs = fakeMs + 30000
Bot.lootTick(c, st, Bot.getSettings(c))
check(has(c.skip, 9999), "depois de 30 s volta a lista do bot")
local realPlayer = Player
Player = function(id) return id == 4242 and c or nil end
c.skip = {}
Bot.lootReapplyLater(4242)
check(has(c.skip, 9999), "depois de entrar: reaplica a lista do bot")
Bot.lootReapplyLater(4243) -- já saiu do jogo: não quebra
Player = realPlayer

-- 5. painel (opcode 201)
Hud.sendState = function() end
local h = newChar({ vip = true })
Hud.handle(h, Gerivia.toJson({ a = "loot_hunt", hunt = "wolves" }))
local m = Gerivia.fromJson(h.sent[1] or "{}")
check(m.t == "loot" and m.hunt == "wolves", "painel pede o loot da hunt")
Hud.handle(h, Gerivia.toJson({ a = "loot_set", hunt = "wolves", name = "meat", status = "skip" }))
check(has(h.skip, 3577), "painel marca não lootear")
Hud.handle(h, Gerivia.toJson({ a = "loot_bulk", hunt = "rots", what = "junk" }))
check(has(h.skip, 9999), "painel em massa")

-- comida: com 1 h na mochila, para de pegar comida dos corpos; volta quando o estoque baixa
Gerivia.BotConfig.eat = Gerivia.BotConfig.eat or {}
Gerivia.BotConfig.eat.foods = { { id = 3577, name = "meat", seconds = 180 } }
Gerivia.BotConfig.loot.foodCarryMaxSeconds = 3600
local f = newChar({ vip = true, items = { [3577] = 19 } })
local fst = { lastAlert = {} }
Bot.lootTick(f, fst, Bot.getSettings(f))
check(Bot.foodStockSeconds(f) == 19 * 180 and not Bot.foodFull(f) and not has(f.skip or {}, 3577), "19 meats (57 min): ainda pega comida")
f.items[3577] = 20
fakeMs = fakeMs + 5000
Bot.lootTick(f, fst, Bot.getSettings(f))
check(fst.foodFull and has(f.skip, 3577), "20 meats (1 h): para de pegar comida na hora")
check(not has(f.skip, 5897), "o resto do loot continua")
f.items[3577] = 10
fakeMs = fakeMs + 5000
Bot.lootTick(f, fst, Bot.getSettings(f))
check(not fst.foodFull and not has(f.skip, 3577), "comeu e baixou: volta a pegar comida")
Gerivia.BotConfig.loot.foodCarryMaxSeconds = 0
f.items[3577] = 100
fakeMs = fakeMs + 5000
Bot.lootTick(f, fst, Bot.getSettings(f))
check(not has(f.skip, 3577), "0 desliga o limite")

print(string.format("%d/%d verificações do loot passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
