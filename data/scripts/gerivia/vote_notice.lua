-- Gerivia: aviso "vote hoje" no cliente web (opcode 206, 11/12/2026).
-- Quem não votou no TopIdle nas últimas 24 h vê uma faixa com o botão Votar (abre gerivia.com/votar).
-- Os votos ficam no banco do portal; o site grava a hora do último voto da conta em gerivia_vote_last.
-- O servidor lê no login e a cada recheckSeconds (a cada watchSeconds logo depois do clique em Votar)
-- e manda "show" ou "hide" só quando muda. Vale por conta, como a faixa do site.
-- Formato das mensagens: gerivia/docs/voto-aviso-protocolo.md

Gerivia = Gerivia or {}
Gerivia.VoteNotice = Gerivia.VoteNotice or { clients = {}, rate = {} }
local V = Gerivia.VoteNotice

V.PROTOCOL_VERSION = 1

local function cfg()
	return Gerivia.Config.voteNotice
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

-- Hora do último voto da conta (0 = nunca votou; o storeQuery não separa "sem linha" de erro).
function V.lastVote(accountId)
	local q = db.storeQuery(string.format("SELECT `voted_at` FROM `gerivia_vote_last` WHERE `account_id` = %d", accountId))
	if not q then
		return 0
	end
	local last = Result.getNumber(q, "voted_at") or 0
	Result.free(q)
	return last
end

-- Já pode votar de novo?
function V.due(last, t)
	return t - (last or 0) >= cfg().windowSeconds
end

-- Confere o banco (quando for a hora) e avisa o cliente se mudou. Devolve true/false (mostrando ou não).
function V.check(player)
	local c = V.clients[player:getId()]
	local t = now()
	if not c or t < c.nextAt then
		return c and c.shown or false
	end
	local watching = c.watchUntil and t < c.watchUntil
	c.nextAt = t + (watching and cfg().watchSeconds or cfg().recheckSeconds)
	local last = V.lastVote(player:getAccountId())
	local due = V.due(last, t)
	if not due then
		-- votou: volta ao ritmo normal e confere de novo na hora exata em que o voto libera
		c.watchUntil = nil
		c.nextAt = math.min(t + cfg().recheckSeconds, last + cfg().windowSeconds)
	end
	local show = due and t >= (c.snoozeUntil or 0)
	if show ~= c.shown then
		c.shown = show
		if show then
			V.send(player, { t = "show", url = cfg().url })
		else
			V.send(player, { t = "hide", voted = not due })
		end
	end
	return show
end

function V.forget(id)
	V.clients[id] = nil
	V.rate[id] = nil
end

function V.tick()
	for id in pairs(V.clients) do
		local player = Player(id)
		if not player then
			V.forget(id)
		else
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

-- Mensagens do cliente: hello, open (clicou em Votar), close (fechou no X), bye.
function V.handle(player, buffer)
	if not cfg().enabled or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return
	end
	local id = player:getId()
	local c = V.clients[id]
	local t = now()
	if msg.a == "hello" then
		if not c then
			V.clients[id] = { nextAt = t + cfg().firstCheckSeconds, shown = false }
		else
			-- cliente reconectou ou recarregou com o personagem ainda no jogo: a tela nova começa sem a
			-- faixa, então confere o banco logo e manda de novo se ainda valer
			c.shown = false
			c.nextAt = math.min(c.nextAt, t + cfg().firstCheckSeconds)
		end
	elseif msg.a == "open" then
		if c then
			c.watchUntil = t + cfg().watchMinutes * 60
			c.nextAt = math.min(c.nextAt, t + cfg().watchSeconds)
		end
	elseif msg.a == "close" then
		if c and c.shown then
			c.shown = false
			c.snoozeUntil = t + cfg().snoozeSeconds
			c.nextAt = math.min(c.nextAt, c.snoozeUntil)
		end
	elseif msg.a == "bye" then
		V.forget(id)
	end
end

local opcodeEvent = CreatureEvent("GeriviaVoteNotice")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == cfg().opcode then
		V.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaVoteNoticeLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaVoteNotice")
	-- só o cliente web responde "hello"; quem não responde (bot sem cliente) nunca recebe o aviso
	V.send(player, { t = "hello", v = V.PROTOCOL_VERSION })
	return true
end
login:register()

local logout = CreatureEvent("GeriviaVoteNoticeLogout")
function logout.onLogout(player)
	V.forget(player:getId())
	return true
end
logout:register()

local ticker = GlobalEvent("GeriviaVoteNoticeTick")
function ticker.onThink(interval)
	if cfg().enabled then
		V.tick()
	end
	return true
end
ticker:interval(Gerivia.Config.voteNotice.tickSeconds * 1000)
ticker:register()
