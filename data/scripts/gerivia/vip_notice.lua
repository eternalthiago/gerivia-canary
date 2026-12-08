-- Gerivia: aviso de VIP acabando, com renovação na própria tela (cliente web, opcode 205).
-- Faixas: 3 dias, 1 dia e últimas 6 h (o VIP de boas-vindas só avisa nas últimas 6 h) e uma vez
-- depois que acabou. Cada faixa aparece uma vez por conta para cada data de fim do VIP.
-- O site soma os dias direto no banco: depois que o jogador abre o pagamento, o servidor confere o
-- banco por alguns minutos e relê a conta (player:reloadVip) para o VIP novo valer na hora.
-- Formato das mensagens: gerivia/docs/vip-aviso-protocolo.md

Gerivia = Gerivia or {}
Gerivia.VipNotice = Gerivia.VipNotice or { clients = {}, watch = {}, rate = {} }
local V = Gerivia.VipNotice

V.PROTOCOL_VERSION = 1

local function cfg()
	return Gerivia.Config.vipNotice
end

local function now()
	return os.time()
end

function V.send(player, msg)
	if not cfg().enabled or not player.sendExtendedOpcode then
		return false
	end
	return player:sendExtendedOpcode(cfg().opcode, Gerivia.toJson(msg))
end

-- O que vale é o banco (o site grava lá). Devolve fim do VIP e se é só o de boas-vindas.
function V.accountState(accountId)
	local q = db.storeQuery(string.format(
		"SELECT a.`lastday`, COALESCE(t.`until_at`, 0) AS `trial` FROM `accounts` a LEFT JOIN `gerivia_market_trials` t ON t.`account_id` = a.`id` WHERE a.`id` = %d",
		accountId
	))
	if not q then
		return nil
	end
	local lastday = Result.getNumber(q, "lastday") or 0
	local trialUntil = Result.getNumber(q, "trial") or 0
	Result.free(q)
	-- boas-vindas: o VIP acaba junto com o teste (nada comprado depois). Folga para o arredondamento.
	return { lastday = lastday, trial = trialUntil > 0 and lastday > 0 and lastday <= trialUntil + 3600 }
end

-- Faixa atual (ou nil). "expired" = já acabou há menos de expiredDays.
function V.bandFor(state, t)
	if not state or state.lastday <= 0 then
		return nil
	end
	local left = state.lastday - t
	if left <= 0 then
		return (t - state.lastday) <= cfg().expiredDays * 86400 and "expired" or nil
	end
	local band = nil
	for _, b in ipairs(cfg().bands) do
		if left <= b.seconds then
			band = b.id
		end
	end
	if band and state.trial and band ~= cfg().trialBand then
		return nil
	end
	return band
end

local function store(accountId)
	return kv:scoped("gerivia-account"):scoped(tostring(accountId)):scoped("vip-notice")
end

-- Já mostrou esta faixa para esta data de fim?
function V.alreadyShown(accountId, lastday, band)
	return store(accountId):get(band) == lastday
end

function V.markShown(accountId, lastday, band)
	store(accountId):set(band, lastday)
end

local function busy(player)
	-- não interrompe quem está lutando com as próprias mãos; com o bot do servidor, tanto faz
	if player:getCondition(CONDITION_INFIGHT, CONDITIONID_DEFAULT) == nil then
		return false
	end
	return not (Gerivia.Bot and Gerivia.Bot.active and Gerivia.Bot.active[player:getId()])
end

function V.message(state, band, t)
	local plans = {}
	for i, p in ipairs(cfg().plans) do
		plans[i] = { id = p.id, name = p.name, days = p.days, price = p.priceCents, tag = p.tag, default = p.default or nil }
	end
	return {
		t = "show",
		band = band,
		endsAt = state.lastday,
		left = math.max(0, state.lastday - t),
		trial = state.trial,
		plans = plans,
		benefits = cfg().benefits,
	}
end

-- O VIP do banco cresceu (pagou pelo site): relê a conta de todos os personagens online dela (cada
-- personagem tem a sua cópia da conta em memória) e, se este jogador pediu para renovar, avisa.
function V.renewed(player, state)
	local accountId = player:getAccountId()
	local list = Game and Game.getPlayers and Game.getPlayers() or { player }
	for _, p in ipairs(list) do
		if p:getAccountId() == accountId and p.reloadVip then
			p:reloadVip()
		end
	end
	local c = V.clients[player:getId()]
	V.watch[player:getId()] = nil
	if c then
		c.showing = false
		if c.bought then
			c.bought = false
			V.send(player, { t = "renewed", endsAt = state.lastday })
		end
	end
end

-- Confere e mostra o aviso, se for a hora. Devolve a faixa mostrada.
-- Vai ao banco só perto do fim do VIP: na hora de mostrar uma faixa nova ou a cada recheckSeconds
-- (para quem pagou pelo site, ou depois do prazo do watch, o VIP novo valer sem relogar).
function V.check(player)
	local c = V.clients[player:getId()]
	if not c or now() < c.notBefore then
		return nil
	end
	local accountId = player:getAccountId()
	local t = now()
	local memLastday = player.getVipTime and player:getVipTime() or 0
	local memBand = V.bandFor({ lastday = memLastday }, t)
	if not memBand then
		return nil
	end
	local due = not V.alreadyShown(accountId, memLastday, memBand) and not busy(player)
	if not due and t < (c.nextDbAt or 0) then
		return nil
	end
	c.nextDbAt = t + cfg().recheckSeconds
	local state = V.accountState(accountId)
	if not state then
		return nil
	end
	if state.lastday > memLastday then
		V.renewed(player, state)
		return nil
	end
	if not due then
		return nil
	end
	local band = V.bandFor(state, t)
	if not band or V.alreadyShown(accountId, state.lastday, band) then
		-- faixa que não vale para esta conta (ex.: VIP de boas-vindas com 20 h): não insiste
		V.markShown(accountId, memLastday, memBand)
		return nil
	end
	-- uma janela por vez para a conta (vários personagens online)
	for id, other in pairs(V.clients) do
		if id ~= player:getId() and other.account == accountId and other.showing then
			return nil
		end
	end
	V.markShown(accountId, state.lastday, band)
	c.showing = true
	V.send(player, V.message(state, band, t))
	return band
end

-- Depois de abrir o pagamento: confere o banco a cada volta (até watchMinutes).
function V.checkRenewed(player)
	local w = V.watch[player:getId()]
	if not w then
		return false
	end
	if now() > w.untilAt then
		V.watch[player:getId()] = nil
		return false
	end
	local state = V.accountState(player:getAccountId())
	if not state or state.lastday <= w.lastday then
		return false
	end
	V.renewed(player, state)
	return true
end

function V.forget(id)
	V.clients[id] = nil
	V.watch[id] = nil
	V.rate[id] = nil
end

function V.tick()
	for id in pairs(V.clients) do
		local player = Player(id)
		if not player then
			V.forget(id)
		else
			V.checkRenewed(player)
			V.check(player)
		end
	end
end

local function allowed(player)
	local id = player:getId()
	local second = now()
	local r = V.rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		V.rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= cfg().maxMessagesPerSecond
end

local function validPlan(id)
	for _, p in ipairs(cfg().plans) do
		if p.id == id then
			return p
		end
	end
	return nil
end

-- Mensagens do cliente: hello, close, buy {plan}, bye. O cliente não decide nada: a URL de compra
-- sai daqui com um plano conhecido, e o site confere tudo de novo (conta, personagem, preço).
function V.handle(player, buffer)
	if not cfg().enabled or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return
	end
	local id = player:getId()
	if msg.a == "hello" then
		if not V.clients[id] then
			V.clients[id] = { account = player:getAccountId(), notBefore = now() + cfg().firstCheckSeconds, showing = false }
		end
	elseif msg.a == "close" then
		if V.clients[id] then
			V.clients[id].showing = false
		end
	elseif msg.a == "buy" then
		local c = V.clients[id]
		local plan = type(msg.plan) == "string" and validPlan(msg.plan)
		if not c or not plan then
			return
		end
		local state = V.accountState(player:getAccountId())
		c.bought = true
		V.watch[id] = { lastday = state and state.lastday or 0, untilAt = now() + cfg().watchMinutes * 60 }
		local url = string.format("%s?plano=%s&char=%s&embed=1", cfg().renewUrl, plan.id, V.urlEncode(player:getName()))
		V.send(player, { t = "open", url = url })
	elseif msg.a == "bye" then
		V.forget(id)
	end
end

function V.urlEncode(text)
	return (tostring(text):gsub("[^%w%-_%.~]", function(ch)
		return string.format("%%%02X", string.byte(ch))
	end))
end

local opcodeEvent = CreatureEvent("GeriviaVipNotice")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == cfg().opcode then
		V.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaVipNoticeLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaVipNotice")
	-- só o cliente web responde "hello"; quem não responde nunca recebe o aviso
	V.send(player, { t = "hello", v = V.PROTOCOL_VERSION })
	return true
end
login:register()

local logout = CreatureEvent("GeriviaVipNoticeLogout")
function logout.onLogout(player)
	V.forget(player:getId())
	return true
end
logout:register()

local ticker = GlobalEvent("GeriviaVipNoticeTick")
function ticker.onThink(interval)
	if cfg().enabled then
		V.tick()
	end
	return true
end
ticker:interval(Gerivia.Config.vipNotice.tickSeconds * 1000)
ticker:register()
