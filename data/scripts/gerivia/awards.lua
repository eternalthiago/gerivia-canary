-- Gerivia: premiações. Regras e categorias em data/scripts/lib/gerivia_awards.lua.
-- Painel: !menu > Premiações. Site: /premiacoes.
--
-- Tabelas (o site lê todas):
--   gerivia_award_snapshots  foto de nível, XP e skills no começo de cada dia (00:00 de Brasília)
--   gerivia_award_periods    dias/semanas já fechados e fotos já tiradas (trava contra fechar duas vezes)
--   gerivia_award_winners    pódio de cada categoria; o 1º leva o prêmio e o título até `title_until`
--   gerivia_award_seen       quando o personagem entrou pela 1ª vez (novato do dia); 0 = já existia
--   gerivia_award_excluded   contas fora da apuração além de W.Config.excludedAccountIds; a equipe sai pelo group_id
--   gerivia_milestones       marcos de 100 níveis alcançados (portal e painel)

Gerivia = Gerivia or {}
-- contas de teste fora (gerivia_contas_teste); o mesmo texto está em lib/gerivia_player.lua
Gerivia = Gerivia or {}
Gerivia.NOT_TEST_ACCOUNT = Gerivia.NOT_TEST_ACCOUNT or "NOT EXISTS (SELECT 1 FROM `gerivia_contas_teste` `ct` WHERE `ct`.`account_id` = `p`.`account_id`)"
local W = Gerivia.Awards

local DAY = 86400

local function cfg()
	return W.Config
end

local function n(resultId, k)
	return Result.getNumber(resultId, k) or 0
end

local function q(v)
	return db.escapeString(v)
end

local function M()
	return Gerivia.Missions
end

-- Início (Unix) de um dia pelo índice (mesmo fuso das missões).
function W.dayStart(day)
	return day * DAY - (M().Config.dayUtcOffsetMinutes or 0) * 60
end

-- Primeiro dia (índice) de uma semana.
function W.weekFirstDay(week)
	return week * 7 - 3
end

local ELIGIBLE = "`p`.`deletion` = 0 AND `p`.`group_id` <= %d AND NOT EXISTS (SELECT 1 FROM `gerivia_award_excluded` `x` WHERE `x`.`account_id` = `p`.`account_id`) AND " .. Gerivia.NOT_TEST_ACCOUNT
local function eligibleSql()
	local sql = string.format(ELIGIBLE, cfg().maxPublicGroupId)
	local ids = W.configExcludedIds()
	if #ids > 0 then
		sql = sql .. string.format(" AND `p`.`account_id` NOT IN (%s)", table.concat(ids, ","))
	end
	return sql
end

-- Tabelas ---------------------------------------------------------------------------------

function W.createTables()
	local defs = {
		[[
CREATE TABLE IF NOT EXISTS `gerivia_award_snapshots` (
    `day_key` int(11) NOT NULL,
    `player_id` int(11) NOT NULL,
    `level` int(11) UNSIGNED NOT NULL,
    `experience` bigint(20) UNSIGNED NOT NULL,
    `maglevel` int(11) UNSIGNED NOT NULL,
    `skill_fist` int(11) UNSIGNED NOT NULL,
    `skill_club` int(11) UNSIGNED NOT NULL,
    `skill_sword` int(11) UNSIGNED NOT NULL,
    `skill_axe` int(11) UNSIGNED NOT NULL,
    `skill_dist` int(11) UNSIGNED NOT NULL,
    `skill_shielding` int(11) UNSIGNED NOT NULL,
    `taken_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_snapshots_pk` PRIMARY KEY (`day_key`, `player_id`),
    INDEX `gerivia_award_snapshots_player` (`player_id`, `day_key`),
    CONSTRAINT `gerivia_award_snapshots_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_award_periods` (
    `scope` enum('snapshot','daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `starts_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `ends_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `closed_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_periods_pk` PRIMARY KEY (`scope`, `period_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_award_winners` (
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `category` varchar(16) NOT NULL,
    `band` varchar(8) NOT NULL DEFAULT '',
    `place` tinyint(3) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `player_name` varchar(255) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `value` bigint(20) NOT NULL,
    `title` varchar(64) NOT NULL DEFAULT '',
    `prize` varchar(32) NOT NULL DEFAULT '',
    `title_until` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL,
    `notified` tinyint(1) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_award_winners_pk` PRIMARY KEY (`scope`, `period_key`, `category`, `band`, `place`),
    INDEX `gerivia_award_winners_player` (`player_id`, `title_until`),
    INDEX `gerivia_award_winners_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_award_seen` (
    `player_id` int(11) NOT NULL,
    `first_seen` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_seen_pk` PRIMARY KEY (`player_id`),
    CONSTRAINT `gerivia_award_seen_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_award_excluded` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    CONSTRAINT `gerivia_award_excluded_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_milestones` (
    `player_id` int(11) NOT NULL,
    `level` int(11) UNSIGNED NOT NULL,
    `player_name` varchar(255) NOT NULL,
    `title` varchar(64) NOT NULL,
    `reached_at` int(11) UNSIGNED NOT NULL,
    `prize` varchar(255) NOT NULL DEFAULT '',
    CONSTRAINT `gerivia_milestones_pk` PRIMARY KEY (`player_id`, `level`),
    INDEX `gerivia_milestones_time` (`reached_at`),
    CONSTRAINT `gerivia_milestones_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
	}
	for _, sql in ipairs(defs) do
		if not db.query(sql) then
			logger.error("[Gerivia] Falha ao criar tabela das premiações")
		end
	end
end

-- Quem pode concorrer ------------------------------------------------------------------------

local function excludedAccounts()
	local out = {}
	local resultId = db.storeQuery("SELECT `account_id` FROM `gerivia_award_excluded`")
	if resultId then
		repeat
			out[n(resultId, "account_id")] = true
		until not Result.next(resultId)
		Result.free(resultId)
	end
	for _, id in ipairs(W.configExcludedIds()) do
		out[id] = true
	end
	return out
end

function W.eligible(player, excluded)
	if not cfg().enabled or not player then
		return false
	end
	local group = player:getGroup()
	if group and group:getId() > cfg().maxPublicGroupId then
		return false
	end
	excluded = excluded or excludedAccounts()
	return not excluded[player:getAccountId()]
end

-- Fotos -----------------------------------------------------------------------------------------

local function liveValues(player)
	return {
		level = player:getLevel(),
		experience = player:getExperience(),
		maglevel = player:getBaseMagicLevel(),
		skill_fist = player:getSkillLevel(SKILL_FIST),
		skill_club = player:getSkillLevel(SKILL_CLUB),
		skill_sword = player:getSkillLevel(SKILL_SWORD),
		skill_axe = player:getSkillLevel(SKILL_AXE),
		skill_dist = player:getSkillLevel(SKILL_DISTANCE),
		skill_shielding = player:getSkillLevel(SKILL_SHIELD),
	}
end

local function insertLive(day, guid, v, t)
	db.query(string.format(
		"INSERT IGNORE INTO `gerivia_award_snapshots` (`day_key`, `player_id`, `level`, `experience`, `maglevel`, `skill_fist`, `skill_club`, `skill_sword`, `skill_axe`, `skill_dist`, `skill_shielding`, `taken_at`) VALUES (%d, %d, %d, %d, %d, %d, %d, %d, %d, %d, %d, %d)",
		day, guid, v.level, v.experience, v.maglevel, v.skill_fist, v.skill_club, v.skill_sword, v.skill_axe, v.skill_dist, v.skill_shielding, t))
end

local function hasPeriod(scope, key)
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_award_periods` WHERE `scope` = %s AND `period_key` = %d", q(scope), key))
	if resultId then
		Result.free(resultId)
		return true
	end
	return false
end
W.hasPeriod = hasPeriod

local function markPeriod(scope, key, from, to, t)
	db.query(string.format("INSERT IGNORE INTO `gerivia_award_periods` (`scope`, `period_key`, `starts_at`, `ends_at`, `closed_at`) VALUES (%s, %d, %d, %d, %d)", q(scope), key, from or 0, to or 0, t))
end

-- Foto do começo do dia `day`: online com os valores do jogo, offline com os do banco.
function W.takeSnapshot(day, t)
	if hasPeriod("snapshot", day) then
		return false
	end
	local excluded = excludedAccounts()
	local online = {}
	for _, player in ipairs(Game.getPlayers()) do
		local guid = player:getGuid()
		online[#online + 1] = guid
		if W.eligible(player, excluded) then
			insertLive(day, guid, liveValues(player), t)
		end
	end
	local notOnline = #online > 0 and string.format(" AND `p`.`id` NOT IN (%s)", table.concat(online, ",")) or ""
	db.query(string.format(
		"INSERT IGNORE INTO `gerivia_award_snapshots` (`day_key`, `player_id`, `level`, `experience`, `maglevel`, `skill_fist`, `skill_club`, `skill_sword`, `skill_axe`, `skill_dist`, `skill_shielding`, `taken_at`) SELECT %d, `p`.`id`, `p`.`level`, `p`.`experience`, `p`.`maglevel`, `p`.`skill_fist`, `p`.`skill_club`, `p`.`skill_sword`, `p`.`skill_axe`, `p`.`skill_dist`, `p`.`skill_shielding`, %d FROM `players` `p` WHERE %s%s",
		day, t, eligibleSql(), notOnline))
	markPeriod("snapshot", day, W.dayStart(day), W.dayStart(day + 1), t)
	return true
end

-- No login: base do dia para quem ainda não tem foto (personagem novo) e data da 1ª entrada.
function W.onFirstLogin(player, t)
	local guid = player:getGuid()
	db.query(string.format("INSERT IGNORE INTO `gerivia_award_seen` (`player_id`, `first_seen`) VALUES (%d, %d)", guid, t))
	if W.eligible(player) and hasPeriod("snapshot", M().dayIndex(t)) then
		insertLive(M().dayIndex(t), guid, liveValues(player), t)
	end
end

-- Leitura de agregados por personagem ----------------------------------------------------------

local function sumInto(rows, sql, field)
	local resultId = db.storeQuery(sql)
	if resultId then
		repeat
			local pid = n(resultId, "player_id")
			local r = rows[pid]
			if r then
				r.gains[field] = (r.gains[field] or 0) + n(resultId, "v")
			end
		until not Result.next(resultId)
		Result.free(resultId)
	end
end

local SNAP_COLS = { "level", "experience", "maglevel", "skill_fist", "skill_club", "skill_sword", "skill_axe", "skill_dist", "skill_shielding" }

local function snapCols(alias, prefix)
	local out = {}
	for _, c in ipairs(SNAP_COLS) do
		out[#out + 1] = string.format("`%s`.`%s` AS `%s%s`", alias, c, prefix, c)
	end
	return table.concat(out, ", ")
end

local function readSnap(resultId, prefix)
	local out = {}
	for _, c in ipairs(SNAP_COLS) do
		out[c] = n(resultId, prefix .. c)
	end
	return out
end

-- Personagens com foto no começo (startSql) e no fim (endDay). Devolve mapa playerId -> linha.
local function loadRows(startJoin, endDay, extraCols)
	local rows, list = {}, {}
	local sql = string.format(
		"SELECT `p`.`id` AS `player_id`, `p`.`name`, `p`.`account_id`, %s, %s%s FROM `players` `p` %s JOIN `gerivia_award_snapshots` `e` ON `e`.`player_id` = `p`.`id` AND `e`.`day_key` = %d LEFT JOIN `gerivia_award_seen` `seen` ON `seen`.`player_id` = `p`.`id` WHERE %s",
		snapCols("s", "a_"), snapCols("e", "b_"), extraCols or "", startJoin, endDay, eligibleSql())
	local resultId = db.storeQuery(sql)
	if resultId then
		repeat
			local from, to = readSnap(resultId, "a_"), readSnap(resultId, "b_")
			local r = {
				playerId = n(resultId, "player_id"),
				name = Result.getString(resultId, "name"),
				accountId = n(resultId, "account_id"),
				startLevel = from.level,
				firstSeen = n(resultId, "first_seen"),
				gains = W.snapshotGains(from, to),
				current = W.snapshotGains({}, to),
			}
			rows[r.playerId] = r
			list[#list + 1] = r
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return rows, list
end

local IDLE_NUM = "CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.%s')) AS SIGNED)"
local function idle(field)
	return string.format(IDLE_NUM, field)
end

-- Ganhos do dia `day` (fotos de day e day + 1 mais os contadores do dia).
function W.dailyRows(day)
	local from, to = W.dayStart(day), W.dayStart(day + 1)
	local rows, list = loadRows(string.format("JOIN `gerivia_award_snapshots` `s` ON `s`.`player_id` = `p`.`id` AND `s`.`day_key` = %d", day), day + 1, ", COALESCE(`seen`.`first_seen`, 0) AS `first_seen`")
	if #list == 0 then
		return list
	end
	-- abates online (bot incluso) e na hunt idle
	sumInto(rows, string.format("SELECT `player_id`, `value` AS `v` FROM `gerivia_mission_counters` WHERE `scope` = 'daily' AND `period_key` = %d AND `stat` = 'kills'", day), "kills")
	sumInto(rows, string.format("SELECT `player_id`, COALESCE(SUM(%s), 0) AS `v` FROM `idle_hunts` WHERE `status` = 'done' AND `finished_at` >= %d AND `finished_at` < %d GROUP BY `player_id`", idle("kills"), from, to), "kills")
	-- tasks resgatadas
	sumInto(rows, string.format("SELECT `player_id`, COUNT(*) AS `v` FROM `gerivia_task_status` WHERE `claimed_at` >= %d AND `claimed_at` < %d GROUP BY `player_id`", from, to), "tasks")
	-- lucro: sessões de bot encerradas no dia e hunts idle terminadas no dia
	sumInto(rows, string.format("SELECT `player_id`, COALESCE(SUM(CAST(`loot_value` AS SIGNED) - CAST(`supplies_spent` AS SIGNED)), 0) AS `v` FROM `gerivia_bot_sessions` WHERE `status` = 'stopped' AND IF(`ended_at` > 0, `ended_at`, `updated_at`) >= %d AND IF(`ended_at` > 0, `ended_at`, `updated_at`) < %d GROUP BY `player_id`", from, to), "profit")
	sumInto(rows, string.format("SELECT `player_id`, COALESCE(SUM(%s + %s + %s - CAST(`supplies_cost` AS SIGNED)), 0) AS `v` FROM `idle_hunts` WHERE `status` = 'done' AND `finished_at` >= %d AND `finished_at` < %d GROUP BY `player_id`", idle("gold"), idle("itemsValue"), idle("suppliesRefund"), from, to), "profit")
	-- horas de hunt: parte de cada sessão de bot dentro do dia e hunts idle terminadas no dia
	-- (sessão ainda "running": vale até a última gravação + 15 min, para uma sessão presa por queda não contar o dia todo)
	local runningEnd = "LEAST(`updated_at` + 900, %d)"
	local sessionEnd = string.format("IF(`status` = 'running', %s, IF(`ended_at` > 0, `ended_at`, `updated_at`))", string.format(runningEnd, to))
	sumInto(rows, string.format("SELECT `player_id`, COALESCE(SUM(GREATEST(0, CAST(LEAST(%s, %d) AS SIGNED) - CAST(GREATEST(`started_at`, %d) AS SIGNED))), 0) AS `v` FROM `gerivia_bot_sessions` WHERE `started_at` < %d AND %s > %d GROUP BY `player_id`", sessionEnd, to, from, to, sessionEnd, from), "huntSeconds")
	sumInto(rows, string.format("SELECT `player_id`, COALESCE(SUM(%s), 0) AS `v` FROM `idle_hunts` WHERE `status` = 'done' AND `finished_at` >= %d AND `finished_at` < %d GROUP BY `player_id`", idle("seconds"), from, to), "huntSeconds")
	-- mortes no dia
	sumInto(rows, string.format("SELECT `player_id`, COUNT(*) AS `v` FROM `player_deaths` WHERE `time` >= %d AND `time` < %d GROUP BY `player_id`", from, to), "deaths")
	local rookieSince = to - cfg().rookieDays * DAY
	for _, r in ipairs(list) do
		r.rookie = r.firstSeen > 0 and r.firstSeen >= rookieSince
	end
	return list
end

-- Ganhos da semana: primeira foto da semana contra a foto da segunda seguinte.
function W.weeklyRows(week)
	local first = W.weekFirstDay(week)
	local _, list = loadRows(string.format("JOIN (SELECT `player_id`, MIN(`day_key`) AS `d` FROM `gerivia_award_snapshots` WHERE `day_key` >= %d AND `day_key` < %d GROUP BY `player_id`) `b` ON `b`.`player_id` = `p`.`id` JOIN `gerivia_award_snapshots` `s` ON `s`.`player_id` = `p`.`id` AND `s`.`day_key` = `b`.`d`", first, first + 7), first + 7)
	return list
end

-- Fechamento ------------------------------------------------------------------------------------

local function grantOnce(accountId, product, ref)
	local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = %d AND `source` = 'premio' AND `ref` = %s", accountId, q(ref)))
	local got = resultId and n(resultId, "c") or 0
	if resultId then
		Result.free(resultId)
	end
	if got > 0 then
		return false
	end
	return Gerivia.Boosts and Gerivia.Boosts.grant(accountId, product, 1, "premio", ref) or false
end

-- Grava o pódio, entrega os boosts e devolve os vencedores (1º lugar).
local function savePodiums(scope, key, podiums, titleUntil, t)
	local winners = {}
	for _, pd in ipairs(podiums) do
		local c = pd.category
		local title = W.titleText(scope, c.id, pd.band)
		for _, row in ipairs(pd.podium) do
			local first = row.place == 1
			local prize = first and c.prize or ""
			db.query(string.format(
				"INSERT IGNORE INTO `gerivia_award_winners` (`scope`, `period_key`, `category`, `band`, `place`, `player_id`, `player_name`, `account_id`, `value`, `title`, `prize`, `title_until`, `created_at`) VALUES (%s, %d, %s, %s, %d, %d, %s, %d, %d, %s, %s, %d, %d)",
				q(scope), key, q(c.id), q(pd.band), row.place, row.playerId, q(row.name), row.accountId, row.value, q(title), q(prize), first and titleUntil or 0, t))
			if first then
				local ref = string.format("%s:%d:%s:%s", scope == "daily" and "d" or "s", key, c.id, pd.band)
				grantOnce(row.accountId, prize, ref)
				winners[#winners + 1] = { title = title, name = row.name, playerId = row.playerId, value = row.value, category = c }
				logger.info("[GeriviaPremios] {} {}: {} venceu {} com {}", scope, key, row.name, title, row.value)
			end
		end
	end
	return winners
end

local function announce(prefix, winners)
	if #winners == 0 or not Game.broadcastMessage then
		return
	end
	-- texto curto: só os nomes (o detalhe fica no painel e no site)
	local names, seen = {}, {}
	for _, w in ipairs(winners) do
		if not seen[w.name] then
			seen[w.name] = true
			names[#names + 1] = w.name
		end
	end
	local list = #names > 1 and (table.concat(names, ", ", 1, #names - 1) .. " e " .. names[#names]) or names[1]
	Game.broadcastMessage(string.format("%s %s. Veja no painel, em Ranking.", prefix, list), MESSAGE_EVENT_ADVANCE)
end

-- Avisa os vencedores online e marca como avisados.
local function notifyOnline()
	for _, player in ipairs(Game.getPlayers()) do
		W.notify(player)
	end
end

function W.closeDay(day, t)
	if hasPeriod("daily", day) then
		return false
	end
	if not hasPeriod("snapshot", day) or not hasPeriod("snapshot", day + 1) then
		return false
	end
	local from, to = W.dayStart(day), W.dayStart(day + 1)
	local winners = savePodiums("daily", day, W.dailyPodiums(W.dailyRows(day)), to + cfg().dailyTitleSeconds, t)
	markPeriod("daily", day, from, to, t)
	announce("Melhores do dia:", winners)
	return true
end

function W.closeWeek(week, t)
	if hasPeriod("weekly", week) then
		return false
	end
	local first = W.weekFirstDay(week)
	if not hasPeriod("snapshot", first + 7) then
		return false
	end
	local from, to = W.dayStart(first), W.dayStart(first + 7)
	local winners = savePodiums("weekly", week, W.weeklyPodiums(W.weeklyRows(week)), to + cfg().weeklyTitleSeconds, t)
	markPeriod("weekly", week, from, to, t)
	announce("Destaques da semana:", winners)
	return true
end

-- Roda no boot e a cada minuto: tira a foto do dia e fecha o que já acabou.
function W.tick(t)
	if not cfg().enabled then
		return
	end
	local day = M().dayIndex(t)
	if not hasPeriod("snapshot", day) then
		-- abates ainda na memória contam para o dia que acabou
		if M().flushKills then
			for _, player in ipairs(Game.getPlayers()) do
				M().flushKills(player:getGuid(), W.dayStart(day) - 1)
			end
		end
		W.takeSnapshot(day, t)
	end
	local changed = W.closeDay(day - 1, t)
	if W.closeWeek(M().weekIndex(t) - 1, t) then
		changed = true
	end
	if changed then
		W.titleCache = {}
		notifyOnline()
		db.query(string.format("DELETE FROM `gerivia_award_snapshots` WHERE `day_key` < %d", day - cfg().keepSnapshotDays))
	end
end

-- Títulos e avisos ----------------------------------------------------------------------------

W.titleCache = W.titleCache or {}

-- Títulos ativos do personagem: prêmios do dia/semana ainda valendo e o maior marco de nível.
function W.titles(guid, t)
	t = t or os.time()
	local c = W.titleCache[guid]
	if c and c.expires > t then
		return c.list
	end
	local list, expires = {}, t + 600
	local resultId = db.storeQuery(string.format("SELECT `title`, `title_until` FROM `gerivia_award_winners` WHERE `player_id` = %d AND `place` = 1 AND `title_until` > %d ORDER BY `scope` DESC, `title_until` DESC", guid, t))
	if resultId then
		repeat
			list[#list + 1] = Result.getString(resultId, "title")
			expires = math.min(expires, n(resultId, "title_until"))
		until not Result.next(resultId)
		Result.free(resultId)
	end
	-- maior marco de nível (pela conquista, que também vale para quem já passou do nível antes)
	resultId = db.storeQuery(string.format("SELECT MAX(CAST(SUBSTRING(`achievement_id`, 5) AS UNSIGNED)) AS `lvl` FROM `gerivia_achievements` WHERE `player_id` = %d AND `achievement_id` LIKE 'lvl\\_%%'", guid))
	if resultId then
		local lvl = n(resultId, "lvl")
		Result.free(resultId)
		if lvl > 0 then
			list[#list + 1] = W.milestoneTitle(lvl)
		end
	end
	W.titleCache[guid] = { list = list, expires = expires }
	return list
end

-- Mensagem para os prêmios ainda não avisados do personagem.
function W.notify(player)
	local guid = player:getGuid()
	local resultId = db.storeQuery(string.format("SELECT `scope`, `period_key`, `category`, `band`, `title`, `prize`, `value`, `title_until` FROM `gerivia_award_winners` WHERE `player_id` = %d AND `place` = 1 AND `notified` = 0", guid))
	if not resultId then
		return 0
	end
	local count = 0
	repeat
		count = count + 1
		local scope = Result.getString(resultId, "scope")
		local c = W.category(scope, Result.getString(resultId, "category"))
		local product = Gerivia.Boosts and Gerivia.Boosts.product(Result.getString(resultId, "prize"))
		local left = n(resultId, "title_until") - os.time()
		local titleText = left <= 0 and "" or (left > 86400 and string.format(" Título por %d dias.", math.ceil(left / 86400)) or string.format(" Título por %d h.", math.max(1, math.ceil(left / 3600))))
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Você ganhou: %s (%s).%s%s", Result.getString(resultId, "title"), c and W.valueText(c, n(resultId, "value")) or "", titleText, product and (" " .. product.name .. " em Boosts.") or ""))
	until not Result.next(resultId)
	Result.free(resultId)
	db.query(string.format("UPDATE `gerivia_award_winners` SET `notified` = 1 WHERE `player_id` = %d AND `notified` = 0", guid))
	W.titleCache[guid] = nil
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	return count
end

-- Vencedores (1º lugar) do último período fechado: { key, list = { { title, name, value, category } } }
function W.lastResults(scope)
	local out = { key = nil, list = {} }
	local resultId = db.storeQuery(string.format("SELECT MAX(`period_key`) AS `k` FROM `gerivia_award_periods` WHERE `scope` = %s", q(scope)))
	if resultId then
		local k = Result.getNumber(resultId, "k")
		Result.free(resultId)
		out.key = k and k > 0 and k or nil
	end
	if not out.key then
		return out
	end
	resultId = db.storeQuery(string.format("SELECT `category`, `band`, `player_name`, `value`, `title` FROM `gerivia_award_winners` WHERE `scope` = %s AND `period_key` = %d AND `place` = 1", q(scope), out.key))
	local byKey = {}
	if resultId then
		repeat
			byKey[Result.getString(resultId, "category") .. "/" .. Result.getString(resultId, "band")] = { title = Result.getString(resultId, "title"), name = Result.getString(resultId, "player_name"), value = n(resultId, "value") }
		until not Result.next(resultId)
		Result.free(resultId)
	end
	-- na ordem das categorias
	for _, c in ipairs(scope == "daily" and W.Daily or W.Weekly) do
		local bands = { "" }
		if c.banded then
			bands = {}
			for _, b in ipairs(cfg().hunterBands) do
				bands[#bands + 1] = b.id
			end
		end
		for _, band in ipairs(bands) do
			local r = byKey[c.id .. "/" .. band]
			if r then
				r.category = c
				out.list[#out.list + 1] = r
			end
		end
	end
	return out
end

-- Marcos de 100 níveis ------------------------------------------------------------------------

local function deliverChest(player, level)
	local W_ = W.Milestone
	local inbox = player:getInbox()
	local chestType = ItemType(W_.chestItemId)
	if not inbox or not chestType or chestType:getId() == 0 or (chestType.isContainer and not chestType:isContainer()) then
		return {}
	end
	local chest = inbox:addItem(chestType:getId(), 1, INDEX_WHEREEVER, FLAG_NOLIMIT)
	if not chest or not chest.addItem then
		return {}
	end
	if ITEM_ATTRIBUTE_DESCRIPTION then
		chest:setAttribute(ITEM_ATTRIBUTE_DESCRIPTION, string.format("Baú do marco: nível %d.", level))
	end
	local got = {}
	for _, s in ipairs(W.milestoneSupplies(level)) do
		local it = ItemType(s[1])
		if it and it:getId() ~= 0 and chest:addItem(it:getId(), s[2], INDEX_WHEREEVER, FLAG_NOLIMIT) then
			got[#got + 1] = string.format("%dx %s", s[2], s[1])
		end
	end
	return got
end

-- Entrega o marco `level` uma vez por personagem. Devolve true se entregou agora.
function W.reachMilestone(player, level, t)
	local guid = player:getGuid()
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_milestones` WHERE `player_id` = %d AND `level` = %d", guid, level))
	if resultId then
		Result.free(resultId)
		return false
	end
	local title = W.milestoneTitle(level)
	local prize = {}
	local supplies = deliverChest(player, level)
	if #supplies > 0 then
		prize[#prize + 1] = "baú no inbox (" .. table.concat(supplies, ", ") .. ")"
	end
	local boost = Gerivia.Boosts and Gerivia.Boosts.product(W.Milestone.boost)
	if boost and Gerivia.Boosts.grant(player:getAccountId(), boost.id, 1, "marco", string.format("%d:%d", guid, level)) then
		prize[#prize + 1] = boost.name
	end
	local outfit = W.Milestone.outfits[level]
	if outfit then
		local look = player:getSex() == PLAYERSEX_FEMALE and outfit.female or outfit.male
		if look then
			player:addOutfitAddon(look, outfit.addons or 0)
			prize[#prize + 1] = "outfit " .. (outfit.name or tostring(look))
		end
	end
	local achievementId = "lvl_" .. level
	if Gerivia.Achievements and Gerivia.Achievements.byId(achievementId) then
		db.query(string.format("INSERT IGNORE INTO `gerivia_achievements` (`player_id`, `achievement_id`, `unlocked_at`) VALUES (%d, %s, %d)", guid, q(achievementId), t))
	end
	local prizeText = table.concat(prize, ", ")
	db.query(string.format("INSERT IGNORE INTO `gerivia_milestones` (`player_id`, `level`, `player_name`, `title`, `reached_at`, `prize`) VALUES (%d, %d, %s, %s, %d, %s)", guid, level, q(player:getName()), q(title), t, q(prizeText:sub(1, 255))))
	W.titleCache[guid] = nil
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Marco do nível %d: você agora é %s! Prêmio: %s.", level, title, prizeText ~= "" and prizeText or "conquista"))
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	if Game.broadcastMessage then
		Game.broadcastMessage(string.format("%s chegou ao nível %d e virou %s!", player:getName(), level, title), MESSAGE_EVENT_ADVANCE)
	end
	logger.info("[GeriviaPremios] {} alcançou o marco {}", player:getName(), level)
	return true
end

-- Marcos que passaram sem o onAdvance (XP da hunt idle entregue no login antes de registrar o
-- evento, ou resgatada pelo site com o personagem offline): compara o nível atual com o maior
-- marco já entregue e com a última foto do dia. Quem já tinha o nível antes das premiações não recebe.
function W.catchUpMilestones(player, t)
	if not W.eligible(player) then
		return 0
	end
	local guid = player:getGuid()
	local baseLevel
	local resultId = db.storeQuery(string.format("SELECT `level` FROM `gerivia_award_snapshots` WHERE `player_id` = %d ORDER BY `day_key` DESC LIMIT 1", guid))
	if resultId then
		baseLevel = n(resultId, "level")
		Result.free(resultId)
	end
	if not baseLevel then
		return 0
	end
	resultId = db.storeQuery(string.format("SELECT COALESCE(MAX(`level`), 0) AS `lvl` FROM `gerivia_milestones` WHERE `player_id` = %d", guid))
	if resultId then
		baseLevel = math.max(baseLevel, n(resultId, "lvl"))
		Result.free(resultId)
	end
	local count = 0
	for _, level in ipairs(W.milestonesCrossed(baseLevel, player:getLevel())) do
		if W.reachMilestone(player, level, t) then
			count = count + 1
		end
	end
	return count
end

-- Eventos ------------------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaAwardsSetup")
function startup.onStartup()
	W.createTables()
	-- primeira vez: quem já existe não conta como novato
	local resultId = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_award_seen`")
	local seen = resultId and n(resultId, "c") or 0
	if resultId then
		Result.free(resultId)
	end
	if seen == 0 then
		db.query("INSERT IGNORE INTO `gerivia_award_seen` (`player_id`, `first_seen`) SELECT `id`, 0 FROM `players`")
	end
	-- primeira apuração depois que os outros scripts criaram as tabelas deles (boosts, tasks, missões)
	addEvent(function()
		W.tick(os.time())
	end, 5000)
	return true
end
startup:register()

local tick = GlobalEvent("GeriviaAwardsTick")
function tick.onThink()
	W.tick(os.time())
	return true
end
tick:interval(W.Config.checkSeconds * 1000)
tick:register()

local login = CreatureEvent("GeriviaAwardsLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	player:registerEvent("GeriviaAwardsAdvance")
	player:registerEvent("GeriviaAwardsLogout")
	W.onFirstLogin(player, os.time())
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			W.catchUpMilestones(p, os.time())
			W.notify(p)
		end
	end, 2500)
	return true
end
login:register()

local logout = CreatureEvent("GeriviaAwardsLogout")
function logout.onLogout(player)
	W.titleCache[player:getGuid()] = nil
	return true
end
logout:register()

local advance = CreatureEvent("GeriviaAwardsAdvance")
function advance.onAdvance(player, skill, oldLevel, newLevel)
	if skill ~= SKILL_LEVEL or not W.eligible(player) then
		return true
	end
	local t = os.time()
	for _, level in ipairs(W.milestonesCrossed(oldLevel, newLevel)) do
		W.reachMilestone(player, level, t)
	end
	return true
end
advance:register()

-- Títulos aparecem ao dar look no personagem.
local look = EventCallback("GeriviaAwardsLook")
function look.playerOnLook(player, thing, position, distance)
	if not cfg().enabled or not thing or not thing.isPlayer or not thing:isPlayer() then
		return
	end
	local titles = W.titles(thing:getGuid())
	if #titles > 0 then
		player:sendTextMessage(MESSAGE_LOOK, string.format("%s: %s.", thing:getId() == player:getId() and "Seus títulos" or "Títulos", table.concat(titles, ", ")))
	end
end
look:register()
