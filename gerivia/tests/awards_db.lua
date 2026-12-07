-- Teste das premiações (melhores do dia, da semana e marcos de 100 níveis).
--   luajit gerivia/tests/awards_db.lua data/scripts                       (só regras)
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/awards_db.lua data/scripts (com banco: fecha dia e semana de verdade)
--   O banco precisa do schema.sql do Canary e do gerivia/sql/001_gerivia.sql.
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
dofile(root .. "/lib/gerivia_achievements.lua")
dofile(root .. "/lib/gerivia_awards.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
dofile(root .. "/lib/gerivia_missions.lua")
dofile(root .. "/lib/gerivia_tasks.lua")
local W = Gerivia.Awards
local A = Gerivia.Achievements

-- Marcos ----------------------------------------------------------------------------------
local function same(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end
check(same(W.milestonesCrossed(99, 100), { 100 }), "99 -> 100 cruza o marco 100")
check(same(W.milestonesCrossed(99, 201), { 100, 200 }), "99 -> 201 cruza 100 e 200")
check(same(W.milestonesCrossed(100, 150), {}), "100 -> 150 não cruza nada")
check(same(W.milestonesCrossed(150, 120), {}), "perder nível não cruza")
check(same(W.milestonesCrossed(199, 200), { 200 }), "199 -> 200")
check(W.milestoneTitle(100) == "Centenário" and W.milestoneTitle(200) == "Bicentenário" and W.milestoneTitle(1000) == "Milenário", "títulos dos marcos")
check(W.milestoneTitle(1100) == "Marco 1100", "marco sem nome próprio")
check(W.milestoneSupplies(100)[1][1] == "strong health potion", "supplies do 100")
check(W.milestoneSupplies(250)[1][1] == "great health potion", "supplies do 200 valem até o 300")
check(W.milestoneSupplies(900)[1][1] == "ultimate health potion", "supplies do 300 valem para os seguintes")
check(Gerivia.Boosts.product(W.Milestone.boost) and Gerivia.Boosts.product(W.Milestone.boost).seconds == 7200, "boost do marco é de 2 h")

-- itens do baú existem no items.xml
local items = io.open(root .. "/../items/items.xml")
if items then
	local xml = items:read("*a")
	items:close()
	local chestXml = xml:match('<item id="' .. W.Milestone.chestItemId .. '".-</item>')
	check(chestXml ~= nil and chestXml:find('name="present"', 1, true) ~= nil, "baú existe: " .. W.Milestone.chestItemId)
	check(chestXml ~= nil and chestXml:find('key="containersize" value="5"', 1, true) ~= nil, "baú é container de 5")
	for _, list in pairs(W.Milestone.supplies) do
		for _, s in ipairs(list) do
			check(xml:find('name="' .. s[1] .. '"', 1, true) ~= nil, "supply existe: " .. s[1])
			check(s[2] >= 1 and s[2] <= 100, "quantidade cabe numa pilha: " .. s[1])
		end
	end
	check(#W.milestoneSupplies(300) <= 5, "baú (present) tem 5 espaços")
end

-- conquistas de marco
for _, lvl in ipairs({ 100, 200, 300, 1000 }) do
	local a = A.byId("lvl_" .. lvl)
	check(a ~= nil and a.stat == "level" and a.goal == lvl and a.name == W.milestoneTitle(lvl), "conquista do marco " .. lvl)
	check(a and A.CategoryNames[a.category] ~= nil, "categoria do marco " .. lvl)
end
local st = A.emptyStats()
st.level = 205
local fresh = {}
for _, a in ipairs(A.newlyUnlocked(st, {})) do
	fresh[a.id] = true
end
check(fresh.lvl_100 and fresh.lvl_200 and not fresh.lvl_300, "nível 205 desbloqueia Centenário e Bicentenário")
check(A.rewardText(A.byId("lvl_100")):find("baú", 1, true) ~= nil, "texto do prêmio do marco")

-- Contas de teste fora (config) ----------------------------------------------------------
local hasThree = false
for _, id in ipairs(W.configExcludedIds()) do
	hasThree = hasThree or id == 3
end
check(hasThree, "conta de teste 3 fora por padrão")
local savedIds = W.Config.excludedAccountIds
W.Config.excludedAccountIds = { 3, "1; DROP", 0, -2, 4.5, 9 }
check(#W.configExcludedIds() == 2, "só ids inteiros positivos vão para o SQL")
W.Config.excludedAccountIds = savedIds

-- Prêmios ---------------------------------------------------------------------------------
for _, c in ipairs(W.Daily) do
	check(Gerivia.Boosts.product(c.prize) ~= nil, "prêmio diário existe: " .. c.prize)
end
for _, c in ipairs(W.Weekly) do
	check(Gerivia.Boosts.product(c.prize) ~= nil, "prêmio semanal existe: " .. c.prize)
end
check(Gerivia.Boosts.product("xp_60").seconds == 3600 and Gerivia.Boosts.product("loot_60").seconds == 3600, "boosts diários de 1 h")

-- Faixas ----------------------------------------------------------------------------------
check(W.bandFor(1).id == "1" and W.bandFor(99).id == "1", "faixa 1-99")
check(W.bandFor(100).id == "100" and W.bandFor(199).id == "100", "faixa 100-199")
check(W.bandFor(300).id == "300" and W.bandFor(900).id == "300", "faixa 300+")

-- Ganhos ----------------------------------------------------------------------------------
local g = W.snapshotGains({ level = 50, experience = 1000, maglevel = 10, skill_sword = 60, skill_shielding = 70 }, { level = 52, experience = 5000, maglevel = 12, skill_sword = 59, skill_shielding = 72 })
check(g.levels == 2 and g.xp == 4000 and g.magic == 2 and g.shielding == 2, "ganho entre fotos")
check(g.sword == 0, "perda (morte) vira zero")

-- Classificação ---------------------------------------------------------------------------
local r = W.rank({ { playerId = 3, value = 10 }, { playerId = 1, value = 30 }, { playerId = 2, value = 10 }, { playerId = 4, value = 0 }, { playerId = 5, value = -5 } }, 3)
check(#r == 3 and r[1].playerId == 1 and r[2].playerId == 2 and r[3].playerId == 3, "ordem: valor e menor id no empate")
check(r[1].place == 1 and r[3].place == 3, "lugares numerados")
r = W.rank({ { playerId = 1, value = 5, tiebreak = 1 }, { playerId = 2, value = 5, tiebreak = 9 } }, 3)
check(r[1].playerId == 2, "desempate pelo maior tiebreak")
check(#W.rank({ { playerId = 1, value = 0 } }, 3) == 0, "ninguém com zero")

-- Pódios do dia -----------------------------------------------------------------------------
local function row(id, level, gains, extra)
	local gg = W.emptyGains()
	for k, v in pairs(gains) do
		gg[k] = v
	end
	local out = { playerId = id, name = "P" .. id, accountId = 100 + id, startLevel = level, rookie = false, gains = gg }
	for k, v in pairs(extra or {}) do
		out[k] = v
	end
	return out
end
local rows = {
	row(1, 50, { xp = 9000, kills = 10, huntSeconds = 7200 }),
	row(2, 150, { xp = 50000, kills = 300, huntSeconds = 4 * 3600, deaths = 1, profit = 100 }),
	row(3, 150, { xp = 40000, kills = 300, huntSeconds = 3 * 3600, tasks = 3, profit = 9000 }),
	row(4, 20, { xp = 12000, huntSeconds = 1800, tasks = 1 }, { rookie = true }),
	row(5, 320, { xp = 0, profit = -500 }),
}
local byKey = {}
for _, pd in ipairs(W.dailyPodiums(rows)) do
	byKey[pd.category.id .. "/" .. pd.band] = pd.podium
end
check(byKey["hunter/1"][1].playerId == 4 and byKey["hunter/1"][2].playerId == 1, "caçador 1-99: maior XP da faixa")
check(byKey["hunter/100"][1].playerId == 2, "caçador 100-199")
check(#byKey["hunter/200"] == 0, "faixa vazia sem vencedor")
check(#byKey["hunter/300"] == 0, "XP zero não ganha")
check(byKey["profit/"][1].playerId == 3 and #byKey["profit/"] == 2, "lucro: só positivo")
check(byKey["killer/"][1].playerId == 2 and byKey["killer/"][2].playerId == 3, "matador: empate pelo menor id")
check(byKey["tasks/"][1].playerId == 3, "task master")
check(byKey["survivor/"][1].playerId == 3 and byKey["survivor/"][2].playerId == 1 and #byKey["survivor/"] == 2, "sobrevivente: quem morreu e quem fez menos de 1 h ficam fora")
check(#byKey["rookie/"] == 1 and byKey["rookie/"][1].playerId == 4, "novato: só personagem novo")

-- Pódios da semana --------------------------------------------------------------------------
local wk = {}
for _, pd in ipairs(W.weeklyPodiums({
	{ playerId = 1, name = "A", accountId = 1, gains = { levels = 3, xp = 100, magic = 2 }, current = { magic = 40 } },
	{ playerId = 2, name = "B", accountId = 2, gains = { levels = 3, xp = 900, magic = 2 }, current = { magic = 80 } },
	{ playerId = 3, name = "C", accountId = 3, gains = { levels = 0, xp = 0, sword = 4 }, current = {} },
})) do
	wk[pd.category.id] = pd.podium
end
check(wk.level[1].playerId == 2, "top level: empate de níveis decidido pela XP")
check(wk.magic[1].playerId == 2, "top magic: empate decidido pelo maior nível atual")
check(wk.sword[1].playerId == 3 and #wk.sword == 1, "top espada")
check(#wk.fist == 0, "sem ganho de punho, sem vencedor")

-- Textos ------------------------------------------------------------------------------------
check(W.titleText("daily", "hunter", "100") == "Caçador do dia (nível 100-199)", "título com faixa")
check(W.titleText("weekly", "magic", "") == "Top magic level", "título semanal")
check(W.valueText(W.category("daily", "hunter"), 1234567) == "1.234.567 XP", "valor com milhar")
check(W.valueText(W.category("daily", "survivor"), 5400) == "1h30", "horas")
check(W.valueText(W.category("daily", "profit"), -2500) == "-2.500 gp", "valor negativo")

local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações das premiações passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
	os.exit(failed == 0 and 0 or 1)
end

-- Com banco ---------------------------------------------------------------------------------
local mysqlCmd = (os.getenv("GERIVIA_TEST_MYSQL") or "mysql -uroot") .. " --default-character-set=utf8mb4 " .. dbName
local tmp = os.tmpname()
local function run(sql, batch)
	local f = assert(io.open(tmp, "w"))
	f:write(sql)
	f:close()
	local p = assert(io.popen(mysqlCmd .. (batch and " -B" or "") .. " < " .. tmp .. " 2>&1"))
	local out = p:read("*a")
	local ok = p:close()
	return ok, out
end

local now
os.time = function()
	return now
end
logger = {
	info = function() end,
	error = function(m)
		print("logger.error: " .. m)
	end,
}
MESSAGE_EVENT_ADVANCE, MESSAGE_LOOK = 1, 2
SKILL_FIST, SKILL_CLUB, SKILL_SWORD, SKILL_AXE, SKILL_DISTANCE, SKILL_SHIELD, SKILL_LEVEL = 0, 1, 2, 3, 4, 5, 100
INDEX_WHEREEVER, FLAG_NOLIMIT = -1, 1
PLAYERSEX_FEMALE = 0

local sqlErrors = 0
db = {}
function db.escapeString(v)
	return "'" .. tostring(v):gsub("\\", "\\\\"):gsub("'", "\\'") .. "'"
end
function db.query(sql)
	local ok, out = run(sql)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. sql)
	end
	return ok
end
local results, nextRes = {}, 1
function db.storeQuery(sql)
	local ok, out = run(sql, true)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. sql)
		return false
	end
	local lines = {}
	for line in out:gmatch("[^\n]+") do
		lines[#lines + 1] = line
	end
	if #lines < 2 then
		return false
	end
	local cols = {}
	for c in (lines[1] .. "\t"):gmatch("([^\t]*)\t") do
		cols[#cols + 1] = c
	end
	local rowsOut = {}
	for i = 2, #lines do
		local r, j = {}, 1
		for v in (lines[i] .. "\t"):gmatch("([^\t]*)\t") do
			r[cols[j]] = v
			j = j + 1
		end
		rowsOut[#rowsOut + 1] = r
	end
	local id = nextRes
	nextRes = nextRes + 1
	results[id] = { rows = rowsOut, i = 1 }
	return id
end
Result = {}
function Result.getNumber(id, k)
	local v = results[id].rows[results[id].i][k]
	return (v == nil or v == "NULL") and 0 or tonumber(v)
end
function Result.getString(id, k)
	local v = results[id].rows[results[id].i][k]
	return v == "NULL" and "" or v
end
function Result.next(id)
	results[id].i = results[id].i + 1
	return results[id].rows[results[id].i] ~= nil
end
function Result.free(id)
	results[id] = nil
end

-- Servidor falso: jogadores online, broadcast e eventos (só registram).
local online = {}
local broadcasts = {}
Game = {
	getPlayers = function()
		local out = {}
		for _, p in pairs(online) do
			out[#out + 1] = p
		end
		return out
	end,
	broadcastMessage = function(m)
		broadcasts[#broadcasts + 1] = m
	end,
}
local function stub()
	local o = {}
	return setmetatable(o, { __index = function()
		return function() end
	end })
end
GlobalEvent = function()
	return stub()
end
CreatureEvent = stub
EventCallback = stub
addEvent = function() end
ItemType = function(key)
	local ids = { [2856] = 2856, ["strong health potion"] = 236, ["strong mana potion"] = 237, ["great health potion"] = 239, ["great mana potion"] = 238 }
	return {
		getId = function()
			return ids[key] or 0
		end,
		isContainer = function()
			return key == 2856
		end,
	}
end

local function fakePlayer(guid, account, opts)
	local p = { guid = guid, account = account, level = opts.level or 8, exp = opts.exp or 0, msgs = {}, inbox = {}, sex = 1, groupId = opts.group or 1 }
	function p:getGuid()
		return self.guid
	end
	function p:getId()
		return 0x10000000 + self.guid
	end
	function p:getAccountId()
		return self.account
	end
	function p:getName()
		return "Teste" .. self.guid
	end
	function p:getGroup()
		local gid = self.groupId
		return { getId = function()
			return gid
		end }
	end
	function p:getLevel()
		return self.level
	end
	function p:getExperience()
		return self.exp
	end
	function p:getBaseMagicLevel()
		return opts.magic or 0
	end
	function p:getSkillLevel()
		return 10
	end
	function p:getSex()
		return self.sex
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:getPosition()
		return { sendMagicEffect = function() end }
	end
	function p:getInbox()
		local inbox = self.inbox
		return { addItem = function(_, id, count)
			local chest = { id = id, count = count, items = {} }
			inbox[#inbox + 1] = chest
			chest.setAttribute = function() end
			chest.addItem = function(_, iid, c)
				chest.items[#chest.items + 1] = { iid, c }
				return true
			end
			return chest
		end }
	end
	return p
end

TalkAction = stub
dofile(root .. "/gerivia/boosts.lua")
dofile(root .. "/gerivia/awards.lua")
local Mi = Gerivia.Missions

-- Banco com o schema.sql do Canary e o gerivia/sql/001_gerivia.sql. Os personagens do teste
-- usam ids 9001-9005 (contas 9001-9009); as contas que já existem entram em gerivia_award_excluded.
local ANA, BRUNO, NOVO = 9001, 9002, 9005
local base = 1800000000
local day0 = Mi.dayIndex(base)
-- começa numa segunda para testar a semana inteira
while Mi.weekIndex(W.dayStart(day0)) == Mi.weekIndex(W.dayStart(day0) - 1) do
	day0 = day0 + 1
end
dofile(root .. "/gerivia/tasks.lua")
Gerivia.Tasks.createTables()
Gerivia.Boosts.createTables()
W.createTables()
local ok, out = run([[
DELETE FROM gerivia_award_snapshots; DELETE FROM gerivia_award_periods; DELETE FROM gerivia_award_winners;
DELETE FROM gerivia_award_seen; DELETE FROM gerivia_award_excluded; DELETE FROM gerivia_milestones;
DELETE FROM players WHERE id BETWEEN 9001 AND 9005;
DELETE FROM accounts WHERE id BETWEEN 9001 AND 9009;
DELETE FROM gerivia_boosts WHERE account_id BETWEEN 9001 AND 9009;
INSERT INTO accounts (id, name, password) VALUES (9001, 'aw9001', 'x'), (9002, 'aw9002', 'x'), (9003, 'aw9003', 'x'), (9004, 'aw9004', 'x'), (9009, 'aw9009', 'x');
INSERT INTO gerivia_award_excluded (account_id, note) SELECT DISTINCT account_id, 'seed' FROM players;
INSERT INTO players (id, name, group_id, account_id, level, experience, maglevel, conditions) VALUES
 (9001, 'Aw Ana', 1, 9001, 150, 1000000, 10, ''), (9002, 'Aw Bruno', 1, 9002, 150, 1000000, 30, ''), (9003, 'Aw Gm', 6, 9003, 400, 5, 0, ''), (9004, 'Aw Teste', 1, 9009, 50, 0, 0, '');
]])
-- conta de teste pela config da lib (a tabela fica para as contas que já existiam no schema)
W.Config.excludedAccountIds = { 9009 }
check(ok, "banco de teste montado: " .. tostring(out))

now = W.dayStart(day0) + 60
db.query("INSERT IGNORE INTO `gerivia_award_seen` (`player_id`, `first_seen`) SELECT `id`, 0 FROM `players`")
W.tick(now)
local function scalar(sql, k)
	local id = db.storeQuery(sql)
	if not id then
		return nil
	end
	local v = Result.getNumber(id, k or "c")
	Result.free(id)
	return v
end
check(scalar("SELECT COUNT(*) AS c FROM gerivia_award_snapshots WHERE day_key = " .. day0) == 2, "foto só dos elegíveis (sem GM e sem conta de teste)")
check(W.tick(now) == nil and scalar("SELECT COUNT(*) AS c FROM gerivia_award_periods WHERE scope = 'snapshot'") == 1, "foto do dia só uma vez")

-- Ana online ganha XP no dia; Bruno offline ganha mais XP pelo banco; personagem novo entra no dia
local ana = fakePlayer(ANA, 9001, { level = 150, exp = 1000000, magic = 10 })
online[ANA] = ana
now = now + 3600
local novo = fakePlayer(NOVO, 9004, { level = 8, exp = 4200 })
run("INSERT INTO players (id, name, account_id, level, experience, conditions) VALUES (9005, 'Aw Novato', 9004, 8, 4200, '')")
W.onFirstLogin(novo, now)
online[NOVO] = novo
check(scalar("SELECT COUNT(*) AS c FROM gerivia_award_snapshots WHERE day_key = " .. day0 .. " AND player_id = 9005") == 1, "personagem novo ganha base do dia no login")
ana.exp, ana.level = 1500000, 152
novo.exp, novo.level = 90000, 30
run("UPDATE players SET experience = 1200000, maglevel = 33 WHERE id = 9002")
run(string.format("INSERT INTO gerivia_mission_counters (player_id, scope, period_key, stat, value) VALUES (9002, 'daily', %d, 'kills', 500), (9001, 'daily', %d, 'kills', 200)", day0, day0))
local taskSql = "INSERT INTO gerivia_task_status (player_id, day_key, slot, tier, area_id, area_name, creature, goal, created_at, updated_at, day_end, claimed_at) VALUES (%d, %d, %d, 'facil', 'x', 'x', 'rat', 10, %d, %d, %d, %d)"
run(string.format(taskSql, ANA, day0, 1, now, now, now, now))
run(string.format(taskSql, ANA, day0, 2, now, now, now, now))
run(string.format(taskSql, BRUNO, day0, 1, now, now, now, now))
run(string.format("INSERT INTO gerivia_bot_sessions (player_id, started_at, updated_at, ended_at, status, loot_value, supplies_spent) VALUES (9001, %d, %d, %d, 'stopped', 50000, 10000), (9002, %d, %d, %d, 'stopped', 20000, 1000)", now - 3000, now, now, now - 7000, now, now))
run(string.format([[INSERT INTO idle_hunts (player_id, account_id, area_id, started_at, max_seconds, rng_seed, snapshot, status, finished_at, supplies_cost, result) VALUES (9002, 9002, 'bosque', %d, 7200, 1, '', 'done', %d, 5000, '{"gold":3000,"itemsValue":1000,"suppliesRefund":0,"kills":40,"seconds":7200}')]], now - 7200, now))
-- sessão "presa" (queda do servidor): running, última gravação há horas; não pode contar o dia todo
run(string.format("INSERT INTO gerivia_bot_sessions (player_id, started_at, updated_at, status) VALUES (9005, %d, %d, 'running')", now - 600, now - 300))
run(string.format("INSERT INTO player_deaths (player_id, time, level, killed_by, mostdamage_by) VALUES (9001, %d, 150, 'rat', 'rat')", now))

-- vira o dia
now = W.dayStart(day0 + 1) + 5
W.tick(now)
check(W.hasPeriod("daily", day0), "dia fechado")
local function winner(cat, band)
	local id = db.storeQuery(string.format("SELECT player_id, value, prize, title_until FROM gerivia_award_winners WHERE scope = 'daily' AND period_key = %d AND category = '%s' AND band = '%s' AND place = 1", day0, cat, band or ""))
	if not id then
		return nil
	end
	local r = { player = Result.getNumber(id, "player_id"), value = Result.getNumber(id, "value"), prize = Result.getString(id, "prize"), untilTs = Result.getNumber(id, "title_until") }
	Result.free(id)
	return r
end
local h = winner("hunter", "100")
check(h and h.player == ANA and h.value == 500000, "caçador 100-199: Ana com a XP do jogo online (500k)")
check(h and h.prize == "xp_60" and h.untilTs == W.dayStart(day0 + 1) + 86400, "prêmio e título por 24 h")
local nv = winner("rookie")
check(nv and nv.player == NOVO and nv.value == 85800, "novato do dia: personagem novo pela base do login")
check(winner("hunter", "1") and winner("hunter", "1").player == NOVO, "faixa 1-99 com o novato")
check(winner("killer").player == BRUNO and winner("killer").value == 540, "matador: abates online + idle")
check(winner("tasks").player == ANA and winner("tasks").value == 2, "task master")
check(winner("profit").player == ANA and winner("profit").value == 40000, "lucro: bot (50k - 10k) contra 19k + idle -1k")
local sv = winner("survivor")
check(sv and sv.player == BRUNO and sv.value == (7000 - 3340) + 7200, "sobrevivente: Bruno (Ana morreu); bot começado ontem conta só a parte de hoje")
local sv2 = db.storeQuery(string.format("SELECT value FROM gerivia_award_winners WHERE scope = 'daily' AND period_key = %d AND category = 'survivor' AND player_id = 9005", day0))
check(not sv2, "sessão presa conta só até a última gravação + 15 min (menos de 1 h)")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_award_winners WHERE player_id IN (9003, 9004)") == 0, "GM e conta de teste fora")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_boosts WHERE source = 'premio' AND account_id = 9001") == 3, "Ana: 3 boosts (caçador, lucro, tasks)")
check(#ana.msgs >= 3 and ana.msgs[1]:find("Você ganhou", 1, true) ~= nil, "vencedor online avisado")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_award_winners WHERE player_id = 9001 AND notified = 0") == 0, "avisos marcados")
check(#broadcasts >= 1 and broadcasts[#broadcasts]:find("Melhores do dia", 1, true) ~= nil, "anúncio no jogo")
local titles = W.titles(ANA, now)
check(#titles == 3, "Ana com 3 títulos ativos")
check(#W.titles(ANA, now + 86400 + 10) == 0, "títulos do dia expiram em 24 h")

-- fechar de novo não duplica
local before = scalar("SELECT COUNT(*) AS c FROM gerivia_boosts")
W.closeDay(day0, now)
W.tick(now + 60)
check(scalar("SELECT COUNT(*) AS c FROM gerivia_boosts") == before, "fechar de novo não entrega de novo")

-- resto da semana: Bruno sobe 3 níveis de magia (30 -> 33) e Ana 2 níveis de personagem
for d = day0 + 2, day0 + 7 do
	if d == day0 + 3 then
		ana.level, ana.exp = 154, 1900000
	end
	now = W.dayStart(d) + 5
	W.tick(now)
end
check(W.hasPeriod("weekly", Mi.weekIndex(W.dayStart(day0))), "semana fechada na segunda seguinte")
local wkey = Mi.weekIndex(W.dayStart(day0))
local function wwin(cat)
	local id = db.storeQuery(string.format("SELECT player_id, value, prize, title_until FROM gerivia_award_winners WHERE scope = 'weekly' AND period_key = %d AND category = '%s' AND place = 1", wkey, cat))
	if not id then
		return nil
	end
	local r = { player = Result.getNumber(id, "player_id"), value = Result.getNumber(id, "value"), prize = Result.getString(id, "prize"), untilTs = Result.getNumber(id, "title_until") }
	Result.free(id)
	return r
end
check(wwin("level") and wwin("level").player == NOVO and wwin("level").value == 22, "top level: novato subiu 22 níveis")
check(wwin("magic") and wwin("magic").player == BRUNO and wwin("magic").value == 3, "top magic: Bruno")
check(wwin("magic").prize == "combo_180" and wwin("magic").untilTs == W.dayStart(day0 + 7) + 7 * 86400, "prêmio e título por 7 dias")
check(wwin("sword") == nil, "sem ganho de espada, sem vencedor")

-- Marcos ----------------------------------------------------------------------------------
now = now + 100
ana.level = 205
check(W.reachMilestone(ana, 200, now), "marco 200 entregue")
check(not W.reachMilestone(ana, 200, now), "marco 200 só uma vez")
check(#ana.inbox == 1 and ana.inbox[1].id == 2856, "baú no inbox")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_boosts WHERE account_id = 9001 AND source = 'marco' AND product_id = 'combo_120'") == 1, "boost de 2 h do marco")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_achievements WHERE player_id = 9001 AND achievement_id = 'lvl_200'") == 1, "conquista Bicentenário")
check(scalar("SELECT COUNT(*) AS c FROM gerivia_milestones WHERE player_id = 9001 AND level = 200") == 1, "marco no portal")
local tl = W.titles(ANA, now)
check(tl[#tl] == "Bicentenário", "título do maior marco")
check(broadcasts[#broadcasts]:find("Bicentenário", 1, true) ~= nil, "anúncio do marco")

-- marco pelo login (XP da hunt idle sem onAdvance): novato passa de 30 para 101
novo.level = 101
check(W.catchUpMilestones(novo, now) == 1, "marco 100 entregue no login")
check(W.catchUpMilestones(novo, now) == 0, "login seguinte não entrega de novo")
-- quem já tinha o nível na foto do dia não recebe baú retroativo
local bruno = fakePlayer(BRUNO, 9002, { level = 150, exp = 1200000 })
check(W.catchUpMilestones(bruno, now) == 0, "nível antigo não gera baú retroativo")

check(sqlErrors == 0, "nenhum SQL com erro")
os.remove(tmp)
print(string.format("%d/%d verificações das premiações passaram (com banco)", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
