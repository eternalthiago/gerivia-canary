-- Teste das conquistas e do ranking.
-- Parte 1 (sempre): regras da lista de conquistas, sem banco.
-- Parte 2 (com banco): roda os SQLs de verdade num MariaDB/MySQL pelo cliente `mysql`.
--   Precisa de um database vazio com o schema.sql do Canary e o gerivia/sql/001_gerivia.sql:
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/achievements_db.lua data/scripts
--   (opcional: GERIVIA_TEST_MYSQL="mysql -uroot -psenha" para mudar o comando do cliente)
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
dofile(root .. "/lib/gerivia_achievements.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
local A = Gerivia.Achievements

-- Parte 1: lista ------------------------------------------------------------------
local ids = {}
local statKeys = A.derive(A.emptyStats())
for _, a in ipairs(A.List) do
	check(not ids[a.id], "id repetido: " .. a.id)
	ids[a.id] = true
	check(#a.id <= 32, "id cabe na coluna: " .. a.id)
	check(statKeys[a.stat] ~= nil, "estatística existe: " .. a.stat)
	check(A.CategoryNames[a.category] ~= nil, "categoria existe: " .. a.category)
	check(a.goal > 0 and a.points > 0, "meta e pontos positivos: " .. a.id)
	-- marcos de nível: o prêmio (baú e boost) sai das premiações ao subir de nível
	check((a.rewards and #a.rewards > 0) or (a.category == "marco" and a.rewardNote ~= nil), "tem prêmio: " .. a.id)
	for _, r in ipairs(a.rewards or {}) do
		check(Gerivia.Boosts.product(r[1]) ~= nil and r[2] >= 1, "prêmio é um boost que existe: " .. a.id .. " -> " .. tostring(r[1]))
	end
end

local s = A.derive({ idleHunts = 1, idleSeconds = 13 * 3600, idleLongestSeconds = 12 * 3600, idleKills = 0, idleXp = 600000, botSessions = 0, botSeconds = 0, botKills = 0, botXp = 500000, botLoot = 0, idleAreas = 1 })
local fresh = A.newlyUnlocked(s, {})
local got = {}
for _, a in ipairs(fresh) do
	got[a.id] = true
end
check(got.idle_first and got.idle_long and got.xp_1m, "desbloqueia primeira hunt, turno de 12 h e 1 milhão de XP")
check(not got.bot_first and not got.idle_25, "não desbloqueia o que não atingiu")
check(#A.newlyUnlocked(s, got) == 0, "não repete conquista já ganha")
local cur, goal, ok = A.progress(s, A.byId("idle_25"))
check(cur == 1 and goal == 25 and not ok, "progresso parcial 1/25")
check(A.totalPoints(got) == 5 + 10 + 10, "soma de pontos")
check(A.rewardText(A.byId("idle_100")) == "2x Combo XP +50% e loot +30% (1h30) + 100000 gp", "texto do prêmio: " .. A.rewardText(A.byId("idle_100")))

-- Parte 2: banco de verdade ----------------------------------------------------------
local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações das conquistas passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
	os.exit(failed == 0 and 0 or 1)
end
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

local now = 1800000000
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
function GlobalEvent(n)
	local e = { n = n }
	function e:interval() end
	function e:register()
		handlers.global[self.n] = self
	end
	return e
end
function EventCallback(n)
	local e = { n = n }
	function e:register() end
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
	function p:getAccountId()
		return 1
	end
	function p:getName()
		return self.name
	end
	function p:getLevel()
		return self.level or 8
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

-- dados de teste
for _, t in ipairs({ "gerivia_boosts", "gerivia_achievements", "gerivia_achievement_defs", "gerivia_bot_sessions", "idle_hunts", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'ta', 'x', 'a@a', 1)")
local function addPlayer(id, name, group)
	db.query(string.format("INSERT INTO `players` (`id`, `name`, `group_id`, `account_id`, `conditions`) VALUES (%d, '%s', %d, 1, '')", id, name, group))
end
addPlayer(10, "Caçador", 1)
addPlayer(11, "Outro", 1)
addPlayer(12, "Gamemaster", 4)
local function addHunt(pid, area, secs, kills, xp, gold, finishedAt, status)
	local res = Gerivia.toJson({ seconds = secs, kills = kills, xp = xp, gold = gold, itemsValue = 0, retreated = false })
	db.query(string.format("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`, `status`, `finished_at`, `result`) VALUES (%d, 1, '%s', %d, %d, 1, '', '%s', %d, %s)", pid, area, finishedAt - secs, secs, status or "done", finishedAt, db.escapeString(res)))
end
addHunt(10, "bosque", 12 * 3600, 3000, 400000, 10000, now - 86400)
addHunt(10, "minos", 2 * 3600, 500, 100000, 2000, now - 20 * 86400)
addHunt(10, "bosque", 5 * 3600, 999999, 999999, 0, now - 3600, "cancelled") -- não conta
addHunt(12, "bosque", 12 * 3600, 3000, 400000, 10000, now - 86400) -- GM
local function addBot(pid, started, ended, updated, kills, xp, loot)
	db.query(string.format("INSERT INTO `gerivia_bot_sessions` (`player_id`, `started_at`, `updated_at`, `ended_at`, `status`, `kills`, `xp`, `loot_value`) VALUES (%d, %d, %d, %d, '%s', %d, %d, %d)", pid, started, updated, ended, ended > 0 and "stopped" or "running", kills, xp, loot))
end
addBot(10, now - 7200, now - 3600, now - 3600, 600, 300000, 50000) -- 1 h
addBot(10, now - 1800, 0, now - 600, 500, 250000, 0) -- ligado: conta até updated_at (20 min)
addBot(11, now - 3 * 86400, now - 3 * 86400 + 4 * 3600, now - 3 * 86400 + 4 * 3600, 100, 1000, 0) -- 4 h

check(sqlErrors == 0, "dados de teste gravados")

dofile(root .. "/gerivia/achievements.lua")
dofile(root .. "/gerivia/boosts.lua")
handlers.global.GeriviaBoostsSetup.onStartup()
handlers.global.GeriviaAchievementsSetup.onStartup()
local rw = db.storeQuery("SELECT `reward` FROM `gerivia_achievement_defs` WHERE `id` = 'kills_50k'")
check(Result.getString(rw, "reward") == "2x Boost de XP +50% (3 h) + Boost de loot +30% (3 h) + 400000 gp", "texto do prêmio no banco para o site")
local defs = db.storeQuery("SELECT COUNT(*) AS `c`, SUM(`points`) AS `p` FROM `gerivia_achievement_defs`")
check(Result.getNumber(defs, "c") == #A.List, "catálogo copiado para o banco")
check(Result.getNumber(defs, "p") == A.maxPoints(), "pontos do catálogo batem")
-- reiniciar não duplica
handlers.global.GeriviaAchievementsSetup.onStartup()
defs = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_achievement_defs`")
check(Result.getNumber(defs, "c") == #A.List, "reiniciar não duplica o catálogo")

local st = A.loadStats(10)
check(st.idleHunts == 2, "conta só hunts terminadas (" .. st.idleHunts .. ")")
check(st.idleAreas == 2, "áreas diferentes")
check(st.idleSeconds == 14 * 3600 and st.idleLongestSeconds == 12 * 3600, "segundos e hunt mais longa")
check(st.idleKills == 3500 and st.idleXp == 500000, "abates e XP do idle")
check(st.botSessions == 2 and st.botSeconds == 3600 + 1200, "sessões e tempo do bot (sessão ligada usa updated_at): " .. st.botSeconds)
check(st.botKills == 1100 and st.botXp == 550000 and st.botLoot == 50000, "abates, XP e venda do bot")
check(st.totalXp == 1050000 and st.totalKills == 4600, "totais")

local p = makePlayer(1, 10, "Caçador")
handlers.ev.GeriviaAchievementsLogin.onLogin(p)
for _, e in ipairs(pending) do
	e.fn((unpack or table.unpack)(e.args))
end
pending = {}
local unlocked = A.loadUnlocked(10)
check(unlocked.idle_first and unlocked.idle_long and unlocked.bot_first and unlocked.bot_k1000 and unlocked.xp_1m, "login desbloqueia as conquistas atingidas")
check(not unlocked.idle_25 and not unlocked.bot_h10, "não desbloqueia o que falta")
local function boostRows()
	local r = db.storeQuery("SELECT COUNT(*) AS `c`, GROUP_CONCAT(`product_id` ORDER BY `product_id`) AS `ids` FROM `gerivia_boosts` WHERE `account_id` = 1 AND `source` = 'conquista'")
	return Result.getNumber(r, "c"), Result.getString(r, "ids")
end
local nBoosts, ids = boostRows()
check(nBoosts == 5 and ids == "idle_25,loot_30,stamina_120,xp_30,xp_30", "prêmios viram boosts guardados na conta: " .. ids)
check(p.bank == 0, "conquistas não pagam mais ouro")
check(#p.msgs == 10, "mensagem da conquista e do prêmio guardado: " .. #p.msgs)
check(p.msgs[1]:find("Prêmio: ", 1, true) ~= nil, "mensagem mostra o prêmio: " .. p.msgs[1])
local again = A.check(p)
check(#again == 0 and boostRows() == 5, "segunda checagem não paga de novo")

-- conquista desconhecida no banco (removida da lista) não quebra nada
db.query("INSERT INTO `gerivia_achievements` VALUES (10, 'antiga', 1)")
check(A.totalPoints(A.loadUnlocked(10)) == 5 + 10 + 5 + 10 + 10, "pontos ignoram conquista removida")

local gm = makePlayer(3, 12, "Gamemaster")
A.check(gm)
local top = A.topPoints(10)
check(#top == 1 and top[1].name == "Caçador" and top[1].value == 40, "ranking de pontos sem GM")
local hours = A.topHours(now - 7 * 86400, 10)
check(#hours == 2 and hours[1].name == "Caçador" and hours[1].value == 13 and hours[2].name == "Outro" and hours[2].value == 4, "ranking de horas da semana (idle 12 h + bot 1 h 20; outro 4 h)")

-- menus
dofile(root .. "/gerivia/menus.lua")
Gerivia.Menu.achievements(p)
local w = windows[#windows]
check(w and w.title == "Conquistas" and #w.choices == #A.List, "janela de conquistas lista tudo")
check(w.message:find("Pontos: 40 de " .. A.maxPoints(), 1, true) ~= nil, "janela mostra os pontos")
w.buttons[1].fn(p, nil, { id = 2 })
check(windows[#windows].title == A.List[2].name and windows[#windows].message:find("Progresso: 2 de 25", 1, true), "detalhe mostra o progresso")
Gerivia.Menu.ranking(p)
check(windows[#windows].message:find("1. Caçador: 40 pts", 1, true) ~= nil, "janela de ranking")
handlers.talk["!conquistas"].onSay(p)
check(windows[#windows].title == "Conquistas", "!conquistas abre a janela")

-- apagar o personagem apaga as conquistas
db.query("DELETE FROM `players` WHERE `id` = 12")
local c = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_achievements` WHERE `player_id` = 12")
check(Result.getNumber(c, "c") == 0, "conquistas saem junto com o personagem")

check(sqlErrors == 0, "nenhum SQL com erro")
os.remove(tmp)
print(string.format("%d/%d verificações das conquistas passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
