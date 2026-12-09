local deathListEnabled = true

local function getKillerInfo(killer)
	local byPlayer = 0
	local killerName

	if killer then
		if killer:isPlayer() then
			byPlayer = 1
		else
			local master = killer:getMaster()
			if master and master ~= killer and master:isPlayer() then
				killer = master
				byPlayer = 1
			end
		end

		killerName = killer:isMonster() and killer:getType():getNameDescription() or killer:getName()
	else
		killerName = "field item"
	end

	return killerName, byPlayer
end

local function getMostDamageInfo(mostDamageKiller)
	local byPlayerMostDamage = 0
	local mostDamageKillerName

	if mostDamageKiller then
		if mostDamageKiller:isPlayer() then
			byPlayerMostDamage = 1
		else
			local master = mostDamageKiller:getMaster()
			if master and master ~= mostDamageKiller and master:isPlayer() then
				mostDamageKiller = master
				byPlayerMostDamage = 1
			end
		end

		mostDamageKillerName = mostDamageKiller:isMonster() and mostDamageKiller:getType():getNameDescription() or mostDamageKiller:getName()
	else
		mostDamageKillerName = "field item"
	end

	return mostDamageKillerName, byPlayerMostDamage
end

local function serializeParticipants(participants)
	if not participants or #participants == 0 then
		return ""
	end

	local result = {}
	for _, participant in ipairs(participants) do
		local entry = string.format("Name: %s\nType: %s", participant.name, participant.type)
		result[#result + 1] = entry
	end
	return table.concat(result, "\n\n")
end

local function saveDeathRecord(playerGuid, player, killerName, byPlayer, mostDamageName, byPlayerMostDamage, unjustified, mostDamageUnjustified, participants)
	local participantsString = serializeParticipants(participants)
	local query = string.format(
		"INSERT INTO `player_deaths` (`player_id`, `time`, `level`, `killed_by`, `is_player`, `mostdamage_by`, `mostdamage_is_player`, `unjustified`, `mostdamage_unjustified`, `participants`) " .. "VALUES (%d, %d, %d, %s, %d, %s, %d, %d, %d, %s)",
		playerGuid,
		os.time(),
		player:getLevel(),
		db.escapeString(killerName),
		byPlayer,
		db.escapeString(mostDamageName),
		byPlayerMostDamage,
		unjustified and 1 or 0,
		mostDamageUnjustified and 1 or 0,
		db.escapeString(participantsString)
	)
	-- IronOT/CodeRabbit: this must stay synchronous. handleGuildWar(), called
	-- right after this in onDeath, immediately does a synchronous
	-- getDeathRecords() read against this same table -- with an async write,
	-- that read can run before the INSERT lands, so a player's first-ever
	-- death could read 0 records and skip the guild-war kill/score update.
	db.query(query)
end

local function hasDeathRecord(playerGuid)
	local resultId = db.storeQuery("SELECT 1 FROM `player_deaths` WHERE `player_id` = " .. playerGuid .. " LIMIT 1")
	if not resultId then
		return false
	end

	Result.free(resultId)
	return true
end

-- Gerivia: as funções da guerra ficam abaixo; sem esta declaração, handleGuildWar chamava nil.
local checkForGuildWar, recordGuildWarKill, checkAndUpdateGuildWarScore, updateGuildWarScore, endGuildWarIfLimitReached

local function handleGuildWar(player, killer, mostDamageKiller, killerName, mostDamageName)
	if not player or not killer or not killer:isPlayer() or not player:getGuild() or not killer:getGuild() then
		return
	end

	local playerGuildId = player:getGuild():getId()
	local killerGuildId = killer:getGuild():getId()

	if playerGuildId == killerGuildId then
		return
	end

	if hasDeathRecord(player:getGuid()) then
		local warId = checkForGuildWar(playerGuildId, killerGuildId)
		if warId then
			recordGuildWarKill(killer, player, killerGuildId, playerGuildId, warId)
			checkAndUpdateGuildWarScore(warId, playerGuildId, killerGuildId, player:getName(), killerName, mostDamageName)
		end
	end
end

function checkForGuildWar(targetGuildId, killerGuildId)
	local resultId = db.storeQuery(string.format("SELECT `id` FROM `guild_wars` WHERE `status` = 1 AND ((`guild1` = %d AND `guild2` = %d) OR (`guild1` = %d AND `guild2` = %d))", killerGuildId, targetGuildId, targetGuildId, killerGuildId))

	local warId = false
	if resultId then
		warId = Result.getNumber(resultId, "id")
		Result.free(resultId)
	end

	return warId
end

function recordGuildWarKill(killer, player, killerGuildId, targetGuildId, warId)
	local playerName = player:getName()
	-- síncrono: o placar logo abaixo conta este abate
	db.query(string.format("INSERT INTO `guildwar_kills` (`killer`, `target`, `killerguild`, `targetguild`, `time`, `warid`) VALUES (%s, %s, %d, %d, %d, %d)", db.escapeString(killer:getName()), db.escapeString(playerName), killerGuildId, targetGuildId, os.time(), warId))
end

function checkAndUpdateGuildWarScore(warId, targetGuildId, killerGuildId, playerName, killerName, mostDamageName)
	local resultId = db.storeQuery(
		string.format(
			"SELECT `guild_wars`.`id`, `guild_wars`.`frags_limit`, "
				.. "(SELECT COUNT(1) FROM `guildwar_kills` WHERE `guildwar_kills`.`warid` = `guild_wars`.`id` AND `guildwar_kills`.`killerguild` = `guild_wars`.`guild1`) AS guild1_kills, "
				.. "(SELECT COUNT(1) FROM `guildwar_kills` WHERE `guildwar_kills`.`warid` = `guild_wars`.`id` AND `guildwar_kills`.`killerguild` = `guild_wars`.`guild2`) AS guild2_kills "
				.. "FROM `guild_wars` WHERE `status` = 1 AND `id` = %d",
			-- Gerivia: o filtro antigo (guild1 = matador OR guild2 = vítima) não achava a guerra quando o matador era a guild2
			warId
		)
	)

	if resultId then
		local guild1Kills = Result.getNumber(resultId, "guild1_kills")
		local guild2Kills = Result.getNumber(resultId, "guild2_kills")
		local fragsLimit = Result.getNumber(resultId, "frags_limit")
		Result.free(resultId)

		-- Gerivia: `killer` e `player` não existem aqui; as guildas vêm pelos ids
		local killerGuild = Game.loadGuild and Game.loadGuild(killerGuildId) or Guild(killerGuildId)
		local targetGuild = Game.loadGuild and Game.loadGuild(targetGuildId) or Guild(targetGuildId)
		if not killerGuild or not targetGuild then
			return
		end

		updateGuildWarScore(killerGuild, targetGuild, playerName, killerName, guild1Kills, guild2Kills, fragsLimit, warId)
		endGuildWarIfLimitReached(guild1Kills, guild2Kills, fragsLimit, warId, killerGuild, targetGuild)
	end
end

-- Gerivia: placar em português, com cada guilda no lado certo (guild1/guild2 da guerra).
function updateGuildWarScore(killerGuild, targetGuild, playerName, killerName, guild1Kills, guild2Kills, fragsLimit, warId)
	local w = Gerivia.Guild and db.storeQuery(string.format("SELECT `guild1` FROM `guild_wars` WHERE `id` = %d", warId))
	local killerIsGuild1 = true
	if w then
		killerIsGuild1 = Result.getNumber(w, "guild1") == killerGuild:getId()
		Result.free(w)
	end
	local mine = killerIsGuild1 and guild1Kills or guild2Kills
	local theirs = killerIsGuild1 and guild2Kills or guild1Kills
	local text = string.format("Guerra: %s matou %s. Placar: %s %d x %d %s (vence quem fizer %d).", killerName, playerName, killerGuild:getName(), mine, theirs, targetGuild:getName(), fragsLimit)
	for _, guild in ipairs({ killerGuild, targetGuild }) do
		for _, member in ipairs(guild:getMembersOnline()) do
			member:sendChannelMessage(member, text, TALKTYPE_CHANNEL_R1, CHANNEL_GUILD)
		end
	end
end

function endGuildWarIfLimitReached(guild1Kills, guild2Kills, fragsLimit, warId, killerGuild, targetGuild)
	if guild1Kills >= fragsLimit or guild2Kills >= fragsLimit then
		local text = string.format("A guilda %s venceu a guerra contra %s.", killerGuild:getName(), targetGuild:getName())
		local G = Gerivia.Guild
		if G and G.endWar then
			-- tira a guerra de quem está online na hora (Player:reloadGuildWars)
			G.endWar({ id = warId, guild1 = killerGuild:getId(), guild2 = targetGuild:getId() }, 4, nil)
		else
			db.query(string.format("UPDATE `guild_wars` SET `status` = 4, `ended` = %d WHERE `status` = 1 AND `id` = %d", os.time(), warId))
		end
		Game.broadcastMessage(text)
	end
end

local playerDeath = CreatureEvent("PlayerDeath")

function playerDeath.onDeath(player, corpse, killer, mostDamageKiller, unjustified, mostDamageUnjustified)
	if not deathListEnabled then
		return
	end

	local killers = player:getKillers(false)
	local participants = {}
	for _, entry in ipairs(killers) do
		local name = entry:isMonster() and entry:getType():getNameDescription() or entry:getName()
		local type = entry:isPlayer() and "player" or "monster"
		participants[#participants + 1] = { name = name, type = type }
	end

	local killerName, byPlayer = getKillerInfo(killer)
	local mostDamageName, byPlayerMostDamage = getMostDamageInfo(mostDamageKiller)

	player:takeScreenshot(byPlayer == 1 and SCREENSHOT_TYPE_DEATHPVP or SCREENSHOT_TYPE_DEATHPVE)

	if mostDamageKiller and mostDamageKiller:isPlayer() then
		mostDamageKiller:takeScreenshot(SCREENSHOT_TYPE_PLAYERKILL)
	end

	local playerGuid = player:getGuid()
	saveDeathRecord(playerGuid, player, killerName, byPlayer, mostDamageName, byPlayerMostDamage, unjustified, mostDamageUnjustified, participants)

	Webhook.sendMessage(":skull_crossbones: " .. player:getMarkdownLink() .. " has died. Killed at level _" .. player:getLevel() .. "_ by **" .. killerName .. "**.", announcementChannels["player-kills"])
	handleGuildWar(player, killer, mostDamageKiller, killerName, mostDamageName)
end

playerDeath:register()
