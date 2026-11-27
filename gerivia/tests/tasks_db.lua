-- Teste das tasks de caça diárias.
-- Parte 1 (sempre): sorteio, metas, prêmios e sequência, sem banco.
-- Parte 2 (com banco): roda os SQLs de verdade num MariaDB/MySQL pelo cliente `mysql`.
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/tasks_db.lua data/scripts
--   (o database precisa do schema.sql do Canary e do gerivia/sql/001_gerivia.sql)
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
local T = Gerivia.Tasks

-- Parte 1: regras ------------------------------------------------------------------
local now = 1800000000
local day = T.dayIndex(now)
check(day == Gerivia.Missions.dayIndex(now), "mesmo dia das missões")
for _, level in ipairs({ 1, 8, 20, 40, 60, 120 }) do
	local list = T.daily(10, day, level)
	check(#list == 3, "3 tasks no nível " .. level)
	local seen = {}
	for i, task in ipairs(list) do
		check(task.slot == i and task.tier == T.Tiers[i].id, "ordem fácil, média, difícil")
		check(task.goal >= 20 and task.goal % 10 == 0, "meta redonda: " .. task.goal)
		check(task.rewardGold >= T.Tiers[i].minGold, "prêmio mínimo de gold")
		local area = Gerivia.getIdleArea(task.areaId)
		check(area and (area.minLevel <= level or level < 8), "área liberada para o nível " .. level .. ": " .. task.areaId)
		local k = T.key(task.areaId, task.creature)
		if level >= 15 then
			check(not seen[k], "sem criatura repetida no nível " .. level)
		end
		seen[k] = true
	end
	check(list[3].goal >= list[1].goal or list[3].areaId ~= list[1].areaId, "difícil pede mais que a fácil na mesma área")
end
local hi = T.daily(10, day, 120)
check(hi[3].areaId == "ruinas", "difícil na área mais alta: " .. hi[3].areaId)
local a1, a2 = T.daily(10, day, 60), T.daily(10, day, 60)
check(a1[2].creature == a2[2].creature and a1[1].creature == a2[1].creature, "sorteio determinístico")
local differs = false
for d = 1, 15 do
	local o = T.daily(10, day + d, 60)
	if o[1].creature ~= a1[1].creature or o[2].creature ~= a1[2].creature then
		differs = true
	end
end
check(differs, "sorteio muda com os dias")
local cur, idle, done = T.progress(100, 40, 240, 2)
check(idle == 60 and cur == 100 and done, "idle conta metade e divide pelas criaturas da área")
cur, idle, done = T.progress(100, 10, 0, 1)
check(cur == 10 and not done, "sem idle")
check(T.nextStreak(3, day - 1, day) == 4, "dia seguido soma")
check(T.nextStreak(3, day - 2, day) == 1, "pulou um dia: recomeça")
check(T.nextStreak(3, day, day) == 3, "mesmo dia não soma")
check(T.streakReward(8) == T.Streak[1] and T.streakReward(7) == T.Streak[7], "baú em ciclo de 7 dias")
for _, r in ipairs(T.Streak) do
	check(not r.boost or Gerivia.Boosts.product(r.boost), "boost do baú existe: " .. tostring(r.boost))
end
check(T.rerollLimit(true) > T.rerollLimit(false), "VIP troca mais")

-- Parte 2: banco de verdade ----------------------------------------------------------
local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações das tasks passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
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


local function makeMonster(name)
	return { isMonster = function() return true end, getMaster = function() return nil end, getName = function() return name end }
end
local summonOf = function(name)
	return { isMonster = function() return true end, getMaster = function() return {} end, getName = function() return name end }
end

for _, t in ipairs({ "gerivia_task_status", "gerivia_task_streak" }) do
	run("DROP TABLE IF EXISTS `" .. t .. "`")
end
for _, t in ipairs({ "gerivia_boosts", "idle_hunts", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
-- boosts (tabela da loja) para o baú
Gerivia.Boosts.Config.enabled = true
dofile(root .. "/gerivia/boosts.lua")
Gerivia.Boosts.createTables()
db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'ta', 'x', 'a@a', 1)")
db.query("INSERT INTO `players` (`id`, `name`, `group_id`, `account_id`, `conditions`) VALUES (10, 'Caçador', 1, 1, ''), (11, 'Segundo', 1, 1, ''), (12, 'Gamemaster', 4, 1, '')")
check(sqlErrors == 0, "dados de teste gravados")

dofile(root .. "/gerivia/tasks.lua")
handlers.global.GeriviaTasksSetup.onStartup()
handlers.global.GeriviaTasksSetup.onStartup()
check(sqlErrors == 0, "tabelas criadas (2x sem erro)")

local p = makeHunter(1, 10, "Caçador", 60)
function p:getAccountId() return 1 end
handlers.ev.GeriviaTasksLogin.onLogin(p)
runPending()
check(count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_task_status` WHERE `player_id` = 10 AND `day_key` = %d", day)) == 3, "3 tasks gravadas para o site")
local view = T.refresh(p, true)
check(#view.tasks == 3 and view.rerollsLeft == 1, "view com 3 tasks e 1 troca")
local easy, medium, hard = view.tasks[1], view.tasks[2], view.tasks[3]
check(easy.rewardXp > 0, "prêmio de XP calculado")

-- abates online da criatura certa contam; outra criatura e invocação não
for _ = 1, easy.goal - 1 do
	handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster(easy.creature), corpseOf(p))
end
handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster("Rato Qualquer"), corpseOf(p))
handlers.ev.GeriviaTasksKill.monsterPostDropLoot(summonOf(easy.creature), corpseOf(p))
view = T.refresh(p, true)
check(view.tasks[1].progress == easy.goal - 1 and not view.tasks[1].done, "falta 1 abate: " .. view.tasks[1].progress)
check(count("SELECT `online_kills` AS `c` FROM `gerivia_task_status` WHERE `player_id` = 10 AND `slot` = 1") == easy.goal - 1, "abates gravados no banco")
local okEarly = T.claim(p, 1)
check(not okEarly, "não resgata antes da meta")
p.msgs = {}
handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster(easy.creature), corpseOf(p))
local avisou = false
for _, m in ipairs(p.msgs) do
	avisou = avisou or m:find("cumprida", 1, true) ~= nil
end
check(avisou, "avisa na hora em que bate a meta")
local bank0, exp0 = p.bank, p.exp
local ok, msg = T.claim(p, 1)
check(ok, "resgata a fácil: " .. tostring(msg))
check(p.bank == bank0 + easy.rewardGold and p.exp == exp0 + easy.rewardXp, "paga gold e XP")
check(not T.claim(p, 1) and p.bank == bank0 + easy.rewardGold, "não paga duas vezes")

-- hunt idle na área da média conta pela metade (só a terminada depois de a task existir)
local function addHunt(pid, area, kills, finishedAt)
	local res = Gerivia.toJson({ seconds = 3600, kills = kills, xp = 1000, gold = 10, itemsValue = 0 })
	db.query(string.format("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`, `status`, `finished_at`, `result`) VALUES (%d, 1, '%s', %d, 3600, 1, '', 'done', %d, %s)", pid, area, finishedAt - 3600, finishedAt, db.escapeString(res)))
end
local mArea = Gerivia.getIdleArea(medium.areaId)
addHunt(10, medium.areaId, 100000, medium.dayEnd - 86400 - 10) -- terminou ontem: não conta
-- a hunt da madrugada é entregue no login, segundos antes de as tasks do dia existirem: conta
addHunt(10, medium.areaId, medium.goal * #mArea.creatures, medium.createdAt - 10) -- metade da meta
view = T.refresh(p, true)
check(view.tasks[2].idleKills == math.floor(medium.goal / 2), "idle de hoje conta metade (mesmo antes de a task existir): " .. view.tasks[2].idleKills)

-- troca: só 1 por dia sem VIP, muda a criatura e zera o progresso
local okR, msgR = T.reroll(p, 2)
check(okR, "troca a média: " .. tostring(msgR))
view = T.refresh(p, true)
check(view.tasks[2].creature ~= medium.creature or view.tasks[2].areaId ~= medium.areaId, "criatura nova")
check(view.tasks[2].onlineKills == 0 and view.rerollsLeft == 0, "zera progresso e gasta a troca")
addHunt(10, view.tasks[2].areaId, 100000, view.tasks[2].createdAt - 5) -- antes da troca: não conta na task nova
view = T.refresh(p, true)
check(view.tasks[2].idleKills == 0, "depois da troca, hunt idle de antes não conta: " .. view.tasks[2].idleKills)
check(not T.reroll(p, 3), "sem segunda troca sem VIP")
check(not T.reroll(p, 1), "não troca task resgatada")

-- cumpre as outras duas e abre o baú (dia 1: gold)
for slot = 2, 3 do
	local task = view.tasks[slot]
	for _ = 1, task.goal do
		handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster(task.creature), corpseOf(p))
	end
end
check(T.claim(p, 2), "resgata a média")
local bank1 = p.bank
local ok3, msg3 = T.claim(p, 3)
check(ok3 and msg3:find("Baú", 1, true) ~= nil, "terceira abre o baú: " .. tostring(msg3))
check(p.bank == bank1 + view.tasks[3].rewardGold + T.Streak[1].gold, "baú do dia 1 paga gold")
check(count("SELECT `streak` AS `c` FROM `gerivia_task_streak` WHERE `player_id` = 10") == 1, "sequência 1")

-- dias seguintes: o baú do dia 3 dá boost guardado na conta (1 por conta por dia)
local function playDay(pl)
	T.cache[pl:getGuid()] = nil
	local v = T.refresh(pl, true)
	for _, task in ipairs(v.tasks) do
		for _ = 1, task.goal do
			handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster(task.creature), corpseOf(pl))
		end
	end
	local last
	for _, task in ipairs(v.tasks) do
		local _, m = T.claim(pl, task.slot)
		last = m
	end
	return last
end
now = now + 86400
playDay(p)
now = now + 86400
local m3 = playDay(p)
check(count("SELECT `streak` AS `c` FROM `gerivia_task_streak` WHERE `player_id` = 10") == 3, "sequência 3")
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = 1 AND `source` = 'tasks' AND `product_id` = 'loot_30'") == 1, "dia 3 guarda boost de loot: " .. tostring(m3))
-- segundo personagem da mesma conta no mesmo dia, com sequência 3: ganha gold no lugar do boost
local p2 = makeHunter(2, 11, "Segundo", 30)
function p2:getAccountId() return 1 end
db.query(string.format("INSERT INTO `gerivia_task_streak` (`player_id`, `streak`, `best`, `last_day`) VALUES (11, 2, 2, %d)", T.dayIndex(now) - 1))
local m3b = playDay(p2)
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = 1 AND `source` = 'tasks'") == 1, "só 1 boost do baú por conta por dia: " .. tostring(m3b))
-- pular um dia zera a sequência
now = now + 2 * 86400
T.cache[10] = nil
check(T.refresh(p, true).streak == 0, "pulou um dia: sequência mostrada 0")
playDay(p)
check(count("SELECT `streak` AS `c` FROM `gerivia_task_streak` WHERE `player_id` = 10") == 1, "recomeça em 1")
check(count("SELECT `best` AS `c` FROM `gerivia_task_streak` WHERE `player_id` = 10") == 3, "melhor sequência guardada")

-- virada do dia com abates ainda não gravados: ficam no dia de ontem (antes se perdiam)
now = now + 86400
T.cache[10] = nil
local vY = T.refresh(p, true)
local yDay, yTask = vY.day, vY.tasks[1]
for _ = 1, 3 do
	handlers.ev.GeriviaTasksKill.monsterPostDropLoot(makeMonster(yTask.creature), corpseOf(p))
end
now = now + 86400
T.refresh(p, true)
check(count(string.format("SELECT `online_kills` AS `c` FROM `gerivia_task_status` WHERE `player_id` = 10 AND `day_key` = %d AND `slot` = %d", yDay, yTask.slot)) == 3, "abates de antes da virada ficam no dia anterior")
check(T.pending[10] == nil, "pendentes limpos depois da virada")

-- GM não recebe tasks
local gm = makeHunter(3, 12, "Gamemaster", 100, 4)
check(T.refresh(gm) == nil, "GM sem tasks")

-- menus
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/gerivia/menus.lua")
windows = {}
Gerivia.Menu.tasks(p)
local w = windows[#windows]
check(w and w.title == "Tasks de caça" and #w.choices == 3, "janela das tasks")
w.buttons[1].fn(p, 1, { id = 1 })
check(windows[#windows].title:find("Task", 1, true) == 1, "abre a task escolhida")

check(sqlErrors == 0, "nenhum SQL com erro")
print(string.format("%d/%d verificações das tasks passaram", passed, passed + failed))
os.remove(tmp)
os.exit(failed == 0 and 0 or 1)
