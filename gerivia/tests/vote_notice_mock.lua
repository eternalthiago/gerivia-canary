-- Teste do aviso "vote hoje" (vote_notice.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/vote_notice_mock.lua <pasta data/scripts>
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

-- banco falso: gerivia_vote_last
local lastVote = {}
local queries = 0
db = {
	storeQuery = function(sql)
		queries = queries + 1
		local id = tonumber(sql:match("`account_id` = (%d+)"))
		assert(sql:find("gerivia_vote_last", 1, true), "consulta a tabela certa")
		if not lastVote[id] then
			return false
		end
		return { voted_at = lastVote[id] }
	end,
}
Result = {
	getNumber = function(r, col)
		return r[col]
	end,
	free = function() end,
}

dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_config.lua")

local players = {}
local sent = {}
local function newPlayer(id, accountId)
	local p = { id = id, account = accountId, events = {} }
	function p:getId()
		return self.id
	end
	function p:getAccountId()
		return self.account
	end
	function p:registerEvent(n)
		self.events[n] = true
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

dofile(root .. "/gerivia/vote_notice.lua")
local V = Gerivia.VoteNotice
local C = Gerivia.Config.voteNotice

local fails = 0
local function check(cond, label)
	if cond then
		print("ok   " .. label)
	else
		fails = fails + 1
		print("FALHA " .. label)
	end
end
local function lastSent()
	return sent[#sent]
end
local function tick(seconds)
	now = now + seconds
	handlers.global.GeriviaVoteNoticeTick:onThink(C.tickSeconds * 1000)
end
local function fromClient(p, msg)
	handlers.ev.GeriviaVoteNotice.onExtendedOpcode(p, C.opcode, Gerivia.toJson(msg))
end

check(C.opcode == 206, "opcode 206 (205 é o aviso de VIP)")
check(handlers.global.GeriviaVoteNoticeTick.ms == C.tickSeconds * 1000, "relógio registrado")

-- 1. login: hello; sem resposta do cliente, nada acontece
local a = newPlayer(1, 7)
handlers.ev.GeriviaVoteNoticeLogin.onLogin(a)
check(a.events.GeriviaVoteNotice, "registra o evento do opcode")
check(lastSent().msg.t == "hello" and lastSent().msg.v == 1 and lastSent().op == 206, "manda hello no login")
local before = #sent
tick(60)
check(#sent == before and queries == 0, "cliente que não respondeu (bot sem cliente) não recebe nem consulta")

-- 2. nunca votou: mostra depois do firstCheckSeconds, uma vez só
fromClient(a, { a = "hello" })
tick(1)
check(#sent == before, "espera firstCheckSeconds depois do login")
tick(C.firstCheckSeconds)
check(lastSent().msg.t == "show" and lastSent().msg.url == "https://gerivia.com/votar", "nunca votou: show com o endereço do /votar")
local shows = #sent
tick(C.recheckSeconds + 1)
check(#sent == shows, "não repete o show (só manda quando muda)")

-- 3. vota pelo site: no clique, confere a cada watchSeconds; some com hide voted=true
fromClient(a, { a = "open" })
local q0 = queries
tick(C.tickSeconds)
check(queries == q0 + 1, "depois do clique em Votar confere logo")
lastVote[7] = now - 5
tick(C.tickSeconds)
check(lastSent().msg.t == "hide" and lastSent().msg.voted == true, "votou: hide voted=true")
local q1 = queries
tick(C.tickSeconds)
check(queries == q1, "depois do voto volta ao ritmo normal (sem watch)")

-- 4. volta na hora exata em que libera o voto de novo
now = lastVote[7] + DAY - 30
tick(0)
local beforeDue = #sent
tick(C.tickSeconds)
check(#sent == beforeDue, "ainda dentro das 24 h: nada")
tick(C.tickSeconds)
check(lastSent().msg.t == "show", "24 h depois do voto o aviso volta (sem esperar os 10 min)")

-- 5. fechar no X: some por snoozeSeconds e volta se ainda não votou
fromClient(a, { a = "close" })
local afterClose = #sent
tick(C.snoozeSeconds - 60)
check(#sent == afterClose, "fechou: não volta antes de snoozeSeconds")
tick(60 + C.tickSeconds)
check(lastSent().msg.t == "show", "fechou e não votou: volta depois de snoozeSeconds")

-- 6. votou enquanto estava fechado: não manda hide à toa
fromClient(a, { a = "close" })
lastVote[7] = now
local quiet = #sent
tick(C.snoozeSeconds + C.tickSeconds)
check(#sent == quiet, "fechado e votou: nada a mandar")

-- 7. hello de novo (cliente recarregou) reenvia o show
local b = newPlayer(2, 8)
handlers.ev.GeriviaVoteNoticeLogin.onLogin(b)
fromClient(b, { a = "hello" })
tick(C.firstCheckSeconds + C.tickSeconds)
check(lastSent().to == 2 and lastSent().msg.t == "show", "outra conta sem voto: show")
fromClient(b, { a = "hello" })
tick(C.firstCheckSeconds + C.tickSeconds)
check(lastSent().to == 2 and lastSent().msg.t == "show", "hello de novo (reconectou) com o aviso valendo: manda show de novo")
-- faixa escondida pelo voto; o banco muda (voto apagado, outra conta) e o cliente reconecta: confere logo
lastVote[8] = now + C.recheckSeconds
tick(C.recheckSeconds)
check(lastSent().to == 2 and lastSent().msg.t == "hide", "votou: hide")
lastVote[8] = nil
fromClient(b, { a = "hello" })
local nb = #sent
tick(C.firstCheckSeconds + C.tickSeconds)
check(#sent == nb + 1 and lastSent().msg.t == "show", "reconectou: confere o banco em firstCheckSeconds, sem esperar recheckSeconds")

-- 8. validação: lixo, mensagem sem a, limite por segundo
local n = #sent
handlers.ev.GeriviaVoteNotice.onExtendedOpcode(b, C.opcode, "{nao e json")
fromClient(b, { x = 1 })
fromClient(b, { a = 5 })
check(#sent == n, "mensagens inválidas são ignoradas")
local c = newPlayer(3, 9)
for _ = 1, C.maxMessagesPerSecond do
	fromClient(c, { a = "close" })
end
fromClient(c, { a = "hello" })
check(V.clients[3] == nil, "acima de maxMessagesPerSecond no mesmo segundo é ignorado")
handlers.ev.GeriviaVoteNotice.onExtendedOpcode(c, 205, Gerivia.toJson({ a = "hello" }))
check(V.clients[3] == nil, "outro opcode não entra aqui")

-- 9. logout e jogador que sumiu
handlers.ev.GeriviaVoteNoticeLogout.onLogout(b)
check(V.clients[2] == nil, "logout esquece o cliente")
players[1] = nil
tick(C.tickSeconds)
check(V.clients[1] == nil, "jogador que saiu sem logout é esquecido no tick")

-- 10. desligado: nada sai
C.enabled = false
local off = #sent
check(V.send(c, { t = "show" }) == false and #sent == off, "desligado não manda nada")
C.enabled = true

print(fails == 0 and "tudo certo" or (fails .. " falha(s)"))
os.exit(fails == 0 and 0 or 1)
