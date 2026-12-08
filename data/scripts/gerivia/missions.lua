-- Gerivia: missões diárias e semanais com prêmios.
--   !missoes   abre a janela de missões (também está no !menu)
-- A lista de missões e o sorteio ficam em data/scripts/lib/gerivia_missions.lua.
--
-- Tabelas:
--   gerivia_mission_defs      catálogo copiado do Lua na inicialização (o site lê nomes e prêmios daqui)
--   gerivia_mission_counters  contadores que só o jogo sabe: login no dia, dias com login, abates online, diárias resgatadas
--   gerivia_mission_status    missões sorteadas de cada personagem no período, com progresso e resgate (o site lê daqui)
-- Hunts idle e horas de bot vêm das tabelas idle_hunts e gerivia_bot_sessions.

Gerivia = Gerivia or {}
local M = Gerivia.Missions

local function cfg()
	return M.Config
end

local function n(resultId, key)
	return Result.getNumber(resultId, key) or 0
end

local SCOPES = { "daily", "weekly" }

-- Abates online ainda não gravados (guid -> quantidade). Gravados a cada atualização e no logout.
M.pendingKills = M.pendingKills or {}
-- Último dia em que a presença já foi gravada (guid -> dayIndex), para não consultar o banco toda hora.
M.presenceDay = M.presenceDay or {}

-- Tabelas e catálogo ----------------------------------------------------------------------

function M.createTables()
	local tables = {
		gerivia_mission_defs = [[
CREATE TABLE IF NOT EXISTS `gerivia_mission_defs` (
    `id` varchar(32) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward_xp_percent` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `always` tinyint(1) NOT NULL DEFAULT 0,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_defs_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
		gerivia_mission_counters = [[
CREATE TABLE IF NOT EXISTS `gerivia_mission_counters` (
    `player_id` int(11) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `value` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_counters_pk` PRIMARY KEY (`player_id`, `scope`, `period_key`, `stat`),
    CONSTRAINT `gerivia_mission_counters_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
		gerivia_mission_status = [[
CREATE TABLE IF NOT EXISTS `gerivia_mission_status` (
    `player_id` int(11) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `mission_id` varchar(32) NOT NULL,
    `progress` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `period_end` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `claimed_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward_xp` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_status_pk` PRIMARY KEY (`player_id`, `scope`, `period_key`, `mission_id`),
    INDEX `gerivia_mission_status_period` (`scope`, `period_key`),
    INDEX `gerivia_mission_status_claimed` (`claimed_at`),
    CONSTRAINT `gerivia_mission_status_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
	}
	for _, name in ipairs({ "gerivia_mission_defs", "gerivia_mission_counters", "gerivia_mission_status" }) do
		if not db.query(tables[name]) then
			logger.error("[Gerivia] Falha ao criar a tabela " .. name)
		end
	end
end

function M.syncDefinitions()
	db.query("DELETE FROM `gerivia_mission_defs`")
	local sort = 0
	for _, scope in ipairs(SCOPES) do
		for _, m in ipairs(scope == "daily" and M.Daily or M.Weekly) do
			sort = sort + 1
			db.query(string.format("INSERT INTO `gerivia_mission_defs` (`id`, `scope`, `name`, `description`, `stat`, `goal`, `reward_gold`, `reward_xp_percent`, `always`, `sort`) VALUES (%s, %s, %s, %s, %s, %d, %d, %d, %d, %d)", db.escapeString(m.id), db.escapeString(scope), db.escapeString(m.name), db.escapeString(m.description), db.escapeString(m.stat), m.goal, m.rewardGold or 0, m.rewardXpPercent or 0, m.always and 1 or 0, sort))
		end
	end
end

-- Contadores --------------------------------------------------------------------------------

function M.addCounter(guid, scope, key, stat, amount)
	if amount <= 0 then
		return
	end
	db.query(string.format("INSERT INTO `gerivia_mission_counters` (`player_id`, `scope`, `period_key`, `stat`, `value`) VALUES (%d, %s, %d, %s, %d) ON DUPLICATE KEY UPDATE `value` = `value` + VALUES(`value`)", guid, db.escapeString(scope), key, db.escapeString(stat), amount))
end

function M.loadCounters(guid, scope, key)
	local out = {}
	local resultId = db.storeQuery(string.format("SELECT `stat`, `value` FROM `gerivia_mission_counters` WHERE `player_id` = %d AND `scope` = %s AND `period_key` = %d", guid, db.escapeString(scope), key))
	if resultId then
		repeat
			out[Result.getString(resultId, "stat")] = n(resultId, "value")
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return out
end

-- Grava a presença de hoje (login no dia e +1 dia na semana), uma vez por dia.
function M.markPresence(guid, t)
	local day = M.dayIndex(t)
	if M.presenceDay[guid] == day then
		return
	end
	local today = M.loadCounters(guid, "daily", day)
	if (today.logins or 0) == 0 then
		M.addCounter(guid, "daily", day, "logins", 1)
		M.addCounter(guid, "weekly", M.weekIndex(t), "loginDays", 1)
	end
	M.presenceDay[guid] = day
end

function M.flushKills(guid, t)
	local k = M.pendingKills[guid] or 0
	if k <= 0 then
		return
	end
	M.pendingKills[guid] = nil
	M.addCounter(guid, "daily", M.dayIndex(t), "kills", k)
	M.addCounter(guid, "weekly", M.weekIndex(t), "kills", k)
end

-- Estatísticas do período -------------------------------------------------------------------

local IDLE_NUM = "CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.%s')) AS SIGNED)"

function M.loadStats(guid, scope, t)
	local key, from, to = M.period(scope, t)
	local s = M.emptyStats()
	for stat, value in pairs(M.loadCounters(guid, scope, key)) do
		s[stat] = value
	end
	s.kills = (s.kills or 0) + (M.pendingKills[guid] or 0)
	local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `hunts`, COALESCE(SUM(%s), 0) AS `seconds`, COALESCE(SUM(%s), 0) AS `kills` FROM `idle_hunts` WHERE `player_id` = %d AND `status` = 'done' AND `finished_at` >= %d AND `finished_at` < %d", string.format(IDLE_NUM, "seconds"), string.format(IDLE_NUM, "kills"), guid, from, to))
	if resultId then
		s.idleHunts = n(resultId, "hunts")
		s.idleSeconds = n(resultId, "seconds")
		s.idleKills = n(resultId, "kills")
		Result.free(resultId)
	end
	-- horas de bot: só a parte de cada sessão que cai dentro do período
	resultId = db.storeQuery(string.format("SELECT COALESCE(SUM(GREATEST(0, LEAST(IF(`status` = 'running', %d, IF(`ended_at` > 0, `ended_at`, `updated_at`)), %d) - GREATEST(`started_at`, %d))), 0) AS `seconds` FROM `gerivia_bot_sessions` WHERE `player_id` = %d AND `started_at` < %d AND IF(`status` = 'running', %d, IF(`ended_at` > 0, `ended_at`, `updated_at`)) > %d", t, to, from, guid, to, t, from))
	if resultId then
		s.botSeconds = n(resultId, "seconds")
		Result.free(resultId)
	end
	return M.derive(s), key, from, to
end

function M.loadStatus(guid, scope, key)
	local out = {}
	local resultId = db.storeQuery(string.format("SELECT `mission_id`, `progress`, `claimed_at`, `reward_gold`, `reward_xp` FROM `gerivia_mission_status` WHERE `player_id` = %d AND `scope` = %s AND `period_key` = %d", guid, db.escapeString(scope), key))
	if resultId then
		repeat
			out[Result.getString(resultId, "mission_id")] = { progress = n(resultId, "progress"), claimedAt = n(resultId, "claimed_at"), rewardGold = n(resultId, "reward_gold"), rewardXp = n(resultId, "reward_xp") }
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return out
end

-- Atualização -----------------------------------------------------------------------------------

local function eligible(player)
	if not cfg().enabled or not player then
		return false
	end
	local group = player:getGroup()
	return not group or group:getId() <= cfg().maxPublicGroupId
end

-- Recalcula as missões do personagem nos dois períodos, grava para o site e avisa no jogo
-- o que acabou de ser cumprido. Devolve { daily = view, weekly = view }.
-- view = { key, endsAt, stats, list = { { def, cur, goal, done, claimedAt, rewardGold, rewardXp } } }
-- A lista vem na ordem das telas (M.sortReadyFirst): para resgatar, em andamento por progresso, resgatadas.
function M.refresh(player, quiet)
	if not eligible(player) then
		return nil
	end
	local guid = player:getGuid()
	local t = os.time()
	M.markPresence(guid, t)
	M.flushKills(guid, t)
	local isVip = player.isVip and player:isVip() or false
	local level = player:getLevel()
	local views = {}
	for _, scope in ipairs(SCOPES) do
		local stats, key, _, to = M.loadStats(guid, scope, t)
		local before = M.loadStatus(guid, scope, key)
		local view = { key = key, endsAt = to, stats = stats, list = {} }
		for i, m in ipairs(M.pick(scope, guid, key, isVip)) do
			local cur, goal, done = M.progress(stats, m)
			local old = before[m.id]
			local claimedAt = old and old.claimedAt or 0
			-- o prêmio fica fixo no primeiro registro do período (o nível pode subir antes do resgate)
			local rewardGold = old and old.rewardGold or M.rewardGold(m, level)
			local rewardXp = old and old.rewardXp or M.rewardXp(m, level, M.expForLevel)
			if claimedAt > 0 then
				cur = goal
			end
			db.query(string.format("INSERT INTO `gerivia_mission_status` (`player_id`, `scope`, `period_key`, `mission_id`, `progress`, `goal`, `period_end`, `updated_at`, `reward_gold`, `reward_xp`, `sort`) VALUES (%d, %s, %d, %s, %d, %d, %d, %d, %d, %d, %d) ON DUPLICATE KEY UPDATE `progress` = VALUES(`progress`), `goal` = VALUES(`goal`), `period_end` = VALUES(`period_end`), `updated_at` = VALUES(`updated_at`)", guid, db.escapeString(scope), key, db.escapeString(m.id), cur, goal, to, t, rewardGold, rewardXp, i))
			if done and claimedAt == 0 and not quiet and (not old or old.progress < goal) then
				player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Missão %s cumprida: %s. Resgate o prêmio no painel Gerivia, em Missões.", scope == "daily" and "diária" or "semanal", m.name))
			end
			view.list[#view.list + 1] = { def = m, scope = scope, cur = cur, goal = goal, done = done or claimedAt > 0, claimedAt = claimedAt, rewardGold = rewardGold, rewardXp = rewardXp }
		end
		-- ordem das telas: para resgatar no topo, depois a mais perto de completar (painel e menu usam esta lista)
		M.sortReadyFirst(view.list)
		views[scope] = view
	end
	return views
end

-- Resgata o prêmio de uma missão cumprida. Devolve true ou false, mensagem.
function M.claim(player, scope, missionId)
	if not eligible(player) then
		return false, "Missões desligadas."
	end
	local guid = player:getGuid()
	local t = os.time()
	local views = M.refresh(player, true)
	local entry
	for _, e in ipairs(views[scope] and views[scope].list or {}) do
		if e.def.id == missionId then
			entry = e
		end
	end
	if not entry then
		return false, "Essa missão não é mais do período atual."
	end
	if entry.claimedAt > 0 then
		return false, "Prêmio já resgatado."
	end
	if not entry.done then
		return false, string.format("Ainda falta: %d de %d.", entry.cur, entry.goal)
	end
	local key = views[scope].key
	db.query(string.format("UPDATE `gerivia_mission_status` SET `claimed_at` = %d, `progress` = `goal` WHERE `player_id` = %d AND `scope` = %s AND `period_key` = %d AND `mission_id` = %s AND `claimed_at` = 0", t, guid, db.escapeString(scope), key, db.escapeString(missionId)))
	if entry.rewardGold > 0 then
		player:setBankBalance(player:getBankBalance() + entry.rewardGold)
	end
	if entry.rewardXp > 0 then
		player:addExperience(entry.rewardXp, true)
	end
	if scope == "daily" then
		M.addCounter(guid, "weekly", M.weekIndex(t), "dailyClaims", 1)
	end
	logger.info("[GeriviaMissoes] {} resgatou {} ({} gp, {} xp)", player:getName(), missionId, entry.rewardGold, entry.rewardXp)
	if CONST_ME_GIFT_WRAPS then
		player:getPosition():sendMagicEffect(CONST_ME_GIFT_WRAPS)
	end
	local parts = {}
	if entry.rewardGold > 0 then
		parts[#parts + 1] = entry.rewardGold .. " gp no banco"
	end
	if entry.rewardXp > 0 then
		parts[#parts + 1] = entry.rewardXp .. " de XP"
	end
	return true, "Prêmio resgatado: " .. (#parts > 0 and table.concat(parts, " e ") or "missão concluída") .. "."
end

-- Eventos -----------------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaMissionsSetup")
function startup.onStartup()
	M.createTables()
	M.syncDefinitions()
	-- limpa períodos antigos (o site mostra só o atual e a semana anterior)
	local t = os.time()
	db.query(string.format("DELETE FROM `gerivia_mission_counters` WHERE (`scope` = 'daily' AND `period_key` < %d) OR (`scope` = 'weekly' AND `period_key` < %d)", M.dayIndex(t) - 14, M.weekIndex(t) - 8))
	db.query(string.format("DELETE FROM `gerivia_mission_status` WHERE (`scope` = 'daily' AND `period_key` < %d) OR (`scope` = 'weekly' AND `period_key` < %d)", M.dayIndex(t) - 14, M.weekIndex(t) - 8))
	return true
end
startup:register()

-- No login: depois da entrega da hunt idle (que roda no próprio login).
local login = CreatureEvent("GeriviaMissionsLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	player:registerEvent("GeriviaMissionsLogout")
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			M.refresh(p)
		end
	end, 1500)
	return true
end
login:register()

-- Abates contam para o dono do corpo (quem fez mais dano), no callback de loot.
-- O onKill do Canary é obsoleto e grava um aviso no log a cada abate.
local kill = EventCallback("GeriviaMissionsKill")
function kill.monsterPostDropLoot(monster, corpse)
	if not monster or not corpse or monster:getMaster() then
		return -- invocações não contam
	end
	local player = Player(corpse:getCorpseOwner())
	if player then
		local guid = player:getGuid()
		M.pendingKills[guid] = (M.pendingKills[guid] or 0) + 1
	end
end
kill:register()

local logout = CreatureEvent("GeriviaMissionsLogout")
function logout.onLogout(player)
	if cfg().enabled then
		M.refresh(player, true)
	end
	local guid = player:getGuid()
	M.pendingKills[guid] = nil
	M.presenceDay[guid] = nil
	return true
end
logout:register()

local tick = GlobalEvent("GeriviaMissionsRefresh")
function tick.onThink()
	if not cfg().enabled then
		return true
	end
	Gerivia.Spread.run("missions", M.refresh)
	return true
end
tick:interval(Gerivia.Spread.tickMs(M.Config.refreshMinutes * 60 * 1000))
tick:register()

local talk = TalkAction("!missoes")
function talk.onSay(player)
	if cfg().enabled and Gerivia.Menu and Gerivia.Menu.missions then
		Gerivia.Menu.missions(player)
	end
	return true
end
talk:groupType("normal")
talk:register()
