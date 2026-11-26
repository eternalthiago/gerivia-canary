-- Gerivia: hunt idle em grupo.
-- O líder de uma party escolhe a área e as horas no menu (Hunts idle > área > "Em grupo").
-- Cada membro online recebe um convite na tela; quando todos respondem (ou o tempo acaba),
-- quem aceitou parte junto. Bônus fixado na saída e gravado no snapshot de cada hunt:
--   +xpPerExtraMember % de XP e +lootPerExtraMember % de loot por membro além do líder,
--   e +sameGuildXp % de XP se todos forem da mesma guilda.
-- Cada membro tem a própria hunt (mesmas regras da hunt idle solo: PZ, stamina, supplies, limite
-- por conta e por IP). O site junta as hunts pela tabela `gerivia_group_hunt_members`.

local Group = {}
Gerivia.GroupHunt = Group
Group.pending = Group.pending or {} -- leaderGuid -> convite

local function gcfg()
	return Gerivia.Config.idle.group
end

function Group.createTables()
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_group_hunts` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `leader_id` int(11) NOT NULL,
    `guild_id` int(11) NOT NULL DEFAULT 0,
    `area_id` varchar(32) NOT NULL,
    `hours` tinyint(3) UNSIGNED NOT NULL,
    `members` tinyint(3) UNSIGNED NOT NULL,
    `xp_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `loot_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `started_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_group_hunts_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_group_hunts_guild` (`guild_id`, `started_at`),
    INDEX `gerivia_group_hunts_started` (`started_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_group_hunt_members` (
    `group_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    CONSTRAINT `gerivia_group_hunt_members_pk` PRIMARY KEY (`group_id`, `player_id`),
    INDEX `gerivia_group_hunt_members_player` (`player_id`),
    CONSTRAINT `gerivia_group_hunt_members_group_fk` FOREIGN KEY (`group_id`) REFERENCES `gerivia_group_hunts` (`id`) ON DELETE CASCADE,
    CONSTRAINT `gerivia_group_hunt_members_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
end

-- Bônus para n membros; guildId > 0 quando todos são da mesma guilda.
function Group.bonus(n, sameGuild)
	return Gerivia.IdleCalc.groupBonus(Gerivia.Config, n, sameGuild)
end

local function guildId(player)
	local g = player:getGuild()
	return g and g:getId() or 0
end

-- Party do jogador (líder incluído), só quem está online.
function Group.partyMembers(player)
	local party = player:getParty()
	if not party then
		return nil
	end
	local list, seen = {}, {}
	local function add(p)
		if p and not seen[p:getGuid()] then
			seen[p:getGuid()] = true
			list[#list + 1] = p
		end
	end
	add(party:getLeader())
	for _, m in ipairs(party:getMembers() or {}) do
		add(m)
	end
	return list
end

local function launch(leaderGuid)
	local inv = Group.pending[leaderGuid]
	Group.pending[leaderGuid] = nil
	if not inv then
		return
	end
	local c = gcfg()
	-- Confere de novo quem aceitou: pode ter saído da PZ, gastado o dinheiro etc.
	local ready = {}
	for guid in pairs(inv.accepted) do
		local p = Player(guid)
		if p then
			local ok, err = Gerivia.Idle.check(p, inv.areaId, inv.hours)
			if ok then
				ready[#ready + 1] = p
			else
				p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Você ficou fora da hunt em grupo: " .. err)
			end
		end
	end
	local leader = Player(leaderGuid)
	if #ready < c.minMembers or not leader then
		for _, p in ipairs(ready) do
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "A hunt em grupo não saiu: precisa de pelo menos " .. c.minMembers .. " pessoas prontas.")
		end
		return
	end
	table.sort(ready, function(a, b)
		return a:getGuid() == leaderGuid or (b:getGuid() ~= leaderGuid and a:getGuid() < b:getGuid())
	end)
	while #ready > c.maxMembers do
		table.remove(ready)
	end
	local gid = guildId(ready[1])
	local sameGuild = gid > 0
	for _, p in ipairs(ready) do
		sameGuild = sameGuild and guildId(p) == gid
	end
	local xp, loot = Group.bonus(#ready, sameGuild)
	db.query(string.format("INSERT INTO `gerivia_group_hunts` (`leader_id`, `guild_id`, `area_id`, `hours`, `members`, `xp_percent`, `loot_percent`, `started_at`) VALUES (%d, %d, %s, %d, %d, %d, %d, %d)", leaderGuid, sameGuild and gid or 0, db.escapeString(inv.areaId), inv.hours, #ready, xp, loot, os.time()))
	local groupId = 0
	local resultId = db.storeQuery("SELECT LAST_INSERT_ID() AS `id`")
	if resultId then
		groupId = Result.getNumber(resultId, "id")
		Result.free(resultId)
	end
	for _, p in ipairs(ready) do
		local guid = p:getGuid()
		if Gerivia.Idle.start(p, inv.areaId, inv.hours, { id = groupId, xp = xp, loot = loot }) then
			db.query(string.format("INSERT IGNORE INTO `gerivia_group_hunt_members` (`group_id`, `player_id`) VALUES (%d, %d)", groupId, guid))
		end
	end
	logger.info("[GeriviaIdle] hunt em grupo {} em {} com {} membros (xp +{}%, loot +{}%)", groupId, inv.areaId, #ready, xp, loot)
end

local function allAnswered(inv)
	for guid in pairs(inv.invited) do
		if inv.accepted[guid] == nil then
			return false
		end
	end
	return true
end

-- Resposta de um membro (true = vai, false = não vai).
function Group.answer(player, leaderGuid, yes)
	local inv = Group.pending[leaderGuid]
	if not inv or not inv.invited[player:getGuid()] then
		player:sendCancelMessage("Esse convite de hunt em grupo não vale mais.")
		return
	end
	if yes then
		local ok, err = Gerivia.Idle.check(player, inv.areaId, inv.hours)
		if not ok then
			player:sendCancelMessage(err)
			yes = false
		end
	end
	inv.accepted[player:getGuid()] = yes or nil
	if not yes then
		inv.invited[player:getGuid()] = nil
	end
	local leader = Player(leaderGuid)
	if leader and leader:getGuid() ~= player:getGuid() then
		leader:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("%s %s a hunt em grupo.", player:getName(), yes and "aceitou" or "recusou"))
	end
	if allAnswered(inv) then
		launch(leaderGuid)
	end
end

-- O líder chama a party para uma área.
function Group.invite(leader, areaId, hours)
	local c = gcfg()
	if not c.enabled then
		return
	end
	local party = leader:getParty()
	if not party or party:getLeader():getGuid() ~= leader:getGuid() then
		leader:sendCancelMessage("Só o líder de uma party pode chamar uma hunt em grupo.")
		return
	end
	local members = Group.partyMembers(leader)
	if #members < c.minMembers then
		leader:sendCancelMessage("Sua party precisa de pelo menos " .. c.minMembers .. " pessoas online.")
		return
	end
	local area, h = Gerivia.Idle.check(leader, areaId, hours)
	if not area then
		leader:sendCancelMessage(h)
		return
	end
	local inv = { areaId = area.id, hours = h, invited = {}, accepted = {}, expires = os.time() + c.inviteSeconds }
	local leaderGuid = leader:getGuid()
	inv.invited[leaderGuid] = true
	inv.accepted[leaderGuid] = true
	Group.pending[leaderGuid] = inv
	local count = 1
	for _, m in ipairs(members) do
		if m:getGuid() ~= leaderGuid and count < c.maxMembers then
			count = count + 1
			inv.invited[m:getGuid()] = true
			if Gerivia.Menu and Gerivia.Menu.groupInvite then
				Gerivia.Menu.groupInvite(m, leader:getName(), leaderGuid, area, inv.hours)
			end
		end
	end
	local xp, loot = Group.bonus(count, false)
	leader:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Convite enviado para %d pessoa(s). Com todos: +%d%% de XP e +%d%% de loot (mais %d%% de XP se forem da mesma guilda). Saída em até %d s.", count - 1, xp, loot, c.sameGuildXp, c.inviteSeconds))
	addEvent(function()
		local cur = Group.pending[leaderGuid]
		if cur == inv then
			launch(leaderGuid)
		end
	end, c.inviteSeconds * 1000)
end

local startup = GlobalEvent("GeriviaGroupHuntSetup")
function startup.onStartup()
	Group.createTables()
	return true
end
startup:register()
