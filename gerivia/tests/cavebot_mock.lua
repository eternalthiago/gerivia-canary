-- Teste do cavebot do bot online (online_bot_cavebot.lua): hunts salvas, gravação pelo painel,
-- andar pelo trajeto, troca de andar, lure, conferir supplies, venda/compra/depósito no NPC.
-- Uso: luajit gerivia/tests/cavebot_mock.lua [data/scripts]
local root = arg[1] or "data/scripts"

local realExit, realPrint = os.exit, print
os.exit = function() end
print = function() end
dofile(root:gsub("data/scripts$", "") .. "gerivia/tests/bot_mock.lua")
os.exit, print = realExit, realPrint
dofile(root .. "/gerivia/online_bot_alarms.lua")
dofile(root .. "/gerivia/online_bot_cavebot.lua")

local Bot, Hud, Cave = Gerivia.Bot, Gerivia.BotHud or Gerivia.Bot.Hud, Gerivia.Bot.Cave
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

-- mapa: quadrados especiais
TILESTATE_PROTECTIONZONE, TILESTATE_FLOORCHANGE, TILESTATE_TELEPORT = 1, 64, 2048
DIRECTION_NORTH, DIRECTION_EAST, DIRECTION_SOUTH, DIRECTION_WEST = 0, 1, 2, 3
DIRECTION_SOUTHWEST, DIRECTION_SOUTHEAST, DIRECTION_NORTHWEST, DIRECTION_NORTHEAST = 4, 5, 6, 7
local STEP = { [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } }
local map = {} -- "x,y,z" -> {hole=bool, rope=bool, items={ids}, pz=bool}
local function key(p) return p.x .. "," .. p.y .. "," .. p.z end
local function item(id) return { getId = function() return id end } end
function Position(x, y, z)
	local p = { x = x, y = y, z = z }
	function p:getDistance(o) return math.max(math.abs(self.x - o.x), math.abs(self.y - o.y)) end
	function p:sendMagicEffect() end
	function p:moveUpstairs() self.z = self.z - 1; self.y = self.y + 1 end
	return p
end
Tile = function(pos)
	local t = map[key(pos)] or {}
	return {
		hasFlag = function(_, f)
			return (f == TILESTATE_FLOORCHANGE and t.hole) or (f == TILESTATE_PROTECTIONZONE and t.pz) or false
		end,
		isRopeSpot = function() return t.rope == true end,
		getGround = function() return item(t.ground or 100) end,
		getItems = function()
			local out = {}
			for _, id in ipairs(t.items or {}) do out[#out + 1] = item(id) end
			return out
		end,
	}
end
Game.getLadderIds = function() return { 1948, 1968 } end
local npcs = {}
Game.getSpectators = function(pos, _, _, rx)
	local out = {}
	for _, n in ipairs(npcs) do
		if math.max(math.abs(n.pos.x - pos.x), math.abs(n.pos.y - pos.y)) <= (rx or 7) and n.pos.z == pos.z then
			out[#out + 1] = n
		end
	end
	return out
end
local dug = {}
function onUseShovel(player, it, fromPos, target, toPos)
	dug[#dug + 1] = key(toPos)
	map[key(toPos)] = { hole = true }
	return true
end

local nextId = 900
local function newChar(o)
	nextId = nextId + 1
	o = o or {}
	local kv = {}
	local store = {
		get = function(_, k) return kv[k] end,
		set = function(_, k, v) kv[k] = v end,
		remove = function(_, k) kv[k] = nil end,
	}
	store.scoped = function() return store end
	local p = { id = nextId, pos = Position(100, 100, 7), items = o.items or {}, vip = o.vip, alerts = {}, sent = {}, walk = 0,
		hp = 1000, cap = o.cap or 100000, money = o.money or 0, bank = 0 }
	function p:getId() return self.id end
	function p:getGuid() return self.id end
	function p:getName() return "Cave" .. self.id end
	function p:kv() return store end
	function p:isVip() return self.vip end
	function p:getPosition() return Position(self.pos.x, self.pos.y, self.pos.z) end
	function p:getHealth() return self.hp end
	function p:getMaxHealth() return 1000 end
	function p:getFreeCapacity() return self.cap end
	function p:getItemCount(id) return self.items[id] or 0 end
	function p:getItemById(id) return (self.items[id] or 0) > 0 and { getPosition = function() return p:getPosition() end, getId = function() return id end } or nil end
	function p:getAutoWalkSize() return self.walk end
	function p:getMoney() return self.money end
	function p:depositMoney(n) self.money = self.money - n; self.bank = self.bank + n; return true end
	function p:isPzLocked() return false end
	function p:sendTextMessage(_, t) self.alerts[#self.alerts + 1] = t end
	function p:sendExtendedOpcode(_, buf) self.sent[#self.sent + 1] = buf end
	function p:teleportTo(pos) self.pos = Position(pos.x, pos.y, pos.z) end
	function p:move(dir)
		local d = STEP[dir]
		self.pos = Position(self.pos.x + d[1], self.pos.y + d[2], self.pos.z)
		local t = map[key(self.pos)]
		if t and t.hole then
			self.pos = Position(self.pos.x, self.pos.y, self.pos.z + 1)
		end
	end
	return p
end
-- anda em linha reta até o lado do destino (o mock do getPathTo)
Bot.walkTowards = function(player, state, pos)
	if pos.z ~= player.pos.z or player.blocked then
		return false
	end
	local dx, dy = pos.x - player.pos.x, pos.y - player.pos.y
	if math.max(math.abs(dx), math.abs(dy)) > 1 then
		local sx = dx > 0 and 1 or (dx < 0 and -1 or 0)
		local sy = dy > 0 and 1 or (dy < 0 and -1 or 0)
		player.pos = Position(player.pos.x + sx, player.pos.y + sy, player.pos.z)
	end
	return true
end
Bot.canStepOn = function() return true end
Bot.alert = function(player, kind, text, state)
	player.alerts[#player.alerts + 1] = kind .. ": " .. text
end

local function act(p, msg)
	return Cave.handle(p, msg)
end
local function lastMsg(p)
	return Gerivia.fromJson(p.sent[#p.sent] or "{}")
end

-- 1. hunts salvas ---------------------------------------------------------------------------
local p = newChar()
check(act(p, { a = "cave_add", kind = "walk" }) == false, "sem hunt escolhida não grava ponto")
check(act(p, { a = "cave_new", name = "Rotworm Darashia" }), "cria hunt")
check(act(p, { a = "cave_new", name = "Rotworm Darashia" }) == false, "não repete nome")
check(act(p, { a = "cave_new", name = "" }) == false, "nome vazio")
check(act(p, { a = "cave_new", name = 'a"b' }) == false, "nome com aspas")
check(Cave.index(p).active == "Rotworm Darashia", "hunt nova fica ativa")
check(act(p, { a = "cave_new", name = "Outra" }) and act(p, { a = "cave_select", name = "Rotworm Darashia" }), "segunda hunt e troca")
check(act(p, { a = "cave_select", name = "Nao existe" }) == false, "hunt desconhecida")

-- 2. gravando o trajeto pelo painel -----------------------------------------------------------
map["100,95,7"] = { hole = true }
map["110,100,8"] = { rope = true }
map["120,100,7"] = { items = { 1948 } }
map["100,101,7"] = { items = { 435 } }
map["130,100,7"] = { items = { 593 } }
check(act(p, { a = "cave_add", kind = "label", arg = "hunt" }), "rótulo")
check(act(p, { a = "cave_add", kind = "walk" }), "ponto de andar aqui")
check(Cave.load(p, "Rotworm Darashia").wp[2].x == 100, "guarda a posição")
check(act(p, { a = "cave_add", kind = "walk", dir = "x" }) == false, "direção inválida")
check(act(p, { a = "cave_add", kind = "teleport" }) == false, "tipo inválido")
check(act(p, { a = "cave_add", kind = "floor", dir = "e" }) == false, "quadrado comum não é troca de andar")
p.pos = Position(100, 96, 7)
check(act(p, { a = "cave_add", kind = "floor", dir = "n" }), "buraco ao norte")
check(Cave.load(p, "Rotworm Darashia").wp[3].t == "floor", "detecta buraco = floor")
p.pos = Position(110, 101, 8)
act(p, { a = "cave_add", kind = "floor", dir = "n" })
check(Cave.load(p, "Rotworm Darashia").wp[4].t == "rope", "detecta corda")
p.pos = Position(120, 101, 7)
act(p, { a = "cave_add", kind = "floor", dir = "n" })
check(Cave.load(p, "Rotworm Darashia").wp[5].t == "ladder", "detecta escada de mão")
p.pos = Position(100, 100, 7)
act(p, { a = "cave_add", kind = "floor", dir = "s" })
check(Cave.load(p, "Rotworm Darashia").wp[6].t == "ladder", "bueiro = escada de mão (desce)")
p.pos = Position(130, 101, 7)
act(p, { a = "cave_add", kind = "floor", dir = "n" })
check(Cave.load(p, "Rotworm Darashia").wp[7].t == "shovel", "detecta pedra para cavar")
check(act(p, { a = "cave_add", kind = "goto", arg = "hunt" }), "ir para rótulo")
check(act(p, { a = "cave_add", kind = "wait", arg = "9999" }) and Cave.load(p, "Rotworm Darashia").wp[9].arg == 600, "espera no máximo 600 s")
check(act(p, { a = "cave_move", index = 9, delta = -1 }) and Cave.load(p, "Rotworm Darashia").wp[8].t == "wait", "sobe ponto")
check(act(p, { a = "cave_remove", index = 8 }) and #Cave.load(p, "Rotworm Darashia").wp == 8, "remove ponto")
check(act(p, { a = "cave_remove", index = 99 }) == false, "remove ponto inexistente")
check(act(p, { a = "cave_add", kind = "walk", at = 1 }) and Cave.load(p, "Rotworm Darashia").wp[1].t == "walk", "insere na posição")
check(act(p, { a = "cave_leave", potions = 50, mana = "abc", cap = 99999999 }), "regras de volta")
local lv = Cave.load(p, "Rotworm Darashia").leave
check(lv.potions == 50 and lv.mana == 0 and lv.cap == 100000, "regras de volta limitadas")
local msg = Cave.message(p)
check(msg.t == "cavebot" and #msg.names == 2 and #msg.wp == 9, "mensagem do painel")
check(act(p, { a = "cave_clear" }) and #Cave.load(p, "Rotworm Darashia").wp == 0, "limpa o trajeto")
check(act(p, { a = "cave_delete", name = "Outra" }) and #Cave.index(p).names == 1, "apaga hunt")

-- 120 pontos cabem no JSON (limite de 8 KB do Gerivia.fromJson)
p.pos = Position(32000, 32000, 15)
for i = 1, 120 do
	act(p, { a = "cave_add", kind = "walk" })
end
check(act(p, { a = "cave_add", kind = "walk" }) == false, "limite de pontos")
local raw = p:kv():get("s:Rotworm Darashia")
check(#raw < 8192, "120 pontos cabem no JSON: " .. #raw)
check(#Cave.load(p, "Rotworm Darashia").wp == 120, "lê de volta os 120 pontos")

-- 3. andando o trajeto ------------------------------------------------------------------------
local s = Bot.getSettings(p)
local function run(pl, state, n)
	for _ = 1, n or 1 do
		fakeMs = fakeMs + 500
		Bot.caveTick(pl, state, Bot.getSettings(pl))
	end
end
local c = newChar({ items = { [3003] = 1, [3457] = 1 } })
act(c, { a = "cave_new", name = "Teste" })
local function wp(t, x, y, z, arg)
	local sc = Cave.load(c, "Teste")
	sc.wp[#sc.wp + 1] = { t = t, x = x, y = y, z = z, arg = arg }
	c:kv():set("s:Teste", Gerivia.toJson({ wp = sc.wp, leave = sc.leave }))
end
map = {}
map["100,95,7"] = { hole = true }
map["100,94,8"] = { rope = true }
wp("label", nil, nil, nil, "hunt")
wp("walk", 100, 104, 7)
wp("stand", 100, 96, 7)
wp("floor", 100, 95, 7)
wp("walk", 100, 90, 8)
wp("rope", 100, 94, 8)
wp("goto", nil, nil, nil, "hunt")
local st = { lastAlert = {} }
c.pos = Position(100, 100, 7)
run(c, st)
check(st.caveIndex == 2, "começa no ponto mais perto do andar: " .. tostring(st.caveIndex))
local function runUntil(pl, state, cond, max)
	for _ = 1, max or 40 do
		if cond() then
			return true
		end
		run(pl, state, 1)
	end
	return cond()
end
check(runUntil(c, st, function() return st.caveIndex == 4 end) and c.pos.x == 100 and c.pos.y == 96, "para exatamente no stand: " .. key(c.pos))
check(runUntil(c, st, function() return c.pos.z == 8 end, 5), "pisa no buraco e desce: " .. key(c.pos))
check(runUntil(c, st, function() return c.pos.z == 7 end), "anda até a corda, usa e sobe: " .. key(c.pos))
check(runUntil(c, st, function() return st.caveIndex == 2 end, 5), "goto volta para o rótulo hunt: " .. tostring(st.caveIndex))

-- sem corda: avisa e pula; 3 vezes seguidas, para
local nr = newChar()
act(nr, { a = "cave_new", name = "SemCorda" })
local sc = Cave.load(nr, "SemCorda")
sc.wp = { { t = "rope", x = 100, y = 94, z = 8 } }
nr:kv():set("s:SemCorda", Gerivia.toJson({ wp = sc.wp, leave = {} }))
nr.pos = Position(100, 95, 8)
local st2 = { lastAlert = {} }
run(nr, st2, 4)
check(st2.caveBlocked and nr.alerts[#nr.alerts]:find("parado"), "sem corda para depois de 3 tentativas")
check(nr.alerts[1]:find("falta uma corda"), "avisa que falta corda")

-- parado (porta fechada, caminho bloqueado): pula o ponto
local bl = newChar()
act(bl, { a = "cave_new", name = "Bloq" })
sc = Cave.load(bl, "Bloq")
sc.wp = { { t = "walk", x = 110, y = 100, z = 7 }, { t = "walk", x = 100, y = 100, z = 7 } }
bl:kv():set("s:Bloq", Gerivia.toJson({ wp = sc.wp, leave = {} }))
bl.pos, bl.blocked = Position(105, 100, 7), true
local st3 = { lastAlert = {} }
run(bl, st3, 1)
local first = st3.caveIndex
run(bl, st3, 8)
check(st3.caveIndex ~= first and bl.alerts[1] and bl.alerts[1]:find("Pulando"), "caminho bloqueado: pula o ponto")

-- pá: cava a pedra e desce
local sv = newChar({ items = { [3457] = 1 } })
act(sv, { a = "cave_new", name = "Pa" })
map["130,100,7"] = { items = { 593 } }
sc = Cave.load(sv, "Pa")
sc.wp = { { t = "shovel", x = 130, y = 100, z = 7 }, { t = "walk", x = 130, y = 104, z = 8 } }
sv:kv():set("s:Pa", Gerivia.toJson({ wp = sc.wp, leave = {} }))
sv.pos = Position(130, 101, 7)
local st4 = { lastAlert = {} }
run(sv, st4, 3)
check(dug[#dug] == "130,100,7" and sv.pos.z == 8, "cava com a pá e desce: " .. key(sv.pos))

-- escada de mão: sobe; bueiro: desce
local ld = newChar()
act(ld, { a = "cave_new", name = "Escada" })
map["120,100,8"] = { items = { 1948 } }
map["121,100,7"] = { items = { 435 } }
sc = Cave.load(ld, "Escada")
sc.wp = { { t = "ladder", x = 120, y = 100, z = 8 }, { t = "ladder", x = 121, y = 100, z = 7 }, { t = "walk", x = 125, y = 100, z = 8 } }
ld:kv():set("s:Escada", Gerivia.toJson({ wp = sc.wp, leave = {} }))
ld.pos = Position(120, 100, 8)
local st5 = { lastAlert = {} }
run(ld, st5, 1)
check(ld.pos.z == 7, "sobe a escada de mão")
ld.pos = Position(121, 100, 7)
run(ld, st5, 2)
check(ld.pos.z == 8, "desce pelo bueiro: " .. key(ld.pos))

-- 4. lure: não ataca até chegar, a não ser com vida baixa -----------------------------------
local lu = newChar()
act(lu, { a = "cave_new", name = "Lure" })
sc = Cave.load(lu, "Lure")
sc.wp = { { t = "lure", x = 140, y = 100, z = 7 } }
lu:kv():set("s:Lure", Gerivia.toJson({ wp = sc.wp, leave = {} }))
Bot.set(lu, "walkMode", "cave")
local st6 = { lastAlert = {}, caveIndex = 1 }
check(Bot.caveLuring(lu, st6, Bot.getSettings(lu)), "no lure não escolhe alvo")
lu.hp = 300
check(not Bot.caveLuring(lu, st6, Bot.getSettings(lu)), "vida baixa: ataca mesmo no lure")
Bot.set(lu, "walkMode", "auto")
lu.hp = 1000
check(not Bot.caveLuring(lu, st6, Bot.getSettings(lu)), "fora do cavebot não há lure")
check(Bot.walkModeNow({ walkMode = "cave" }, 0) == "cave", "modo de andar cave")

-- 5. conferir supplies e ir à cidade -------------------------------------------------------
local ck = newChar({ items = { [239] = 10 } })
Bot.set(ck, "healPotion", "great health potion")
act(ck, { a = "cave_new", name = "Volta" })
sc = Cave.load(ck, "Volta")
sc.wp = {
	{ t = "label", arg = "hunt" }, { t = "check", arg = "cidade" }, { t = "walk", x = 100, y = 100, z = 7 },
	{ t = "goto", arg = "hunt" },
	{ t = "label", arg = "cidade" }, { t = "deposit", x = 200, y = 200, z = 7 }, { t = "sell", x = 200, y = 200, z = 7 },
	{ t = "buy", x = 200, y = 200, z = 7 }, { t = "goto", arg = "hunt" },
}
ck:kv():set("s:Volta", Gerivia.toJson({ wp = sc.wp, leave = { potions = 50, mana = 0, cap = 0 } }))
ck.pos = Position(100, 100, 7)
local st7 = { lastAlert = {}, caveIndex = 2 }
check(Cave.needsRefill(ck, Bot.getSettings(ck), { potions = 50 }) == "poções de vida", "poucas poções: precisa repor")
check(Cave.needsRefill(ck, Bot.getSettings(ck), { potions = 5 }) == nil, "poções suficientes")
check(Cave.needsRefill(ck, Bot.getSettings(ck), { cap = 2000 }) == "capacidade", "pouca capacidade (cap em oz)")
run(ck, st7, 1)
check(st7.caveIndex == 5 and ck.alerts[1]:find("indo repor"), "check manda para o rótulo cidade")
-- na cidade, sem NPC: avisa e segue
ck.pos, ck.money = Position(200, 201, 7), 5000
run(ck, st7, 2)
check(ck.alerts[#ck.alerts]:find("nenhum NPC"), "sem NPC perto avisa")
-- com NPC: deposita, vende, compra (não VIP, tradeForAll)
local sold, bought = 0, 0
local realSell, realRefill = Bot.sellLoot, Bot.refill
Bot.sellLoot = function() sold = sold + 1; return 300 end
Bot.refill = function() bought = bought + 1; return 120 end
npcs = { { pos = Position(202, 200, 7), isNpc = function() return true end } }
st7.caveIndex = 6
run(ck, st7, 3)
check(ck.bank == 5000 and ck.money == 0, "deposita o gold no banco")
check(sold == 1 and bought == 1 and st7.lootValue == 300 and st7.suppliesSpent == 120, "vende e compra no NPC sem VIP")
run(ck, st7, 1)
check(st7.caveIndex == 1, "volta para a hunt")
Gerivia.BotConfig.cavebot.tradeForAll = false
st7.caveIndex = 7
run(ck, st7, 1)
check(sold == 1 and ck.alerts[#ck.alerts]:find("VIP"), "sem tradeForAll, vender é só VIP")
ck.vip = true
st7.caveIndex = 7
run(ck, st7, 1)
check(sold == 2, "VIP vende sem tradeForAll")
Gerivia.BotConfig.cavebot.tradeForAll = true
Bot.sellLoot, Bot.refill = realSell, realRefill

-- espera
local wt = newChar()
act(wt, { a = "cave_new", name = "Espera" })
sc = Cave.load(wt, "Espera")
sc.wp = { { t = "wait", arg = 3 }, { t = "walk", x = 130, y = 100, z = 7 } }
wt:kv():set("s:Espera", Gerivia.toJson({ wp = sc.wp, leave = {} }))
wt.pos = Position(100, 100, 7)
local st8 = { lastAlert = {}, caveIndex = 1 }
run(wt, st8, 2)
check(st8.caveIndex == 1, "espera os segundos")
run(wt, st8, 6)
check(st8.caveIndex == 2, "segue depois de esperar")

-- 6. painel (opcode 201) ----------------------------------------------------------------------
local hc = newChar()
hc.sent = {}
Hud.handle(hc, Gerivia.toJson({ a = "cave_new", name = "Painel" }))
local m = lastMsg(hc)
check(m.t == "cavebot" and m.active == "Painel", "painel cria hunt e responde cavebot")
Hud.handle(hc, Gerivia.toJson({ a = "cave_add", kind = "label", arg = "" }))
check(hc.sent[#hc.sent - 1]:find("error"), "painel mostra erro")
local okApply = Hud.apply(hc, "walkMode", "cave")
check(okApply ~= false and Bot.getSettings(hc).walkMode == "cave", "modo cave aceito no painel")

print(string.format("%d/%d verificações do cavebot passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
