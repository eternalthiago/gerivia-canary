-- Gerivia: hunt idle pelo site e pelo app (/app), sem entrar no jogo.
-- O site grava pedidos em gerivia_idle_requests; este script lê a cada poucos segundos e:
--   start: carrega o personagem fora do jogo, confere as mesmas regras do !idle
--          (menos a zona protegida), cobra os supplies e abre a hunt;
--   stop:  encerra a hunt agora e entrega o resultado (XP, ouro no banco, itens no inbox),
--          como no login.
-- Personagem online não é mexido por aqui: o pedido volta com o motivo.
-- Também publica as áreas (gerivia_idle_areas) e as estimativas por personagem
-- (gerivia_idle_estimates, gravadas no logout) para o site mostrar antes de partir.

local function cfg()
	return Gerivia.Config.idle
end

local function rcfg()
	return cfg().remote or {}
end

-- Mesma conta da regenerate_stamina.lua do Canary: stamina que o personagem recuperou
-- fora do jogo desde o último logout (o login ainda não rodou para ele).
local function regenOffline(player, nowTs)
	if not configManager.getBoolean(configKeys.STAMINA_SYSTEM) then
		return
	end
	local lastLogout = player:getLastLogout()
	local offlineTime = lastLogout ~= 0 and math.min(nowTs - lastLogout, 86400 * 21) or 0
	offlineTime = offlineTime - 600
	if offlineTime < 180 then
		return
	end
	local staminaMinutes = player:getStamina()
	local maxNormalStaminaRegen = 2340 - math.min(2340, staminaMinutes)
	local regain = offlineTime / 180
	if regain > maxNormalStaminaRegen then
		local happy = (offlineTime - (maxNormalStaminaRegen * 180)) / 360
		staminaMinutes = math.min(2520, math.max(2340, staminaMinutes) + happy)
	else
		staminaMinutes = staminaMinutes + regain
	end
	player:setStamina(math.floor(staminaMinutes))
end

local function lastIp(guid)
	local ip = 0
	local r = db.storeQuery("SELECT `lastip` FROM `players` WHERE `id` = " .. guid)
	if r then
		ip = Result.getNumber(r, "lastip")
		Result.free(r)
	end
	return ip
end

local function rotationBusy(accountId)
	local busy = false
	local r = db.storeQuery("SELECT `status` FROM `gerivia_bot_rotation` WHERE `account_id` = " .. accountId)
	if r then
		local st = Result.getString(r, "status")
		busy = st == "running" or st == "paused"
		Result.free(r)
	end
	return busy
end

-- Estimativas por hora de cada área para o personagem (o site mostra na escolha da hunt).
local function saveEstimates(player)
	local snap = Gerivia.Idle.snapshot(player)
	local rate = Gerivia.Idle.xpRate(player)
	local guid, t = player:getGuid(), os.time()
	local values = {}
	for _, area in ipairs(Gerivia.IdleAreas) do
		local e = Gerivia.IdleCalc.estimate(area, snap, 1, Gerivia.Config, rate)
		values[#values + 1] = string.format("(%d, %s, %d, %d, %d, %d, %d, %d)", guid, db.escapeString(area.id), math.floor(e.efficiency * 100), e.xp, e.gold, e.itemsValue, e.risky and 1 or 0, t)
	end
	if #values > 0 then
		db.query("INSERT INTO `gerivia_idle_estimates` (`player_id`, `area_id`, `efficiency`, `xp_hour`, `gold_hour`, `items_hour`, `risky`, `updated_at`) VALUES " .. table.concat(values, ", ") .. " ON DUPLICATE KEY UPDATE `efficiency` = VALUES(`efficiency`), `xp_hour` = VALUES(`xp_hour`), `gold_hour` = VALUES(`gold_hour`), `items_hour` = VALUES(`items_hour`), `risky` = VALUES(`risky`), `updated_at` = VALUES(`updated_at`)")
	end
end

local function reply(id, status, message)
	db.query(string.format("UPDATE `gerivia_idle_requests` SET `status` = %s, `message` = %s, `done_at` = %d WHERE `id` = %d AND `status` = 'pending'", db.escapeString(status), db.escapeString((message or ""):sub(1, 500)), os.time(), id))
end

-- Atende um pedido. Devolve status e mensagem.
-- Status nil = o pedido continua pendente e volta no próximo ciclo.
local function handle(req)
	local online = Player(req.playerId)
	if online then
		-- 12/12: com o bot ligado, o app troca direto para a hunt idle (gerivia_app_leave.lua):
		-- confere as regras da hunt, desliga o bot, tira do jogo e parte no próximo ciclo
		local Leave = Gerivia.AppLeave
		if req.action == "start" and Leave and online:getAccountId() == req.accountId and Leave.canLeave(online) then
			if rotationBusy(req.accountId) then
				return "failed", "O revezamento do bot está ligado nesta conta. Pare o revezamento antes de mandar alguém para a hunt idle."
			end
			local area, why = Gerivia.Idle.check(online, req.areaId, req.hours, { remote = true, ip = online:getIp() })
			if not area then
				return "failed", why
			end
			local ok, err = Leave.leave(online, "idle", "foi para a hunt idle pelo app")
			if not ok then
				return "failed", err
			end
			return nil
		end
		return "failed", "O personagem está no jogo agora. Saia do jogo ou use o menu Hunts idle lá dentro."
	end
	if Gerivia.AppLeave and Gerivia.AppLeave.justLeft(req.playerId) then
		return nil
	end
	local player = Game.getOfflinePlayer(req.playerId)
	if not player or player:getAccountId() ~= req.accountId then
		return "failed", "Personagem não encontrado nesta conta."
	end
	local t = os.time()

	if req.action == "start" then
		if rotationBusy(req.accountId) then
			return "failed", "O revezamento do bot está ligado nesta conta. Pare o revezamento antes de mandar alguém para a hunt idle."
		end
		regenOffline(player, t)
		local ok, msg = Gerivia.Idle.start(player, req.areaId, req.hours, nil, { remote = true, ip = lastIp(req.playerId) })
		if not ok then
			return "failed", msg
		end
		player:saveNow()
		-- a hunt começa agora: o tempo fora do jogo já foi contado na stamina acima
		db.query(string.format("UPDATE `players` SET `lastlogout` = %d WHERE `id` = %d", t, req.playerId))
		return "done", msg
	end

	if req.action == "stop" then
		local row = Gerivia.Idle.activeHunt(req.playerId)
		if not row then
			return "failed", "Este personagem não está em hunt idle."
		end
		local msgs, status = Gerivia.Idle.deliver(player, row, { offline = true })
		player:saveNow()
		if status == "done" then
			-- a stamina gravada já é a do fim da hunt: o próximo login só recupera daqui para frente
			db.query(string.format("UPDATE `players` SET `lastlogout` = %d WHERE `id` = %d", t, req.playerId))
		end
		saveEstimates(player)
		return "done", table.concat(msgs, " ")
	end

	return "failed", "Pedido desconhecido."
end

local tick = GlobalEvent("GeriviaIdleRemote")
function tick.onThink(interval)
	if not cfg().enabled or not rcfg().enabled then
		return true
	end
	local t = os.time()
	local reqs = {}
	local r = db.storeQuery(string.format("SELECT `id`, `account_id`, `player_id`, `action`, `area_id`, `hours`, `created_at` FROM `gerivia_idle_requests` WHERE `status` = 'pending' ORDER BY `id` LIMIT %d", rcfg().maxPerTick or 20))
	if r then
		repeat
			reqs[#reqs + 1] = {
				id = Result.getNumber(r, "id"),
				accountId = Result.getNumber(r, "account_id"),
				playerId = Result.getNumber(r, "player_id"),
				action = Result.getString(r, "action"),
				areaId = Result.getString(r, "area_id"),
				hours = Result.getNumber(r, "hours"),
				createdAt = Result.getNumber(r, "created_at"),
			}
		until not Result.next(r)
		Result.free(r)
	end
	for _, req in ipairs(reqs) do
		if t - req.createdAt > (rcfg().expireSeconds or 600) then
			reply(req.id, "failed", "O pedido demorou demais. Tente de novo.")
		else
			local ok, status, msg = pcall(handle, req)
			if not ok then
				logger.error("[GeriviaIdleRemote] pedido {}: {}", req.id, tostring(status))
				reply(req.id, "failed", "Não deu certo agora. Tente de novo em instantes.")
			elseif status then
				reply(req.id, status, msg)
				logger.info("[GeriviaIdleRemote] pedido {} ({} de {}): {}", req.id, req.action, req.playerId, status)
			end
		end
	end
	return true
end
tick:interval(math.max(1, Gerivia.Config.idle.remote and Gerivia.Config.idle.remote.pollSeconds or 5) * 1000)
tick:register()

-- Áreas da hunt idle para o site (também depois de a equipe trocar o nível de uma hunt).
function Gerivia.publishIdleAreas()
	local values = {}
	for i, area in ipairs(Gerivia.IdleAreas) do
		values[#values + 1] = string.format("(%s, %d, %s, %d, %d, %d, %s)", db.escapeString(area.id), i, db.escapeString(area.name), math.max(cfg().minLevel, area.minLevel), area.recLevel or 0, area.suppliesPerHour or 0, db.escapeString(table.concat(area.creatures or {}, ", ")))
	end
	db.query("DELETE FROM `gerivia_idle_areas`")
	if #values > 0 then
		db.query("INSERT INTO `gerivia_idle_areas` (`id`, `sort`, `name`, `min_level`, `rec_level`, `supplies_per_hour`, `creatures`) VALUES " .. table.concat(values, ", "))
	end
end

local startup = GlobalEvent("GeriviaIdleRemoteStartup")
function startup.onStartup()
	-- espera o db_setup criar as tabelas
	addEvent(function()
		if Gerivia.ensureIdleAreas then
			Gerivia.ensureIdleAreas()
		end
		Gerivia.publishIdleAreas()
		-- pedido que ficou parado durante a reinicialização
		db.query(string.format("UPDATE `gerivia_idle_requests` SET `status` = 'failed', `message` = 'O servidor reiniciou. Tente de novo.', `done_at` = %d WHERE `status` = 'pending' AND `created_at` < %d", os.time(), os.time() - (rcfg().expireSeconds or 600)))
	end, 2000)
	return true
end
startup:register()

local logout = CreatureEvent("GeriviaIdleEstimatesLogout")
function logout.onLogout(player)
	pcall(saveEstimates, player)
	return true
end
logout:register()

local login = CreatureEvent("GeriviaIdleEstimatesLogin")
function login.onLogin(player)
	-- personagem que nunca saiu do jogo depois desta versão também aparece com estimativa
	pcall(saveEstimates, player)
	return true
end
login:register()

Gerivia.IdleRemote = { handle = handle, saveEstimates = saveEstimates, regenOffline = regenOffline }
