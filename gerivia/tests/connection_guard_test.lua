-- Teste das regras da conexão segura (lib/gerivia_connection_rules.lua).
-- Uso: luajit gerivia/tests/connection_guard_test.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
dofile(root .. "/lib/gerivia_bot_config.lua")
dofile(root .. "/lib/gerivia_connection_rules.lua")
dofile(root .. "/lib/gerivia_text.lua")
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

-- sem bot, fora de combate: espera 2 min e vai para a hunt idle
d = R.decide(c, { hasClient = false, lostAt = T - 119 }, T)
check(d.keep and not d.goIdle and not d.startDefense, "sem bot: espera 2 min")
d = R.decide(c, { hasClient = false, lostAt = T - 120 }, T)
check(d.keep and d.goIdle, "sem bot: 2 min, vai para a hunt idle")
d = R.decide(c, { hasClient = false, lostAt = T - 120, inFight = true }, T)
check(not d.goIdle and d.startDefense, "em combate não vai para o idle: defesa primeiro")
-- hunt idle não pôde começar: o antigo (espera até 5 min e solta)
d = R.decide(c, { hasClient = false, lostAt = T - 299, idleFailed = "sem stamina" }, T)
check(d.keep and not d.goIdle, "idle falhou: espera até 5 min")
d = R.decide(c, { hasClient = false, lostAt = T - 300, idleFailed = "sem stamina" }, T)
check(not d.keep and not d.goIdle, "idle falhou: depois de 5 min solta")

-- sem bot, em combate: modo defesa
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = true }, T)
check(d.startDefense and d.keep, "em combate: liga modo defesa")
d = R.decide(c, { hasClient = false, lostAt = T - 899, inFight = true }, T)
check(d.startDefense and d.keep, "em combate depois do prazo: defesa e segura")
-- 11/12: sem bot, no máximo 15 min segurado (antes ficava horas em defesa contando como online)
d = R.decide(c, { hasClient = false, lostAt = T - 900, inFight = true, botActive = true, defenseActive = true }, T)
check(not d.keep and d.stopDefense and d.giveUp and not d.startDefense, "sem bot: 15 min em defesa, desliga e solta")
d = R.decide(c, { hasClient = false, lostAt = T - 900, inFight = true }, T)
check(not d.keep and not d.startDefense, "sem bot: 15 min em combate, nem liga a defesa")
d = R.decide(c, { hasClient = false, lostAt = T - 900, inFight = false, idleFailed = nil }, T)
check(not d.keep and not d.goIdle, "sem bot: 15 min, não segura nem para o idle")
d = R.decide(c, { hasClient = false, lostAt = T - 40 * 60, inFight = true, botActive = true, defenseActive = true, hadBot = true }, T)
check(d.keep and not d.giveUp, "tinha bot: 40 min (30 do bot + 10), ainda segura")
d = R.decide(c, { hasClient = false, lostAt = T - 45 * 60, inFight = true, botActive = true, defenseActive = true, hadBot = true }, T)
check(not d.keep and d.giveUp, "tinha bot: 45 min (30 do bot + 15), solta")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = true, botActive = true, defenseActive = true }, T)
check(not d.startDefense and not d.stopDefense and d.keep, "defesa ligada em combate: continua")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = false, botActive = true, defenseActive = true }, T)
check(d.calmSince == T and not d.stopDefense and d.keep, "saiu do combate: conta a calma")
d = R.decide(c, { hasClient = false, lostAt = T - 20, inFight = false, botActive = true, defenseActive = true, calmSince = T - 5 }, T)
check(d.stopDefense and d.keep, "5 s calmo: desliga defesa, ainda no prazo")
d = R.decide(c, { hasClient = false, lostAt = T - 600, inFight = false, botActive = true, defenseActive = true, calmSince = T - 5 }, T)
check(d.stopDefense and d.keep and d.goIdle, "5 s calmo depois do prazo: desliga defesa e vai para o idle")

-- com bot
d = R.decide(c, { hasClient = false, lostAt = T - 29 * 60, botActive = true, inFight = true }, T)
check(d.keep and not d.stopBot and not d.startDefense, "bot: continua caçando até 30 min")
d = R.decide(c, { hasClient = false, lostAt = T - 30 * 60, botActive = true, inFight = true }, T)
check(d.stopBot and d.startDefense and d.keep, "bot: 30 min, para e em combate vira defesa")
d = R.decide(c, { hasClient = false, lostAt = T - 30 * 60, botActive = true, inFight = false }, T)
check(d.stopBot and d.goIdle and d.keep, "bot: 30 min fora de combate, para e vai para o idle")
d = R.decide(c, { hasClient = false, lostAt = T - 30 * 60, botActive = true, inFight = false, idleFailed = "x" }, T)
check(d.stopBot and not d.keep, "bot: 30 min, idle falhou: solta")

-- textos
check(R.idleRetryLater("Em combate.") == true, "hunt idle recusada em combate: tenta de novo")
check(R.idleRetryLater("sem stamina para a hunt idle") == false, "outro motivo: desiste")
check(R.idleRetryLater(nil) == false, "sem motivo: desiste")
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
CONDITIONID_DEFAULT, CONDITIONID_COMBAT = -1, 0
-- o Canary cria o "em combate" com CONDITIONID_DEFAULT; sem o id, o Lua procura CONDITIONID_COMBAT e não acha
function P:getCondition(t, id) return (self.fight and id == CONDITIONID_DEFAULT) and {} or nil end
P.xp = 1000
function P:getExperience() return self.xp end
local dialogs = {}
function P:showTextDialog(_, t) dialogs[#dialogs + 1] = t end
addEvent = function(f) f() end
function P:sendTextMessage(_, m) self.msgs[#self.msgs + 1] = m end
Player = setmetatable({ setConnectionHold = true }, { __call = function() return P end })
Game = { getPlayers = function() return { P } end }
local started, stopped = {}, {}
local kvs = {}
function P:kv() return { scoped = function() return { get = function(_, k) return kvs[k] end, set = function(_, k, v) kvs[k] = v end } end } end
function P:getLevel() return 50 end
function P:isVip() return false end
function P:getStamina() return 2400 end
function P:getMoney() return 0 end
function P:getBankBalance() return 100000 end
Gerivia.Config = { idle = { minLevel = 8, maxSessionHours = 12, vipMaxSessionHours = 24 } }
Gerivia.IdleAreas = { { id = "a", minLevel = 10, recLevel = 12, suppliesPerHour = 100 }, { id = "b", minLevel = 40, recLevel = 48, suppliesPerHour = 100 }, { id = "c", minLevel = 80, recLevel = 96, suppliesPerHour = 1 } }
local tooHard = {}
Gerivia.IdleCalc = { estimate = function(area) return { xp = area.id == "b" and 900 or 500, risky = false } end,
	comfortable = function(_, area) return not tooHard[area.id] end }
local idleCalls = {}
local idleAnswer = { false, "Esta conta já tem um personagem em hunt idle." }
Gerivia.Idle = { snapshot = function() return {} end, xpRate = function() return 1 end,
	start = function(p, area, hours, group, opts) idleCalls[#idleCalls + 1] = { area = area, hours = hours, auto = opts and opts.auto } return idleAnswer[1], idleAnswer[2] end }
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
check(#idleCalls == 1 and idleCalls[1].area == "b" and idleCalls[1].hours == 12 and idleCalls[1].auto, "guard: tenta a hunt idle na melhor área, 12 h")
check(P.held == false and kvs.idleFalhou and kvs.idleFalhou:find("hunt idle"), "guard: idle recusado, solta e guarda o motivo")
think(1000)
check(#idleCalls == 1, "guard: não tenta de novo")
P.client, P.lost = true, 0
think(1000)
check(P.held and P.msgs[1] and P.msgs[1]:find("modo defesa"), "guard: voltou, avisa o que aconteceu")
events.GeriviaConnectionGuardLogout.onLogout(P)
check(next(Gerivia.ConnectionGuard.players) == nil, "guard: logout limpa")
P.msgs = {}
events.GeriviaConnectionGuardLogin.onLogin(P)
check(P.msgs[1] and P.msgs[1]:find("não pôde ir para a hunt idle") and kvs.idleFalhou == "", "guard: na volta conta por que não foi para o idle")
-- idle aceito
idleAnswer = { true }
P.client, P.lost, P.fight = false, 0, false
now = now + 10; think(1000); now = now + 130; think(1000)
check(#idleCalls == 2 and P.held == true, "guard: foi para a hunt idle (segura até sair)")
-- 10/12 (Lac): a área que mais rende, mas que o personagem não aguenta, fica de fora
do
	local G = Gerivia.ConnectionGuard
	tooHard.b = true
	G.autoIdle(P)
	check(idleCalls[#idleCalls].area == "a", "idle automático pula a área que o personagem não aguenta")
	tooHard.a = true
	G.autoIdle(P)
	check(idleCalls[#idleCalls].area == "a", "nenhuma área confortável: vai para a mais fácil")
	tooHard = {}
	-- 10/12 (Eternal Lyst): com hunt escolhida para o bot, o idle vai para ela (mesmo nome), não para a que mais rende
	Gerivia.IdleAreas[1].name = "Ninho dos Dragões"
	Gerivia.PrivateHunt = { chosen = function() return { id = "dragoes", name = "Ninho dos Dragões" } end }
	G.autoIdle(P)
	check(idleCalls[#idleCalls].area == "a", "idle automático usa a hunt escolhida no bot")
	Gerivia.PrivateHunt = { chosen = function() return { id = "c", name = "C" } end }
	G.autoIdle(P)
	check(idleCalls[#idleCalls].area == "b", "hunt escolhida acima do nível: volta para a melhor área")
	Gerivia.PrivateHunt = nil
end

-- produção 08/12 (Eternal Lyst): a hunt idle recusou "Em combate." e o personagem saiu na hora.
-- Agora segue segurado e tenta de novo; quando aceita, vai para a hunt idle.
events.GeriviaConnectionGuardLogout.onLogout(P)
idleAnswer = { false, "Em combate." }
P.client, P.lost, P.held, P.fight = true, 0, false, false
think(1000)
P.client = false; now = now + 10; think(1000); now = now + 400; think(1000)
local callsBefore = #idleCalls
check(callsBefore >= 3 and P.held == true, "guard: idle recusado em combate, continua segurado")
check(kvs.idleFalhou == "", "guard: em combate não grava motivo de falha")
idleAnswer = { true }
now = now + 1; think(1000)
check(#idleCalls == callsBefore + 1 and P.held == true, "guard: tenta de novo e vai para a hunt idle")

-- bot ligado: volta com resumo em janela
events.GeriviaConnectionGuardLogout.onLogout(P)
P.client, P.lost, P.held, P.msgs = true, 0, false, {}
Gerivia.Bot.active[P:getId()] = { kills = 5 }
think(1000)
P.client = false; think(1000)
check(P.held, "guard: bot ligado, caiu e segue segurado")
Gerivia.Bot.active[P:getId()].kills = 17; P.xp = 4000
now = now + 200; P.client = true; think(1000)
check(dialogs[#dialogs] and dialogs[#dialogs]:find("Criaturas mortas pelo bot: 12") and dialogs[#dialogs]:find("+3000", 1, true), "guard: janela com mortes e XP do período fora")

-- janela só de leitura: texto vai em Latin-1 e sem permissão de escrever
local T = Gerivia.Text
check(T.latin1("Experiência +3000 ção") == "Experi\234ncia +3000 \231\227o", "texto: UTF-8 vira Latin-1")
check(T.latin1("abc") == "abc" and T.latin1("x \226\128\148 y") == "x ? y", "texto: ASCII igual, fora do Latin-1 vira ?")
check(T.latin1("j\225 Latin-1") == "j\225 Latin-1", "texto: Latin-1 inválido como UTF-8 fica igual")
local sent
T.show({ showTextDialog = function(_, id, t, w) sent = { id, t, w } end }, 2160, "Resumo é")
check(sent[1] == 2160 and sent[2] == "Resumo \233" and sent[3] == false, "texto: janela só de leitura")
check(dialogs[#dialogs]:find("Experi\234ncia", 1, true), "guard: janela do bot chega em Latin-1")

check(#dialogs == 2 and dialogs[1]:find("modo defesa", 1, true), "guard: volta do modo defesa também tem resumo")
-- resumo pela janela do cliente: guarda até o hello do HUD
local hudSent = {}
Gerivia.BotHud = { send = function(_, m) hudSent[#hudSent + 1] = m return true end }
local realAddEvent = addEvent
local timers = {}
addEvent = function(f) timers[#timers + 1] = f end
Gerivia.Summary.show(P, { kind = "idle", title = "Resumo da hunt idle", xp = 10, items = { { id = 3031, name = "gold coin", count = 2 } } }, "texto")
check(#hudSent == 1 and hudSent[1].t == "hello", "resumo: pede hello ao HUD")
Gerivia.Summary.flush(P, { "summary" })
check(#hudSent == 2 and hudSent[2].t == "summary" and hudSent[2].kind == "idle" and hudSent[2].items[1].id == 3031, "resumo: sai no hello")
local nd = #dialogs
timers[1]()
check(#dialogs == nd, "resumo: entregue, sem janela de texto depois")
Gerivia.Summary.show(P, { kind = "bot" }, "texto do bot")
timers[2]()
check(#dialogs == nd + 1 and dialogs[#dialogs] == "texto do bot", "resumo: sem hello, cai na janela de texto")
-- cliente antigo: hello sem caps "summary" -> texto na hora
Gerivia.Summary.show(P, { kind = "idle" }, "texto antigo")
Gerivia.Summary.flush(P, nil)
check(#hudSent == 4 and dialogs[#dialogs] == "texto antigo", "resumo: hello sem caps, janela de texto na hora")
local nd2 = #dialogs
timers[3]()
check(#dialogs == nd2, "resumo: sem janela repetida depois de 10 s")
addEvent = realAddEvent

print(string.format("connection_guard: %d ok, %d falhas", ok, fail))
os.exit(fail == 0 and 0 or 1)
