-- Gerivia: eventos de hunt com XP e loot em dobro em horários marcados.
-- Regras e agenda semanal em data/scripts/lib/gerivia_events.lua.
--   * Na inicialização e a cada hora grava as próximas ocorrências semanais em `gerivia_events`
--     (o site mostra a agenda e a equipe cria eventos avulsos na mesma tabela).
--   * A cada minuto lê os eventos do banco, avisa no jogo 15 min antes, no início e no fim,
--     e publica o bônus atual no kv global (lido pelo Player:onGainExperience em
--     data/events/scripts/player.lua, que roda em outro estado Lua).
--   * Loot: rolagem extra no corpo da criatura (monsterOnDropLoot).
--   * Hunt idle: o idle_hunt.lua pede os eventos que coincidiram com a hunt (Gerivia.Events.windowsBetween).

local E = Gerivia.Events

local function cfg()
	return E.Config
end

function E.createTable()
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_events` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `source` enum('weekly','admin') NOT NULL DEFAULT 'admin',
    `event_key` varchar(32) NOT NULL DEFAULT '',
    `name` varchar(80) NOT NULL,
    `starts_at` int(11) UNSIGNED NOT NULL,
    `ends_at` int(11) UNSIGNED NOT NULL,
    `xp_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `loot_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `cancelled` tinyint(1) NOT NULL DEFAULT 0,
    `created_by` varchar(64) NULL,
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_events_pk` PRIMARY KEY (`id`),
    UNIQUE INDEX `gerivia_events_occurrence` (`source`, `event_key`, `starts_at`),
    INDEX `gerivia_events_time` (`ends_at`, `starts_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
end

-- Regrava a agenda semanal: apaga as ocorrências que ainda não começaram (a lista pode ter
-- mudado) e insere as dos próximos N dias. As que já começaram ficam, para o histórico.
-- Ocorrências canceladas pela equipe no site ficam (com cancelled = 1): antes eram apagadas e
-- recriadas a cada hora, e o evento cancelado voltava a valer. As que continuam na lista são
-- atualizadas no lugar (mesmo id), para o aviso de 15 min não sair de novo a cada hora.
function E.syncWeekly()
	local now = os.time()
	local windows = cfg().enabled and E.weeklyWindows(now, now + cfg().scheduleDays * 86400) or {}
	local keep = {}
	for _, w in ipairs(windows) do
		if w.startsAt > now then
			keep[#keep + 1] = string.format("(%s, %d)", db.escapeString(w.key), w.startsAt)
		end
	end
	db.query(string.format("DELETE FROM `gerivia_events` WHERE `source` = 'weekly' AND `starts_at` > %d AND `cancelled` = 0%s", now, #keep > 0 and (" AND (`event_key`, `starts_at`) NOT IN (" .. table.concat(keep, ", ") .. ")") or ""))
	for _, w in ipairs(windows) do
		db.query(string.format("INSERT INTO `gerivia_events` (`source`, `event_key`, `name`, `starts_at`, `ends_at`, `xp_percent`, `loot_percent`, `created_at`) VALUES ('weekly', %s, %s, %d, %d, %d, %d, %d) ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `ends_at` = VALUES(`ends_at`), `xp_percent` = VALUES(`xp_percent`), `loot_percent` = VALUES(`loot_percent`)", db.escapeString(w.key), db.escapeString(w.name), w.startsAt, w.endsAt, w.xpPercent, w.lootPercent, now))
	end
end

-- Eventos (semanais e avulsos, não cancelados) que encostam em [from, to).
function E.windowsBetween(from, to)
	local out = {}
	if not cfg().enabled then
		return out
	end
	local resultId = db.storeQuery(string.format("SELECT `id`, `source`, `event_key`, `name`, `starts_at`, `ends_at`, `xp_percent`, `loot_percent` FROM `gerivia_events` WHERE `cancelled` = 0 AND `ends_at` > %d AND `starts_at` < %d ORDER BY `starts_at`", from, to))
	if resultId then
		repeat
			out[#out + 1] = {
				id = Result.getNumber(resultId, "id"),
				key = Result.getString(resultId, "event_key"),
				source = Result.getString(resultId, "source"),
				name = Result.getString(resultId, "name"),
				startsAt = Result.getNumber(resultId, "starts_at"),
				endsAt = Result.getNumber(resultId, "ends_at"),
				xpPercent = Result.getNumber(resultId, "xp_percent"),
				lootPercent = Result.getNumber(resultId, "loot_percent"),
			}
		until not Result.next(resultId)
		Result.free(resultId)
	end
	return out
end

E.current = E.current or { xp = 0, loot = 0, active = {}, upcoming = {} }
E.announced = E.announced or {} -- id -> "warn" | "start"

local function publishBonus(xp, loot, untilTs)
	local store = kv:scoped("gerivia-event")
	store:set("xp-percent", xp)
	store:set("loot-percent", loot)
	store:set("until", untilTs)
end

function E.tick()
	local now = os.time()
	local windows = E.windowsBetween(now - 60, now + cfg().warnMinutes * 60 + 60)
	local xp, loot, active = E.activeBonus(windows, now)
	local untilTs = 0
	for _, w in ipairs(active) do
		untilTs = math.max(untilTs, w.endsAt)
	end

	local stillActive = {}
	for _, w in ipairs(active) do
		stillActive[w.id] = true
		if E.announced[w.id] ~= "start" then
			E.announced[w.id] = "start"
			Game.broadcastMessage(string.format("Evento %s começou: %s até as %s (horário de Brasília). Vale na hunt, no bot e na hunt idle.", w.name, E.bonusText(w.xpPercent, w.lootPercent), E.localTime(w.endsAt)), MESSAGE_EVENT_ADVANCE)
			logger.info("[GeriviaEvents] início: {} (xp {}%, loot {}%)", w.name, w.xpPercent, w.lootPercent)
		end
	end
	for _, w in ipairs(windows) do
		local startsIn = w.startsAt - now
		if startsIn > 0 and startsIn <= cfg().warnMinutes * 60 and not E.announced[w.id] then
			E.announced[w.id] = "warn"
			Game.broadcastMessage(string.format("Evento %s começa em %d minutos: %s.", w.name, math.ceil(startsIn / 60), E.bonusText(w.xpPercent, w.lootPercent)), MESSAGE_EVENT_ADVANCE)
		end
	end
	for id, state in pairs(E.announced) do
		if state == "start" and not stillActive[id] then
			E.announced[id] = nil
			if xp == 0 and loot == 0 then
				Game.broadcastMessage("O evento de hunt terminou. Obrigado por jogar!", MESSAGE_EVENT_ADVANCE)
			end
		end
	end

	E.current.xp, E.current.loot, E.current.active = xp, loot, active
	publishBonus(xp, loot, untilTs)
end

-- Próximos eventos para o menu: os ativos e os que começam nos próximos dias.
function E.upcoming(limit)
	local now = os.time()
	local list = E.windowsBetween(now, now + cfg().scheduleDays * 86400)
	local out = {}
	for i = 1, math.min(limit or 8, #list) do
		out[i] = list[i]
	end
	return out
end

function E.describe(w, now)
	now = now or os.time()
	if w.startsAt <= now then
		return string.format("AGORA: %s (%s) até %s", w.name, E.bonusText(w.xpPercent, w.lootPercent), E.localTime(w.endsAt))
	end
	return string.format("%s: %s (%s, %s)", E.localTime(w.startsAt, true), w.name, E.bonusText(w.xpPercent, w.lootPercent), Gerivia.formatDuration(w.endsAt - w.startsAt))
end

-- Globais ---------------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaEventsSetup")
function startup.onStartup()
	E.createTable()
	E.syncWeekly()
	-- O kv guarda o último bônus; sem isto, um restart no meio de um evento acabado manteria o bônus.
	publishBonus(0, 0, 0)
	return true
end
startup:register()

local tick = GlobalEvent("GeriviaEventsTick")
function tick.onThink()
	if cfg().enabled then
		E.tick()
	end
	return true
end
tick:interval(E.Config.checkSeconds * 1000)
tick:register()

local hourly = GlobalEvent("GeriviaEventsSchedule")
function hourly.onThink()
	E.syncWeekly()
	return true
end
hourly:interval(60 * 60 * 1000)
hourly:register()

-- Login: conta do evento em andamento.
local login = CreatureEvent("GeriviaEventsLogin")
function login.onLogin(player)
	local c = E.current
	if cfg().enabled and (c.xp > 0 or c.loot > 0) and c.active[1] then
		local w = c.active[1]
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Evento %s: %s até as %s.", w.name, E.bonusText(c.xp, c.loot), E.localTime(w.endsAt)))
	end
	return true
end
login:register()

-- Loot em dobro: rolagens extras no corpo, para o dono do loot.
local loot = EventCallback("GeriviaEventLoot")
function loot.monsterOnDropLoot(monster, corpse)
	local pct = E.current.loot or 0
	if pct <= 0 or not monster or not corpse then
		return
	end
	local player = Player(corpse:getCorpseOwner())
	if not player or not player:canReceiveLoot() then
		return
	end
	local mType = monster:getType()
	if not mType or mType:isRewardBoss() then
		return
	end
	local rolls = E.extraLootRolls(pct)
	if rolls <= 0 then
		return
	end
	for _ = 1, rolls do
		corpse:addLoot(mType:generateLootRoll({ factor = 1.0, gut = false }, {}, player))
	end
	local suffix = corpse:getAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX) or ""
	corpse:setAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX, suffix .. (suffix ~= "" and ", " or "") .. "evento")
end
loot:register()

local talk = TalkAction("!eventos")
function talk.onSay(player)
	if Gerivia.Menu and Gerivia.Menu.events then
		Gerivia.Menu.events(player)
	end
	return true
end
talk:groupType("normal")
talk:register()
