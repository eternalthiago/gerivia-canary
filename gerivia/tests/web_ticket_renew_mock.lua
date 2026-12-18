-- Run from repository root: luajit gerivia/tests/web_ticket_renew_mock.lua
-- Renovação do ingresso do cliente web (web_ticket_renew.lua, opcode 208).
local checks = 0
local function check(v, msg) checks = checks + 1; if not v then error("FALHOU: " .. msg, 2) end end

Gerivia = { Config = { webTicketRenew = { enabled = true, opcode = 208, everySeconds = 4 * 3600, validSeconds = 24 * 3600, minGapSeconds = 600, tickSeconds = 60 } } }
local codes, inserts, dbDown = 0, {}, false
db = {
	storeQuery = function(sql)
		if dbDown then return nil end
		assert(sql:find("RANDOM_BYTES%(32%)"), "código do gerador do banco")
		codes = codes + 1
		return { c = string.format("Cod%040d", codes) }
	end,
	query = function(sql) inserts[#inserts + 1] = sql; return true end,
	escapeString = function(s) return "'" .. s .. "'" end,
}
Result = { getString = function(q, k) return q[k] end, free = function() end }
Gerivia.toJson = function(t) return string.format('{"t":"%s","c":"%s"}', t.t, t.c) end
Gerivia.fromJson = function(s) local a = s:match('"a":"(%w+)"'); return a and { a = a } or nil end
local handlers = {}
function CreatureEvent(name) local e = { name = name }; function e:register() handlers[name] = self end; return e end
function GlobalEvent(name) local e = { name = name }; function e:interval() end; function e:register() handlers[name] = self end; return e end
local T = 1000000
os.time = function() return T end
local players = {}
function Player(id) return players[id] end
local function newPlayer(id, acc)
	local p = { id = id, acc = acc, sent = {}, events = {} }
	function p:getId() return self.id end
	function p:getAccountId() return self.acc end
	function p:registerEvent(n) self.events[n] = true end
	function p:sendExtendedOpcode(op, buf) self.sent[#self.sent + 1] = { op = op, buf = buf }; return true end
	players[id] = p
	return p
end
dofile("data/scripts/gerivia/web_ticket_renew.lua")
local W = Gerivia.WebTicketRenew
local op = handlers.GeriviaWebTicketRenew

local p = newPlayer(10, 77)
handlers.GeriviaWebTicketRenewLogin.onLogin(p)
check(p.events.GeriviaWebTicketRenew, "registra o opcode no login")
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 0, "sem pedir, não recebe (entrou com conta e senha, ou bot sem cliente)")
op.onExtendedOpcode(p, 208, '{"a":"want"}')
check(#p.sent == 1 and p.sent[1].op == 208 and p.sent[1].buf:find('"t":"ticket"') and p.sent[1].buf:find("Cod0+1"), "pediu: recebe um ingresso na hora")
local sql = inserts[1]
check(sql:find("SHA2%('Cod0+1', 256%)") and sql:find(", 77, " .. T .. ", " .. (T + 86400) .. ", " .. T .. "%)"), "grava só o SHA-256, da conta, já usado e valendo 24 h")
op.onExtendedOpcode(p, 208, '{"a":"want"}')
check(#p.sent == 1 and #inserts == 1, "pedido repetido em menos de 10 min: não gera outro")
op.onExtendedOpcode(p, 207, '{"a":"want"}')
op.onExtendedOpcode(p, 208, 'lixo')
check(#p.sent == 1, "outro opcode ou mensagem inválida: nada")
T = T + 3 * 3600
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 1, "antes de 4 h: nada")
T = T + 3600
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 2 and p.sent[2].buf:find("Cod0+2"), "a cada 4 h: ingresso novo")
-- banco fora: tenta de novo depois de 10 min, sem mandar nada
dbDown = true
T = T + 4 * 3600
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 2, "banco fora: não manda")
dbDown = false
T = T + 300
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 2, "espera os 10 min")
T = T + 300
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 3, "banco voltou: manda")
-- saiu do jogo
handlers.GeriviaWebTicketRenewLogout.onLogout(p)
check(W.clients[10] == nil, "logout esquece")
T = T + 5 * 3600
handlers.GeriviaWebTicketRenewTick.onThink()
check(#p.sent == 3, "fora do jogo: nada")
-- sumiu sem logout (Player nil): limpa no tick
op.onExtendedOpcode(p, 208, '{"a":"want"}')
players[10] = nil
handlers.GeriviaWebTicketRenewTick.onThink()
check(W.clients[10] == nil, "personagem que sumiu sai da lista")
-- desligado
Gerivia.Config.webTicketRenew.enabled = false
local q = newPlayer(11, 78)
op.onExtendedOpcode(q, 208, '{"a":"want"}')
check(#q.sent == 0, "desligado: não responde")
print("web_ticket_renew_mock: " .. checks .. " verificações OK")
