-- Teste da corrida ao nível 100 (lib/gerivia_lvl100_race.lua + gerivia/lvl100_race.lua) com um
-- banco em memória e a API do Canary imitada. Inclui a entrega pela fila da loja.
-- Uso: luajit gerivia/tests/lvl100_race_mock.lua <pasta data/scripts>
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

-- Banco em memória: só os SQLs que a corrida e a entrega usam.
local race, deliveries, testAccounts, deliverySeq = {}, {}, { [50] = true }, 0
local failRaceInsert = false
local storageSnapshots = 0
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
			local before = tonumber(sql:match("`reached_at` < (%d+)"))
			check(before == LAUNCH and sql:find("`level` = 100", 1, true), "marco 100 antes da abertura")
			return guid == 9 and rows({ { x = 1 } }) or false
		end
		if sql:find("FROM `gerivia_award_excluded`", 1, true) then
			local id = tonumber(sql:match("`account_id` = (%d+)"))
			return id == 15 and rows({ { x = 1 } }) or false
		end
		if sql:find("SELECT COUNT(*) AS `c` FROM `gerivia_lvl100_race`", 1, true) then
			local c = 0
			for _ in pairs(race) do
				c = c + 1
			end
			return rows({ { c = c } })
		end
		if sql:find("FROM `gerivia_lvl100_race` WHERE `position` =", 1, true) then
			return race[tonumber(sql:match("`position` = (%d+)"))] and rows({ { x = 1 } }) or false
		end
		if sql:find("FROM `gerivia_lvl100_race` WHERE", 1, true) then
			local guid = tonumber(sql:match("`player_id` = (%d+)"))
			local acc = tonumber(sql:match("`account_id` = (%d+)"))
			for _, r in pairs(race) do
				if r.player_id == guid or r.account_id == acc then
					return rows({ { x = 1 } })
				end
			end
			return false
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
			check(sql:find("SELECT `id`, 950601, 1 FROM `players` WHERE `level` >= 100", 1, true), "boot antes da abertura marca nível 100+")
			storageSnapshots = storageSnapshots + 1
			return true
		end
		if sql:find("INSERT INTO `gerivia_lvl100_race`", 1, true) then
			if failRaceInsert then
				return false
			end
			local pos, guid, acc, name, t = sql:match("VALUES %((%d+), (%d+), (%d+), '(.-)', (%d+)%)")
			pos, guid, acc, t = tonumber(pos), tonumber(guid), tonumber(acc), tonumber(t)
			if race[pos] then
				return false
			end
			for _, r in pairs(race) do
				if r.player_id == guid or r.account_id == acc then
					return false
				end
			end
			race[pos] = { position = pos, player_id = guid, account_id = acc, player_name = name, reached_at = t }
			return true
		end
		if sql:find("INSERT IGNORE INTO `gerivia_equipment_deliveries`", 1, true) then
			check(sql:find("FROM `gerivia_lvl100_race`", 1, true), "fila sai da tabela da corrida")
			local product, item, ref, t = sql:match("SELECT `r`.`account_id`, `r`.`player_id`, '(.-)', (%d+), '(.-)', 'pending', (%d+)")
			for _, r in pairs(race) do
				local dup = false
				for _, d in ipairs(deliveries) do
					if d.account_id == r.account_id and d.ref == ref then
						dup = true
					end
				end
				if not dup then
					deliverySeq = deliverySeq + 1
					deliveries[#deliveries + 1] = { id = deliverySeq, account_id = r.account_id, player_id = r.player_id, product_id = product, item_id = tonumber(item), ref = ref, status = "pending", created_at = tonumber(t) }
				end
			end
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
	local p = { guid = o.guid, account = o.account, name = o.name, level = o.level or 99, group = o.group or 1, storage = {}, msgs = {}, inbox = {}, events = {} }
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
dofile(root .. "/lib/gerivia_lvl100_race.lua")
dofile(root .. "/gerivia/lvl100_race.lua")
local R = Gerivia.Lvl100Race
local C = Gerivia.Config.lvl100Race
local E = Gerivia.Equipment

local function advance(p, newLevel)
	local old = p.level
	p.level = newLevel
	handlers.ev.GeriviaLvl100Advance.onAdvance(p, SKILL_LEVEL, old, newLevel)
end

-- Item: Botas da Vitalidade Gerivia
local prod = R.product()
check(prod and prod.id == "boots_gerivia" and prod.registeredItemId == 60001, "prêmio = Botas da Vitalidade Gerivia (60001)")
check(C.winners == 5 and C.level == 100, "5 ganhadores, nível 100")
check((Gerivia.Awards.Config.excludedAccountIds or {})[1] ~= nil, "awards lib carregada")

-- Antes da abertura: nada conta; quem já está no nível fica marcado ------------------------------
handlers.global.GeriviaLvl100Startup.onStartup()
runEvents()
check(R.full == false, "boot sem ganhadores")
check(storageSnapshots == 1, "boot antes da abertura marca quem já tem o nível")
local veteran = newPlayer({ guid = 1, account = 10, name = "Veterano", level = 120 })
handlers.ev.GeriviaLvl100Login.onLogin(veteran)
check(veteran.storage[C.preLaunchStorage] == 1, "nível 100 antes da abertura fica marcado no login")
local early = newPlayer({ guid = 2, account = 11, name = "Apressado", level = 99 })
handlers.ev.GeriviaLvl100Login.onLogin(early)
advance(early, 100)
check(next(race) == nil, "antes da abertura ninguém entra")
check(early.storage[C.preLaunchStorage] == 1, "subiu ao 100 antes da abertura: marcado")
check(R.claim(newPlayer({ guid = 3, account = 12, name = "X", level = 100 }), now) == nil, "claim antes da abertura = nil")

-- Abertura ----------------------------------------------------------------------------------------
now = LAUNCH
advance(veteran, 121)
advance(early, 101)
check(next(race) == nil, "quem tinha o nível antes da abertura não ganha")

local gm = newPlayer({ guid = 4, account = 13, name = "GM Teste", level = 99, group = 3 })
advance(gm, 100)
local tester = newPlayer({ guid = 5, account = 50, name = "Conta Teste", level = 99 })
advance(tester, 100)
local excluded = newPlayer({ guid = 6, account = 3, name = "Excluida", level = 99 })
advance(excluded, 100)
local milestone = newPlayer({ guid = 9, account = 16, name = "Marco Antigo", level = 100 })
handlers.ev.GeriviaLvl100Login.onLogin(milestone)
runEvents()
check(next(race) == nil, "marco 100 antes da abertura: não ganha")
local excludedDb = newPlayer({ guid = 8, account = 15, name = "Fora Premios", level = 99 })
advance(excludedDb, 100)
check(next(race) == nil, "equipe, conta de teste e conta excluída ficam fora")

local low = newPlayer({ guid = 7, account = 14, name = "Baixo", level = 50 })
advance(low, 99)
check(next(race) == nil, "nível 99 não conta")

-- 1º lugar pelo onAdvance
local a = newPlayer({ guid = 10, account = 20, name = "Alfa", level = 99 })
now = LAUNCH + 100
advance(a, 100)
check(race[1] and race[1].player_id == 10 and race[1].reached_at == LAUNCH + 100, "Alfa é o 1º")
check(#deliveries == 1 and deliveries[1].product_id == "boots_gerivia" and deliveries[1].item_id == 60001 and deliveries[1].ref == C.ref, "entrega na fila da loja")
check(a.msgs[#a.msgs]:find("1º a chegar ao nível 100", 1, true), "aviso para o ganhador")
check(broadcasts[#broadcasts]:find("Alfa foi o 1º", 1, true) and broadcasts[#broadcasts]:find("Ainda há 4 prêmios", 1, true), "aviso para todos")

-- não ganha de novo, nem outro personagem da mesma conta
advance(a, 101)
local a2 = newPlayer({ guid = 11, account = 20, name = "Alfa Dois", level = 99 })
advance(a2, 100)
check(race[2] == nil and #deliveries == 1, "um prêmio por conta e por personagem")

-- entrega durável: item na caixa de entrada, mensagem de prêmio
local done = E.deliverTo(a)
check(done == 1 and a.inbox[1] == 60001, "bota entregue no inbox")
check(a.msgs[#a.msgs] == "Prêmio Gerivia: chegou na caixa de entrada do depot: Botas da Vitalidade Gerivia.", "mensagem de prêmio (não de loja)")
check(E.deliverTo(a) == 0 and #a.inbox == 1, "não entrega em dobro")
R.queueDeliveries(now)
check(#deliveries == 1, "refazer a fila não duplica")

-- INSERT da vaga falhou (vaga ocupada / banco): não anuncia nem entrega
failRaceInsert = true
local f = newPlayer({ guid = 12, account = 21, name = "Falha", level = 99 })
local nb = #broadcasts
advance(f, 100)
check(race[2] == nil and #broadcasts == nb and #deliveries == 1, "falha no INSERT: nada acontece")
failRaceInsert = false

-- XP ganho fora do jogo (hunt idle): pega no login
local idle = newPlayer({ guid = 13, account = 22, name = "Idle", level = 104 })
handlers.ev.GeriviaLvl100Login.onLogin(idle)
check(idle.events.GeriviaLvl100Advance, "login registra o onAdvance")
runEvents()
check(race[2] and race[2].player_id == 13, "login depois da abertura com nível 100+: 2º")

-- 3º a 5º
for i, name in ipairs({ "C", "D", "E" }) do
	advance(newPlayer({ guid = 20 + i, account = 30 + i, name = name, level = 99 }), 100)
end
check(race[5] and race[5].player_name == "E", "5º lugar")
check(R.full == true, "acabou com 5")
check(broadcasts[#broadcasts]:find("Os prêmios acabaram", 1, true), "último aviso diz que acabou")
check(#deliveries == 5, "5 entregas")

-- 6º não ganha
local sixth = newPlayer({ guid = 40, account = 40, name = "Sexto", level = 99 })
advance(sixth, 100)
check(race[6] == nil and #deliveries == 5, "6º não ganha")
R.full = false -- mesmo sem a memória, o banco segura
check(R.claim(sixth, now) == nil and R.full == true and race[6] == nil, "banco segura o limite de 5")

-- Linha apagada à mão (posição 2): a vaga volta a valer, sem travar
race[2] = nil
R.full = false
local late = newPlayer({ guid = 41, account = 41, name = "Vaga Dois", level = 99 })
advance(late, 100)
check(race[2] and race[2].player_name == "Vaga Dois" and R.full == true, "posição livre é reaproveitada")
check(broadcasts[#broadcasts]:find("Vaga Dois foi o 2º", 1, true) and broadcasts[#broadcasts]:find("Os prêmios acabaram", 1, true), "aviso com posição e fim")

-- Boot depois: lembra que acabou e refaz entrega que faltou
R.full = false
table.remove(deliveries, 6)
handlers.global.GeriviaLvl100Startup.onStartup()
runEvents()
check(R.full == true, "boot lembra que acabou")
check(storageSnapshots == 1, "boot depois da abertura não marca de novo")
check(#deliveries == 6, "boot repõe entrega que faltou")
check(#logs.error == 0, "sem erros no log")

print(string.format("lvl100_race_mock: %d verificações OK", checks))
