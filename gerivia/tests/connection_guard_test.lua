-- Teste das regras da conexão segura (lib/gerivia_connection_rules.lua).
-- Uso: luajit gerivia/tests/connection_guard_test.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
dofile(root .. "/lib/gerivia_bot_config.lua")
dofile(root .. "/lib/gerivia_connection_rules.lua")
local R = Gerivia.ConnectionRules
local c = Gerivia.BotConfig.connection
local ok, fail = 0, 0
local function check(cond, name)
	if cond then ok = ok + 1 else fail = fail + 1; print("FALHOU: " .. name) end
end
local T = 100000

-- conectado
local d = R.decide(c, { lostMs = 2000, hasClient = true }, T)
check(not d.lost and d.keep and not d.back, "conectado: segura e nada mais")
d = R.decide(c, { lostMs = 2000, hasClient = true, lostAt = T - 40 }, T)
check(d.back, "voltou depois de cair")
d = R.decide(c, { lostMs = 0, hasClient = true, lostAt = T - 40, defenseActive = true, botActive = true }, T)
check(d.back and d.stopDefense, "voltou: desliga o modo defesa")

-- caiu agora (cliente congelado: sem pong)
d = R.decide(c, { lostMs = 13000, hasClient = true }, T)
check(d.lost and d.lostAt == T - 13 and d.keep, "sem pong há 13 s: caída, segura")
d = R.decide(c, { lostMs = 0, hasClient = false }, T)
check(d.lost and d.keep, "sem cliente: caída, segura")

-- sem bot, fora de combate
d = R.decide(c, { hasClient = false, lostAt = T - 299 }, T)
check(d.keep and not d.startDefense, "sem bot: espera até 5 min")
d = R.decide(c, { hasClient = false, lostAt = T - 300 }, T)
check(not d.keep, "sem bot: depois de 5 min solta")

-- sem bot, em combate: modo defesa
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = true }, T)
check(d.startDefense and d.keep, "em combate: liga modo defesa")
d = R.decide(c, { hasClient = false, lostAt = T - 900, inFight = true }, T)
check(d.startDefense and d.keep, "em combate depois do prazo: defesa e segura")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = true, botActive = true, defenseActive = true }, T)
check(not d.startDefense and not d.stopDefense and d.keep, "defesa ligada em combate: continua")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = false, botActive = true, defenseActive = true }, T)
check(d.calmSince == T and not d.stopDefense and d.keep, "saiu do combate: conta a calma")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = false, botActive = true, defenseActive = true, calmSince = T - 5 }, T)
check(d.stopDefense and d.keep, "5 s calmo: desliga defesa, ainda no prazo")
d = R.decide(c, { hasClient = false, lostAt = T - 600, inFight = false, botActive = true, defenseActive = true, calmSince = T - 5 }, T)
check(d.stopDefense and not d.keep, "5 s calmo depois do prazo: desliga defesa e solta")

-- com bot
d = R.decide(c, { hasClient = false, lostAt = T - 29 * 60, botActive = true, inFight = true }, T)
check(d.keep and not d.stopBot and not d.startDefense, "bot: continua caçando até 30 min")
d = R.decide(c, { hasClient = false, lostAt = T - 30 * 60, botActive = true, inFight = true }, T)
check(d.stopBot and d.startDefense and d.keep, "bot: 30 min, para e em combate vira defesa")
d = R.decide(c, { hasClient = false, lostAt = T - 30 * 60, botActive = true, inFight = false }, T)
check(d.stopBot and not d.keep, "bot: 30 min fora de combate, para e solta")

-- textos
check(R.duration(42) == "42 s", "duração s")
check(R.duration(130) == "2 min 10 s", "duração min s")
check(R.duration(3660) == "1 h 1 min", "duração h")

-- melhor poção
local hp = Gerivia.BotConfig.healthPotions
local has = { ["health potion"] = true, ["strong health potion"] = true, ["great health potion"] = true }
local canUse = function(n) return has[n] and n ~= "great health potion" end
check(R.bestPotion(hp, canUse) == "strong health potion", "melhor poção que pode usar")
check(R.bestPotion(hp, function() return false end) == "", "sem poção")

-- connection_guard.lua com uma imitação mínima do Canary
local now = 500000
os.time = function() return now end
logger = { info = function() end, error = function(...) print(...) end }
MESSAGE_EVENT_ADVANCE, TILESTATE_PROTECTIONZONE, CONDITION_INFIGHT = 1, 1, 7
local events = {}
function GlobalEvent(n) local e = {} function e:interval() end function e:register() events[n] = self end return e end
function CreatureEvent(n) local e = {} function e:register() events[n] = self end return e end
local P = { id = 9, lost = 0, client = true, held = false, fight = false, msgs = {} }
function P:getId() return self.id end
function P:getName() return "Teste" end
function P:getConnectionState() return self.lost, self.client, self.held end
function P:setConnectionHold(v) self.held = v end
function P:getTile() return { hasFlag = function() return false end } end
function P:getCondition(t) return self.fight and {} or nil end
function P:sendTextMessage(_, m) self.msgs[#self.msgs + 1] = m end
Player = { setConnectionHold = true }
Game = { getPlayers = function() return { P } end }
local started, stopped = {}, {}
Gerivia.Bot = { active = {},
	start = function(p, o) started[#started + 1] = o; Gerivia.Bot.active[p:getId()] = { defense = o and o.defense }; return true end,
	stop = function(p, r) stopped[#stopped + 1] = r; Gerivia.Bot.active[p:getId()] = nil end }
dofile(root .. "/gerivia/connection_guard.lua")
local think = events.GeriviaConnectionGuard.onThink
think(1000)
check(P.held == true, "guard: conectado fica segurado")
P.client, P.fight = false, true
think(1000)
check(#started == 1 and started[1].defense and P.held, "guard: caiu em combate, liga defesa")
now = now + 30; P.fight = false
think(1000); now = now + 6; think(1000)
check(stopped[1] == "fora de combate" and P.held, "guard: calmo, desliga defesa e espera")
now = now + 300; think(1000)
check(P.held == false, "guard: prazo acabou, solta")
P.client, P.lost = true, 0
think(1000)
check(P.held and P.msgs[1] and P.msgs[1]:find("modo defesa"), "guard: voltou, avisa o que aconteceu")
events.GeriviaConnectionGuardLogout.onLogout(P)
check(next(Gerivia.ConnectionGuard.players) == nil, "guard: logout limpa")

print(string.format("connection_guard: %d ok, %d falhas", ok, fail))
os.exit(fail == 0 and 0 or 1)
