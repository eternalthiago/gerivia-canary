-- Gerivia: bot ao vivo e controles pelo app do celular (/app no site).
--   - A cada app.liveSeconds grava em gerivia_bot_live o estado de cada bot ligado (o mesmo
--     "status" do painel do bot no jogo: vida, mana, supplies, alvo, XP/h, lucro...).
--   - A cada app.pollSeconds lê gerivia_bot_requests (gravados pelo site) e aplica:
--       start  liga o bot (só com o personagem já no jogo)
--       pause  pausa (fica parado, sem atacar nem andar)
--       resume continua
--       stop   desliga
--     O pedido volta com status e mensagem para o app mostrar.
-- Bot do revezamento é controlado pelos botões do revezamento, não por aqui.
-- Usa Gerivia.Bot e Gerivia.BotHud só na hora de rodar (os scripts carregam em ordem alfabética).

local function cfg()
	return Gerivia.Config and Gerivia.Config.app or {}
end

local Remote = {}

local function liveRow(player, state, t)
	local Hud = Gerivia.BotHud
	if not Hud or not Hud.status then
		return nil
	end
	local ok, st = pcall(Hud.status, player)
	if not ok or type(st) ~= "table" then
		return nil
	end
	st.t = nil
	st.paused = state.paused == true
	st.name = player:getName()
	st.level = player:getLevel()
	-- 12/12: experiência e stamina de agora: o app mostra a barra do nível, o tempo para upar e a stamina
	st.exp = player:getExperience()
	st.stamina = player:getStamina()
	return string.format("(%d, %d, %d, %d, %s)", player:getGuid(), player:getAccountId(), t, state.paused and 1 or 0, db.escapeString(Gerivia.toJson(st)))
end

-- Grava o estado dos bots ligados. pids = só esses (depois de um pedido); nil = todos.
function Remote.writeLive(pids)
	local Bot = Gerivia.Bot
	if not Bot or not Bot.active then
		return 0
	end
	local t = os.time()
	local values = {}
	local function add(pid)
		local state = Bot.active[pid]
		local player = state and not state.defense and Player(pid)
		if player then
			local row = liveRow(player, state, t)
			if row then
				values[#values + 1] = row
			end
		end
	end
	if pids then
		for _, pid in ipairs(pids) do
			add(pid)
		end
	else
		for pid in pairs(Bot.active) do
			add(pid)
		end
	end
	if #values > 0 then
		db.query("INSERT INTO `gerivia_bot_live` (`player_id`, `account_id`, `updated_at`, `paused`, `data`) VALUES " .. table.concat(values, ", ") .. " ON DUPLICATE KEY UPDATE `account_id` = VALUES(`account_id`), `updated_at` = VALUES(`updated_at`), `paused` = VALUES(`paused`), `data` = VALUES(`data`)")
	end
	if not pids then
		-- bot desligado ou personagem fora do jogo: some do app
		db.query(string.format("DELETE FROM `gerivia_bot_live` WHERE `updated_at` < %d", t - 4 * (cfg().liveSeconds or 15)))
	end
	return #values
end

local DONE = {
	start = "Bot ligado pelo app.",
	pause = "Bot pausado pelo app. O personagem fica parado até você continuar.",
	resume = "Bot continuando pelo app.",
	stop = "Bot desligado pelo app.",
	train = "Bot desligado. Saindo para o treino offline.",
}

-- Do bot para o treino offline (gerivia_app_leave.lua). Devolve status e mensagem.
local function train(player, skillKey)
	local T = Gerivia.Training
	local s = T and T.skillByKey(skillKey or "")
	local id = s and _G[s.const]
	if id == nil then
		return "failed", "Escolha a skill do treino."
	end
	local ok, why = Gerivia.AppLeave.canLeave(player)
	if ok then
		ok, why = T.check(player, { fromApp = true })
	end
	if not ok then
		return "failed", why
	end
	player:setOfflineTrainingSkill(id)
	ok, why = Gerivia.AppLeave.leave(player, "training", "foi treinar pelo app")
	if not ok then
		player:setOfflineTrainingSkill(SKILL_NONE)
		return "failed", why
	end
	local hours = math.max(1, math.floor(math.min(43200, player:getOfflineTrainingTime() / 1000) / 3600))
	return "done", string.format("Bot desligado. %s saiu para treinar %s (até %d h). Entre de novo depois de pelo menos 10 min para receber o treino.", player:getName(), s.label, hours)
end

-- 13/12: personagem fora do jogo (cartão do app): marca o treino direto, como a hunt idle pelo app.
local function trainOffline(req)
	if Gerivia.AppLeave and Gerivia.AppLeave.justLeft and Gerivia.AppLeave.justLeft(req.playerId) then
		return "failed", "O personagem acabou de sair do jogo. Tente de novo em alguns segundos."
	end
	local player = Game.getOfflinePlayer(req.playerId)
	if not player or player:getAccountId() ~= req.accountId then
		return "failed", "Personagem não encontrado nesta conta."
	end
	local t = os.time()
	local IR = Gerivia.IdleRemote
	if IR and IR.regenOffline then
		IR.regenOffline(player, t) -- a stamina do tempo fora até agora (o login só conta daqui para frente)
	end
	local ok, msg = Gerivia.Training.startOffline(player, req.skill, t)
	if not ok then
		return "failed", msg
	end
	player:saveNow()
	db.query(string.format("UPDATE `players` SET `lastlogout` = %d WHERE `id` = %d", t, req.playerId))
	return "done", msg
end

-- Atende um pedido. Devolve status ("done"/"failed") e mensagem.
function Remote.handle(req)
	local Bot = Gerivia.Bot
	if not Bot or not DONE[req.action] then
		return "failed", "Pedido desconhecido."
	end
	local player = Player(req.playerId)
	if not player and req.action == "train" then
		return trainOffline(req)
	end
	if not player then
		if req.action == "start" then
			return "failed", "Entre no jogo com o personagem para ligar o bot. Pelo app dá para mandar para a hunt idle."
		end
		return "failed", "O personagem não está no jogo."
	end
	if player:getAccountId() ~= req.accountId then
		return "failed", "Personagem não encontrado nesta conta."
	end
	local state = Bot.active[player:getId()]
	if state and state.rotation then
		return "failed", "Este personagem está no revezamento. Use os botões do revezamento."
	end
	if state and state.defense then
		state = nil -- modo defesa (conexão caída) não é o bot do jogador
	end
	if req.action == "train" then
		return train(player, req.skill)
	end

	if req.action == "start" then
		if state then
			return "failed", "O bot já está ligado."
		end
		local ok, err = Bot.start(player)
		if not ok then
			return "failed", err or "Não deu para ligar o bot."
		end
	elseif not state then
		return "failed", "O bot deste personagem está desligado."
	elseif req.action == "pause" then
		if state.paused then
			return "failed", "O bot já está pausado."
		end
		Bot.pause(player, true)
	elseif req.action == "resume" then
		if not state.paused then
			return "failed", "O bot não está pausado."
		end
		Bot.pause(player, false)
	elseif req.action == "stop" then
		Bot.stop(player, "desligado pelo app")
	end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] " .. DONE[req.action])
	if Bot.onChange then
		pcall(Bot.onChange, player)
	end
	return "done", DONE[req.action]
end

local function reply(id, status, message)
	db.query(string.format("UPDATE `gerivia_bot_requests` SET `status` = %s, `message` = %s, `done_at` = %d WHERE `id` = %d AND `status` = 'pending'", db.escapeString(status), db.escapeString((message or ""):sub(1, 500)), os.time(), id))
end

function Remote.poll()
	local t = os.time()
	local reqs = {}
	local r = db.storeQuery(string.format("SELECT `id`, `account_id`, `player_id`, `action`, `skill`, `created_at` FROM `gerivia_bot_requests` WHERE `status` = 'pending' ORDER BY `id` LIMIT %d", cfg().maxPerTick or 30))
	if r then
		repeat
			reqs[#reqs + 1] = {
				id = Result.getNumber(r, "id"),
				accountId = Result.getNumber(r, "account_id"),
				playerId = Result.getNumber(r, "player_id"),
				action = Result.getString(r, "action"),
				skill = Result.getString(r, "skill"),
				createdAt = Result.getNumber(r, "created_at"),
			}
		until not Result.next(r)
		Result.free(r)
	end
	local touched = {}
	for _, req in ipairs(reqs) do
		if t - req.createdAt > (cfg().expireSeconds or 120) then
			reply(req.id, "failed", "O pedido demorou demais. Tente de novo.")
		else
			local ok, status, msg = pcall(Remote.handle, req)
			if not ok then
				logger.error("[GeriviaApp] pedido {}: {}", req.id, tostring(status))
				reply(req.id, "failed", "Não deu certo agora. Tente de novo em instantes.")
			else
				reply(req.id, status, msg)
				logger.info("[GeriviaApp] pedido {} ({} de {}): {}", req.id, req.action, req.playerId, status)
				local p = Player(req.playerId)
				if p then
					touched[#touched + 1] = p:getId()
				end
			end
		end
	end
	-- o app vê o resultado na hora, sem esperar a próxima gravação
	if #touched > 0 then
		Remote.writeLive(touched)
	end
	return #reqs
end

local poll = GlobalEvent("GeriviaAppRequests")
function poll.onThink(interval)
	if cfg().enabled then
		Remote.poll()
	end
	return true
end
poll:interval(math.max(1, cfg().pollSeconds or 5) * 1000)
poll:register()

local live = GlobalEvent("GeriviaAppLive")
function live.onThink(interval)
	if cfg().enabled then
		Remote.writeLive()
	end
	return true
end
live:interval(math.max(5, cfg().liveSeconds or 15) * 1000)
live:register()

local startup = GlobalEvent("GeriviaAppStartup")
function startup.onStartup()
	-- espera o db_setup criar as tabelas
	addEvent(function()
		db.query("DELETE FROM `gerivia_bot_live`")
		db.query(string.format("UPDATE `gerivia_bot_requests` SET `status` = 'failed', `message` = 'O servidor reiniciou. Tente de novo.', `done_at` = %d WHERE `status` = 'pending'", os.time()))
	end, 2000)
	return true
end
startup:register()

Gerivia.AppRemote = Remote
