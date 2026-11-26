-- Gerivia: saldo do jogador sempre na tela do cliente web.
-- Mostra o gold (mochila + banco do personagem), o gold da carteira do mercado e o saldo em
-- reais da carteira (gerivia_wallets.brl_cents). Canal JSON no extended opcode 202.
-- Formato das mensagens: gerivia/docs/saldo-protocolo.md

Gerivia = Gerivia or {}
Gerivia.Balance = Gerivia.Balance or { clients = {}, last = {}, wallet = {}, rate = {} }
local B = Gerivia.Balance

B.PROTOCOL_VERSION = 1
B.Config = B.Config or {
	enabled = true,
	opcode = 202,
	checkEveryMs = 2000, -- confere mochila/banco e manda só se mudou
	walletEverySeconds = 15, -- relê a carteira (o site também mexe nela)
	maxMessagesPerSecond = 3,
}

local function nowSeconds()
	return os.time()
end

function B.send(player, msg)
	if not B.Config.enabled or not player.sendExtendedOpcode then
		return false
	end
	return player:sendExtendedOpcode(B.Config.opcode, Gerivia.toJson(msg))
end

-- Carteira do mercado (por conta), com cache curto para não ir ao banco a cada conferida.
function B.walletOf(accountId, force)
	local now = nowSeconds()
	local w = B.wallet[accountId]
	if force or not w or now - w.at >= B.Config.walletEverySeconds then
		local gold, brl = 0, 0
		if Gerivia.Market and Gerivia.Market.wallet then
			gold, brl = Gerivia.Market.wallet(accountId)
		end
		w = { gold = gold or 0, brl = brl or 0, at = now }
		B.wallet[accountId] = w
	end
	return w
end

local brlEnabledCache = { value = false, at = -math.huge }
local function brlEnabled()
	local now = nowSeconds()
	if now - brlEnabledCache.at >= 60 then
		local cfg = Gerivia.Market and Gerivia.Market.config and Gerivia.Market.config() or {}
		brlEnabledCache = { value = (tonumber(cfg.brl_enabled) or 0) == 1, at = now }
	end
	return brlEnabledCache.value
end

function B.snapshot(player, forceWallet)
	local w = B.walletOf(player:getAccountId(), forceWallet)
	return {
		t = "balance",
		gold = player:getMoney(),
		bank = player:getBankBalance(),
		market = w.gold,
		brl = w.brl,
		brlEnabled = brlEnabled(),
	}
end

local function key(s)
	return table.concat({ s.gold, s.bank, s.market, s.brl, tostring(s.brlEnabled) }, ":")
end

-- Manda o saldo se mudou desde o último envio (ou sempre, com force).
function B.refresh(player, force, forceWallet)
	local id = player:getId()
	if not B.clients[id] then
		return false
	end
	local s = B.snapshot(player, forceWallet)
	local k = key(s)
	if not force and B.last[id] == k then
		return false
	end
	B.last[id] = k
	return B.send(player, s)
end

-- Depois de mexer na carteira pelo jogo, atualiza na hora em vez de esperar o cache.
function B.walletChanged(player)
	if player then
		B.wallet[player:getAccountId()] = nil
		B.refresh(player, false, true)
	end
end

function B.tick()
	for id in pairs(B.clients) do
		local player = Player(id)
		if player then
			B.refresh(player)
		else
			B.forget(id)
		end
	end
end

function B.forget(id)
	B.clients[id] = nil
	B.last[id] = nil
	B.rate[id] = nil
end

local function allowed(player)
	local id = player:getId()
	local second = nowSeconds()
	local r = B.rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		B.rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= B.Config.maxMessagesPerSecond
end

function B.handle(player, buffer)
	if not B.Config.enabled or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return
	end
	if msg.a == "hello" or msg.a == "get" then
		B.clients[player:getId()] = true
		B.refresh(player, true, msg.a == "get")
	elseif msg.a == "bye" then
		B.forget(player:getId())
	end
end

-- Operações do mercado no jogo que mexem na carteira: atualiza o saldo logo depois.
-- (refaz o embrulho se a lib do mercado foi recarregada e trocou as funções)
local M = Gerivia.Market
if M then
	M._balanceWrapped = M._balanceWrapped or {}
	for _, name in ipairs({ "deposit", "withdraw", "buy", "bid", "cancel" }) do
		local current = M[name]
		if type(current) == "function" and M._balanceWrapped[name] ~= current then
			local original = current
			local wrapped = function(player, ...)
				local r1, r2, r3 = original(player, ...)
				B.walletChanged(player)
				return r1, r2, r3
			end
			M._balanceWrapped[name] = wrapped
			M[name] = wrapped
		end
	end
end

local opcodeEvent = CreatureEvent("GeriviaBalance")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == B.Config.opcode then
		B.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaBalanceLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaBalance")
	-- avisa o cliente que o servidor manda o saldo; o cliente responde com "hello"
	B.send(player, { t = "hello", v = B.PROTOCOL_VERSION })
	return true
end
login:register()

local logout = CreatureEvent("GeriviaBalanceLogout")
function logout.onLogout(player)
	B.forget(player:getId())
	return true
end
logout:register()

local ticker = GlobalEvent("GeriviaBalanceTick")
function ticker.onThink(interval)
	B.tick()
	return true
end
ticker:interval(B.Config.checkEveryMs)
ticker:register()
