-- Teste do torneio semanal de guildas.
--   luajit gerivia/tests/tournament_db.lua data/scripts                       (só regras)
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/tournament_db.lua data/scripts (com banco)
local root = arg[1] or "data/scripts"

local passed, failed = 0, 0
local function check(cond, label)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		print("FALHOU: " .. label)
	end
end

Gerivia = {}
dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_spread.lua")
dofile(root .. "/lib/gerivia_idle_areas.lua")
dofile(root .. "/lib/gerivia_missions.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
dofile(root .. "/lib/gerivia_tasks.lua")
dofile(root .. "/lib/gerivia_tournament.lua")
local G = Gerivia.Tournament

check(G.points({ idleSeconds = 3600, botSeconds = 1800 }) == 15, "1h30 de hunt = 15 pts")
check(G.points({ tasksClaimed = 3, missionsClaimed = 4 }) == 15 + 8, "tasks 5 e missões 2")
check(G.delta(50, 20) == 30 and G.delta(10, 20) == 0, "delta só positivo")
local r = G.rank({ { guildId = 1, points = 10, members = 1 }, { guildId = 2, points = 30, members = 2 }, { guildId = 3, points = 10, members = 3 }, { guildId = 4, points = 0, members = 5 } })
check(#r == 3 and r[1].guildId == 2 and r[2].guildId == 3 and r[3].guildId == 1 and r[1].rank == 1, "ordem: pontos, depois membros; zero fica fora")
for _, pz in ipairs(G.Prizes) do
	check(Gerivia.Boosts.product(pz.boost) ~= nil, "prêmio existe: " .. pz.boost)
end

local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações do torneio passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
	os.exit(failed == 0 and 0 or 1)
end
local now = 1800000000
local mysqlCmd = (os.getenv("GERIVIA_TEST_MYSQL") or "mysql -uroot") .. " --default-character-set=utf8mb4 " .. dbName
local tmp = os.tmpname()

local function run(q, batch)
	local f = assert(io.open(tmp, "w"))
	f:write(q)
	f:close()
	local p = assert(io.popen(mysqlCmd .. (batch and " -B" or "") .. " < " .. tmp .. " 2>&1"))
	local out = p:read("*a")
	local ok = p:close()
	return ok, out
end

os.time = function()
	return now
end
logger = {
	info = function() end,
	error = function(m)
		print("logger.error: " .. m)
	end,
}
MESSAGE_EVENT_ADVANCE = 1
CONST_ME_FIREWORK_YELLOW = 29

local sqlErrors = 0
db = {}
function db.escapeString(v)
	return "'" .. tostring(v):gsub("\\", "\\\\"):gsub("'", "\\'") .. "'"
end
function db.query(q)
	local ok, out = run(q)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. q)
	end
	return ok
end
local results, nextRes = {}, 1
function db.storeQuery(q)
	local ok, out = run(q, true)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. q)
		return false
	end
	local lines = {}
	for line in out:gmatch("[^\n]+") do
		lines[#lines + 1] = line
	end
	if #lines < 2 then
		return false
	end
	local header = {}
	for col in (lines[1] .. "\t"):gmatch("([^\t]*)\t") do
		header[#header + 1] = col
	end
	local rows = {}
	for i = 2, #lines do
		local row, c = {}, 1
		for v in (lines[i] .. "\t"):gmatch("([^\t]*)\t") do
			row[header[c]] = v
			c = c + 1
		end
		rows[#rows + 1] = row
	end
	results[nextRes] = { rows = rows, pos = 1 }
	nextRes = nextRes + 1
	return nextRes - 1
end
Result = {}
function Result.getNumber(id, k)
	return tonumber(results[id].rows[results[id].pos][k]) or 0
end
function Result.getString(id, k)
	return results[id].rows[results[id].pos][k] or ""
end
function Result.next(id)
	results[id].pos = results[id].pos + 1
	return results[id].rows[results[id].pos] ~= nil
end
function Result.free(id)
	results[id] = nil
end

local handlers = { talk = {}, ev = {}, global = {} }
function TalkAction(w)
	local t = { w = w }
	function t:separator() end
	function t:groupType() end
	function t:register()
		handlers.talk[self.w] = self
	end
	return t
end
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		handlers.ev[self.n] = self
	end
	return e
end
function EventCallback(n)
	local e = { n = n }
	function e:register()
		handlers.ev[self.n] = self
	end
	return e
end
local function corpseOf(player)
	return { getCorpseOwner = function()
		return player:getId()
	end }
end
function GlobalEvent(n)
	local e = { n = n }
	function e:interval() end
	function e:register()
		handlers.global[self.n] = self
	end
	return e
end
local pending = {}
function addEvent(fn, delay, ...)
	pending[#pending + 1] = { fn = fn, args = { ... } }
end

local windows = {}
ModalWindow = function(opts)
	local w = { title = opts.title, message = opts.message, choices = {}, buttons = {} }
	function w:addChoice(t)
		self.choices[#self.choices + 1] = t
	end
	function w:addButton(name, fn)
		self.buttons[#self.buttons + 1] = { name = name, fn = fn }
	end
	function w:setDefaultEnterButton() end
	function w:setDefaultEscapeButton() end
	function w:sendToPlayer()
		windows[#windows + 1] = self
	end
	return w
end

local players = {}
local function makePlayer(id, guid, name)
	local p = { id = id, guid = guid, name = name, bank = 0, msgs = {} }
	function p:getId()
		return self.id
	end
	function p:getGuid()
		return self.guid
	end
	function p:getName()
		return self.name
	end
	function p:getBankBalance()
		return self.bank
	end
	function p:setBankBalance(v)
		self.bank = v
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:getPosition()
		return { sendMagicEffect = function() end }
	end
	function p:isVip()
		return false
	end
	players[id] = p
	return p
end
function Player(id)
	return players[id]
end

local function makeHunter(id, guid, name, level, group)
	local p = makePlayer(id, guid, name)
	p.level, p.exp, p.group = level, 0, group or 1
	function p:getLevel()
		return self.level
	end
	function p:addExperience(v)
		self.exp = self.exp + v
	end
	function p:getGroup()
		local g = self.group
		return { getId = function() return g end }
	end
	function p:isPlayer()
		return true
	end
	function p:registerEvent() end
	return p
end
Game = { getPlayers = function()
	local out = {}
	for _, p in pairs(players) do
		out[#out + 1] = p
	end
	return out
end }
local monster = { isMonster = function() return true end, getMaster = function() return nil end }
local summon = { isMonster = function() return true end, getMaster = function() return {} end }
local function runPending()
	for _, e in ipairs(pending) do
		e.fn((unpack or table.unpack)(e.args))
	end
	pending = {}
end
local function count(q)
	local r = db.storeQuery(q)
	return r and Result.getNumber(r, "c") or -1
end


Game.broadcastMessage = function(m)
	Game.lastBroadcast = m
end

for _, t in ipairs({ "gerivia_tourney_players", "gerivia_tourney_scores", "gerivia_tourney_results", "gerivia_task_status", "gerivia_task_streak", "gerivia_mission_status", "gerivia_mission_counters", "gerivia_mission_defs" }) do
	run("DROP TABLE IF EXISTS `" .. t .. "`")
end
for _, t in ipairs({ "gerivia_boosts", "gerivia_bot_sessions", "idle_hunts", "guild_membership", "guild_ranks", "guilds", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
dofile(root .. "/gerivia/boosts.lua")
Gerivia.Boosts.createTables()
dofile(root .. "/gerivia/missions.lua")
handlers.global.GeriviaMissionsSetup.onStartup()
dofile(root .. "/gerivia/tasks.lua")
handlers.global.GeriviaTasksSetup.onStartup()

db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'a1', 'x', 'a@a', 1), (2, 'a2', 'x', 'b@b', 1), (3, 'a3', 'x', 'c@c', 1)")
db.query("INSERT INTO `players` (`id`, `name`, `group_id`, `account_id`, `conditions`) VALUES (10, 'Ana', 1, 1, ''), (11, 'Alt da Ana', 1, 1, ''), (20, 'Bruno', 1, 2, ''), (30, 'Caio', 1, 3, '')")
db.query("INSERT INTO `guilds` (`id`, `name`, `ownerid`, `creationdata`) VALUES (1, 'Lobos', 10, 1), (2, 'Corvos', 20, 1)")
db.query("INSERT INTO `guild_ranks` (`id`, `guild_id`, `name`, `level`) VALUES (1, 1, 'Líder', 3), (2, 2, 'Líder', 3)")
db.query("INSERT INTO `guild_membership` (`player_id`, `guild_id`, `rank_id`) VALUES (10, 1, 1), (11, 1, 1), (20, 2, 2)")
local week, weekFrom = Gerivia.Missions.period("weekly", now)
local function addHunt(pid, secs, finishedAt)
	local res = Gerivia.toJson({ seconds = secs, kills = 10, xp = 1, gold = 1, itemsValue = 0 })
	db.query(string.format("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`, `status`, `finished_at`, `result`) VALUES (%d, 1, 'bosque', %d, %d, 1, '', 'done', %d, %s)", pid, finishedAt - secs, secs, finishedAt, db.escapeString(res)))
end
addHunt(10, 5 * 3600, now - 600) -- Ana: 50 pts
addHunt(11, 1 * 3600, now - 600) -- Alt da Ana: 10 pts
addHunt(20, 8 * 3600, now - 600) -- Bruno: 80 pts
addHunt(30, 8 * 3600, now - 600) -- Caio (sem guilda): 80 pts
check(sqlErrors == 0, "dados de teste")

dofile(root .. "/gerivia/guild_tournament.lua")
handlers.global.GeriviaTournamentSetup.onStartup()
check(sqlErrors == 0, "tabelas do torneio criadas")

local ana, alt, bruno, caio = makeHunter(1, 10, "Ana", 50), makeHunter(2, 11, "Alt da Ana", 20), makeHunter(3, 20, "Bruno", 50), makeHunter(4, 30, "Caio", 50)
for _, p in ipairs({ ana, alt, bruno, caio }) do
	handlers.ev.GeriviaTournamentLogin.onLogin(p)
end
runPending()
local st = G.standings(week)
check(#st == 2 and st[1].name == "Corvos" and st[1].points == 80 and st[2].name == "Lobos" and st[2].points == 60, "Corvos 80, Lobos 60")
check(count(string.format("SELECT `total_points` AS `c` FROM `gerivia_tourney_players` WHERE `week_key` = %d AND `player_id` = 30", week)) == 80, "Caio sem guilda também fica registrado")
-- ler de novo não soma outra vez
for _ = 1, Gerivia.Spread.DEFAULT_SLICES do handlers.global.GeriviaTournamentRefresh.onThink() end
check(G.standings(week)[1].points == 80, "atualizar de novo não duplica")

-- Caio entra nos Lobos: os 80 pts de antes não vão junto; o que fizer depois vai
db.query("INSERT INTO `guild_membership` (`player_id`, `guild_id`, `rank_id`) VALUES (30, 1, 1)")
for _ = 1, Gerivia.Spread.DEFAULT_SLICES do handlers.global.GeriviaTournamentRefresh.onThink() end
check(G.standings(week)[2].points == 60, "entrar na guilda não leva os pontos antigos")
addHunt(30, 3 * 3600, now - 60)
-- task resgatada também pontua
db.query(string.format("INSERT INTO `gerivia_task_status` (`player_id`, `day_key`, `slot`, `tier`, `area_id`, `area_name`, `creature`, `goal`, `created_at`, `updated_at`, `day_end`, `claimed_at`) VALUES (30, %d, 1, 'easy', 'trigal', 'x', 'Rotworm', 10, %d, %d, %d, %d)", Gerivia.Tasks.dayIndex(now), now, now, now + 3600, now - 30))
handlers.ev.GeriviaTournamentLogout.onLogout(caio)
st = G.standings(week)
check(st[1].name == "Lobos" and st[1].points == 60 + 30 + 5 and st[1].members == 3, "Lobos passam: 60 + 30 (3 h) + 5 (task) = " .. tostring(st[1].points))
check(G.myPoints(30, 1, week) == 35, "pontos do Caio pelos Lobos")

-- menu
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/gerivia/menus.lua")
windows = {}
Gerivia.Menu.guildRanking(ana)
local w = windows[#windows]
check(w and w.title == "Torneio de guildas" and w.message:find("1. Lobos: 95 pts", 1, true) and w.message:find("Você fez 50 pts", 1, true), "janela do torneio: " .. tostring(w and w.message))

-- virada da semana: fecha, paga 1 boost por conta com 30+ pts e não paga duas vezes
now = now + 7 * 86400
for _ = 1, Gerivia.Spread.DEFAULT_SLICES do handlers.global.GeriviaTournamentRefresh.onThink() end
check(count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_tourney_results` WHERE `week_key` = %d", week)) == 2, "pódio gravado")
check(count(string.format("SELECT `guild_id` AS `c` FROM `gerivia_tourney_results` WHERE `week_key` = %d AND `place` = 1", week)) == 1, "Lobos campeões")
-- Lobos: Ana 50 (conta 1), Alt 10 (conta 1, abaixo do mínimo), Caio 35 (conta 3) -> contas 1 e 3
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `source` = 'torneio' AND `product_id` = 'combo_90'") == 2, "campeões: 1 combo por conta")
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `source` = 'torneio' AND `product_id` = 'xp_90' AND `account_id` = 2") == 1, "vice: Bruno ganha XP")
check(count(string.format("SELECT `rewarded` AS `c` FROM `gerivia_tourney_results` WHERE `week_key` = %d AND `place` = 1", week)) == 2, "2 contas premiadas")
check(Game.lastBroadcast and Game.lastBroadcast:find("Lobos", 1, true), "anuncia no jogo")
for _ = 1, Gerivia.Spread.DEFAULT_SLICES do handlers.global.GeriviaTournamentRefresh.onThink() end
handlers.global.GeriviaTournamentSetup.onStartup()
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `source` = 'torneio'") == 3, "não paga duas vezes")
windows = {}
Gerivia.Menu.guildRanking(ana)
check(windows[#windows].message:find("Semana passada: 1º Lobos, 2º Corvos", 1, true), "menu mostra o pódio da semana passada")
-- semana nova começa do zero
check(#G.standings(week + 1) == 0, "semana nova zerada")

check(sqlErrors == 0, "nenhum SQL com erro")
print(string.format("%d/%d verificações do torneio passaram", passed, passed + failed))
os.remove(tmp)
os.exit(failed == 0 and 0 or 1)
