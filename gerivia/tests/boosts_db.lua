-- Teste dos boosts (loja e prêmios das conquistas).
-- Parte 1 (sempre): regras puras. Parte 2 (com banco): SQL de verdade num MariaDB.
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/boosts_db.lua data/scripts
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
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_player.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
local Calc = dofile(root .. "/lib/gerivia_idle_calc.lua")
dofile(root .. "/lib/gerivia_idle_areas.lua")
local B = Gerivia.Boosts

-- Parte 1 -------------------------------------------------------------------------------
local ids = {}
for _, p in ipairs(B.Products) do
	check(not ids[p.id] and #p.id <= 32, "id único e curto: " .. p.id)
	ids[p.id] = true
	check(#p.name <= 64 and B.describe(p) ~= "", "nome e descrição: " .. p.id)
end
local st = {}
local e = B.applyTimed(st, "xp", 50, 1800, 1000)
check(e.untilTs == 2800 and e.pct == 50, "ativar começa agora")
e = B.applyTimed(st, "xp", 50, 5400, 2000)
check(e.untilTs == 2800 + 5400, "ativar de novo soma ao que resta")
e = B.applyTimed(st, "xp", 50, 1800, 9000)
check(e.untilTs == 10800, "depois de acabar, recomeça do agora")
check(B.durationText(5400) == "1h30" and B.durationText(1800) == "30 min" and B.durationText(10800) == "3 h", "textos de duração")
-- bot: limite 180 min
check(B.botMinutesLeft(180, 0, 7200) == 300, "limite + horas extras")
check(B.consumeBotExtra(180, 0, 600, 7200) == 7200, "dentro do limite não gasta extra")
check(B.consumeBotExtra(180, 10500, 600, 7200) == 7200 - 300, "metade passa do limite")
check(B.consumeBotExtra(180, 10800, 600, 7200) == 6600, "acima do limite gasta tudo do extra")
check(B.consumeBotExtra(180, 10800, 9000, 7200) == 0, "extra não fica negativo")
-- idle turbinada: mesma semente, +25% em XP e ouro
local area = Gerivia.IdleAreas[2]
local base = { level = 60, gear = 200, stamina = 2520, vip = false, newbie = false }
local boosted = { level = 60, gear = 200, stamina = 2520, vip = false, newbie = false, boost = 25 }
local function sim(snap)
	return Calc.simulate({ area = area, snapshot = snap, elapsed = 8 * 3600, maxSeconds = 8 * 3600, seed = 42, config = Gerivia.Config, xpRate = 1 })
end
local r0, r1 = sim(base), sim(boosted)
check(r1.kills == r0.kills, "boost não muda as criaturas")
check(r1.xp == math.floor(r0.kills * area.xpPerKill * 1.25), "idle +25% de XP: " .. r1.xp .. " vs " .. r0.xp)
check(math.abs(r1.gold - r0.gold * 1.25) <= 1, "idle +25% de ouro")
check(r1.boost == 25 and r0.boost == 0, "resultado registra o boost")
local e0, e1 = Calc.estimate(area, base, 8, Gerivia.Config), Calc.estimate(area, boosted, 8, Gerivia.Config)
check(e1.xp > e0.xp and e1.itemsValue > e0.itemsValue, "estimativa mostra o boost")
local snapText = Gerivia.encodeSnapshot(boosted)
check(Gerivia.decodeSnapshot(snapText).boost == 25, "boost vai no snapshot")

-- Parte 2: banco de verdade ----------------------------------------------------------
local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações dos boosts passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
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

Game = Game or {}
callbacks = {}
function EventCallback(n)
	local e = { n = n }
	function e:register()
		callbacks[self.n] = self
	end
	return e
end

-- kv imitado
local function makeKv()
	local data = {}
	local function scoped(prefix)
		local s = {}
		function s:get(k)
			return data[prefix .. "." .. k]
		end
		function s:set(k, v)
			data[prefix .. "." .. k] = v
		end
		function s:remove(k)
			data[prefix .. "." .. k] = nil
		end
		function s:scoped(p2)
			return scoped(prefix .. "." .. p2)
		end
		return s
	end
	return {
		scoped = function(_, p)
			return scoped(p)
		end,
		data = data,
	}
end

local players = {}
local function makePlayer(id, guid, account)
	local p = { id = id, guid = guid, account = account, name = "P" .. guid, msgs = {}, stamina = 2000, store = makeKv() }
	function p:getId()
		return self.id
	end
	function p:getGuid()
		return self.guid
	end
	function p:getName()
		return self.name
	end
	function p:getAccountId()
		return self.account
	end
	function p:kv()
		return self.store
	end
	function p:getStamina()
		return self.stamina
	end
	function p:setStamina(v)
		self.stamina = v
	end
	function p:isVip()
		return false
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:sendCancelMessage(m)
		self.msgs[#self.msgs + 1] = "CANCEL " .. m
	end
	function p:getPosition()
		return { sendMagicEffect = function() end }
	end
	function p:canReceiveLoot()
		return true
	end
	players[id] = p
	return p
end
function Player(id)
	return players[id]
end
function Game.getPlayers()
	local out = {}
	for _, p in pairs(players) do
		out[#out + 1] = p
	end
	return out
end
ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX = "suffix"
CONST_ME_MAGIC_GREEN = 1

for _, t in ipairs({ "gerivia_boosts", "gerivia_achievements", "gerivia_bot_sessions", "idle_hunts", "players", "accounts" }) do
	run("DELETE FROM `" .. t .. "`")
end
db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `email`, `creation`) VALUES (1, 'ta', 'x', 'a@a', 1), (2, 'tb', 'x', 'b@b', 1)")

dofile(root .. "/gerivia/boosts.lua")
handlers.global.GeriviaBoostsSetup.onStartup()
local c = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_boost_products`")
check(Result.getNumber(c, "c") == #B.Products, "catálogo de boosts no banco")

-- compra entregue pelo site (linhas em gerivia_boosts) e prêmio de conquista
db.query("INSERT INTO `gerivia_boosts` (`account_id`, `product_id`, `source`, `ref`, `created_at`) VALUES (1, 'xp_30', 'loja', 'pedido 7', 1), (1, 'xp_30', 'loja', 'pedido 7', 1), (2, 'xp_90', 'loja', 'pedido 8', 1)")
B.grant(1, "combo_90", 1, "conquista", "idle_first")
B.grant(1, "idle_25", 2, "conquista", "idle_25")
B.grant(1, "bot_120", 1, "conquista", "bot_h10")
B.grant(1, "stamina_120", 1, "conquista", "xp_1m")
check(B.grant(1, "nao_existe", 1, "conquista", "x") == false, "boost desconhecido não é gravado")

local inv = B.inventory(1)
check(#inv == 5 and inv[1].product.id == "xp_30" and inv[1].count == 2, "inventário agrupado na ordem do catálogo")
check(#B.inventory(2) == 1, "inventário é por conta")

local now = 1800000000
local p = makePlayer(1, 10, 1)
handlers.ev.GeriviaBoostsLogin.onLogin(p)
check(p.msgs[#p.msgs]:find("7 boosts guardados", 1, true) ~= nil, "login avisa os boosts guardados: " .. tostring(p.msgs[#p.msgs]))

check(B.use(p, "xp_30") == true, "usar boost de XP")
check(B.timeLeft(p, "xp") == 1800 and B.timeLeft(p, "loot") == 0, "XP ativo 30 min")
check(p.store:scoped("gerivia"):get("boost-xp-pct") == 50, "percentual no kv (lido pelo player.lua)")
B.use(p, "xp_30")
check(B.timeLeft(p, "xp") == 3600, "segundo XP soma o tempo")
local ok, err = B.use(p, "xp_30")
check(not ok and err:find("não tem", 1, true), "sem boost guardado não usa")
B.use(p, "combo_90")
check(B.timeLeft(p, "xp") == 3600 + 5400 and B.timeLeft(p, "loot") == 5400, "combo ativa XP e loot")
local u = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = 1 AND `used_at` > 0 AND `used_by` = 10")
check(Result.getNumber(u, "c") == 3, "usados ficam marcados com o personagem")

-- tempo pausa offline: sai do jogo, volta 2 h depois, ainda tem o mesmo tempo
os.time = function()
	return now + 600
end
handlers.ev.GeriviaBoostsLogout.onLogout(p)
os.time = function()
	return now + 600 + 7200
end
p.msgs = {}
handlers.ev.GeriviaBoostsLogin.onLogin(p)
check(B.timeLeft(p, "xp") == 9000 - 600, "tempo de XP congelado offline: " .. B.timeLeft(p, "xp"))
check(p.msgs[1]:find("XP +50% por mais 2h20", 1, true) ~= nil, "login mostra boosts ativos: " .. tostring(p.msgs[1]))
-- servidor caiu: vale o último salvamento periódico
os.time = function()
	return now + 7800 + 1200
end
handlers.global.GeriviaBoostsSave.onThink(60000)
os.time = function()
	return now + 50000
end
handlers.ev.GeriviaBoostsLogin.onLogin(p)
check(B.timeLeft(p, "xp") == 8400 - 1200, "depois de queda volta do último salvamento")

-- loot extra
local added = 0
local corpse = {
	getCorpseOwner = function()
		return 1
	end,
	addLoot = function()
		added = added + 1
	end,
	getAttribute = function()
		return ""
	end,
	setAttribute = function() end,
}
local monster = {
	getType = function()
		return {
			isRewardBoss = function()
				return false
			end,
			generateLootRoll = function()
				return {}
			end,
		}
	end,
}
math.randomseed(1)
-- o callback fica registrado no mock do EventCallback
local cb = callbacks.GeriviaBoostLoot
for _ = 1, 1000 do
	cb.monsterOnDropLoot(monster, corpse)
end
check(added > 220 and added < 380, "loot extra perto de 30%: " .. added)
os.time = function()
	return now + 50000 + 999999
end
added = 0
for _ = 1, 100 do
	cb.monsterOnDropLoot(monster, corpse)
end
check(added == 0, "sem boost ativo, sem loot extra")

-- idle, bot e stamina
B.use(p, "idle_25")
check(B.idlePending(p) == 25, "hunt idle turbinada fica esperando")
ok, err = B.use(p, "idle_25")
check(not ok and err:find("já tem", 1, true), "não acumula duas idle turbinadas")
B.use(p, "bot_120")
check(B.botExtraSeconds(p) == 7200, "horas extras de bot")
B.use(p, "stamina_120")
check(p.stamina == 2120, "stamina +2 h")
p.stamina = 2520
check(B.grant(1, "stamina_120", 1, "loja", "x") and not B.use(p, "stamina_120"), "stamina cheia não gasta o boost")

-- menu
dofile(root .. "/gerivia/menus.lua")
Gerivia.Menu.boosts(p)
local w = windows[#windows]
check(w.title == "Boosts" and #w.choices == 2, "menu lista os guardados: " .. #w.choices)
check(w.message:find("Próxima hunt idle: +25%", 1, true) and w.message:find("Horas extras de bot: 2 h", 1, true), "menu mostra o que está ativo")
w.buttons[1].fn(p, nil, { id = 1 })
w = windows[#windows]
check(w.title == "Hunt idle turbinada (+25%)", "detalhe do boost: " .. w.title)
w.buttons[1].fn(p, nil, nil)
check(windows[#windows].title == "Boosts" and p.msgs[#p.msgs]:find("CANCEL", 1, true), "usar com idle esperando avisa e volta")

-- apagar a conta apaga os boosts
db.query("DELETE FROM `accounts` WHERE `id` = 2")
c = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = 2")
check(Result.getNumber(c, "c") == 0, "boosts saem junto com a conta")

check(sqlErrors == 0, "nenhum SQL com erro")
os.remove(tmp)
print(string.format("%d/%d verificações dos boosts passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
