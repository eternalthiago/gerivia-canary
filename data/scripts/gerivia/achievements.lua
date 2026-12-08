-- Gerivia: conquistas e ranking da hunt idle e do bot online.
--   !conquistas   abre a janela de conquistas (também está no !menu)
--   !ranking      abre o ranking (também está no !menu)
-- A lista de conquistas fica em data/scripts/lib/gerivia_achievements.lua.
-- Na inicialização a lista é copiada para a tabela gerivia_achievement_defs, que o site lê.

Gerivia = Gerivia or {}
-- contas de teste fora (gerivia_contas_teste); o mesmo texto está em lib/gerivia_player.lua
Gerivia = Gerivia or {}
Gerivia.NOT_TEST_ACCOUNT = Gerivia.NOT_TEST_ACCOUNT or "NOT EXISTS (SELECT 1 FROM `gerivia_contas_teste` `ct` WHERE `ct`.`account_id` = `p`.`account_id`)"
local A = Gerivia.Achievements

local function cfg()
	return A.Config
end

local function n(resultId, key)
	return Result.getNumber(resultId, key) or 0
end

-- Tabelas e catálogo -------------------------------------------------------------

function A.createTables()
	local ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_achievement_defs` (
    `id` varchar(32) NOT NULL,
    `category` varchar(16) NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `points` int(11) UNSIGNED NOT NULL,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward` varchar(255) NOT NULL DEFAULT '',
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_achievement_defs_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_achievement_defs")
	end
	-- coluna nova (prêmios em boosts); bancos criados antes dela ganham a coluna aqui
	db.query("ALTER TABLE `gerivia_achievement_defs` ADD COLUMN IF NOT EXISTS `reward` varchar(255) NOT NULL DEFAULT '' AFTER `reward_gold`")
	ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_achievements` (
    `player_id` int(11) NOT NULL,
    `achievement_id` varchar(32) NOT NULL,
    `unlocked_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_achievements_pk` PRIMARY KEY (`player_id`, `achievement_id`),
    INDEX `gerivia_achievements_id` (`achievement_id`),
    INDEX `gerivia_achievements_time` (`unlocked_at`),
    CONSTRAINT `gerivia_achievements_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_achievements")
	end
end

-- Copia a lista do Lua para o banco (o site mostra nomes, descrições e pontos daqui).
function A.syncDefinitions()
	db.query("DELETE FROM `gerivia_achievement_defs`")
	for i, a in ipairs(A.List) do
		db.query(
			string.format(
				"INSERT INTO `gerivia_achievement_defs` (`id`, `category`, `name`, `description`, `stat`, `goal`, `points`, `reward_gold`, `reward`, `sort`) VALUES (%s, %s, %s, %s, %s, %d, %d, %d, %s, %d)",
				db.escapeString(a.id),
				db.escapeString(a.category),
				db.escapeString(a.name),
				db.escapeString(a.description),
				db.escapeString(a.stat),
				a.goal,
				a.points,
				a.rewardGold or 0,
				db.escapeString(A.rewardText(a)),
				i
			)
		)
	end
end

-- Estatísticas do personagem ------------------------------------------------------

local IDLE_NUM = "CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.%s')) AS SIGNED)"
local function idleField(name)
	return string.format(IDLE_NUM, name)
end

function A.loadStats(guid)
	local s = A.emptyStats()
	local q = string.format(
		"SELECT COUNT(*) AS `hunts`, COUNT(DISTINCT `area_id`) AS `areas`, COALESCE(SUM(%s), 0) AS `seconds`, COALESCE(MAX(%s), 0) AS `longest`, COALESCE(SUM(%s), 0) AS `kills`, COALESCE(SUM(%s), 0) AS `xp`, COALESCE(SUM(%s), 0) AS `gold` FROM `idle_hunts` WHERE `player_id` = %d AND `status` = 'done'",
		idleField("seconds"),
		idleField("seconds"),
		idleField("kills"),
		idleField("xp"),
		idleField("gold"),
		guid
	)
	local resultId = db.storeQuery(q)
	if resultId then
		s.idleHunts = n(resultId, "hunts")
		s.idleAreas = n(resultId, "areas")
		s.idleSeconds = n(resultId, "seconds")
		s.idleLongestSeconds = n(resultId, "longest")
		s.idleKills = n(resultId, "kills")
		s.idleXp = n(resultId, "xp")
		s.idleGold = n(resultId, "gold")
		Result.free(resultId)
	end
	resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `sessions`, COALESCE(SUM(CAST(IF(`ended_at` > 0, `ended_at`, `updated_at`) AS SIGNED) - CAST(`started_at` AS SIGNED)), 0) AS `seconds`, COALESCE(SUM(`kills`), 0) AS `kills`, COALESCE(SUM(`xp`), 0) AS `xp`, COALESCE(SUM(`loot_value`), 0) AS `loot` FROM `gerivia_bot_sessions` WHERE `player_id` = %d", guid))
	if resultId then
		s.botSessions = n(resultId, "sessions")
		s.botSeconds = math.max(0, n(resultId, "seconds"))
		s.botKills = n(resultId, "kills")
		s.botXp = n(resultId, "xp")
		s.botLoot = n(resultId, "loot")
		Result.free(resultId)
	end
	resultId = db.storeQuery(string.format("SELECT `level` FROM `players` WHERE `id` = %d", guid))
	if resultId then
		s.level = n(resultId, "level")
		Result.free(resultId)
	end
	return A.derive(s)
end

function A.loadUnlocked(guid)
	local unlocked = {}
	local resultId = db.storeQuery("SELECT `achievement_id`, `unlocked_at` FROM `gerivia_achievements` WHERE `player_id` = " .. guid)
	if resultId then
		repeat
			unlocked[Result.getString(resultId, "achievement_id")] = Result.getNumber(resultId, "unlocked_at")
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return unlocked
end

-- Confere e entrega conquistas novas. Devolve a lista desbloqueada agora.
function A.check(player)
	if not cfg().enabled or not player then
		return {}
	end
	local guid = player:getGuid()
	local stats = A.loadStats(guid)
	stats.level = player:getLevel()
	local unlocked = A.loadUnlocked(guid)
	local fresh = A.newlyUnlocked(stats, unlocked)
	if #fresh == 0 then
		return fresh
	end
	local t = os.time()
	local gold = 0
	for _, a in ipairs(fresh) do
		-- INSERT IGNORE: se outra checagem já gravou, não entrega de novo
		db.query(string.format("INSERT IGNORE INTO `gerivia_achievements` (`player_id`, `achievement_id`, `unlocked_at`) VALUES (%d, %s, %d)", guid, db.escapeString(a.id), t))
		unlocked[a.id] = t
		local reward = cfg().rewardsEnabled and (a.rewardGold or 0) or 0
		gold = gold + reward
		local prize = ""
		if cfg().rewardsEnabled and Gerivia.Boosts and a.rewards and #a.rewards > 0 then
			for _, r in ipairs(a.rewards) do
				Gerivia.Boosts.grant(player:getAccountId(), r[1], r[2] or 1, "conquista", a.id)
			end
			prize = A.rewardText(a)
		elseif reward > 0 then
			prize = string.format("%d gp no banco", reward)
		end
		local msg = string.format("Conquista desbloqueada: %s (+%d pontos)%s", a.name, a.points, prize ~= "" and (". Prêmio: " .. prize .. ".") or ".")
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, msg)
		if prize ~= "" and a.rewards and #a.rewards > 0 then
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "O prêmio ficou guardado na conta. Use no painel Gerivia, em Boosts.")
		end
		logger.info("[GeriviaConquistas] {} desbloqueou {}", player:getName(), a.id)
	end
	if gold > 0 then
		player:setBankBalance(player:getBankBalance() + gold)
	end
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	return fresh
end

-- Ranking ---------------------------------------------------------------------------

local function topQuery(q)
	local rows = {}
	local resultId = db.storeQuery(q)
	if resultId then
		repeat
			rows[#rows + 1] = { name = Result.getString(resultId, "name"), value = Result.getNumber(resultId, "value") }
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return rows
end

function A.topPoints(limit)
	return topQuery(
		string.format(
			"SELECT `p`.`name` AS `name`, SUM(`d`.`points`) AS `value` FROM `gerivia_achievements` `ga` JOIN `gerivia_achievement_defs` `d` ON `d`.`id` = `ga`.`achievement_id` JOIN `players` `p` ON `p`.`id` = `ga`.`player_id` WHERE `p`.`deletion` = 0 AND `p`.`group_id` <= %d AND " .. Gerivia.NOT_TEST_ACCOUNT .. " GROUP BY `ga`.`player_id`, `p`.`name` ORDER BY `value` DESC, MAX(`ga`.`unlocked_at`) ASC LIMIT %d",
			cfg().maxPublicGroupId,
			limit or 10
		)
	)
end

-- Horas de hunt (idle + bot) desde `since`.
function A.topHours(since, limit)
	return topQuery(
		string.format(
			"SELECT `p`.`name` AS `name`, FLOOR(SUM(`t`.`secs`) / 3600) AS `value` FROM ("
				.. "SELECT `player_id`, %s AS `secs` FROM `idle_hunts` WHERE `status` = 'done' AND `finished_at` >= %d "
				.. "UNION ALL SELECT `player_id`, CAST(IF(`ended_at` > 0, `ended_at`, `updated_at`) AS SIGNED) - CAST(`started_at` AS SIGNED) FROM `gerivia_bot_sessions` WHERE `started_at` >= %d"
				.. ") `t` JOIN `players` `p` ON `p`.`id` = `t`.`player_id` WHERE `p`.`deletion` = 0 AND `p`.`group_id` <= %d AND " .. Gerivia.NOT_TEST_ACCOUNT .. " GROUP BY `t`.`player_id`, `p`.`name` HAVING SUM(`t`.`secs`) >= 3600 ORDER BY SUM(`t`.`secs`) DESC LIMIT %d",
			idleField("seconds"),
			since,
			since,
			cfg().maxPublicGroupId,
			limit or 10
		)
	)
end

-- Guildas: horas de hunt (idle + bot) dos membros atuais desde `since`.
function A.topGuildHours(since, limit)
	return topQuery(
		string.format(
			"SELECT `g`.`name` AS `name`, FLOOR(SUM(`t`.`secs`) / 3600) AS `value` FROM ("
				.. "SELECT `player_id`, %s AS `secs` FROM `idle_hunts` WHERE `status` = 'done' AND `finished_at` >= %d "
				.. "UNION ALL SELECT `player_id`, CAST(IF(`ended_at` > 0, `ended_at`, `updated_at`) AS SIGNED) - CAST(`started_at` AS SIGNED) FROM `gerivia_bot_sessions` WHERE `started_at` >= %d"
				.. ") `t` JOIN `players` `p` ON `p`.`id` = `t`.`player_id` JOIN `guild_membership` `gm` ON `gm`.`player_id` = `p`.`id` JOIN `guilds` `g` ON `g`.`id` = `gm`.`guild_id` WHERE `p`.`deletion` = 0 AND `p`.`group_id` <= %d AND " .. Gerivia.NOT_TEST_ACCOUNT .. " GROUP BY `g`.`id`, `g`.`name` HAVING SUM(`t`.`secs`) >= 3600 ORDER BY SUM(`t`.`secs`) DESC LIMIT %d",
			idleField("seconds"),
			since,
			since,
			cfg().maxPublicGroupId,
			limit or 10
		)
	)
end

-- Eventos ---------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaAchievementsSetup")
function startup.onStartup()
	A.createTables()
	A.syncDefinitions()
	return true
end
startup:register()

-- No login: depois da entrega da hunt idle (que roda no próprio login).
local login = CreatureEvent("GeriviaAchievementsLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			A.check(p)
		end
	end, 1000)
	return true
end
login:register()

local function open(name)
	local talk = TalkAction(name)
	function talk.onSay(player)
		if not cfg().enabled then
			return true
		end
		if Gerivia.Menu and Gerivia.Menu.achievements then
			if name == "!ranking" then
				Gerivia.Menu.ranking(player)
			else
				Gerivia.Menu.achievements(player)
			end
		end
		return true
	end
	talk:groupType("normal")
	talk:register()
end
open("!conquistas")
open("!ranking")
