-- Gerivia: chamados de suporte pelo jogo (engrenagem > Abrir chamado, tela "support" do painel 203).
--
-- O jogo não fala com o banco do site. Duas tabelas no banco do jogo fazem a ponte:
--   gerivia_support_inbox    o jogo grava aqui o chamado novo (ticket_id = 0) ou a resposta a um chamado;
--                            o site importa a cada 20 s e preenche imported_at, ticket_id e result.
--   gerivia_support_tickets  o site mantém aqui o espelho dos chamados da conta (status e últimas
--                            mensagens públicas). unread = resposta nova da equipe; notified = 0 até o
--                            jogador receber o aviso no jogo.
-- O mesmo SQL das tabelas está no site (src/realms/adapters/canary-support.js).
-- Contexto enviado junto com o chamado: nível, vocação, posição, versão do cliente e se o bot estava ligado.

Gerivia = Gerivia or {}
Gerivia.Support = Gerivia.Support or {}
local Sup = Gerivia.Support

Sup.Config = {
	enabled = true,
	maxOpen = 5, -- chamados abertos por conta (o site também limita pelo site)
	maxPerHour = 6, -- mensagens (novas ou respostas) por conta por hora
	checkSeconds = 30, -- de quanto em quanto tempo procura respostas para avisar
	minBody = 10,
	maxBody = 2000,
}

-- mesmas chaves do site (src/services/support.js)
Sup.CATEGORIES = {
	{ id = "bug", label = "Bug ou problema no jogo" },
	{ id = "conta", label = "Conta e acesso" },
	{ id = "pagamento", label = "VIP e pagamentos" },
	{ id = "mercado", label = "Mercado" },
	{ id = "denuncia", label = "Denunciar jogador" },
	{ id = "sugestao", label = "Sugestão" },
	{ id = "outro", label = "Outro assunto" },
}
local CATEGORY = {}
for _, c in ipairs(Sup.CATEGORIES) do
	CATEGORY[c.id] = c.label
end

Sup.STATUS = { open = "Esperando a equipe", answered = "Respondido", closed = "Fechado" }

Sup.TABLES = {
	[[CREATE TABLE IF NOT EXISTS `gerivia_support_inbox` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `account_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `player_name` varchar(40) NOT NULL DEFAULT '',
    `ticket_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `category` varchar(16) NOT NULL DEFAULT '',
    `subject` varchar(120) NOT NULL DEFAULT '',
    `body` text NOT NULL,
    `context` text NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    `imported_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `result` varchar(160) NOT NULL DEFAULT '',
    PRIMARY KEY (`id`),
    KEY `gerivia_support_inbox_pending` (`imported_at`, `id`),
    KEY `gerivia_support_inbox_account` (`account_id`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
	[[CREATE TABLE IF NOT EXISTS `gerivia_support_tickets` (
    `ticket_id` int(11) UNSIGNED NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `category` varchar(16) NOT NULL DEFAULT '',
    `subject` varchar(120) NOT NULL DEFAULT '',
    `status` varchar(12) NOT NULL DEFAULT 'open',
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `last_staff_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `unread` tinyint(1) NOT NULL DEFAULT 0,
    `notified` tinyint(1) NOT NULL DEFAULT 1,
    `messages` mediumtext NULL,
    PRIMARY KEY (`ticket_id`),
    KEY `gerivia_support_tickets_account` (`account_id`, `updated_at`),
    KEY `gerivia_support_tickets_notify` (`notified`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
}

local function trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- tira caracteres de controle (menos quebra de linha) e corta no tamanho, sem partir um caractere UTF-8
local function clean(s, max)
	s = trim(s):gsub("\r\n", "\n"):gsub("[%z\1-\9\11-\31\127]", "")
	if #s > max then
		s = s:sub(1, max)
		while #s > 0 and s:byte(#s) >= 0x80 and s:byte(#s) < 0xC0 do
			s = s:sub(1, -2)
		end
		if #s > 0 and s:byte(#s) >= 0xC0 then
			s = s:sub(1, -2)
		end
	end
	return s
end
Sup.clean = clean

local function count(sql)
	local res = db.storeQuery(sql)
	if not res then
		return 0
	end
	local n = Result.getNumber(res, "n")
	Result.free(res)
	return n
end

-- quantos chamados abertos (espelho) + novos ainda não importados a conta tem
function Sup.openCount(accountId)
	return count(string.format("SELECT COUNT(*) AS `n` FROM `gerivia_support_tickets` WHERE `account_id` = %d AND `status` <> 'closed'", accountId))
		+ count(string.format("SELECT COUNT(*) AS `n` FROM `gerivia_support_inbox` WHERE `account_id` = %d AND `ticket_id` = 0 AND `imported_at` = 0", accountId))
end

local function recentCount(accountId)
	return count(string.format("SELECT COUNT(*) AS `n` FROM `gerivia_support_inbox` WHERE `account_id` = %d AND `created_at` >= %d", accountId, os.time() - 3600))
end

-- Contexto do jogo para a equipe (sem nada pessoal além do que já está no chamado).
function Sup.context(player, clientInfo)
	local pos = player:getPosition()
	local ctx = {
		nivel = player:getLevel(),
		vocacao = player:getVocation():getName(),
		posicao = string.format("%d,%d,%d", pos.x, pos.y, pos.z),
		vip = player:isVip(),
		bot = (Gerivia.Bot and Gerivia.Bot.active and Gerivia.Bot.active[player:getId()]) and true or false,
	}
	local ok, client = pcall(function()
		return player:getClient()
	end)
	if ok and type(client) == "table" and client.version then
		ctx.protocolo = client.version
	end
	if type(clientInfo) == "string" and clientInfo ~= "" then
		ctx.cliente = clean(clientInfo, 60)
	end
	return ctx
end

local function insert(player, ticketId, category, subject, body, ctx)
	return db.query(string.format(
		"INSERT INTO `gerivia_support_inbox` (`account_id`, `player_id`, `player_name`, `ticket_id`, `category`, `subject`, `body`, `context`, `created_at`) VALUES (%d, %d, %s, %d, %s, %s, %s, %s, %d)",
		player:getAccountId(), player:getGuid(), db.escapeString(player:getName()), ticketId, db.escapeString(category), db.escapeString(subject),
		db.escapeString(body), ctx and db.escapeString(Gerivia.toJson(ctx)) or "NULL", os.time()))
end

local function checkBody(body)
	if #body < Sup.Config.minBody then
		return nil, "Escreva pelo menos uma frase explicando o que aconteceu."
	end
	return body
end

-- Abre um chamado. Devolve ok, texto.
function Sup.create(player, category, subject, body, clientInfo)
	if not CATEGORY[category] then
		return false, "Escolha o assunto."
	end
	subject = clean(subject, 120):gsub("%s+", " ")
	if #subject < 4 then
		return false, "O título precisa ter pelo menos 4 letras."
	end
	local why
	body, why = checkBody(clean(body, Sup.Config.maxBody))
	if not body then
		return false, why
	end
	local acc = player:getAccountId()
	if Sup.openCount(acc) >= Sup.Config.maxOpen then
		return false, string.format("Você já tem %d chamados abertos. Responda ou espere a equipe antes de abrir outro.", Sup.Config.maxOpen)
	end
	if recentCount(acc) >= Sup.Config.maxPerHour then
		return false, "Muitas mensagens em pouco tempo. Tente de novo mais tarde."
	end
	if not insert(player, 0, category, subject, body, Sup.context(player, clientInfo)) then
		return false, "Não deu para enviar agora. Tente de novo."
	end
	return true, "Chamado enviado. A resposta aparece aqui e no site."
end

-- Linha do espelho de um chamado desta conta, ou nil.
function Sup.get(accountId, ticketId)
	local res = db.storeQuery(string.format(
		"SELECT `ticket_id`, `category`, `subject`, `status`, `updated_at`, `unread`, `messages` FROM `gerivia_support_tickets` WHERE `ticket_id` = %d AND `account_id` = %d",
		ticketId, accountId))
	if not res then
		return nil
	end
	local t = {
		id = Result.getNumber(res, "ticket_id"),
		category = Result.getString(res, "category"),
		subject = Result.getString(res, "subject"),
		status = Result.getString(res, "status"),
		updatedAt = Result.getNumber(res, "updated_at"),
		unread = Result.getNumber(res, "unread") == 1,
		messages = Gerivia.fromJson(Result.getString(res, "messages")) or {},
	}
	Result.free(res)
	return t
end

-- Responde a um chamado (reabre se estava fechado). Devolve ok, texto.
function Sup.reply(player, ticketId, body)
	local acc = player:getAccountId()
	local t = Sup.get(acc, ticketId)
	if not t then
		return false, "Chamado não encontrado."
	end
	local why
	body, why = checkBody(clean(body, Sup.Config.maxBody))
	if not body then
		return false, why
	end
	if recentCount(acc) >= Sup.Config.maxPerHour then
		return false, "Muitas mensagens em pouco tempo. Tente de novo mais tarde."
	end
	if not insert(player, ticketId, t.category, t.subject, body, nil) then
		return false, "Não deu para enviar agora. Tente de novo."
	end
	return true, t.status == "closed" and "Chamado reaberto. A equipe responde aqui." or "Mensagem enviada."
end

function Sup.markRead(accountId, ticketId)
	db.query(string.format("UPDATE `gerivia_support_tickets` SET `unread` = 0, `notified` = 1 WHERE `ticket_id` = %d AND `account_id` = %d", ticketId, accountId))
end

function Sup.unreadCount(accountId)
	return count(string.format("SELECT COUNT(*) AS `n` FROM `gerivia_support_tickets` WHERE `account_id` = %d AND `unread` = 1", accountId))
end

-- Chamados da conta: os do espelho e os que ainda estão a caminho do site.
function Sup.list(accountId)
	local out = {}
	local res = db.storeQuery(string.format(
		"SELECT `ticket_id`, `subject`, `status`, `updated_at`, `unread` FROM `gerivia_support_tickets` WHERE `account_id` = %d ORDER BY `status` = 'closed', `updated_at` DESC LIMIT 30",
		accountId))
	if res then
		repeat
			local st = Result.getString(res, "status")
			out[#out + 1] = {
				id = Result.getNumber(res, "ticket_id"),
				subject = Result.getString(res, "subject"),
				status = st,
				statusText = Sup.STATUS[st] or st,
				updatedAt = Result.getNumber(res, "updated_at"),
				unread = Result.getNumber(res, "unread") == 1,
			}
		until not Result.next(res)
		Result.free(res)
	end
	local sending = {}
	res = db.storeQuery(string.format(
		"SELECT `id`, `subject`, `created_at`, `imported_at`, `result` FROM `gerivia_support_inbox` WHERE `account_id` = %d AND `ticket_id` = 0 AND (`imported_at` = 0 OR `result` <> 'ok') AND `created_at` >= %d ORDER BY `id` DESC LIMIT 10",
		accountId, os.time() - 86400))
	if res then
		repeat
			local imported = Result.getNumber(res, "imported_at") > 0
			sending[#sending + 1] = {
				subject = Result.getString(res, "subject"),
				createdAt = Result.getNumber(res, "created_at"),
				statusText = imported and ("Não enviado: " .. Result.getString(res, "result")) or "Enviando...",
			}
		until not Result.next(res)
		Result.free(res)
	end
	return out, sending
end

-- Aviso de resposta nova ------------------------------------------------------------------------

local function notifyText(subject)
	return string.format("A equipe respondeu seu chamado \"%s\". Abra em Ajustes e ajuda > Meus chamados.", subject)
end

local function deliver(player, ticketId, subject)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, notifyText(subject))
	local P = Gerivia.Panel
	if P and P.hasClient(player) then
		P.send(player, { t = "support", unread = Sup.unreadCount(player:getAccountId()), ticket = ticketId, text = notifyText(subject) })
	end
end

-- Avisa quem está online e tem resposta nova; quem está offline recebe ao entrar.
function Sup.checkReplies()
	local res = db.storeQuery("SELECT `ticket_id`, `account_id`, `subject` FROM `gerivia_support_tickets` WHERE `notified` = 0 LIMIT 200")
	if not res then
		return
	end
	local pending = {}
	repeat
		pending[#pending + 1] = { id = Result.getNumber(res, "ticket_id"), acc = Result.getNumber(res, "account_id"), subject = Result.getString(res, "subject") }
	until not Result.next(res)
	Result.free(res)
	local online = {}
	for _, p in ipairs(Game.getPlayers()) do
		online[p:getAccountId()] = online[p:getAccountId()] or p
	end
	for _, t in ipairs(pending) do
		local p = online[t.acc]
		if p then
			deliver(p, t.id, t.subject)
			db.query(string.format("UPDATE `gerivia_support_tickets` SET `notified` = 1 WHERE `ticket_id` = %d", t.id))
		end
	end
end

function Sup.onLogin(player)
	local res = db.storeQuery(string.format("SELECT `ticket_id`, `subject` FROM `gerivia_support_tickets` WHERE `account_id` = %d AND `unread` = 1 ORDER BY `updated_at` DESC LIMIT 1", player:getAccountId()))
	if not res then
		return
	end
	local id, subject = Result.getNumber(res, "ticket_id"), Result.getString(res, "subject")
	Result.free(res)
	-- espera o cliente responder o "hello" do painel
	addEvent(function(cid)
		local p = Player(cid)
		if p then
			deliver(p, id, subject)
			db.query(string.format("UPDATE `gerivia_support_tickets` SET `notified` = 1 WHERE `account_id` = %d AND `unread` = 1", p:getAccountId()))
		end
	end, 3000, player:getId())
end

-- Eventos ---------------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaSupportSetup")
function startup.onStartup()
	for _, sql in ipairs(Sup.TABLES) do
		if not db.query(sql) then
			logger.error("[Gerivia] Falha ao criar tabela do suporte")
		end
	end
	return true
end
startup:register()

local check = GlobalEvent("GeriviaSupportReplies")
function check.onThink(interval)
	if Sup.Config.enabled then
		local ok, err = pcall(Sup.checkReplies)
		if not ok then
			logger.error("[GeriviaSupport] avisos: {}", tostring(err))
		end
	end
	return true
end
check:interval(Sup.Config.checkSeconds * 1000)
check:register()

local login = CreatureEvent("GeriviaSupportLogin")
function login.onLogin(player)
	if Sup.Config.enabled then
		pcall(Sup.onLogin, player)
	end
	return true
end
login:register()
