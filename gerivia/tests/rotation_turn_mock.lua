-- Revezamento: troca de vez com o cliente aberto e hunt "here" (última hunt). 19/12.
-- luajit gerivia/tests/rotation_turn_mock.lua data/scripts
local root = arg[1] or "data/scripts"
local checks, fails = 0, 0
local function check(c, m) checks = checks + 1; if not c then fails = fails + 1; print("FALHOU: " .. m) end end

local events, clock = {}, 1000
function addEvent(fn, ms, ...) events[#events + 1] = { fn = fn, args = { ... } }; return #events end
function systemTime() return clock end
logger = { error = function() end, info = function() end }
local queries = {}
db = { query = function(s) queries[#queries + 1] = s end, storeQuery = function() return false end, escapeString = function(s) return "'" .. s .. "'" end }
Result = { free = function() end }
local function ev() return { register = function() end, type = function() end, interval = function() end } end
CreatureEvent, GlobalEvent = function() return setmetatable({}, { __index = ev() }) end, function() return setmetatable({}, { __index = ev() }) end
GAME_STATE_NORMAL = 1

local online = {}
local function newPlayer(guid, name, ip)
	local p = { guid = guid, name = name, ip = ip, removed = false }
	function p:getGuid() return self.guid end
	function p:getId() return self.guid end
	function p:getName() return self.name end
	function p:getIp() return self.ip end
	function p:getAccountId() return 506 end
	function p:getStamina() return 2520 end
	function p:setRotationCharacter() end
	function p:remove() self.removed = true; for i, x in ipairs(online) do if x == self then table.remove(online, i) end end end
	return p
end
Game = { getPlayers = function() return online end, getGameState = function() return 1 end }
Game.loginBotCharacter = function(guid) local p = newPlayer(guid, "Maly", 0); online[#online + 1] = p; return p end
function Player(guid) for _, p in ipairs(online) do if p.guid == guid then return p end end end

Gerivia = { BotConfig = { rotation = { enabled = true, noticeMs = 1000 } } }
local sent = {}
Gerivia.BotHud = { send = function(p, m) sent[#sent + 1] = { p = p, m = m } end, clients = {} }
local started = {}
Gerivia.Bot = { parseHealRules = function() return { 1 } end, active = {}, start = function(p) started[#started + 1] = p; Gerivia.Bot.active[p:getId()] = {}; return true end, stop = function(p) Gerivia.Bot.active[p:getId()] = nil end }
local chosen = {}
local last
local refuse = {}
Gerivia.PrivateHunt = { choose = function(p, id) chosen[#chosen + 1] = id; return not refuse[id] end, lastHunts = function() return last and { last } or {} end }
dofile(root .. "/lib/gerivia_bot_rotation.lua")
dofile(root .. "/gerivia/bot_rotation.lua")
local Rot = Gerivia.Rotation
Rot.staminaOf = function() return 2520 end
local R = Gerivia.RotationRules
R.canTurn = function() return true end
R.staminaAfterOffline = function(s) return s end
R.turnTarget = function() return 2340 end

-- charRow lê o banco: devolve a conta 506
db.storeQuery = function(sql) if sql:find("FROM `players`") then return 1 end return false end
local rowDone = false
Result.next = function() return false end
Result.getNumber = function(_, f) if f == "account_id" then return 506 end if f == "stamina" then return 2520 end return 0 end
Result.getString = function(_, f) if f == "name" then return "Maly" end return "" end

local function runEvents()
	clock = clock + 5000
	local guard = 0
	while #events > 0 and guard < 50 do
		guard = guard + 1
		local e = table.remove(events, 1)
		e.fn(unpack(e.args))
	end
end

-- 1) com o jogo aberto no Nemtor: aviso primeiro, troca depois (o cliente entra junto)
local nemtor = newPlayer(2030, "Nemtor", 123)
online = { nemtor }
local slot = { id = 2027, position = 1, enabled = true, hunt = "here" }
local acc = { id = 506, status = "paused", slots = { slot } }
Rot.accounts[506] = acc
last = { id = "demonios", name = "Antro dos Demônios" }
Rot.beginTurn(acc, slot, { resume = false })
check(#sent == 1 and sent[1].m.t == "rotate" and sent[1].m.next == "Maly", "cliente aberto: recebe rotate antes de sair")
check(not nemtor.removed and acc.switching, "cliente aberto: não tira na hora (o aviso chega antes)")
runEvents()
check(nemtor.removed and Player(2027) ~= nil, "depois do aviso: tira o Nemtor e entra a Maly")
check(acc.status == "running" and acc.current == 2027 and not acc.switching, "vez começou")
check(chosen[1] == "demonios", "hunt here = última hunt (Antro dos Demônios)")

-- 2) sem cliente: troca na hora, sem última hunt não mexe na escolha
online = { newPlayer(2027, "Maly", 0) }
local slot2 = { id = 2030, position = 2, enabled = true, hunt = "here" }
local acc2 = { id = 506, status = "running", slots = { slot, slot2 }, current = 2027 }
Rot.accounts[506] = acc2
sent, chosen, last = {}, {}, nil
Game.loginBotCharacter = function(guid) local p = newPlayer(guid, "Nemtor", 0); online[#online + 1] = p; return p end
Rot.beginTurn(acc2, slot2, {})
check(#sent == 0 and acc2.current == 2030, "sem cliente: troca na hora")
check(#chosen == 0, "sem última hunt: não troca a hunt (não apaga a escolha)")

-- 3) parado durante o aviso: a troca não acontece
local p3 = newPlayer(2027, "Maly", 77)
online = { p3 }
local acc3 = { id = 506, status = "running", slots = { slot, slot2 }, current = 2027 }
Rot.accounts[506] = acc3
Rot.beginTurn(acc3, slot2, {})
acc3.switching = false -- Rot.pause/stop limpam
runEvents()
check(not p3.removed, "pausado no meio do aviso: ninguém sai")

-- 5) próximo com a hunt bloqueada (morreu há pouco): pula sem avisar o cliente e vai para o seguinte
kv = { scoped = function() local t = {}; function t:scoped() return t end; function t:get() return nil end; return t end }
Gerivia.PrivateHunt.blockedSeconds = function(_, id) return id == "frost" and 600 or 0, "death" end
Gerivia.PrivateHunt.blockedMessage = function() return "morreu há pouco" end
local watcher = newPlayer(515, "Lyst", 99)
online = { watcher }
local sA = { id = 2030, position = 1, enabled = true, hunt = "here" }
local sB = { id = 2027, position = 2, enabled = true, hunt = "here" }
local acc5 = { id = 506, status = "running", slots = { sA, sB }, current = 515, loop = true }
Rot.accounts[506] = acc5
sent, events = {}, {}
Gerivia.PrivateHunt.lastHunts = function(pl) return pl:getGuid() == 2030 and { { id = "frost" } } or { { id = "demonios" } } end
Game.loginBotCharacter = function(guid) local p = newPlayer(guid, "X", 0); online[#online + 1] = p; return p end
Result.getString = function(_, f) if f == "name" then return "Alguem" end return "" end
Rot.beginTurn(acc5, sA, {})
check(sA.state == "skipped" and sA.reason == "morreu há pouco", "hunt bloqueada: pulado antes de tudo")
check(#sent == 1 and sent[1].m.t == "rotate", "aviso só para o personagem que vai entrar de fato")
runEvents()
check(acc5.current == 2027 and watcher.removed, "entra o seguinte depois do aviso")
Gerivia.PrivateHunt.blockedSeconds = nil

-- 6) a última hunt não se escolhe (party com mercenários): tenta a anterior
online = {}
local acc6 = { id = 506, status = "paused", slots = { sB } }
Rot.accounts[506] = acc6
sB.state = "waiting"
chosen, refuse = {}, { roshamuul = true }
Gerivia.PrivateHunt.lastHunts = function() return { { id = "roshamuul", partyOnly = true }, { id = "demonios" } } end
Game.loginBotCharacter = function(guid) local p = newPlayer(guid, "Maly", 0); online[#online + 1] = p; return p end
Rot.beginTurn(acc6, sB, {})
check(chosen[1] == "roshamuul" and chosen[2] == "demonios" and acc6.current == 2027 and acc6.status == "running", "última hunt que não serve: vai para a anterior (Antro dos Demônios)")

-- 7) quem sai da vez vai treinar offline
do
	local marked = {}
	Gerivia.Training = { markForRotation = function(pl) marked[#marked + 1] = pl:getName(); return { label = "Distance" } end }
	local out = newPlayer(2030, "Nemtor", 0)
	online = { out }
	local acc7 = { id = 506, status = "running", current = 2030, slots = { sB } }
	Rot.accounts[506] = acc7
	sB.state = "waiting"
	refuse = {}
	Gerivia.PrivateHunt.lastHunts = function() return { { id = "demonios" } } end
	Rot.beginTurn(acc7, sB, {})
	check(out.removed and marked[1] == "Nemtor", "quem sai da vez fica marcado para treinar offline")
	Gerivia.Training = nil
end

-- 8) Continuar com outro personagem caçando com stamina: ele segue na vez (não troca)
do
	local hunting = newPlayer(2030, "Nemtor", 0)
	online = { hunting }
	local sN = { id = 2030, position = 1, enabled = true, hunt = "here", state = "waiting" }
	local sM = { id = 2027, position = 2, enabled = true, hunt = "here", state = "waiting" }
	local acc8 = { id = 506, status = "paused", current = 2027, turnTarget = 2340, slots = { sN, sM } }
	Rot.accounts[506] = acc8
	sent, events, refuse = {}, {}, {}
	Gerivia.PrivateHunt.lastHunts = function() return { { id = "demonios" } } end
	sM.state = "turn"
	Gerivia.Bot.active[2030] = {}
	chosen = {}
	local s, o = Rot.resumeSlot(acc8)
	check(s == sN and o.adopt, "continuar: quem está caçando com stamina fica")
	Rot.beginTurn(acc8, s, o)
	check(#chosen == 0, "continuar: não troca a hunt de quem já está caçando")
	check(sM.state == "waiting", "continuar: quem estava na vez volta para a fila")
	check(not hunting.removed and acc8.current == 2030 and acc8.status == "running", "continuar: segue no Nemtor, sem trocar")
	-- abaixo do mínimo: volta para o personagem da vez (que entra no lugar)
	acc8.status, acc8.current = "paused", 2027
	function hunting:getStamina() return 2300 end
	local s2, o2 = Rot.resumeSlot(acc8)
	check(s2 == sM and o2.resume, "continuar: abaixo do mínimo vai para o da vez")
end

-- 4) statusOf sem personagem na vez não quebra
Rot.accounts[506] = { id = 506, status = "running" }
check(Rot.statusOf(p3) == nil, "statusOf sem current: nil, sem erro")

print(string.format("rotation_turn: %d ok, %d falhas", checks - fails, fails))
if fails > 0 then os.exit(1) end
