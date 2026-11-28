-- Gerivia: tasks de caça diárias com prêmio.
--   !tasks   abre a janela das tasks (também está no !menu)
-- Regras, faixas e prêmios em data/scripts/lib/gerivia_tasks.lua.
--
-- Tabelas (o site lê as duas):
--   gerivia_task_status  as 3 tasks de cada personagem no dia, com progresso, prêmio e resgate
--   gerivia_task_streak  dias seguidos com as 3 tasks resgatadas (Baú do caçador)
-- Abates online contam no callback de loot (dono do corpo); abates idle vêm de idle_hunts.

Gerivia = Gerivia or {}
local T = Gerivia.Tasks

local function cfg()
	return T.Config
end

local function n(resultId, k)
	return Result.getNumber(resultId, k) or 0
end

-- guid -> { day = dayKey, tasks = { [slot] = linha } } das tasks de hoje (para contar abates sem ir ao banco)
T.cache = T.cache or {}
-- guid -> { [slot] = abates online ainda não gravados }
T.pending = T.pending or {}

local function expForLevel(level)
	local l = level - 1
	return math.floor((50 * l * l * l - 150 * l * l + 400 * l) / 3)
end

function T.rewardXp(pct, level)
	if (pct or 0) <= 0 then
		return 0
	end
	return math.max(0, math.floor((expForLevel(level + 1) - expForLevel(level)) * pct / 100))
end

-- Tabelas ---------------------------------------------------------------------------------

function T.createTables()
	local ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_task_status` (
    `player_id` int(11) NOT NULL,
    `day_key` int(11) NOT NULL,
    `slot` tinyint(3) UNSIGNED NOT NULL,
    `tier` varchar(16) NOT NULL,
    `area_id` varchar(32) NOT NULL,
    `area_name` varchar(64) NOT NULL,
    `creature` varchar(64) NOT NULL,
    `creatures_in_area` tinyint(3) UNSIGNED NOT NULL DEFAULT 1,
    `goal` int(11) UNSIGNED NOT NULL,
    `online_kills` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `idle_kills` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `progress` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward_xp` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `rerolls` tinyint(3) UNSIGNED NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `day_end` int(11) UNSIGNED NOT NULL,
    `claimed_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_task_status_pk` PRIMARY KEY (`player_id`, `day_key`, `slot`),
    INDEX `gerivia_task_status_day` (`day_key`),
    CONSTRAINT `gerivia_task_status_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_task_status")
	end
	ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_task_streak` (
    `player_id` int(11) NOT NULL,
    `streak` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `best` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `last_day` int(11) NOT NULL DEFAULT 0,
    `chests` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `last_reward` varchar(128) NOT NULL DEFAULT '',
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_task_streak_pk` PRIMARY KEY (`player_id`),
    CONSTRAINT `gerivia_task_streak_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_task_streak")
	end
end

-- Leitura -----------------------------------------------------------------------------------

function T.load(guid, day)
	local out = {}
	local resultId = db.storeQuery(string.format("SELECT * FROM `gerivia_task_status` WHERE `player_id` = %d AND `day_key` = %d ORDER BY `slot`", guid, day))
	if resultId then
		repeat
			local slot = n(resultId, "slot")
			out[slot] = {
				slot = slot,
				tier = Result.getString(resultId, "tier"),
				areaId = Result.getString(resultId, "area_id"),
				areaName = Result.getString(resultId, "area_name"),
				creature = Result.getString(resultId, "creature"),
				creatures = n(resultId, "creatures_in_area"),
				goal = n(resultId, "goal"),
				onlineKills = n(resultId, "online_kills"),
				idleKills = n(resultId, "idle_kills"),
				progress = n(resultId, "progress"),
				rewardGold = n(resultId, "reward_gold"),
				rewardXp = n(resultId, "reward_xp"),
				rerolls = n(resultId, "rerolls"),
				createdAt = n(resultId, "created_at"),
				dayEnd = n(resultId, "day_end"),
				claimedAt = n(resultId, "claimed_at"),
			}
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return out
end

function T.loadStreak(guid)
	local s = { streak = 0, best = 0, lastDay = 0, chests = 0, lastReward = "" }
	local resultId = db.storeQuery(string.format("SELECT `streak`, `best`, `last_day`, `chests`, `last_reward` FROM `gerivia_task_streak` WHERE `player_id` = %d", guid))
	if resultId then
		s.streak, s.best, s.lastDay, s.chests = n(resultId, "streak"), n(resultId, "best"), n(resultId, "last_day"), n(resultId, "chests")
		s.lastReward = Result.getString(resultId, "last_reward")
		Result.free(resultId)
	end
	return s
end

-- Sequência que vale hoje: se ontem não fechou o baú, a sequência já quebrou.
function T.currentStreak(s, today)
	if s.lastDay == today or s.lastDay == today - 1 then
		return s.streak
	end
	return 0
end

local function eligible(player)
	if not cfg().enabled or not player then
		return false
	end
	local group = player:getGroup()
	return not group or group:getId() <= cfg().maxPublicGroupId
end

local function insertTask(guid, day, task, t, dayEnd, level)
	task.rewardXp = T.rewardXp(task.xpPercent, level)
	db.query(string.format("INSERT INTO `gerivia_task_status` (`player_id`, `day_key`, `slot`, `tier`, `area_id`, `area_name`, `creature`, `creatures_in_area`, `goal`, `reward_gold`, `reward_xp`, `created_at`, `updated_at`, `day_end`) VALUES (%d, %d, %d, %s, %s, %s, %s, %d, %d, %d, %d, %d, %d, %d) ON DUPLICATE KEY UPDATE `slot` = `slot`", guid, day, task.slot, db.escapeString(task.tier), db.escapeString(task.areaId), db.escapeString(task.areaName), db.escapeString(task.creature), task.creatures, task.goal, task.rewardGold, task.rewardXp, t, t, dayEnd))
end

-- Garante as tasks de hoje no banco e no cache. Devolve day, tasks, dayEnd.
function T.ensure(player, t)
	local guid = player:getGuid()
	local day, _, dayEnd = T.dayBounds(t)
	local c = T.cache[guid]
	if c and c.day == day then
		return day, c.tasks, dayEnd
	end
	if c and c.day ~= day then
		-- abates de ontem ainda não gravados (até 5 min antes da virada) ficam para ontem
		for slot, k in pairs(T.pending[guid] or {}) do
			if k > 0 then
				db.query(string.format("UPDATE `gerivia_task_status` SET `online_kills` = `online_kills` + %d, `progress` = LEAST(`goal`, `online_kills` + `idle_kills`), `updated_at` = %d WHERE `player_id` = %d AND `day_key` = %d AND `slot` = %d AND `claimed_at` = 0", k, t, guid, c.day, slot))
			end
		end
		T.pending[guid] = nil
	end
	local tasks = T.load(guid, day)
	if not next(tasks) then
		for _, task in ipairs(T.daily(guid, day, player:getLevel())) do
			insertTask(guid, day, task, t, dayEnd, player:getLevel())
		end
		tasks = T.load(guid, day)
	end
	T.cache[guid] = { day = day, tasks = tasks }
	return day, tasks, dayEnd
end

local IDLE_KILLS = "CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.kills')) AS SIGNED)"

-- Desde quando a hunt idle conta para a task: o começo do dia. A hunt da madrugada é entregue
-- no 1º login do dia, segundos ANTES de as tasks do dia serem criadas, e antes ficava de fora.
-- Depois de uma troca (reroll), só conta o que terminou depois da troca.
function T.idleSince(task)
	local dayStart = task.dayEnd - 86400
	if (task.rerolls or 0) > 0 then
		return math.max(dayStart, task.createdAt)
	end
	return dayStart
end

local function idleKillsFor(guid, task)
	local kills = 0
	local resultId = db.storeQuery(string.format("SELECT COALESCE(SUM(%s), 0) AS `k` FROM `idle_hunts` WHERE `player_id` = %d AND `status` = 'done' AND `area_id` = %s AND `finished_at` >= %d AND `finished_at` < %d", IDLE_KILLS, guid, db.escapeString(task.areaId), T.idleSince(task), task.dayEnd))
	if resultId then
		kills = n(resultId, "k")
		Result.free(resultId)
	end
	return kills
end

-- Grava abates pendentes, soma a hunt idle e avisa no jogo o que acabou de ser cumprido.
-- Devolve { day, dayEnd, tasks = lista na ordem, streak, rerollsLeft }.
function T.refresh(player, quiet)
	if not eligible(player) then
		return nil
	end
	local guid = player:getGuid()
	local t = os.time()
	local day, tasks, dayEnd = T.ensure(player, t)
	local pend = T.pending[guid] or {}
	T.pending[guid] = nil
	local list, rerolls = {}, 0
	for slot = 1, #T.Tiers do
		local task = tasks[slot]
		if task then
			rerolls = rerolls + task.rerolls
			if task.claimedAt == 0 then
				task.onlineKills = task.onlineKills + (pend[slot] or 0)
				local idleRaw = idleKillsFor(guid, task)
				local before = task.progress
				local cur, idle, done = T.progress(task.goal, task.onlineKills, idleRaw, task.creatures)
				task.idleKills, task.progress = idle, cur
				db.query(string.format("UPDATE `gerivia_task_status` SET `online_kills` = %d, `idle_kills` = %d, `progress` = %d, `updated_at` = %d WHERE `player_id` = %d AND `day_key` = %d AND `slot` = %d AND `claimed_at` = 0", task.onlineKills, idle, cur, t, guid, day, slot))
				if done and before < task.goal and not quiet then
					player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Task %s cumprida: %d %s. Resgate o prêmio no painel Gerivia, em Tasks de caça.", task.tierName or T.tier(task.tier).name, task.goal, task.creature))
				end
			end
			task.done = task.claimedAt > 0 or task.progress >= task.goal
			task.tierName = (T.tier(task.tier) or {}).name or task.tier
			list[#list + 1] = task
		end
	end
	local isVip = player.isVip and player:isVip() or false
	local s = T.loadStreak(guid)
	return {
		day = day,
		dayEnd = dayEnd,
		tasks = list,
		streak = T.currentStreak(s, day),
		streakInfo = s,
		chestOpenedToday = s.lastDay == day,
		rerollsLeft = math.max(0, T.rerollLimit(isVip) - rerolls),
	}
end

-- Baú do caçador ---------------------------------------------------------------------------

local function openChest(player, day, t)
	local guid = player:getGuid()
	local s = T.loadStreak(guid)
	if s.lastDay == day then
		return nil
	end
	local streak = T.nextStreak(s.streak, s.lastDay, day)
	local reward = T.streakReward(streak)
	local gold = reward.gold or 0
	local parts = {}
	local boostName
	if reward.boost and Gerivia.Boosts and Gerivia.Boosts.Config.enabled and Gerivia.Boosts.product(reward.boost) then
		local ref = "dia " .. day
		local got = 0
		local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = %d AND `source` = 'tasks' AND `ref` = %s", player:getAccountId(), db.escapeString(ref)))
		if resultId then
			got = n(resultId, "c")
			Result.free(resultId)
		end
		if got == 0 and Gerivia.Boosts.grant(player:getAccountId(), reward.boost, 1, "tasks", ref) then
			boostName = Gerivia.Boosts.product(reward.boost).name
		else
			gold = gold + T.StreakBoostFallbackGold
		end
	elseif reward.boost then
		gold = gold + T.StreakBoostFallbackGold
	end
	if gold > 0 then
		player:setBankBalance(player:getBankBalance() + gold)
		parts[#parts + 1] = gold .. " gp no banco"
	end
	if boostName then
		parts[#parts + 1] = boostName .. " (guardado em Boosts)"
	end
	local text = table.concat(parts, " e ")
	db.query(string.format("INSERT INTO `gerivia_task_streak` (`player_id`, `streak`, `best`, `last_day`, `chests`, `last_reward`, `updated_at`) VALUES (%d, %d, %d, %d, 1, %s, %d) ON DUPLICATE KEY UPDATE `streak` = VALUES(`streak`), `best` = GREATEST(`best`, VALUES(`best`)), `last_day` = VALUES(`last_day`), `chests` = `chests` + 1, `last_reward` = VALUES(`last_reward`), `updated_at` = VALUES(`updated_at`)", guid, streak, streak, day, db.escapeString(text:sub(1, 128)), t))
	logger.info("[GeriviaTasks] {} abriu o baú (dia {} seguido): {}", player:getName(), streak, text)
	return streak, text
end

-- Ações ---------------------------------------------------------------------------------------

function T.claim(player, slot)
	local view = T.refresh(player, true)
	if not view then
		return false, "Tasks desligadas."
	end
	local task
	for _, x in ipairs(view.tasks) do
		if x.slot == slot then
			task = x
		end
	end
	if not task then
		return false, "Essa task não é mais de hoje."
	end
	if task.claimedAt > 0 then
		return false, "Prêmio já resgatado."
	end
	if not task.done then
		return false, string.format("Ainda falta: %d de %d.", task.progress, task.goal)
	end
	local guid, t = player:getGuid(), os.time()
	db.query(string.format("UPDATE `gerivia_task_status` SET `claimed_at` = %d, `progress` = `goal` WHERE `player_id` = %d AND `day_key` = %d AND `slot` = %d AND `claimed_at` = 0", t, guid, view.day, slot))
	-- confere no banco (dois cliques rápidos não pagam duas vezes)
	local fresh = T.load(guid, view.day)[slot]
	if not fresh or fresh.claimedAt ~= t then
		T.cache[guid] = nil
		return false, "Prêmio já resgatado."
	end
	task.claimedAt = t
	if task.rewardGold > 0 then
		player:setBankBalance(player:getBankBalance() + task.rewardGold)
	end
	if task.rewardXp > 0 then
		player:addExperience(task.rewardXp, true)
	end
	if CONST_ME_GIFT_WRAPS then
		player:getPosition():sendMagicEffect(CONST_ME_GIFT_WRAPS)
	end
	logger.info("[GeriviaTasks] {} resgatou a task {} ({} {}, {} gp, {} xp)", player:getName(), task.tier, task.goal, task.creature, task.rewardGold, task.rewardXp)
	local msg = string.format("Prêmio resgatado: %d gp no banco%s.", task.rewardGold, task.rewardXp > 0 and (" e " .. task.rewardXp .. " de XP") or "")
	-- baú quando as 3 do dia foram resgatadas
	local all = #view.tasks > 0
	for _, x in ipairs(view.tasks) do
		if x.claimedAt == 0 then
			all = false
		end
	end
	if all then
		local streak, text = openChest(player, view.day, t)
		if streak then
			msg = msg .. string.format(" Baú do caçador (%d dia%s seguido%s): %s.", streak, streak > 1 and "s" or "", streak > 1 and "s" or "", text)
			if CONST_ME_FIREWORK_YELLOW then
				player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
			end
		end
	end
	return true, msg
end

-- Troca uma task ainda não cumprida por outra da mesma dificuldade.
function T.reroll(player, slot)
	local view = T.refresh(player, true)
	if not view then
		return false, "Tasks desligadas."
	end
	if view.rerollsLeft <= 0 then
		return false, "Você já usou as trocas de hoje." .. (player:isVip() and "" or " VIP tem 2 trocas por dia.")
	end
	local task, taken, used = nil, {}, 0
	for _, x in ipairs(view.tasks) do
		taken[T.key(x.areaId, x.creature)] = true
		used = used + x.rerolls
		if x.slot == slot then
			task = x
		end
	end
	if not task then
		return false, "Essa task não é mais de hoje."
	end
	if task.claimedAt > 0 or task.done then
		return false, "Essa task já foi cumprida. Resgate o prêmio."
	end
	local guid, t = player:getGuid(), os.time()
	local new = T.build(task.tier, guid, view.day, player:getLevel(), used + 1, taken)
	if not new or (new.areaId == task.areaId and new.creature == task.creature) then
		return false, "Não há outra criatura para trocar no seu nível."
	end
	local xp = T.rewardXp(new.xpPercent, player:getLevel())
	db.query(string.format("UPDATE `gerivia_task_status` SET `area_id` = %s, `area_name` = %s, `creature` = %s, `creatures_in_area` = %d, `goal` = %d, `online_kills` = 0, `idle_kills` = 0, `progress` = 0, `reward_gold` = %d, `reward_xp` = %d, `rerolls` = `rerolls` + 1, `created_at` = %d, `updated_at` = %d WHERE `player_id` = %d AND `day_key` = %d AND `slot` = %d AND `claimed_at` = 0", db.escapeString(new.areaId), db.escapeString(new.areaName), db.escapeString(new.creature), new.creatures, new.goal, new.rewardGold, xp, t, t, guid, view.day, slot))
	T.cache[guid] = nil
	logger.info("[GeriviaTasks] {} trocou a task {}: {} -> {}", player:getName(), task.tier, task.creature, new.creature)
	return true, string.format("Task trocada: agora é derrotar %d %s (%s).", new.goal, new.creature, new.areaName)
end

-- Eventos ------------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaTasksSetup")
function startup.onStartup()
	T.createTables()
	-- guarda 30 dias (o site mostra só hoje)
	db.query(string.format("DELETE FROM `gerivia_task_status` WHERE `day_key` < %d", T.dayIndex(os.time()) - 30))
	return true
end
startup:register()

local login = CreatureEvent("GeriviaTasksLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	player:registerEvent("GeriviaTasksLogout")
	local pid = player:getId()
	-- depois da entrega da hunt idle (que roda no próprio login)
	addEvent(function()
		local p = Player(pid)
		if p then
			T.refresh(p)
		end
	end, 2000)
	return true
end
login:register()

local kill = EventCallback("GeriviaTasksKill")
function kill.monsterPostDropLoot(monster, corpse)
	if not cfg().enabled or not monster or not corpse or monster:getMaster() then
		return
	end
	local player = Player(corpse:getCorpseOwner())
	if not player then
		return
	end
	local c = T.cache[player:getGuid()]
	if not c then
		return
	end
	local name = monster:getName():lower()
	for slot, task in pairs(c.tasks) do
		if task.claimedAt == 0 and task.creature:lower() == name then
			local guid = player:getGuid()
			local p = T.pending[guid] or {}
			p[slot] = (p[slot] or 0) + 1
			T.pending[guid] = p
			-- avisa na hora quando bate a meta
			if task.onlineKills + task.idleKills + p[slot] == task.goal then
				T.refresh(player)
			end
		end
	end
end
kill:register()

local logout = CreatureEvent("GeriviaTasksLogout")
function logout.onLogout(player)
	if cfg().enabled then
		T.refresh(player, true)
	end
	local guid = player:getGuid()
	T.cache[guid] = nil
	T.pending[guid] = nil
	return true
end
logout:register()

local tick = GlobalEvent("GeriviaTasksRefresh")
function tick.onThink()
	if not cfg().enabled then
		return true
	end
	local today = T.dayIndex(os.time())
	Gerivia.Spread.run("tasks", function(p)
		local guid = p:getGuid()
		if T.pending[guid] or (T.cache[guid] and T.cache[guid].day ~= today) then
			T.refresh(p)
		end
	end)
	return true
end
tick:interval(Gerivia.Spread.tickMs(T.Config.refreshMinutes * 60 * 1000))
tick:register()

for _, words in ipairs({ "!tasks", "!task" }) do
	local talk = TalkAction(words)
	function talk.onSay(player)
		if cfg().enabled and Gerivia.Menu and Gerivia.Menu.tasks then
			Gerivia.Menu.tasks(player)
		end
		return true
	end
	talk:groupType("normal")
	talk:register()
end
