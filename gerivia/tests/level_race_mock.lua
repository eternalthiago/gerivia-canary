-- Teste das corridas de nível 100 e 200 (lib/gerivia_level_race.lua + gerivia/level_race.lua) com um
-- banco em memória e a API do Canary imitada. Inclui a entrega pela fila da loja.
-- Uso: luajit gerivia/tests/level_race_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local LAUNCH = 1797030000
local now = LAUNCH - 3600
os.time = function()
	return now
end

local checks = 0
local function check(v, m)
	if not v then
		error(m, 2)
	end
	checks = checks + 1
end

-- API do Canary ------------------------------------------------------------------------------
configKeys = { GERIVIA_LAUNCH_AT = 1 }
configManager = {
	getNumber = function()
		return LAUNCH
	end,
}
MESSAGE_EVENT_ADVANCE, SKILL_LEVEL, CONST_ME_FIREWORK_YELLOW = 1, 8, 2
SKILL_CLUB, SKILL_SWORD, SKILL_AXE = 1, 2, 3
INDEX_WHEREEVER, FLAG_NOLIMIT, RETURNVALUE_NOERROR = 0, 1, 0
local logs = { info = {}, error = {} }
logger = {
	info = function(f, ...)
		logs.info[#logs.info + 1] = { f, ... }
	end,
	error = function(f, ...)
		logs.error[#logs.error + 1] = { f, ... }
	end,
}
local broadcasts = {}
local pending = {}
Game = {
	broadcastMessage = function(text)
		broadcasts[#broadcasts + 1] = text
	end,
	createItem = function(id)
		return { id = id, remove = function() end }
	end,
}
function addEvent(fn, ms)
	pending[#pending + 1] = fn
end
local function runEvents()
	local list = pending
	pending = {}
	for _, fn in ipairs(list) do
		fn()
	end
end

local handlers = { ev = {}, global = {} }
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		handlers.ev[self.n] = self
	end
	return e
end
function GlobalEvent(n)
	local e = { n = n }
	function e:register()
		handlers.global[self.n] = self
	end
	return e
end

-- Banco em memória: só os SQLs que as corridas e a entrega usam.
local race, deliveries, testAccounts, deliverySeq = {}, {}, { [50] = true }, 0 -- race["level:pos"]
local failRaceInsert = false
local storageSnapshots = 0
local function raceRows(level)
	local out = {}
	for _, r in pairs(race) do
		if not level or r.level == level then
			out[#out + 1] = r
		end
	end
	table.sort(out, function(a, b)
		return a.level * 100 + a.position < b.level * 100 + b.position
	end)
	return out
end
local function rows(list)
	if #list == 0 then
		return false
	end
	return { list = list, i = 1 }
end
Result = {
	getNumber = function(r, k)
		return r.list[r.i][k]
	end,
	getString = function(r, k)
		return r.list[r.i][k]
	end,
	next = function(r)
		r.i = r.i + 1
		return r.i <= #r.list
	end,
	free = function() end,
}
db = {
	escapeString = function(s)
		return "'" .. tostring(s):gsub("'", "''") .. "'"
	end,
	storeQuery = function(sql)
		if sql:find("FROM `gerivia_contas_teste`", 1, true) then
			local id = tonumber(sql:match("`account_id` = (%d+)"))
			return testAccounts[id] and rows({ { x = 1 } }) or false
		end
		if sql:find("FROM `gerivia_milestones`", 1, true) then
			local guid = tonumber(sql:match("`player_id` = (%d+)"))
			local level = tonumber(sql:match("`level` = (%d+)"))
			check(tonumber(sql:match("`reached_at` < (%d+)")) == LAUNCH, "marco antes da abertura")
			return (guid == 9 and level == 100) and rows({ { x = 1 } }) or false
		end
		if sql:find("FROM `gerivia_award_excluded`", 1, true) then
			local id = tonumber(sql:match("`account_id` = (%d+)"))
			return id == 15 and rows({ { x = 1 } }) or false
		end
		if sql:find("SELECT COUNT(*) AS `c` FROM `gerivia_level_race` WHERE `level` =", 1, true) then
			return rows({ { c = #raceRows(tonumber(sql:match("`level` = (%d+)"))) } })
		end
		if sql:find("FROM `gerivia_level_race` WHERE `level` = %d+ AND `position` =") then
			local level, pos = sql:match("`level` = (%d+) AND `position` = (%d+)")
			return race[level .. ":" .. pos] and rows({ { x = 1 } }) or false
		end
		if sql:find("FROM `gerivia_level_race` WHERE `level` = %d+ AND %(`player_id`") then
			local level = tonumber(sql:match("`level` = (%d+)"))
			local guid = tonumber(sql:match("`player_id` = (%d+)"))
			local acc = tonumber(sql:match("`account_id` = (%d+)"))
			for _, r in ipairs(raceRows(level)) do
				if r.player_id == guid or r.account_id == acc then
					return rows({ { x = 1 } })
				end
			end
			return false
		end
		if sql:find("SELECT `level`, `player_id`, `account_id`, `prize` FROM `gerivia_level_race`", 1, true) then
			local out = {}
			for _, r in ipairs(raceRows()) do
				out[#out + 1] = { level = r.level, player_id = r.player_id, account_id = r.account_id, prize = r.prize }
			end
			return rows(out)
		end
		if sql:find("FROM `gerivia_equipment_deliveries` WHERE `status`='pending'", 1, true) then
			local guid = tonumber(sql:match("`player_id`=(%d+)"))
			local acc = tonumber(sql:match("`account_id`=(%d+)"))
			local out = {}
			for _, d in ipairs(deliveries) do
				if d.status == "pending" and d.player_id == guid and d.account_id == acc then
					out[#out + 1] = { id = d.id, item_id = d.item_id, product_id = d.product_id, ref = d.ref }
				end
			end
			return rows(out)
		end
		error("SQL inesperado: " .. sql)
	end,
	query = function(sql)
		if sql:find("INSERT INTO `player_storage`", 1, true) then
			check(sql:find("SELECT `id`, 950601, `level` FROM `players` WHERE `level` >= 100", 1, true) and sql:find("GREATEST", 1, true), "boot antes da abertura guarda o nível")
			storageSnapshots = storageSnapshots + 1
			return true
		end
		if sql:find("INSERT INTO `gerivia_level_race`", 1, true) then
			if failRaceInsert then
				return false
			end
			local level, pos, guid, acc, name, prize, t = sql:match("VALUES %((%d+), (%d+), (%d+), (%d+), '(.-)', '(.-)', (%d+)%)")
			level, pos, guid, acc, t = tonumber(level), tonumber(pos), tonumber(guid), tonumber(acc), tonumber(t)
			if race[level .. ":" .. pos] then
				return false
			end
			for _, r in ipairs(raceRows(level)) do
				if r.player_id == guid or r.account_id == acc then
					return false
				end
			end
			race[level .. ":" .. pos] = { level = level, position = pos, player_id = guid, account_id = acc, player_name = name, prize = prize, reached_at = t }
			return true
		end
		if sql:find("INSERT IGNORE INTO `gerivia_equipment_deliveries`", 1, true) then
			local acc, guid, product, item, ref, t = sql:match("VALUES %((%d+), (%d+), '(.-)', (%d+), '(.-)', 'pending', (%d+)%)")
			acc, guid = tonumber(acc), tonumber(guid)
			for _, d in ipairs(deliveries) do
				if d.account_id == acc and d.ref == ref then
					return true
				end
			end
			deliverySeq = deliverySeq + 1
			deliveries[#deliveries + 1] = { id = deliverySeq, account_id = acc, player_id = guid, product_id = product, item_id = tonumber(item), ref = ref, status = "pending", created_at = tonumber(t) }
			return true
		end
		if sql:find("UPDATE `gerivia_equipment_deliveries` SET `status`='delivered'", 1, true) then
			local id = tonumber(sql:match("`id`=(%d+)"))
			for _, d in ipairs(deliveries) do
				if d.id == id then
					d.status = "delivered"
				end
			end
			return true
		end
		error("SQL inesperado: " .. sql)
	end,
}

-- Jogadores --------------------------------------------------------------------------------------
local players = {}
local nextCid = 1
local function newPlayer(o)
	local p = { guid = o.guid, account = o.account, name = o.name, level = o.level or 99, group = o.group or 1, voc = o.voc or 4, skills = o.skills or {}, storage = {}, msgs = {}, inbox = {}, events = {} }
	p.cid = nextCid
	nextCid = nextCid + 1
	function p:getGuid()
		return self.guid
	end
	function p:getId()
		return self.cid
	end
	function p:getAccountId()
		return self.account
	end
	function p:getName()
		return self.name
	end
	function p:getLevel()
		return self.level
	end
	function p:getGroup()
		local g = self.group
		return {
			getId = function()
				return g
			end,
		}
	end
	function p:getVocation()
		local v = self.voc
		return {
			getBaseId = function()
				return v
			end,
			getId = function()
				return v
			end,
		}
	end
	function p:getSkillLevel(id)
		return self.skills[id] or 10
	end
	function p:getStorageValue(k)
		return self.storage[k] or -1
	end
	function p:setStorageValue(k, v)
		self.storage[k] = v
	end
	function p:sendTextMessage(_, text)
		self.msgs[#self.msgs + 1] = text
	end
	function p:getPosition()
		return { sendMagicEffect = function() end }
	end
	function p:registerEvent(n)
		self.events[n] = true
	end
	function p:getInbox()
		local me = self
		return {
			addItemEx = function(_, item)
				me.inbox[#me.inbox + 1] = item.id
				return RETURNVALUE_NOERROR
			end,
		}
	end
	function p:saveNow()
		return true
	end
	players[p.cid] = p
	return p
end
function Player(cid)
	return players[cid]
end

dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_player.lua")
dofile(root .. "/lib/gerivia_awards.lua")
dofile(root .. "/lib/gerivia_equipment_catalog.lua")
dofile(root .. "/lib/gerivia_equipment.lua")
dofile(root .. "/lib/gerivia_level_race.lua")
dofile(root .. "/gerivia/level_race.lua")
local R = Gerivia.LevelRace
local C = Gerivia.Config.levelRace
local E = Gerivia.Equipment
local R100, R200 = R.race(100), R.race(200)

local function advance(p, newLevel)
	local old = p.level
	p.level = newLevel
	handlers.ev.GeriviaLevelRaceAdvance.onAdvance(p, SKILL_LEVEL, old, newLevel)
end
local function at(level, pos)
	return race[level .. ":" .. pos]
end
local function deliveriesOf(guid)
	local out = {}
	for _, d in ipairs(deliveries) do
		if d.player_id == guid then
			out[#out + 1] = d.product_id
		end
	end
	table.sort(out)
	return table.concat(out, ",")
end

-- Configuração e catálogo
check(R100 and R100.winners == 5 and R100.products[1] == "boots_gerivia", "nível 100: 5 Botas da Vitalidade Gerivia")
check(R200 and R200.winners == 1 and R200.set == "gerivia", "nível 200: 1 set Gerivia")
check(E.product("boots_gerivia").registeredItemId == 60001, "bota = 60001")
for voc, parts in pairs(C.sets) do
	for _, part in ipairs(parts) do
		for _, f in ipairs(type(part) == "table" and part or { part }) do
			local p = E.product(f .. "_gerivia")
			check(p, "peça " .. f .. "_gerivia no catálogo")
			local okVoc = false
			for _, v in ipairs(p.vocations) do
				okVoc = okVoc or v == voc
			end
			check(okVoc, f .. "_gerivia serve para a vocação " .. voc)
		end
	end
end
check(R.minLevel() == 100, "menor nível = 100")

-- Antes da abertura ------------------------------------------------------------------------------
handlers.global.GeriviaLevelRaceStartup.onStartup()
runEvents()
check(storageSnapshots == 1, "boot antes da abertura marca quem já tem nível 100+")
check(not R.full[100] and not R.full[200], "boot sem ganhadores")
local veteran = newPlayer({ guid = 1, account = 10, name = "Veterano", level = 120 })
handlers.ev.GeriviaLevelRaceLogin.onLogin(veteran)
check(veteran.storage[C.preLaunchStorage] == 120, "login antes da abertura guarda o nível")
local early = newPlayer({ guid = 2, account = 11, name = "Apressado", level = 99 })
handlers.ev.GeriviaLevelRaceLogin.onLogin(early)
advance(early, 100)
check(next(race) == nil, "antes da abertura ninguém entra")
check(early.storage[C.preLaunchStorage] == 100, "subiu ao 100 antes da abertura: guardado")

-- Abertura ----------------------------------------------------------------------------------------
now = LAUNCH
advance(veteran, 121)
advance(early, 101)
check(next(race) == nil, "quem tinha 100 antes da abertura não ganha a bota")

advance(newPlayer({ guid = 4, account = 13, name = "GM Teste", level = 99, group = 3 }), 100)
advance(newPlayer({ guid = 5, account = 50, name = "Conta Teste", level = 99 }), 100)
advance(newPlayer({ guid = 6, account = 3, name = "Excluida", level = 99 }), 100)
advance(newPlayer({ guid = 8, account = 15, name = "Fora Premios", level = 99 }), 100)
local milestone = newPlayer({ guid = 9, account = 16, name = "Marco Antigo", level = 100 })
handlers.ev.GeriviaLevelRaceLogin.onLogin(milestone)
runEvents()
advance(newPlayer({ guid = 7, account = 14, name = "Baixo", level = 50 }), 99)
check(next(race) == nil, "equipe, teste, excluídas, marco antigo e nível 99 ficam fora")

-- Nível 100: 1º pelo onAdvance
local a = newPlayer({ guid = 10, account = 20, name = "Alfa", level = 99 })
now = LAUNCH + 100
advance(a, 100)
check(at(100, 1) and at(100, 1).player_id == 10 and at(100, 1).prize == "boots_gerivia", "Alfa é o 1º no 100")
check(#deliveries == 1 and deliveries[1].item_id == 60001 and deliveries[1].ref == "premio-lvl100-boots_gerivia", "bota na fila da loja")
check(a.msgs[#a.msgs]:find("1º a chegar ao nível 100", 1, true), "aviso para o ganhador")
check(broadcasts[#broadcasts]:find("Alfa foi o 1º", 1, true) and broadcasts[#broadcasts]:find("Ainda há 4 prêmios", 1, true), "aviso para todos")

advance(a, 101)
advance(newPlayer({ guid = 11, account = 20, name = "Alfa Dois", level = 99 }), 100)
check(at(100, 2) == nil and #deliveries == 1, "um prêmio por conta e por personagem")

local done = E.deliverTo(a)
check(done == 1 and a.inbox[1] == 60001, "bota entregue no inbox")
check(a.msgs[#a.msgs] == "Prêmio Gerivia: chegou na caixa de entrada do depot: Botas da Vitalidade Gerivia.", "mensagem de prêmio")
check(E.deliverTo(a) == 0 and #a.inbox == 1, "não entrega em dobro")
R.queueDeliveries(now)
check(#deliveries == 1, "refazer a fila não duplica")

failRaceInsert = true
local nb = #broadcasts
advance(newPlayer({ guid = 12, account = 21, name = "Falha", level = 99 }), 100)
check(at(100, 2) == nil and #broadcasts == nb and #deliveries == 1, "falha no INSERT: nada acontece")
failRaceInsert = false

local idle = newPlayer({ guid = 13, account = 22, name = "Idle", level = 104 })
handlers.ev.GeriviaLevelRaceLogin.onLogin(idle)
check(idle.events.GeriviaLevelRaceAdvance, "login registra o onAdvance")
runEvents()
check(at(100, 2) and at(100, 2).player_id == 13, "XP da idle no login: 2º")

for i, name in ipairs({ "C", "D", "E" }) do
	advance(newPlayer({ guid = 20 + i, account = 30 + i, name = name, level = 99 }), 100)
end
check(at(100, 5) and at(100, 5).player_name == "E" and R.full[100], "5º lugar e acabou")
check(broadcasts[#broadcasts]:find("Os prêmios acabaram", 1, true), "último aviso diz que acabou")
local sixth = newPlayer({ guid = 40, account = 40, name = "Sexto", level = 99 })
advance(sixth, 100)
check(at(100, 6) == nil and #deliveries == 5, "6º não ganha")
R.full[100] = false
check(R.claim(sixth, R100, now) == nil and R.full[100] and at(100, 6) == nil, "banco segura o limite de 5")

race["100:2"] = nil
R.full[100] = false
advance(newPlayer({ guid = 41, account = 41, name = "Vaga Dois", level = 99 }), 100)
check(at(100, 2) and at(100, 2).player_name == "Vaga Dois" and R.full[100], "posição livre é reaproveitada")

-- Nível 200 ---------------------------------------------------------------------------------------
-- quem estava no 150 antes da abertura pode ganhar o 200 (só sai quem já tinha o nível)
local pre150 = newPlayer({ guid = 3, account = 12, name = "Pre150", level = 150, voc = 1 })
pre150.storage[C.preLaunchStorage] = 150
check(R.eligible(pre150, R200, now) == false, "nível 150 ainda não está no 200")
pre150.level = 200
check(R.eligible(pre150, R200, now) == true, "150 antes da abertura pode correr o 200")
pre150.level = 150
local pre200 = newPlayer({ guid = 42, account = 42, name = "Pre200", level = 205 })
pre200.storage[C.preLaunchStorage] = 200
check(R.eligible(pre200, R200, now) == false, "quem tinha 200 antes da abertura fica fora")

-- knight: escolhe a arma da maior skill
local k = newPlayer({ guid = 50, account = 20, name = "Alfa Knight", level = 199, voc = 4, skills = { [SKILL_SWORD] = 40, [SKILL_AXE] = 85, [SKILL_CLUB] = 30 } })
now = LAUNCH + 9000
advance(k, 200)
check(at(200, 1) and at(200, 1).player_id == 50, "1º no 200 (mesma conta que ganhou a bota pode ganhar o set)")
check(at(200, 1).prize == "axe_gerivia,helmet_gerivia,armor_gerivia,legs_gerivia,shield_gerivia,boots_gerivia,backpack_gerivia", "set do knight com machado (e a backpack)")
check(deliveriesOf(50) == "armor_gerivia,axe_gerivia,backpack_gerivia,boots_gerivia,helmet_gerivia,legs_gerivia,shield_gerivia", "7 peças na fila")
check(R.full[200], "corrida do 200 acabou")
check(k.msgs[#k.msgs] == "Parabéns! Você foi o primeiro a chegar ao nível 200 no Gerivia e ganhou o set Gerivia completo de Knight. Chega na caixa de entrada do depot.", "aviso do set")
check(broadcasts[#broadcasts] == "Corrida ao nível 200: Alfa Knight foi o primeiro a chegar e ganhou o set Gerivia completo de Knight!", "aviso para todos do set")
check(E.deliverTo(k) == 7 and #k.inbox == 7, "7 peças no inbox")
check(E.deliverTo(k) == 0, "set não sai em dobro")
advance(newPlayer({ guid = 51, account = 51, name = "Segundo 200", level = 199, voc = 2 }), 200)
check(at(200, 2) == nil, "só 1 ganha o set")

-- sets das outras vocações
local function setOf(voc, skills)
	local p = newPlayer({ guid = 60 + voc, account = 60 + voc, name = "S" .. voc, level = 200, voc = voc, skills = skills })
	return table.concat((R.prizeFor(R200, p)), ",")
end
check(setOf(3) == "bow_gerivia,helmet_gerivia,armor_gerivia,legs_gerivia,boots_gerivia,backpack_gerivia", "set paladin")
check(setOf(1) == "wand_gerivia,hat_gerivia,robe_gerivia,kilt_gerivia,shield_gerivia,boots_gerivia,backpack_gerivia", "set sorcerer")
check(setOf(2) == "rod_gerivia,hat_gerivia,robe_gerivia,kilt_gerivia,shield_gerivia,boots_gerivia,backpack_gerivia", "set druid")
check(setOf(9) == "fist_gerivia,helmet_gerivia,oyoroi_gerivia,legs_gerivia,boots_gerivia,backpack_gerivia", "set monk")
check(setOf(4, { [SKILL_SWORD] = 50, [SKILL_AXE] = 50, [SKILL_CLUB] = 50 }):sub(1, 13) == "sword_gerivia", "knight empatado: espada")
check(R.prizeFor(R200, newPlayer({ guid = 70, account = 70, name = "SemVoc", level = 200, voc = 0 })) == nil, "sem vocação: sem set")

-- personagem que pula do 99 ao 200 de uma vez (XP idle) ganha as duas corridas, se houver vaga
race["100:3"] = nil
R.full[100] = false
race["200:1"] = nil
R.full[200] = false
local jump = newPlayer({ guid = 80, account = 80, name = "Salto", level = 99, voc = 3 })
advance(jump, 200)
check(at(100, 3) and at(100, 3).player_id == 80 and at(200, 1) and at(200, 1).player_id == 80, "salto 99 -> 200 entra nas duas")

-- Boot depois: lembra que acabou e refaz entrega que faltou
R.full = {}
local before = #deliveries
table.remove(deliveries)
handlers.global.GeriviaLevelRaceStartup.onStartup()
runEvents()
check(R.full[100] and R.full[200], "boot lembra que acabou")
check(#deliveries == before, "boot repõe entrega que faltou")
check(storageSnapshots == 1, "boot depois da abertura não marca de novo")
check(#logs.error == 0, "sem erros no log")

print(string.format("level_race_mock: %d verificações OK", checks))
