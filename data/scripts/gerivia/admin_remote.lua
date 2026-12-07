-- Gerivia: pedidos da equipe pelo MCP do site (ferramentas "suporte no jogo").
-- O site grava em gerivia_admin_requests; a cada admin.pollSeconds este script lê e aplica:
--   temple     manda o personagem para o templo da cidade dele (online: teleporta; offline: grava a posição)
--   delete     apaga o personagem (marca `deletion`, como o Canary); só fora do jogo e sem anúncio no mercado
--   kick       tira o personagem do jogo (o bot desliga e ele é salvo)
--   ban        bane a conta (account_bans; text = motivo, amount = dias, 0 = sem prazo; banned_by = um GM), tira os personagens
--              do jogo e para o revezamento. Sempre por conta: banir IP pegaria todos do navegador (ponte).
--   unban      tira o ban da conta (vai para account_ban_history)
--   broadcast  aviso para todos no jogo (text)
--   gold       põe `amount` de ouro no banco do personagem (compensação)
-- O pedido volta com status e mensagem; o site registra quem pediu em admin_actions.
-- O site confere conta e personagem antes de gravar; aqui confere de novo (personagem é da conta,
-- está online ou não) na hora de aplicar, que é quando vale.

local function cfg()
	return Gerivia.Config and Gerivia.Config.admin or {}
end

local Admin = {}

local function q(sql, ...)
	return db.storeQuery(string.format(sql, ...))
end

-- Dono e nome do personagem pelo banco (vale online ou não).
local function playerRow(pid)
	local r = q("SELECT `name`, `account_id`, `town_id`, `deletion` FROM `players` WHERE `id` = %d", pid)
	if not r then
		return nil
	end
	local row = { name = Result.getString(r, "name"), accountId = Result.getNumber(r, "account_id"), townId = Result.getNumber(r, "town_id"), deletion = Result.getNumber(r, "deletion") }
	Result.free(r)
	return row
end

local function onlineOf(accountId)
	local out = {}
	for _, p in ipairs(Game.getPlayers()) do
		if p:getAccountId() == accountId then
			out[#out + 1] = p
		end
	end
	return out
end

local function removeFromGame(player)
	local Bot = Gerivia.Bot
	if Bot and Bot.active and Bot.active[player:getId()] then
		pcall(Bot.stop, player, "equipe")
	end
	player:remove() -- player fica inválido daqui em diante
end

local H = {}

function H.temple(req, row)
	local player = Player(req.playerId)
	if player then
		local town = player:getTown()
		if not town or not player:teleportTo(town:getTemplePosition()) then
			return "failed", "Não deu para levar ao templo."
		end
		player:getPosition():sendMagicEffect(CONST_ME_TELEPORT)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "A equipe levou você ao templo.")
		return "done", row.name .. " levado ao templo (estava no jogo)."
	end
	local town = Town(row.townId)
	if not town then
		return "failed", "Cidade do personagem não encontrada."
	end
	local pos = town:getTemplePosition()
	db.query(string.format("UPDATE `players` SET `posx` = %d, `posy` = %d, `posz` = %d WHERE `id` = %d", pos.x, pos.y, pos.z, req.playerId))
	return "done", row.name .. " vai entrar no templo no próximo login."
end

function H.delete(req, row)
	if Player(req.playerId) then
		return "failed", row.name .. " está no jogo. Use expulsar antes."
	end
	if row.deletion ~= 0 then
		return "failed", row.name .. " já estava apagado."
	end
	local listed = q("SELECT `id` FROM `gerivia_market_listings` WHERE `kind` = 'character' AND `status` = 'active' AND `seller_player_id` = %d LIMIT 1", req.playerId)
	if listed then
		Result.free(listed)
		return "failed", row.name .. " está à venda no mercado. Remova o anúncio antes."
	end
	db.query(string.format("UPDATE `players` SET `deletion` = %d WHERE `id` = %d AND `deletion` = 0", os.time(), req.playerId))
	return "done", row.name .. " apagado (some da conta e das listas)."
end

function H.kick(req, row)
	local player = Player(req.playerId)
	if not player then
		return "failed", row.name .. " não está no jogo."
	end
	removeFromGame(player)
	return "done", row.name .. " tirado do jogo."
end

-- account_bans.banned_by é chave estrangeira para players (0 falha) e o Canary mostra o nome dele no
-- login ("banned by X"): usa um personagem da equipe (group_id >= 3, mesmo apagado) ou, sem nenhum,
-- um personagem da própria conta.
local function bannerId(acc)
	local r = q("SELECT `id` FROM `players` WHERE `group_id` >= 3 ORDER BY `group_id` DESC, `id` LIMIT 1")
	if not r then
		r = q("SELECT `id` FROM `players` WHERE `account_id` = %d ORDER BY `id` LIMIT 1", acc)
	end
	if not r then
		return nil
	end
	local id = Result.getNumber(r, "id")
	Result.free(r)
	return id
end

function H.ban(req)
	local acc = req.accountId
	local by = bannerId(acc)
	if not by then
		return "failed", "Conta sem personagens: nada para banir."
	end
	local reason = req.text ~= "" and req.text or "Banido pela equipe"
	local expires = req.amount > 0 and os.time() + req.amount * 86400 or 0
	db.query(string.format("INSERT INTO `account_bans` (`account_id`, `reason`, `banned_at`, `expires_at`, `banned_by`) VALUES (%d, %s, %d, %d, %d) ON DUPLICATE KEY UPDATE `reason` = VALUES(`reason`), `banned_at` = VALUES(`banned_at`), `expires_at` = VALUES(`expires_at`), `banned_by` = VALUES(`banned_by`)", acc, db.escapeString(reason:sub(1, 255)), os.time(), expires, by))
	db.query(string.format("UPDATE `gerivia_bot_rotation` SET `request` = 'stop' WHERE `account_id` = %d AND `status` IN ('running', 'paused')", acc))
	local list = onlineOf(acc)
	for _, p in ipairs(list) do
		removeFromGame(p)
	end
	local prazo = req.amount > 0 and (req.amount .. " dia(s)") or "sem prazo"
	return "done", string.format("Conta banida (%s); %d personagem(ns) tirado(s) do jogo.", prazo, #list)
end

function H.unban(req)
	local r = q("SELECT `reason`, `banned_at`, `banned_by` FROM `account_bans` WHERE `account_id` = %d", req.accountId)
	if not r then
		return "failed", "A conta não está banida."
	end
	local reason, at, by = Result.getString(r, "reason"), Result.getNumber(r, "banned_at"), Result.getNumber(r, "banned_by")
	Result.free(r)
	db.query(string.format("INSERT INTO `account_ban_history` (`account_id`, `reason`, `banned_at`, `expired_at`, `banned_by`) VALUES (%d, %s, %d, %d, %d)", req.accountId, db.escapeString(reason), at, os.time(), by))
	db.query(string.format("DELETE FROM `account_bans` WHERE `account_id` = %d", req.accountId))
	return "done", "Ban retirado."
end

function H.broadcast(req)
	local text = (req.text or ""):gsub("[%c]", " "):sub(1, cfg().maxText or 200)
	if text:match("^%s*$") then
		return "failed", "Aviso vazio."
	end
	Game.broadcastMessage("[Gerivia] " .. text, MESSAGE_EVENT_ADVANCE)
	return "done", string.format("Aviso enviado para %d jogador(es).", #Game.getPlayers())
end

function H.gold(req, row)
	local n = math.floor(req.amount)
	if n < 1 or n > (cfg().maxGold or 1000000) then
		return "failed", "Quantidade fora do limite."
	end
	local player = Player(req.playerId)
	if player then
		player:setBankBalance(player:getBankBalance() + n)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("A equipe depositou %d de ouro no seu banco.", n))
		return "done", string.format("%d de ouro no banco de %s (no jogo).", n, row.name)
	end
	db.query(string.format("UPDATE `players` SET `balance` = `balance` + %d WHERE `id` = %d", n, req.playerId))
	return "done", string.format("%d de ouro no banco de %s.", n, row.name)
end

local NEEDS_PLAYER = { temple = true, delete = true, kick = true, gold = true }

-- Atende um pedido. Devolve status ("done"/"failed") e mensagem.
function Admin.handle(req)
	local fn = H[req.action]
	if not fn then
		return "failed", "Pedido desconhecido."
	end
	local row
	if NEEDS_PLAYER[req.action] then
		row = playerRow(req.playerId)
		if not row or row.accountId ~= req.accountId then
			return "failed", "Personagem não encontrado nesta conta."
		end
		if row.deletion ~= 0 and req.action ~= "delete" then
			return "failed", row.name .. " está apagado."
		end
	elseif (req.action == "ban" or req.action == "unban") and req.accountId <= 0 then
		return "failed", "Conta inválida."
	end
	return fn(req, row)
end

local function reply(id, status, message)
	db.query(string.format("UPDATE `gerivia_admin_requests` SET `status` = %s, `message` = %s, `done_at` = %d WHERE `id` = %d AND `status` = 'pending'", db.escapeString(status), db.escapeString((message or ""):sub(1, 500)), os.time(), id))
end

function Admin.poll()
	local t = os.time()
	local reqs = {}
	local r = q("SELECT `id`, `action`, `account_id`, `player_id`, `amount`, `text`, `requested_by`, `created_at` FROM `gerivia_admin_requests` WHERE `status` = 'pending' ORDER BY `id` LIMIT %d", cfg().maxPerTick or 20)
	if r then
		repeat
			reqs[#reqs + 1] = {
				id = Result.getNumber(r, "id"),
				action = Result.getString(r, "action"),
				accountId = Result.getNumber(r, "account_id"),
				playerId = Result.getNumber(r, "player_id"),
				amount = Result.getNumber(r, "amount"),
				text = Result.getString(r, "text"),
				by = Result.getString(r, "requested_by"),
				createdAt = Result.getNumber(r, "created_at"),
			}
		until not Result.next(r)
		Result.free(r)
	end
	for _, req in ipairs(reqs) do
		if t - req.createdAt > (cfg().expireSeconds or 120) then
			reply(req.id, "failed", "O pedido demorou demais. Tente de novo.")
		else
			local ok, status, msg = pcall(Admin.handle, req)
			if not ok then
				logger.error("[GeriviaAdmin] pedido {}: {}", req.id, tostring(status))
				reply(req.id, "failed", "Erro no servidor ao aplicar. Veja o log.")
			else
				reply(req.id, status, msg)
				logger.info("[GeriviaAdmin] pedido {} {} conta {} personagem {} por {}: {}", req.id, req.action, req.accountId, req.playerId, req.by, status)
			end
		end
	end
	return #reqs
end

local poll = GlobalEvent("GeriviaAdminRequests")
function poll.onThink(interval)
	if cfg().enabled then
		Admin.poll()
	end
	return true
end
poll:interval(math.max(1, cfg().pollSeconds or 5) * 1000)
poll:register()

local startup = GlobalEvent("GeriviaAdminStartup")
function startup.onStartup()
	addEvent(function() -- espera o db_setup criar a tabela
		db.query(string.format("UPDATE `gerivia_admin_requests` SET `status` = 'failed', `message` = 'O servidor reiniciou. Tente de novo.', `done_at` = %d WHERE `status` = 'pending'", os.time()))
	end, 2000)
	return true
end
startup:register()

Gerivia.AdminRemote = Admin
