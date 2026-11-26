-- Teste do tutorial guiado (primeiros passos).
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/tutorial_db.lua data/scripts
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
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_idle_areas.lua")
dofile(root .. "/lib/gerivia_missions.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
dofile(root .. "/lib/gerivia_tasks.lua")
dofile(root .. "/lib/gerivia_tutorial.lua")
local Tu = Gerivia.Tutorial

local ids = {}
for _, s in ipairs(Tu.Steps) do
	check(not ids[s.id], "passo repetido " .. s.id)
	ids[s.id] = true
	check(#Tu.text(s) > 20, "texto do passo " .. s.id)
end
check(Tu.text(Tu.step("kills")):find(tostring(Tu.Config.killsGoal), 1, true), "meta de abates no texto")
local cur, n = Tu.current({ menu = true, bot = true })
check(cur.id == "kills" and n == 2, "primeiro que falta, fora de ordem")
check(Tu.current({ menu = true, kills = true, claim = true, bot = true, idle = true }) == nil, "tudo feito")
check(Gerivia.Boosts.product(Tu.Config.finalBoost), "boost final existe")

local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações do tutorial passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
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


local function withKv(p)
	local data = {}
	function p:kv()
		return { scoped = function(_, scope)
			data[scope] = data[scope] or {}
			local t = data[scope]
			return {
				get = function(_, k) return t[k] end,
				set = function(_, k, v) t[k] = v end,
				remove = function(_, k) t[k] = nil end,
				scoped = function(_, s2) data[scope .. "." .. s2] = data[scope .. "." .. s2] or {}; local t2 = data[scope .. "." .. s2]; return { get = function(_, k) return t2[k] end, set = function(_, k, v) t2[k] = v end } end,
			}
		end }
	end
	function p:getAccountId() return 1 end
	function p:getExperience() return 0 end
	return p
end
local function makeMonster(name)
	return { isMonster = function() return true end, getMaster = function() return nil end, getName = function() return name end }
end

for _, t in ipairs({ "gerivia_mission_status", "gerivia_mission_counters", "gerivia_mission_defs", "gerivia_task_status", "gerivia_task_streak" }) do
	run("DROP TABLE IF EXISTS `" .. t .. "`")
end
for _, t in ipairs({ "gerivia_boosts", "gerivia_bot_sessions", "idle_hunts", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
dofile(root .. "/gerivia/boosts.lua")
Gerivia.Boosts.createTables()
dofile(root .. "/gerivia/missions.lua")
handlers.global.GeriviaMissionsSetup.onStartup()
dofile(root .. "/gerivia/tasks.lua")
handlers.global.GeriviaTasksSetup.onStartup()
db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'a1', 'x', 'a@a', 1)")
db.query("INSERT INTO `players` (`id`, `name`, `group_id`, `account_id`, `conditions`) VALUES (10, 'Novato', 1, 1, ''), (11, 'Veterano', 1, 1, ''), (12, 'Segundo', 1, 1, '')")
Gerivia.Bot = { active = {} }
dofile(root .. "/gerivia/tutorial.lua")
dofile(root .. "/gerivia/menus.lua")
check(sqlErrors == 0, "dados de teste")

local p = withKv(makeHunter(1, 10, "Novato", 8))
local vet = withKv(makeHunter(2, 11, "Veterano", 120))
handlers.ev.GeriviaTutorialLogin.onLogin(p)
handlers.ev.GeriviaTutorialLogin.onLogin(vet)
windows = {}
runPending()
check(Tu.isActive(p) and not Tu.isActive(vet), "novato no tutorial, veterano fora")
local w = windows[#windows]
check(w and w.title == "Primeiros passos (0 de 5)" and #w.choices == 5, "janela no login: " .. tostring(w and w.title))

-- 1. menu
local bank0 = p.bank
Gerivia.Menu.main(p)
check(p.bank == bank0 + 300, "abrir o menu paga 300")
check(windows[#windows].choices[1]:find("Primeiros passos", 1, true), "tutorial no topo do menu")
Gerivia.Menu.main(p)
check(p.bank == bank0 + 300, "não paga duas vezes")
Gerivia.Menu.main(vet)
check(vet.bank == 0, "veterano não ganha nada")

-- 2. abates (invocação não conta)
for _ = 1, Tu.Config.killsGoal - 1 do
	handlers.ev.GeriviaTutorialKill.monsterPostDropLoot(makeMonster("Rat"), corpseOf(p))
end
check(not Tu.doneMap(p).kills, "falta 1 abate")
handlers.ev.GeriviaTutorialKill.monsterPostDropLoot(makeMonster("Rat"), corpseOf(p))
check(Tu.doneMap(p).kills and p.bank == bank0 + 800, "10 abates: passo cumprido")
check(p.msgs[#p.msgs]:find("Próximo passo", 1, true), "diz o próximo passo")

-- 3. resgatar a missão Presença
Gerivia.Missions.refresh(p, true)
check(Gerivia.Missions.claim(p, "daily", "d_login"), "resgata a Presença")
handlers.global.GeriviaTutorialCheck.onThink()
check(Tu.doneMap(p).claim, "prêmio resgatado: passo cumprido")

-- 4. bot ligado
Gerivia.Bot.active[p:getId()] = { startedAt = now }
handlers.global.GeriviaTutorialCheck.onThink()
check(Tu.doneMap(p).bot, "bot ligado: passo cumprido")

-- 5. hunt idle (o personagem sai; vale no login seguinte)
handlers.ev.GeriviaTutorialLogout.onLogout(p)
db.query("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`) VALUES (10, 1, 'trigal', 1, 3600, 1, '')")
local bankBefore = p.bank
handlers.ev.GeriviaTutorialLogin.onLogin(p)
runPending()
check(Tu.state(p) == "done", "terminou o tutorial")
check(p.bank == bankBefore + 1000 + Tu.Config.finalGold, "último passo + prêmio final")
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = 1 AND `source` = 'tutorial' AND `product_id` = 'xp_30'") == 1, "boost final na conta")

-- recomeçar não paga de novo
Tu.show(p)
windows[#windows].buttons[1].fn(p)
local bankDone = p.bank
Tu.check(p)
Tu.show(p)
check(p.bank == bankDone and Tu.state(p) == "done", "recomeçar não paga de novo")

-- segundo personagem da mesma conta: ganha o gold, mas não outro boost
local p2 = withKv(makeHunter(3, 12, "Segundo", 8))
handlers.ev.GeriviaTutorialLogin.onLogin(p2)
runPending()
Gerivia.Menu.main(p2)
for _ = 1, Tu.Config.killsGoal do
	handlers.ev.GeriviaTutorialKill.monsterPostDropLoot(makeMonster("Rat"), corpseOf(p2))
end
Gerivia.Missions.refresh(p2, true)
Gerivia.Missions.claim(p2, "daily", "d_login")
Gerivia.Bot.active[p2:getId()] = {}
db.query("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`) VALUES (12, 1, 'trigal', 1, 3600, 1, '')")
handlers.global.GeriviaTutorialCheck.onThink()
check(Tu.state(p2) == "done", "segundo terminou")
check(count("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `source` = 'tutorial'") == 1, "só 1 boost do tutorial por conta")

-- pular
local p3 = withKv(makeHunter(4, 12, "Outro", 8))
handlers.ev.GeriviaTutorialLogin.onLogin(p3)
windows = {}
Tu.show(p3)
local skip = windows[#windows].buttons[2]
check(skip.name == "Pular tutorial", "botão de pular")
skip.fn(p3)
windows[#windows].buttons[1].fn(p3)
check(Tu.state(p3) == "skipped" and not Tu.online[p3:getId()], "pulou")

check(sqlErrors == 0, "nenhum SQL com erro")
print(string.format("%d/%d verificações do tutorial passaram", passed, passed + failed))
os.remove(tmp)
os.exit(failed == 0 and 0 or 1)
