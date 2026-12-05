-- Teste dos boosts na tela (boost_hud.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/boost_hud_mock.lua <pasta data/scripts>
local root = arg and arg[1] or "data/scripts"

local now = 1800000000
os.time = function()
	return now
end

local handlers = { ev = {}, global = {} }
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		handlers.ev[self.n] = self
	end
	return e
end
function GlobalEvent(n)
	local e = { n = n }
	function e:interval(ms)
		self.ms = ms
	end
	function e:register()
		handlers.global[self.n] = self
	end
	return e
end

dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_boosts.lua")

-- estado falso dos boosts (no servidor vem do kv do personagem)
local kvs = {}
local GB = Gerivia.Boosts
function GB.activeState(player)
	local s = kvs[player.id] or {}
	return { xp = s.xp or { untilTs = 0, pct = 0 }, loot = s.loot or { untilTs = 0, pct = 0 } }
end
function GB.idlePending(player)
	return (kvs[player.id] or {}).idle or 0
end
function GB.botExtraSeconds(player)
	return (kvs[player.id] or {}).bot or 0
end
local used = 0
function GB.use(player, id)
	used = used + 1
	kvs[player.id] = kvs[player.id] or {}
	kvs[player.id].xp = { untilTs = now + 1800, pct = 50 }
	return true
end
Gerivia.BotConfig = { unlimitedOnline = false }
Gerivia.Config = { newbie = { enabled = true, days = 7, xpBonus = 0.5, lootBonus = 0.2 } }
local newbieLeft = {}
function Gerivia.isNewbie(player)
	return (newbieLeft[player.id] or 0) > 0
end
function Gerivia.newbieSecondsLeft(player)
	return newbieLeft[player.id] or 0
end
Gerivia.Events = { current = { xp = 0, loot = 0, active = {} } }
function Gerivia.Events.bonusText(xp, loot)
	return string.format("+%d%% de XP e +%d%% de loot", xp, loot)
end

local players, sent = {}, {}
local function newPlayer(id)
	local p = { id = id, events = {} }
	function p:getId()
		return self.id
	end
	function p:registerEvent(n)
		self.events[n] = true
	end
	function p:sendExtendedOpcode(op, buffer)
		sent[#sent + 1] = { op = op, msg = Gerivia.fromJson(buffer) }
		return true
	end
	players[id] = p
	return p
end
function Player(id)
	return players[id]
end

dofile(root .. "/gerivia/boost_hud.lua")
local H = Gerivia.BoostHud

local failures, checks = 0, 0
local function check(cond, msg)
	checks = checks + 1
	if not cond then
		failures = failures + 1
		print("FALHOU: " .. msg)
	end
end
local function last()
	return sent[#sent] and sent[#sent].msg
end
local function kinds(m)
	local out = {}
	for _, it in ipairs(m and m.list or {}) do
		out[#out + 1] = it.kind
	end
	return table.concat(out, ",")
end
local ev, tick = handlers.ev, function()
	handlers.global.GeriviaBoostHudTick.onThink(3000)
end

local p = newPlayer(100)
-- 1. login manda hello no opcode 204 e registra o evento
ev.GeriviaBoostHudLogin.onLogin(p)
check(p.events.GeriviaBoostHud, "registra o evento do opcode")
check(sent[1] and sent[1].op == 204 and sent[1].msg.t == "hello", "manda hello no opcode 204")
tick()
check(#sent == 1, "sem hello do cliente não manda a lista")

-- 2. hello -> lista vazia
ev.GeriviaBoostHud.onExtendedOpcode(p, 204, '{"a":"hello"}')
check(last().t == "boosts" and #last().list == 0, "lista vazia sem boosts")
local n = #sent
tick()
check(#sent == n, "sem mudança não reenvia")

-- 3. usar boost aparece na hora (embrulho do Boosts.use)
GB.use(p, "xp_30")
check(#sent == n + 1 and kinds(last()) == "xp", "boost de XP aparece logo após usar")
local it = last().list[1]
check(it.left == 1800 and it.title == "Boost de XP +50%", "XP com tempo e título")
-- 4. o tempo passando não reenvia (o cliente conta sozinho)
n = #sent
now = now + 60
tick()
check(#sent == n, "tempo correndo não reenvia")

-- 5. combo: loot junto, idle, bot extra, evento e iniciante
kvs[100].loot = { untilTs = now + 600, pct = 30 }
kvs[100].idle = 25
kvs[100].bot = 7200
Gerivia.Events.current = { xp = 100, loot = 50, active = { { name = "Fim de semana", endsAt = now + 3600 } } }
newbieLeft[100] = 86400
tick()
check(kinds(last()) == "xp,loot,idle,bot,event,newbie", "todos os tipos na ordem: " .. kinds(last()))
local byKind = {}
for _, x in ipairs(last().list) do
	byKind[x.kind] = x
end
check(byKind.idle.badge == "+25%" and byKind.idle.left == nil, "idle sem tempo, com selo")
check(byKind.bot.frozen == true and byKind.bot.left == 7200, "bot extra parado (não conta sozinho)")
check(byKind.event.left == 3600 and byKind.event.title == "Evento Fim de semana", "evento com tempo até acabar")
check(byKind.newbie.left == 86400, "iniciante com tempo")

-- 6. bot ilimitado esconde as horas extras
Gerivia.BotConfig.unlimitedOnline = true
tick()
check(kinds(last()) == "xp,loot,idle,event,newbie", "bot ilimitado: sem horas extras")

-- 7. boost que acaba sai da lista
now = now + 601
tick()
check(kinds(last()) == "xp,idle,event,newbie", "loot acabou e saiu")

-- 8. opcode de outro sistema e JSON inválido
n = #sent
ev.GeriviaBoostHud.onExtendedOpcode(p, 202, '{"a":"get"}')
check(#sent == n, "ignora outro opcode")
check(pcall(ev.GeriviaBoostHud.onExtendedOpcode, p, 204, "lixo{"), "JSON inválido não quebra")

-- 9. limite de pedidos por segundo
now = now + 1
n = #sent
for _ = 1, 10 do
	ev.GeriviaBoostHud.onExtendedOpcode(p, 204, '{"a":"get"}')
end
check(#sent == n + 3, "no máximo 3 pedidos por segundo")

-- 10. logout e personagem sumido
ev.GeriviaBoostHudLogout.onLogout(p)
check(H.clients[100] == nil, "logout limpa")
local p2 = newPlayer(200)
now = now + 1
ev.GeriviaBoostHud.onExtendedOpcode(p2, 204, '{"a":"hello"}')
players[200] = nil
tick()
check(H.clients[200] == nil, "tick esquece personagem que sumiu")

-- 11. recarregar não embrulha duas vezes
dofile(root .. "/gerivia/boost_hud.lua")
dofile(root .. "/gerivia/boost_hud.lua")
used = 0
GB.use(p, "xp_30")
check(used == 1, "use embrulhado uma vez só")

-- 12. boosts.lua carregado depois (ordem alfabética): o tick embrulha a função nova
local p3 = newPlayer(300)
now = now + 1
ev.GeriviaBoostHud.onExtendedOpcode(p3, 204, '{"a":"hello"}')
GB.use = function(player)
	kvs[player.id] = { xp = { untilTs = now + 900, pct = 50 } }
	return true
end
tick()
n = #sent
GB.use(p3, "xp_30")
check(#sent == n + 1 and kinds(last()):sub(1, 3) == "xp,", "use carregado depois também atualiza na hora: " .. kinds(last()))

print(string.format("%d/%d verificações OK", checks - failures, checks))
os.exit(failures == 0 and 0 or 1)
