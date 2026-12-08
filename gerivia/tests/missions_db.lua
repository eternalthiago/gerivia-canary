-- Teste das missões diárias e semanais.
-- Parte 1 (sempre): períodos, sorteio e prêmios, sem banco.
-- Parte 2 (com banco): roda os SQLs de verdade num MariaDB/MySQL pelo cliente `mysql`.
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/missions_db.lua data/scripts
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
dofile(root .. "/lib/gerivia_missions.lua")
local M = Gerivia.Missions

-- Parte 1: regras ------------------------------------------------------------------
local ids = {}
local statKeys = M.derive(M.emptyStats())
for scope, list in pairs({ daily = M.Daily, weekly = M.Weekly }) do
	for _, m in ipairs(list) do
		check(not ids[m.id], "id repetido: " .. m.id)
		ids[m.id] = true
		check(#m.id <= 32, "id cabe na coluna: " .. m.id)
		check(statKeys[m.stat] ~= nil, "estatística existe: " .. m.stat)
		check(m.goal > 0, "meta positiva: " .. m.id)
		check(scope == "daily" or not m.always, "só diária pode ser fixa: " .. m.id)
	end
end

-- 1800000000 = 15/01/2027 08:00 UTC (sexta) = 05:00 em Brasília
local T = 1800000000
local dKey, dFrom, dTo = M.period("daily", T)
check(dTo - dFrom == 86400, "dia tem 24 h")
check(dFrom <= T and T < dTo, "agora está dentro do dia")
check((dFrom - 3 * 3600) % 86400 == 0, "dia vira à meia-noite de Brasília (03:00 UTC)")
local wKey, wFrom, wTo = M.period("weekly", T)
check(wTo - wFrom == 7 * 86400 and wFrom <= T and T < wTo, "semana tem 7 dias e contém agora")
check(os.date("!%w", wFrom - 3 * 3600) == "1" and os.date("!%H", wFrom - 3 * 3600) == "00", "semana começa segunda 00:00 em Brasília")
check(M.dayIndex(dFrom - 1) == dKey - 1 and M.dayIndex(dTo) == dKey + 1, "virada do dia")
check(M.weekIndex(wTo) == wKey + 1, "virada da semana")

local a = M.pick("daily", 10, dKey, false)
local b = M.pick("daily", 10, dKey, false)
check(#a == 1 + M.Config.dailyCount, "diárias: fixas + sorteadas")
check(a[1].id == "d_login", "missão fixa vem primeiro")
local same = true
for i = 1, #a do
	same = same and a[i] == b[i]
end
check(same, "sorteio é o mesmo para o mesmo personagem e dia")
local seen = {}
for _, m in ipairs(a) do
	check(not seen[m.id], "sem repetição no sorteio")
	seen[m.id] = true
end
local differs = false
for d = 1, 10 do
	local o = M.pick("daily", 10, dKey + d, false)
	for i = 2, #o do
		if o[i] ~= a[i] then
			differs = true
		end
	end
end
check(differs, "sorteio muda com os dias")
check(#M.pick("weekly", 10, wKey, false) == M.Config.weeklyCount, "semanais sorteadas")

check(M.expForLevel(1) == 0 and M.expForLevel(2) == 100 and M.expForLevel(8) == 4200, "XP por nível igual ao Canary")
local mm = { rewardXpPercent = 10 }
check(M.rewardXp(mm, 8, M.expForLevel) == math.floor((M.expForLevel(9) - M.expForLevel(8)) / 10), "prêmio de XP = 10% do nível")
check(M.rewardXp({}, 8, M.expForLevel) == 0, "sem % de XP, sem prêmio")
local cur, goal, done = M.progress(M.derive({ idleSeconds = 5 * 3600 }), M.byId("d_idle4h"))
check(cur == 4 and goal == 4 and done, "progresso limitado à meta")

-- ordem das telas: prêmio para resgatar; em andamento da mais perto de completar; resgatadas
local function e(id, done, claimedAt, cur, goal)
	return { id = id, done = done, claimedAt = claimedAt, cur = cur or 0, goal = goal or 1 }
end
local function idsOf(list)
	local out = {}
	for _, x in ipairs(list) do
		out[#out + 1] = x.id
	end
	return table.concat(out, ",")
end
check(M.isReady(e("a", true, 0)) and not M.isReady(e("b", true, 5)) and not M.isReady(e("c", false, 0)), "pronta = cumprida e não resgatada")
local ord = {
	e("pend10", false, 0, 1, 10),
	e("feita", true, 99, 4, 4),
	e("pronta1", true, 0, 1, 1),
	e("pend80", false, 0, 4, 5),
	e("pend50a", false, 0, 75, 150),
	e("pronta2", true, 0, 3, 3),
	e("pend50b", false, 0, 1, 2),
	e("pend0", false, 0, 0, 4),
}
check(M.sortReadyFirst(ord) == ord, "ordena na própria lista")
check(idsOf(ord) == "pronta1,pronta2,pend80,pend50a,pend50b,pend10,pend0,feita", "prontas, depois mais perto de completar, resgatadas no fim: " .. idsOf(ord))
check(idsOf(M.sortReadyFirst({})) == "", "lista vazia")
check(idsOf(M.sortReadyFirst({ e("x", false, 0, 1, 4), e("y", false, 0, 1, 4), e("z", true, 1, 4, 4) })) == "x,y,z", "empate mantém a ordem do sorteio")
check(idsOf(M.sortReadyFirst({ e("g0", false, 0, 3, 0), e("g1", false, 0, 1, 2) })) == "g0,g1", "meta zero não quebra a ordem")

-- Parte 2: banco de verdade ----------------------------------------------------------
local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações das missões passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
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

-- dados de teste (as tabelas de missão são criadas pelo próprio script)
for _, t in ipairs({ "gerivia_mission_status", "gerivia_mission_counters", "gerivia_mission_defs" }) do
	run("DROP TABLE IF EXISTS `" .. t .. "`")
end
for _, t in ipairs({ "gerivia_bot_sessions", "idle_hunts", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'ta', 'x', 'a@a', 1)")
local function addPlayer(id, name, group)
	db.query(string.format("INSERT INTO `players` (`id`, `name`, `group_id`, `account_id`, `conditions`) VALUES (%d, '%s', %d, 1, '')", id, name, group))
end
addPlayer(10, "Caçador", 1)
addPlayer(12, "Gamemaster", 4)
local function addHunt(pid, secs, kills, finishedAt, status)
	local res = Gerivia.toJson({ seconds = secs, kills = kills, xp = 1000, gold = 10, itemsValue = 0, retreated = false })
	db.query(string.format("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`, `status`, `finished_at`, `result`) VALUES (%d, 1, 'bosque', %d, %d, 1, '', '%s', %d, %s)", pid, finishedAt - secs, secs, status or "done", finishedAt, db.escapeString(res)))
end
local _, dayFrom = M.period("daily", now)
local _, weekFrom = M.period("weekly", now)
addHunt(10, 5 * 3600, 600, dayFrom + 3600) -- hoje (madrugada): 5 h, 600 abates
addHunt(10, 8 * 3600, 2000, dayFrom - 3600) -- ontem: só conta na semana
addHunt(10, 8 * 3600, 2000, weekFrom - 3600) -- semana passada: não conta
addHunt(10, 8 * 3600, 2000, dayFrom + 1800, "cancelled") -- cancelada: não conta
local function addBot(pid, started, ended, updated)
	db.query(string.format("INSERT INTO `gerivia_bot_sessions` (`player_id`, `started_at`, `updated_at`, `ended_at`, `status`) VALUES (%d, %d, %d, %d, '%s')", pid, started, updated, ended, ended > 0 and "stopped" or "running"))
end
addBot(10, dayFrom - 1800, dayFrom + 1800, dayFrom + 1800) -- cruza a meia-noite: 30 min hoje
addBot(10, now - 2400, 0, now - 600) -- ligado: 40 min até agora

check(sqlErrors == 0, "dados de teste gravados")

dofile(root .. "/gerivia/missions.lua")
handlers.global.GeriviaMissionsSetup.onStartup()
local total = #M.Daily + #M.Weekly
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_mission_defs`") == total, "catálogo copiado para o banco")
handlers.global.GeriviaMissionsSetup.onStartup()
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_mission_defs`") == total, "reiniciar não duplica o catálogo")

local st = M.loadStats(10, "daily", now)
check(st.idleHunts == 1 and st.idleHours == 5 and st.idleKills == 600, "idle de hoje: 1 hunt, 5 h, 600 abates")
check(st.botSeconds == 1800 + 2400, "bot de hoje: 30 min da sessão que cruzou a meia-noite + 40 min ligado: " .. st.botSeconds)
local wk = M.loadStats(10, "weekly", now)
check(wk.idleHunts == 2 and wk.idleKills == 2600, "semana conta ontem e hoje, não a semana passada")

-- login
local p = makeHunter(1, 10, "Caçador", 8)
handlers.ev.GeriviaMissionsLogin.onLogin(p)
runPending()
local dKeyNow = M.dayIndex(now)
check(count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_mission_status` WHERE `player_id` = 10 AND `scope` = 'daily' AND `period_key` = %d", dKeyNow)) == 1 + M.Config.dailyCount, "missões do dia gravadas para o site")
check(count(string.format("SELECT `value` AS `c` FROM `gerivia_mission_counters` WHERE `player_id` = 10 AND `scope` = 'weekly' AND `stat` = 'loginDays'")) == 1, "1 dia de login na semana")
local cumpriu = false
for _, m in ipairs(p.msgs) do
	cumpriu = cumpriu or m:find("Presença", 1, true) ~= nil
end
check(cumpriu, "avisa no jogo a missão de login cumprida")
-- relogar no mesmo dia não conta outro dia
M.presenceDay[10] = nil
handlers.ev.GeriviaMissionsLogin.onLogin(p)
runPending()
check(count("SELECT `value` AS `c` FROM `gerivia_mission_counters` WHERE `player_id` = 10 AND `scope` = 'weekly' AND `stat` = 'loginDays'") == 1, "relogar no mesmo dia não soma outro dia")

-- abates online (invocação de jogador não conta)
for _ = 1, 160 do
	handlers.ev.GeriviaMissionsKill.monsterPostDropLoot(monster, corpseOf(p))
end
handlers.ev.GeriviaMissionsKill.monsterPostDropLoot(summon, corpseOf(p))
local views = M.refresh(p, true)
check(views.daily.stats.kills == 160, "160 abates gravados: " .. views.daily.stats.kills)
check(views.weekly.stats.kills == 160, "abates também na semana")
check(M.pendingKills[10] == nil, "contador em memória zerado depois de gravar")

-- resgate
local bank0, exp0 = p.bank, p.exp
local ok, msg = M.claim(p, "daily", "d_login")
check(ok, "resgata a missão de login: " .. tostring(msg))
check(p.bank == bank0 + 500, "500 gp no banco")
local ok2 = M.claim(p, "daily", "d_login")
check(not ok2 and p.bank == bank0 + 500, "não resgata duas vezes")
check(count("SELECT `value` AS `c` FROM `gerivia_mission_counters` WHERE `player_id` = 10 AND `scope` = 'weekly' AND `stat` = 'dailyClaims'") == 1, "resgate de diária conta para a semanal")
-- uma missão sorteada que ainda não foi cumprida não paga
local notDone
for _, e in ipairs(M.refresh(p, true).daily.list) do
	if not e.done then
		notDone = e
	end
end
if notDone then
	local okN = M.claim(p, "daily", notDone.def.id)
	check(not okN, "missão não cumprida não paga")
end
check(not M.claim(p, "daily", "nao_existe"), "missão fora do sorteio não paga")
-- prêmio de XP fica fixo mesmo se o nível subir antes do resgate
local done
for _, e in ipairs(M.refresh(p, true).daily.list) do
	if e.done and e.claimedAt == 0 and e.rewardXp > 0 then
		done = e
	end
end
if done then
	local xpBefore = done.rewardXp
	p.level = 50
	M.claim(p, "daily", done.def.id)
	check(p.exp == exp0 + xpBefore, "XP do prêmio calculada no nível em que a missão foi sorteada")
end
-- na lista do refresh: prêmio para resgatar no topo, depois em andamento por progresso, resgatadas no fim
for _, scope in ipairs({ "daily", "weekly" }) do
	local okOrder, lastGroup, lastRatio = true, 0, math.huge
	for _, x in ipairs(M.refresh(p, true)[scope].list) do
		local group = M.isReady(x) and 0 or (x.done and 2 or 1)
		local ratio = x.cur / math.max(x.goal, 1)
		okOrder = okOrder and group >= lastGroup and not (group == 1 and lastGroup == 1 and ratio > lastRatio)
		if group ~= lastGroup then
			lastRatio = math.huge
		end
		lastGroup = group
		if group == 1 then
			lastRatio = ratio
		end
	end
	check(okOrder, "refresh ordena resgatar > progresso > resgatadas: " .. scope)
end
local claimedRow = count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_mission_status` WHERE `player_id` = 10 AND `claimed_at` = %d", now))
check(claimedRow >= 1, "resgate gravado para o site")

-- GM não recebe missões
local gm = makeHunter(3, 12, "Gamemaster", 100, 4)
check(M.refresh(gm) == nil, "GM fica sem missões")

-- logout grava abates pendentes
for _ = 1, 5 do
	handlers.ev.GeriviaMissionsKill.monsterPostDropLoot(monster, corpseOf(p))
end
handlers.ev.GeriviaMissionsLogout.onLogout(p)
check(M.loadStats(10, "daily", now).kills == 165, "logout grava os abates pendentes")

-- virada do dia com o personagem online: o tick marca presença no dia novo
now = now + 86400
handlers.ev.GeriviaMissionsLogin.onLogin(p)
runPending()
for _ = 1, Gerivia.Spread.DEFAULT_SLICES do handlers.global.GeriviaMissionsRefresh.onThink() end
check(count("SELECT `value` AS `c` FROM `gerivia_mission_counters` WHERE `player_id` = 10 AND `scope` = 'weekly' AND `stat` = 'loginDays'") == (M.weekIndex(now) == M.weekIndex(now - 86400) and 2 or 1), "dia novo conta mais um dia na semana")

-- menus
dofile(root .. "/gerivia/menus.lua")
Gerivia.Menu.missions(p)
local w = windows[#windows]
check(w and w.title == "Missões" and #w.choices == 1 + M.Config.dailyCount + M.Config.weeklyCount, "janela lista diárias e semanais")
check(w.message:find("renovam em", 1, true) ~= nil, "janela mostra quando renovam")
local menuOrder, sawOther = true, false
for _, c in ipairs(w.choices) do
	if c:find("[resgatar]", 1, true) then
		menuOrder = menuOrder and not sawOther
	else
		sawOther = true
	end
end
check(menuOrder and w.choices[1]:find("[resgatar]", 1, true) ~= nil, "menu põe [resgatar] de diárias e semanais no topo")
w.buttons[1].fn(p, nil, { id = 1 })
local det = windows[#windows]
check(det.title == "Presença" and det.buttons[1].name == "Resgatar", "detalhe da missão cumprida tem Resgatar")
local bank1 = p.bank
det.buttons[1].fn(p)
check(p.bank == bank1 + 500 and windows[#windows].title == "Missões", "Resgatar paga e volta para a lista")
handlers.talk["!missoes"].onSay(p)
check(windows[#windows].title == "Missões", "!missoes abre a janela")
Gerivia.Menu.main(p)
local hasItem = false
for _, c in ipairs(windows[#windows].choices) do
	hasItem = hasItem or c:find("Missões", 1, true) ~= nil
end
check(hasItem, "menu principal tem Missões")

-- apagar o personagem apaga as missões
db.query("DELETE FROM `players` WHERE `id` = 10")
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_mission_status` WHERE `player_id` = 10") == 0, "missões saem junto com o personagem")

check(sqlErrors == 0, "nenhum SQL com erro")
os.remove(tmp)
print(string.format("%d/%d verificações das missões passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
