-- Teste do aviso de VIP acabando (vip_notice.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/vip_notice_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now = 1800000000
os.time = function()
	return now
end
local DAY = 86400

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
CONDITION_INFIGHT, CONDITIONID_DEFAULT = 1, 0

-- banco falso: accounts.lastday e gerivia_market_trials
local accounts = { [7] = { lastday = 0 }, [8] = { lastday = 0 } }
local trials = {}
local queries = {}
db = {
	storeQuery = function(sql)
		queries[#queries + 1] = sql
		local id = tonumber(sql:match("a%.`id` = (%d+)"))
		local a = accounts[id]
		if not a then
			return false
		end
		return { lastday = a.lastday, trial = trials[id] or 0 }
	end,
}
Result = {
	getNumber = function(r, col)
		return r[col]
	end,
	free = function() end,
}
-- KV falso com scoped
local function newKv(data)
	local k = {}
	function k:scoped(name)
		data[name] = data[name] or {}
		return newKv(data[name])
	end
	function k:get(name)
		return data[name]
	end
	function k:set(name, v)
		data[name] = v
	end
	return k
end
local kvData = {}
kv = newKv(kvData)

dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_config.lua")

local players = {}
local sent = {}
local function newPlayer(id, accountId, name)
	local p = { id = id, account = accountId, name = name or "Sir Ação", events = {}, fight = false, reloads = 0 }
	function p:getId()
		return self.id
	end
	function p:getAccountId()
		return self.account
	end
	function p:getName()
		return self.name
	end
	function p:registerEvent(n)
		self.events[n] = true
	end
	function p:getCondition(kind)
		return (kind == CONDITION_INFIGHT and self.fight) and {} or nil
	end
	function p:reloadVip()
		self.reloads = self.reloads + 1
		self.mem = nil
	end
	function p:getVipTime()
		return self.mem or accounts[self.account].lastday
	end
	function p:sendExtendedOpcode(op, buffer)
		sent[#sent + 1] = { op = op, to = self.id, msg = Gerivia.fromJson(buffer) }
		return true
	end
	players[id] = p
	return p
end
function Player(id)
	return players[id]
end
Game = {
	getPlayers = function()
		local out = {}
		for _, p in pairs(players) do
			out[#out + 1] = p
		end
		return out
	end,
}

dofile(root .. "/gerivia/vip_notice.lua")
local V = Gerivia.VipNotice
local ev = handlers.ev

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
local function count(t)
	local n = 0
	for _, s in ipairs(sent) do
		if s.msg.t == t then
			n = n + 1
		end
	end
	return n
end
local function op(p, msg)
	ev.GeriviaVipNotice.onExtendedOpcode(p, 205, msg)
end
local function tick(seconds)
	now = now + (seconds or 20)
	handlers.global.GeriviaVipNoticeTick.onThink(20000)
end

-- 0. faixas
check(V.bandFor({ lastday = now + 5 * DAY }, now) == nil, "5 dias: sem aviso")
check(V.bandFor({ lastday = now + 3 * DAY }, now) == "3d", "3 dias: faixa 3d")
check(V.bandFor({ lastday = now + 20 * 3600 }, now) == "1d", "20 h: faixa 1d")
check(V.bandFor({ lastday = now + 2 * 3600 }, now) == "6h", "2 h: faixa 6h")
check(V.bandFor({ lastday = now - DAY }, now) == "expired", "acabou ontem: expired")
check(V.bandFor({ lastday = now - 8 * DAY }, now) == nil, "acabou há 8 dias: nada")
check(V.bandFor({ lastday = 0 }, now) == nil, "nunca teve VIP: nada")
check(V.bandFor({ lastday = now + 20 * 3600, trial = true }, now) == nil, "boas-vindas com 20 h: nada")
check(V.bandFor({ lastday = now + 3 * 3600, trial = true }, now) == "6h", "boas-vindas nas últimas 6 h: avisa")

-- 1. login manda hello; cliente sem hello nunca recebe aviso
accounts[7].lastday = now + 2 * DAY + 3600
local p = newPlayer(100, 7)
ev.GeriviaVipNoticeLogin.onLogin(p)
check(p.events.GeriviaVipNotice, "registra o evento do opcode")
check(last().t == "hello" and last().v == 1 and sent[1].op == 205, "login manda hello no 205")
tick()
check(count("show") == 0, "sem hello do cliente, sem aviso")

-- 2. com hello, espera os segundos do login e mostra a faixa 3d uma vez
op(p, '{"a":"hello"}')
V.tick()
check(count("show") == 0, "não mostra logo no login")
tick(11)
local m = last()
check(m.t == "show" and m.band == "3d", "mostra a faixa 3d")
check(m.endsAt == accounts[7].lastday and m.left == accounts[7].lastday - now, "manda fim e segundos restantes")
check(#m.plans == 3 and m.plans[2].id == "vip-90" and m.plans[2].default == true and m.plans[1].price == 999, "manda os planos com preço")
check(#m.benefits == 3 and m.trial == false, "manda benefícios e trial=false")
tick()
check(count("show") == 1, "não repete a mesma faixa")

-- 3. relogar não repete; mudar de faixa mostra de novo
ev.GeriviaVipNoticeLogout.onLogout(p)
check(V.clients[100] == nil, "logout esquece o cliente")
ev.GeriviaVipNoticeLogin.onLogin(p)
op(p, '{"a":"hello"}')
tick(11)
check(count("show") == 1, "relogar não repete a faixa já vista")
now = accounts[7].lastday - 20 * 3600
op(p, '{"a":"close"}')
tick()
check(last().t == "show" and last().band == "1d" and count("show") == 2, "online, entra na faixa 1d e avisa")

-- 4. em combate sem bot espera; com bot do servidor mostra
now = accounts[7].lastday - 3 * 3600
p.fight = true
op(p, '{"a":"close"}')
tick()
check(count("show") == 2, "em combate (sem bot) espera")
Gerivia.Bot = { active = { [100] = {} } }
tick()
check(last().band == "6h" and count("show") == 3, "com o bot do servidor lutando, mostra")
Gerivia.Bot = nil
p.fight = false

-- 5. comprar: plano inválido é ignorado; válido devolve a URL e passa a conferir o banco
local before = #sent
op(p, '{"a":"buy","plan":"vip-9999"}')
op(p, '{"a":"buy","plan":5}')
check(#sent == before, "plano desconhecido ou de tipo errado é ignorado")
now = now + 1
op(p, '{"a":"buy","plan":"vip-90"}')
check(last().t == "open" and last().url == "https://gerivia.com/vip/renovar?plano=vip-90&char=Sir%20A%C3%A7%C3%A3o&embed=1", "URL de renovação com plano e personagem: " .. tostring(last().url))
tick()
check(p.reloads == 0 and count("renewed") == 0, "sem pagamento, não relê")
accounts[7].lastday = accounts[7].lastday + 90 * DAY
tick()
check(p.reloads == 1 and last().t == "renewed" and last().endsAt == accounts[7].lastday, "pagamento caiu: relê a conta e avisa renovado")
tick()
check(p.reloads == 1 and count("renewed") == 1, "avisa renovado uma vez")

-- 6. a conferência do banco tem prazo; pagou depois: relê na conferência de 5 em 5 min
local alt = newPlayer(101, 7, "Segundo") -- outro personagem da conta (revezamento), sem cliente
now = accounts[7].lastday - 2 * DAY
op(p, '{"a":"close"}')
op(p, '{"a":"buy","plan":"vip-30"}')
tick(31 * 60)
check(V.watch[100] == nil, "para de conferir depois do prazo")
local r1, r2 = p.reloads, alt.reloads
p.mem, alt.mem = accounts[7].lastday, accounts[7].lastday -- a conta em memória fica velha
accounts[7].lastday = accounts[7].lastday + 30 * DAY
tick(301)
check(p.reloads == r1 + 1 and last().t == "renewed", "pagou depois do prazo: relê e avisa renovado")
check(alt.reloads == r2 + 1, "relê também os outros personagens online da conta")
players[101] = nil

-- 7. VIP acabado: avisa uma vez no login
accounts[7].lastday = now - 2 * DAY
ev.GeriviaVipNoticeLogout.onLogout(p)
ev.GeriviaVipNoticeLogin.onLogin(p)
op(p, '{"a":"hello"}')
tick(11)
check(last().band == "expired" and last().left == 0, "VIP acabado: aviso expired")

-- 8. dois personagens da mesma conta: uma janela só
accounts[8].lastday = now + 2 * DAY
local a = newPlayer(200, 8, "Ana")
local b = newPlayer(201, 8, "Bia")
for _, x in ipairs({ a, b }) do
	ev.GeriviaVipNoticeLogin.onLogin(x)
	op(x, '{"a":"hello"}')
end
local shows = count("show")
tick(11)
check(count("show") == shows + 1, "conta com dois personagens online recebe um aviso só")

-- 9. boas-vindas (24 h): só nas últimas 6 h
trials[8] = now + 20 * 3600
accounts[8].lastday = now + 20 * 3600
check(V.bandFor(V.accountState(8), now) == nil, "boas-vindas com 20 h restantes: sem aviso")
check(V.accountState(8).trial == true, "lê o teste de boas-vindas no banco")
accounts[8].lastday = trials[8] + 30 * DAY
check(V.accountState(8).trial == false, "comprou depois do teste: não é mais boas-vindas")

-- 9b. boas-vindas fora da faixa não vai ao banco a cada volta
local trialP = newPlayer(400, 8, "Cid")
trials[8] = now + 20 * 3600
accounts[8].lastday = now + 20 * 3600
for _, x in ipairs({ a, b }) do
	ev.GeriviaVipNoticeLogout.onLogout(x)
end
ev.GeriviaVipNoticeLogin.onLogin(trialP)
op(trialP, '{"a":"hello"}')
local shows9 = count("show")
tick(11)
local q1 = #queries
tick()
tick()
check(#queries == q1 and count("show") == shows9, "boas-vindas com 20 h: sem aviso e sem consultar o banco de novo")

-- 9c. memória velha (comprou pelo site online): relê a conta e não mostra a faixa velha
local stale = newPlayer(500, 9, "Dan")
accounts[9] = { lastday = now + 60 * DAY }
stale.mem = now + 2 * DAY
ev.GeriviaVipNoticeLogin.onLogin(stale)
op(stale, '{"a":"hello"}')
local shows9c = count("show")
tick(11)
check(stale.reloads == 1 and count("show") == shows9c, "VIP comprado pelo site: relê a conta, sem aviso")
tick()
check(stale.reloads == 1, "relê uma vez só")

-- 10. mensagens erradas não quebram e há limite por segundo
check(pcall(op, p, "lixo{"), "JSON inválido não quebra")
check(pcall(op, p, '{"a":3}'), "ação de tipo errado não quebra")
local c = newPlayer(300, 7)
ev.GeriviaVipNoticeLogin.onLogin(c)
for _ = 1, 10 do
	op(c, '{"a":"hello"}')
end
op(c, '{"a":"buy","plan":"vip-30"}')
check(V.watch[300] == nil, "passou do limite por segundo: ignora")

-- 11. SQL só com números
for _, q in ipairs(queries) do
	check(not q:find("Sir") and not q:find("'"), "SQL sem texto do jogador")
end

print(string.format("vip_notice: %d checks, %d falhas", checks, failures))
os.exit(failures == 0 and 0 or 1)
