-- Teste do saldo na tela (balance_hud.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/balance_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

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

-- Mercado falso: carteira por conta e config.
local walletDb = { [7] = { gold = 50000, brl = 1234 } }
local walletQueries = 0
Gerivia.Market = {
	wallet = function(accountId)
		walletQueries = walletQueries + 1
		local w = walletDb[accountId] or { gold = 0, brl = 0 }
		return w.gold, w.brl
	end,
	config = function()
		return { brl_enabled = 0 }
	end,
	deposit = function(player, amount)
		player.bank = player.bank - amount
		walletDb[7].gold = walletDb[7].gold + amount
		return "ok"
	end,
}

local players = {}
local sent = {}
local function newPlayer(id, accountId)
	local p = { id = id, account = accountId, money = 1500, bank = 20000, events = {} }
	function p:getId()
		return self.id
	end
	function p:getAccountId()
		return self.account
	end
	function p:getMoney()
		return self.money
	end
	function p:getBankBalance()
		return self.bank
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

dofile(root .. "/gerivia/balance_hud.lua")
local B = Gerivia.Balance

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

local p = newPlayer(100, 7)
local ev = handlers.ev

-- 1. login manda hello e registra o opcode
ev.GeriviaBalanceLogin.onLogin(p)
check(p.events.GeriviaBalance, "registra o evento do opcode")
check(sent[1] and sent[1].op == 202 and sent[1].msg.t == "hello", "manda hello no opcode 202")

-- 2. sem hello do cliente, o tick não manda nada
handlers.global.GeriviaBalanceTick.onThink(2000)
check(#sent == 1, "não manda saldo para cliente que não pediu")

-- 3. hello do cliente -> saldo completo
ev.GeriviaBalance.onExtendedOpcode(p, 202, '{"a":"hello"}')
local m = last()
check(m and m.t == "balance", "responde com balance")
check(m and m.gold == 1500 and m.bank == 20000, "gold da mochila e do banco")
check(m and m.market == 50000 and m.brl == 1234, "carteira do mercado (gold e centavos)")
check(m and m.brlEnabled == false, "avisa que reais está desligado")

-- 4. outro opcode é ignorado
local n = #sent
ev.GeriviaBalance.onExtendedOpcode(p, 201, '{"a":"get"}')
check(#sent == n, "ignora opcode do bot")

-- 5. tick sem mudança não manda; com mudança manda
handlers.global.GeriviaBalanceTick.onThink(2000)
check(#sent == n, "sem mudança não reenvia")
p.money = 1600
handlers.global.GeriviaBalanceTick.onThink(2000)
check(#sent == n + 1 and last().gold == 1600, "pegou loot: reenvia com gold novo")

-- 6. carteira usa cache (15 s) e relê depois
local q = walletQueries
handlers.global.GeriviaBalanceTick.onThink(2000)
check(walletQueries == q, "carteira em cache dentro de 15 s")
walletDb[7].brl = 5000 -- venda em reais pelo site
now = now + 16
handlers.global.GeriviaBalanceTick.onThink(2000)
check(last().brl == 5000, "relê a carteira depois do cache e manda o saldo em reais novo")

-- 7. depósito pelo jogo atualiza na hora
n = #sent
Gerivia.Market.deposit(p, 5000)
check(#sent == n + 1 and last().bank == 15000 and last().market == 55000, "depósito no mercado atualiza na hora")

-- 8. get força releitura; JSON inválido não quebra
walletDb[7].gold = 1
now = now + 1
ev.GeriviaBalance.onExtendedOpcode(p, 202, '{"a":"get"}')
check(last().market == 1, "get relê a carteira")
local ok = pcall(ev.GeriviaBalance.onExtendedOpcode, p, 202, "lixo{")
check(ok, "JSON inválido é ignorado sem erro")

-- 9. limite de mensagens por segundo
now = now + 1
n = #sent
for _ = 1, 10 do
	ev.GeriviaBalance.onExtendedOpcode(p, 202, '{"a":"get"}')
end
check(#sent == n + 3, "no máximo 3 pedidos por segundo")

-- 10. bye e logout param os envios
now = now + 1
ev.GeriviaBalance.onExtendedOpcode(p, 202, '{"a":"bye"}')
now = now + 1
p.money = 99
n = #sent
handlers.global.GeriviaBalanceTick.onThink(2000)
check(#sent == n, "depois de bye não manda mais")
ev.GeriviaBalance.onExtendedOpcode(p, 202, '{"a":"hello"}')
ev.GeriviaBalanceLogout.onLogout(p)
check(B.clients[100] == nil and B.last[100] == nil, "logout limpa o estado")

-- 11. personagem que sumiu sem logout é esquecido no tick
local p2 = newPlayer(200, 8)
now = now + 1
ev.GeriviaBalance.onExtendedOpcode(p2, 202, '{"a":"hello"}')
players[200] = nil
handlers.global.GeriviaBalanceTick.onThink(2000)
check(B.clients[200] == nil, "tick esquece personagem que não existe mais")

-- 12. recarregar o script não embrulha duas vezes
local calls = 0
Gerivia.Market.withdraw = function()
	calls = calls + 1
	return "ok"
end
dofile(root .. "/gerivia/balance_hud.lua")
dofile(root .. "/gerivia/balance_hud.lua")
Gerivia.Market.withdraw(p, 1)
check(calls == 1, "withdraw embrulhado uma vez só")

print(string.format("%d/%d verificações OK", checks - failures, checks))
os.exit(failures == 0 and 0 or 1)
