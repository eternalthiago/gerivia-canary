-- Gerivia: renova o ingresso do cliente web enquanto o personagem está no jogo (opcode 208, 18/12/2026).
-- O site entrega um ingresso de uso único (#t=...) que o servidor aceita de novo nas reconexões, mas
-- só até 24 h depois de criado (iologindata.cpp). Quem deixava o cliente aberto caçando mais de 24 h
-- via "senha expirada" ao reconectar depois de um reinício do servidor ou de uma queda.
-- O cliente que entrou pelo site manda {"a":"want"}; o servidor responde {"t":"ticket","c":<código>}
-- logo e a cada everySeconds. O código novo entra no lugar do antigo no cliente (memória, arquivo e
-- sessionStorage da aba). Cada ingresso novo já nasce "usado" (vale para reconectar, não para outra
-- conta) e vale validSeconds. Quem entrou com conta e senha não pede e não recebe.

Gerivia = Gerivia or {}
Gerivia.WebTicketRenew = Gerivia.WebTicketRenew or { clients = {} }
local W = Gerivia.WebTicketRenew

local function cfg()
	return Gerivia.Config.webTicketRenew
end

local function now()
	return os.time()
end

-- Código novo (43 caracteres base64url) do gerador seguro do banco (RANDOM_BYTES), gravado só como
-- SHA-256, igual ao ingresso do site. Devolve o código ou nil.
function W.issue(accountId, t)
	local q = db.storeQuery("SELECT REPLACE(REPLACE(REPLACE(TO_BASE64(RANDOM_BYTES(32)), '+', '-'), '/', '_'), '=', '') AS `c`")
	if not q then
		return nil
	end
	local code = Result.getString(q, "c")
	Result.free(q)
	if type(code) ~= "string" or not code:match("^[%w_%-]+$") or #code < 32 or #code > 128 then
		return nil
	end
	local ok = db.query(string.format(
		"INSERT INTO `gerivia_web_tickets` (`id`, `account_id`, `created_at`, `expires`, `used_at`) VALUES (SHA2(%s, 256), %d, %d, %d, %d)",
		db.escapeString(code), accountId, t, t + cfg().validSeconds, t
	))
	return ok and code or nil
end

function W.send(player, t)
	local c = W.clients[player:getId()]
	if not c or (c.sentAt and t - c.sentAt < cfg().minGapSeconds) then
		return false
	end
	local code = W.issue(player:getAccountId(), t)
	if not code then
		c.nextAt = t + cfg().minGapSeconds -- banco falhou: tenta de novo depois
		return false
	end
	c.sentAt, c.nextAt = t, t + cfg().everySeconds
	return player:sendExtendedOpcode(cfg().opcode, Gerivia.toJson({ t = "ticket", c = code }))
end

function W.handle(player, buffer)
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or msg.a ~= "want" then
		return
	end
	local id = player:getId()
	W.clients[id] = W.clients[id] or {}
	W.send(player, now())
end

function W.tick()
	local t = now()
	for id, c in pairs(W.clients) do
		local player = Player(id)
		if not player then
			W.clients[id] = nil
		elseif c.nextAt and t >= c.nextAt then
			W.send(player, t)
		end
	end
end

local opcodeEvent = CreatureEvent("GeriviaWebTicketRenew")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == cfg().opcode and cfg().enabled then
		W.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaWebTicketRenewLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaWebTicketRenew")
	return true
end
login:register()

local logout = CreatureEvent("GeriviaWebTicketRenewLogout")
function logout.onLogout(player)
	W.clients[player:getId()] = nil
	return true
end
logout:register()

local ticker = GlobalEvent("GeriviaWebTicketRenewTick")
function ticker.onThink(interval)
	if cfg().enabled then
		W.tick()
	end
	return true
end
ticker:interval(Gerivia.Config.webTicketRenew.tickSeconds * 1000)
ticker:register()
