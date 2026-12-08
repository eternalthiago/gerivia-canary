-- Gerivia: torneio semanal de guildas.
-- Regras e prêmios em data/scripts/lib/gerivia_tournament.lua. O ranking aparece no !menu
-- (Ranking de guildas) e no site (/guildas).
--
-- Tabelas (o site lê todas):
--   gerivia_tourney_players  pontos totais de cada personagem na semana na última leitura
--   gerivia_tourney_scores   pontos que cada personagem fez para cada guilda na semana
--   gerivia_tourney_results  pódio de cada semana já fechada, com o prêmio e quantos membros receberam
--
-- A guilda vem de guild_membership no banco (o site muda as guildas na hora; o jogo só no login).

Gerivia = Gerivia or {}
local G = Gerivia.Tournament

local function cfg()
	return G.Config
end

local function n(resultId, k)
	return Result.getNumber(resultId, k) or 0
end

local function weekIndex(t)
	return Gerivia.Missions.weekIndex(t)
end

local function weekBounds(t)
	local key, from, to = Gerivia.Missions.period("weekly", t)
	return key, from, to
end

local function weekBoundsByKey(key)
	-- período de uma semana qualquer: qualquer instante dentro dela serve
	local firstDay = key * 7 - 3
	local offset = (Gerivia.Missions.Config.dayUtcOffsetMinutes or 0) * 60
	local from = firstDay * 86400 - offset
	return key, from, from + 7 * 86400
end
G.weekBoundsByKey = weekBoundsByKey

function G.createTables()
	local defs = {
		[[
CREATE TABLE IF NOT EXISTS `gerivia_tourney_players` (
    `week_key` int(11) NOT NULL,
    `player_id` int(11) NOT NULL,
    `total_points` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_tourney_players_pk` PRIMARY KEY (`week_key`, `player_id`),
    CONSTRAINT `gerivia_tourney_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_tourney_scores` (
    `week_key` int(11) NOT NULL,
    `guild_id` int(11) NOT NULL,
    `player_id` int(11) NOT NULL,
    `points` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_tourney_scores_pk` PRIMARY KEY (`week_key`, `guild_id`, `player_id`),
    INDEX `gerivia_tourney_scores_guild` (`guild_id`, `week_key`),
    CONSTRAINT `gerivia_tourney_scores_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
		[[
CREATE TABLE IF NOT EXISTS `gerivia_tourney_results` (
    `week_key` int(11) NOT NULL,
    `place` tinyint(3) UNSIGNED NOT NULL,
    `guild_id` int(11) NOT NULL,
    `guild_name` varchar(255) NOT NULL,
    `points` int(11) UNSIGNED NOT NULL,
    `members` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `rewarded` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `prize` varchar(32) NOT NULL DEFAULT '',
    `week_start` int(11) UNSIGNED NOT NULL,
    `week_end` int(11) UNSIGNED NOT NULL,
    `finalized_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_tourney_results_pk` PRIMARY KEY (`week_key`, `place`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]],
	}
	for _, q in ipairs(defs) do
		if not db.query(q) then
			logger.error("[Gerivia] Falha ao criar tabela do torneio de guildas")
		end
	end
end

-- Pontos ---------------------------------------------------------------------------------

function G.guildOf(guid)
	local resultId = db.storeQuery(string.format("SELECT `guild_id` FROM `guild_membership` WHERE `player_id` = %d", guid))
	if not resultId then
		return 0
	end
	local id = n(resultId, "guild_id")
	Result.free(resultId)
	return id
end

-- Estatísticas da semana do personagem.
function G.stats(guid, t)
	local s = { idleSeconds = 0, botSeconds = 0, tasksClaimed = 0, missionsClaimed = 0 }
	local _, from, to = weekBounds(t)
	if Gerivia.Missions and Gerivia.Missions.loadStats then
		local ms = Gerivia.Missions.loadStats(guid, "weekly", t)
		s.idleSeconds, s.botSeconds, s.missionsClaimed = ms.idleSeconds or 0, ms.botSeconds or 0, ms.dailyClaims or 0
	end
	if Gerivia.Tasks then
		local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_task_status` WHERE `player_id` = %d AND `claimed_at` >= %d AND `claimed_at` < %d", guid, from, to))
		if resultId then
			s.tasksClaimed = n(resultId, "c")
			Result.free(resultId)
		end
	end
	return s
end

-- Lê os pontos do personagem e passa para a guilda dele o que ganhou desde a última leitura.
function G.update(player)
	if not cfg().enabled or not player then
		return 0
	end
	local group = player:getGroup()
	if group and group:getId() > cfg().maxPublicGroupId then
		return 0
	end
	if Gerivia.isTestAccount and Gerivia.isTestAccount(player:getAccountId()) then
		return 0
	end
	local guid, t = player:getGuid(), os.time()
	local week = weekIndex(t)
	local total = G.points(G.stats(guid, t))
	local last = 0
	local resultId = db.storeQuery(string.format("SELECT `total_points` FROM `gerivia_tourney_players` WHERE `week_key` = %d AND `player_id` = %d", week, guid))
	if resultId then
		last = n(resultId, "total_points")
		Result.free(resultId)
	end
	local delta = G.delta(total, last)
	local guildId = G.guildOf(guid)
	if delta > 0 and guildId > 0 then
		db.query(string.format("INSERT INTO `gerivia_tourney_scores` (`week_key`, `guild_id`, `player_id`, `points`, `updated_at`) VALUES (%d, %d, %d, %d, %d) ON DUPLICATE KEY UPDATE `points` = `points` + VALUES(`points`), `updated_at` = VALUES(`updated_at`)", week, guildId, guid, delta, t))
	end
	if total ~= last or not resultId then
		db.query(string.format("INSERT INTO `gerivia_tourney_players` (`week_key`, `player_id`, `total_points`, `updated_at`) VALUES (%d, %d, %d, %d) ON DUPLICATE KEY UPDATE `total_points` = GREATEST(`total_points`, VALUES(`total_points`)), `updated_at` = VALUES(`updated_at`)", week, guid, total, t))
	end
	return delta
end

-- Classificação da semana: { { guildId, name, points, members, rank } }
function G.standings(week, limit)
	local rows = {}
	local resultId = db.storeQuery(string.format("SELECT `s`.`guild_id`, `g`.`name`, SUM(`s`.`points`) AS `points`, COUNT(DISTINCT `s`.`player_id`) AS `members` FROM `gerivia_tourney_scores` `s` JOIN `guilds` `g` ON `g`.`id` = `s`.`guild_id` WHERE `s`.`week_key` = %d GROUP BY `s`.`guild_id`, `g`.`name`", week))
	if resultId then
		repeat
			rows[#rows + 1] = { guildId = n(resultId, "guild_id"), name = Result.getString(resultId, "name"), points = n(resultId, "points"), members = n(resultId, "members") }
		until not Result.next(resultId)
		Result.free(resultId)
	end
	local ranked = G.rank(rows)
	if limit then
		while #ranked > limit do
			table.remove(ranked)
		end
	end
	return ranked
end

function G.results(week)
	local out = {}
	local resultId = db.storeQuery(string.format("SELECT `place`, `guild_name`, `points`, `rewarded`, `prize` FROM `gerivia_tourney_results` WHERE `week_key` = %d ORDER BY `place`", week))
	if resultId then
		repeat
			out[#out + 1] = { place = n(resultId, "place"), name = Result.getString(resultId, "guild_name"), points = n(resultId, "points"), rewarded = n(resultId, "rewarded"), prize = Result.getString(resultId, "prize") }
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return out
end

-- Gold do pódio: cada personagem da guilda com pontos suficientes, uma vez por semana.
-- Online: direto no banco do jogador (o save sobrescreveria um UPDATE); offline: UPDATE em players.
function G.payGold(week, guildId, amount)
	local paidKv = kv:scoped("gerivia-tourney-gold"):scoped(tostring(week))
	local q = db.storeQuery(string.format("SELECT `s`.`player_id` FROM `gerivia_tourney_scores` `s` WHERE `s`.`week_key` = %d AND `s`.`guild_id` = %d AND `s`.`points` >= %d", week, guildId, cfg().minPointsForPrize))
	if not q then
		return 0
	end
	local ids = {}
	repeat
		ids[#ids + 1] = n(q, "player_id")
	until not Result.next(q)
	Result.free(q)
	local paid = 0
	for _, pid in ipairs(ids) do
		if pid > 0 and not paidKv:get(tostring(pid)) then
			paidKv:set(tostring(pid), os.time())
			local online = Player(pid)
			if not online and Game.getPlayerByGUID then
				online = Game.getPlayerByGUID(pid)
			end
			if online then
				online:setBankBalance(online:getBankBalance() + amount)
				online:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Torneio de guildas: sua guilda ficou no pódio. +%d gp no banco.", amount))
			else
				db.query(string.format("UPDATE `players` SET `balance` = `balance` + %d WHERE `id` = %d", amount, pid))
			end
			paid = paid + 1
		end
	end
	logger.info("[GeriviaTorneio] semana {}: guilda {} recebeu {} gp para {} personagens", week, guildId, amount, paid)
	return paid
end

-- Fecha uma semana: grava o pódio e entrega os boosts. Só fecha uma vez (a 1ª linha trava).
function G.finalize(week)
	local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_tourney_results` WHERE `week_key` = %d", week))
	local done = resultId and n(resultId, "c") or 0
	if resultId then
		Result.free(resultId)
	end
	if done > 0 then
		return false
	end
	local _, from, to = weekBoundsByKey(week)
	local t = os.time()
	local podium = G.standings(week, #G.Prizes)
	if #podium == 0 then
		-- marca a semana como fechada sem guildas (place 0)
		db.query(string.format("INSERT IGNORE INTO `gerivia_tourney_results` (`week_key`, `place`, `guild_id`, `guild_name`, `points`, `week_start`, `week_end`, `finalized_at`) VALUES (%d, 0, 0, '', 0, %d, %d, %d)", week, from, to, t))
		return true
	end
	local announce = {}
	for _, row in ipairs(podium) do
		local prize = G.prize(row.rank)
		local rewarded = 0
		if prize and prize.boost and Gerivia.Boosts and Gerivia.Boosts.product(prize.boost) then
			local ref = "semana " .. week
			local accounts = {}
			local q = db.storeQuery(string.format("SELECT `p`.`account_id`, `s`.`player_id` FROM `gerivia_tourney_scores` `s` JOIN `players` `p` ON `p`.`id` = `s`.`player_id` WHERE `s`.`week_key` = %d AND `s`.`guild_id` = %d AND `s`.`points` >= %d ORDER BY `s`.`points` DESC", week, row.guildId, cfg().minPointsForPrize))
			if q then
				repeat
					local acc = n(q, "account_id")
					if acc > 0 and not accounts[acc] then
						accounts[acc] = true
					end
				until not Result.next(q)
				Result.free(q)
			end
			for acc in pairs(accounts) do
				local got = 0
				local c = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = %d AND `source` = 'torneio' AND `ref` = %s", acc, db.escapeString(ref)))
				if c then
					got = n(c, "c")
					Result.free(c)
				end
				if got == 0 and Gerivia.Boosts.grant(acc, prize.boost, 1, "torneio", ref) then
					rewarded = rewarded + 1
				end
			end
		end
		if prize and (prize.gold or 0) > 0 then
			G.payGold(week, row.guildId, prize.gold)
		end
		db.query(string.format("INSERT IGNORE INTO `gerivia_tourney_results` (`week_key`, `place`, `guild_id`, `guild_name`, `points`, `members`, `rewarded`, `prize`, `week_start`, `week_end`, `finalized_at`) VALUES (%d, %d, %d, %s, %d, %d, %d, %s, %d, %d, %d)", week, row.rank, row.guildId, db.escapeString(row.name), row.points, row.members, rewarded, db.escapeString(prize and prize.boost or ""), from, to, t))
		announce[#announce + 1] = string.format("%dº %s (%d pts)", row.rank, row.name, row.points)
		logger.info("[GeriviaTorneio] semana {}: {}º {} com {} pontos, {} contas premiadas", week, row.rank, row.name, row.points, rewarded)
	end
	if Game.broadcastMessage then
		Game.broadcastMessage("Torneio de guildas da semana encerrado: " .. table.concat(announce, ", ") .. ". Os membros receberam gold no banco e boosts no painel Gerivia, em Boosts.", MESSAGE_EVENT_ADVANCE)
	end
	return true
end

-- Fecha a semana anterior se ainda não foi fechada (roda no boot e a cada atualização).
function G.closePrevious(t)
	local prev = weekIndex(t) - 1
	local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_tourney_scores` WHERE `week_key` = %d", prev))
	local has = resultId and n(resultId, "c") or 0
	if resultId then
		Result.free(resultId)
	end
	if has > 0 then
		return G.finalize(prev)
	end
	return false
end

-- Pontos do personagem para a guilda atual nesta semana.
function G.myPoints(guid, guildId, week)
	local resultId = db.storeQuery(string.format("SELECT `points` FROM `gerivia_tourney_scores` WHERE `week_key` = %d AND `guild_id` = %d AND `player_id` = %d", week, guildId, guid))
	if not resultId then
		return 0
	end
	local v = n(resultId, "points")
	Result.free(resultId)
	return v
end

-- Eventos ----------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaTournamentSetup")
function startup.onStartup()
	G.createTables()
	G.closePrevious(os.time())
	-- guarda 26 semanas de pontos (o pódio fica para sempre)
	local old = weekIndex(os.time()) - 26
	db.query(string.format("DELETE FROM `gerivia_tourney_scores` WHERE `week_key` < %d", old))
	db.query(string.format("DELETE FROM `gerivia_tourney_players` WHERE `week_key` < %d", old))
	return true
end
startup:register()

local login = CreatureEvent("GeriviaTournamentLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	player:registerEvent("GeriviaTournamentLogout")
	local pid = player:getId()
	-- depois da hunt idle e das tasks
	addEvent(function()
		local p = Player(pid)
		if p then
			G.update(p)
		end
	end, 3000)
	return true
end
login:register()

local logout = CreatureEvent("GeriviaTournamentLogout")
function logout.onLogout(player)
	if cfg().enabled then
		G.update(player)
	end
	return true
end
logout:register()

local tick = GlobalEvent("GeriviaTournamentRefresh")
function tick.onThink()
	if not cfg().enabled then
		return true
	end
	local S = Gerivia.Spread
	local slice, first = S.nextSlice("tournament")
	if first then
		G.closePrevious(os.time())
	end
	for _, p in ipairs(Game.getPlayers()) do
		if S.inSlice(p:getGuid(), slice) then
			G.update(p)
		end
	end
	return true
end
tick:interval(Gerivia.Spread.tickMs(G.Config.refreshMinutes * 60 * 1000))
tick:register()
