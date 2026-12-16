-- Teste de integração dos scripts do Gerivia com uma imitação mínima da API do Canary.
-- Não substitui o teste no servidor real; serve para pegar erros de lógica e de nome.
-- Uso: luajit tests/integration_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

-- ---------- imitação da API ----------
local now = 1800000000
os.time = function()
	return now
end
local handlers = { talk = {}, login = {}, cb = {} }
local pending = {}
function addEvent(fn, ms, ...)
	pending[#pending + 1] = { fn = fn, args = { ... } }
end
local function runEvents()
	local p = pending
	pending = {}
	for _, e in ipairs(p) do
		e.fn((unpack or table.unpack)(e.args))
	end
end
logger = { info = function() end, debug = function() end }
CONST_SLOT_FIRST, CONST_SLOT_LAST = 1, 10
MESSAGE_EVENT_ADVANCE = 1
TILESTATE_PROTECTIONZONE = 1
INDEX_WHEREEVER, FLAG_NOLIMIT = -1, 1
ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX = "suffix"
Features = { AutoLoot = "autoloot" }
configKeys = { AUTOLOOT = "autoLoot" }
configManager = {
	getBoolean = function()
		return true
	end,
}

function TalkAction(words)
	local t = { words = words }
	function t:separator() end
	function t:groupType() end
	function t:register()
		handlers.talk[self.words] = self
	end
	return t
end
function CreatureEvent(name)
	local e = { name = name }
	function e:register()
		handlers.login[#handlers.login + 1] = self
	end
	return e
end
function EventCallback(name)
	local e = { name = name }
	function e:register()
		handlers.cb[#handlers.cb + 1] = self
	end
	return e
end

local ITEMS = { ["minotaur horn"] = { id = 100, stack = true }, ["plate shield"] = { id = 101, stack = false }, ["chain armor"] = { id = 102, stack = false, fixed = true } }
function ItemType(x)
	local it = {}
	if type(x) == "number" then
		function it:getAttack()
			return x == 7 and 20 or 0
		end
		function it:getDefense()
			return x == 7 and 5 or (x == 8 and 15 or 0)
		end
		function it:getArmor()
			return x == 9 and 6 or 0
		end
		return it
	end
	local d = ITEMS[x]
	function it:getId()
		return d and d.id or 0
	end
	function it:isStackable()
		return d and d.stack or false
	end
	function it:isPickupable()
		return d ~= nil and not d.fixed
	end
	return it
end

-- banco em memória só para idle_hunts e accounts
local rows, nextId = {}, 1
local accounts = { [1] = { creation = now - 2 * 86400 }, [2] = { creation = now - 30 * 86400 } }
local function unq(s)
	return (s:gsub("^'", ""):gsub("'$", ""):gsub("\\'", "'"))
end
db = {}
function db.escapeString(s)
	return "'" .. tostring(s):gsub("'", "\\'") .. "'"
end
function db.query(q)
	if q:find("^INSERT INTO `idle_hunts`") then
		local vals = q:match("VALUES %((.*)%)$")
		local f = {}
		for v in (vals .. ","):gmatch("%s*('.-[^\\]'),") do
		end
		-- parse simples: números e strings entre aspas
		local i = 1
		for token in vals:gmatch("%s*([^,]+)") do
			f[i] = token
			i = i + 1
		end
		rows[#rows + 1] = { id = nextId, player_id = tonumber(f[1]), account_id = tonumber(f[2]), area_id = unq(f[3]), started_at = tonumber(f[4]), max_seconds = tonumber(f[5]), supplies_cost = tonumber(f[6]), rng_seed = tonumber(f[7]), ip = tonumber(f[8]), snapshot = unq(table.concat(f, ",", 9)), status = "active" }
		nextId = nextId + 1
	elseif q:find("^UPDATE `idle_hunts`") then
		local status, id = q:match("`status` = '(%w+)'.-WHERE `id` = (%d+)")
		for _, r in ipairs(rows) do
			if r.id == tonumber(id) then
				r.status = status
				r.result = q
			end
		end
	end
	return true
end
local results, nextRes = {}, 1
function db.storeQuery(q)
	local found
	local pid = q:match("`player_id` = (%d+)")
	local acc = q:match("`account_id` = (%d+)")
	local ip = q:match("`ip` = (%d+)")
	if q:find("FROM `accounts`") then
		local a = accounts[tonumber(q:match("`id` = (%d+)"))]
		found = a and { creation = a.creation }
	elseif q:find("COUNT%(%*%)") then
		local c = 0
		for _, r in ipairs(rows) do
			if r.account_id == tonumber(acc) and r.status == "active" then
				c = c + 1
			end
		end
		found = { c = c }
	elseif q:find("COUNT") then
		local seen, c = {}, 0
		for _, r in ipairs(rows) do
			local except = tonumber(q:match("`account_id` <> (%d+)"))
			if r.ip == tonumber(ip) and r.status == "active" and not seen[r.account_id] and r.account_id ~= except then
				seen[r.account_id] = true
				c = c + 1
			end
		end
		found = { c = c }
	else
		for _, r in ipairs(rows) do
			if r.status == "active" and ((pid and r.player_id == tonumber(pid)) or (acc and r.account_id == tonumber(acc))) then
				found = r
				break
			end
		end
	end
	if not found then
		return false
	end
	results[nextRes] = found
	nextRes = nextRes + 1
	return nextRes - 1
end
Result = {}
function Result.getNumber(id, k)
	return tonumber(results[id][k]) or 0
end
function Result.getString(id, k)
	return tostring(results[id][k] or "")
end
function Result.free(id)
	results[id] = nil
end

local function kvStore()
	local data = {}
	local function scoped(prefix)
		local s = {}
		function s:scoped(name)
			return scoped(prefix .. name .. ".")
		end
		function s:get(k)
			return data[prefix .. k]
		end
		function s:set(k, v)
			data[prefix .. k] = v
		end
		function s:remove(k)
			data[prefix .. k] = nil
		end
		return s
	end
	return scoped("")
end
kv = kvStore() -- kv global do Canary (VIP de boas-vindas por conta)

local players = {}
local function newPlayer(o)
	local p = { guid = o.guid, acc = o.acc, level = o.level, stamina = o.stamina or 2520, bank = o.bank or 0, xp = 0, pz = true, vip = o.vip or false, msgs = {}, inbox = {}, removed = false, premium = 0, kvs = o.kvs or kvStore(), ip = o.ip or 77 }
	function p:getGuid()
		return self.guid
	end
	function p:getId()
		return self.guid
	end
	function p:getAccountId()
		return self.acc
	end
	function p:getLevel()
		return self.level
	end
	function p:getStamina()
		return self.stamina
	end
	function p:setStamina(v)
		self.stamina = v
	end
	function p:isVip()
		return self.vip or self.premium > 0
	end
	function p:getIp()
		return self.ip
	end
	function p:isPzLocked()
		return false
	end
	function p:getTile()
		local pl = self
		return {
			hasFlag = function()
				return pl.pz
			end,
		}
	end
	function p:getSlotItem(slot)
		local ids = { [6] = 7, [5] = 8, [4] = 9 }
		local id = ids[slot]
		return id and {
			getId = function()
				return id
			end,
		}
	end
	function p:removeMoneyBank(n)
		if self.bank >= n then
			self.bank = self.bank - n
			return true
		end
		return false
	end
	function p:getBankBalance()
		return self.bank
	end
	function p:getMoney()
		return 0
	end
	function p:getParty()
		return nil
	end
	function p:setBankBalance(v)
		self.bank = v
	end
	function p:addExperience(x)
		self.xp = self.xp + x
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:sendCancelMessage(m)
		self.msgs[#self.msgs + 1] = "CANCEL: " .. m
	end
	function p:showTextDialog(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:remove()
		self.removed = true
	end
	function p:getName()
		return "Teste" .. self.guid
	end
	function p:kv()
		return self.kvs
	end
	function p:setFeature(f, v)
		self.kvs:scoped("features"):set(f, v)
	end
	function p:addPremiumDays(d)
		self.premium = self.premium + d
	end
	function p:getInbox()
		local pl = self
		return {
			addItem = function(_, id, n)
				pl.inbox[id] = (pl.inbox[id] or 0) + n
				return true
			end,
		}
	end
	players[p.guid] = p
	return p
end
function Player(id)
	local p = players[id]
	if p and not p.removed then
		return p
	end
end

-- ---------- carregar scripts como o Canary ----------
for _, f in ipairs({ "gerivia_config", "gerivia_idle_calc", "gerivia_idle_areas", "gerivia_json", "gerivia_player", "gerivia_stamina" }) do
	dofile(root .. "/lib/" .. f .. ".lua")
end
dofile(root .. "/gerivia/idle_hunt.lua")
dofile(root .. "/gerivia/newbie_vip.lua")

local fails, checks = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end
local function login(p)
	p.removed = false
	for _, h in ipairs(handlers.login) do
		h.onLogin(p)
	end
	runEvents()
end
local idle = handlers.talk["!idle"]

-- conta nova: VIP de 24h uma vez só
local p = newPlayer({ guid = 1, acc = 1, level = 22, bank = 10000 })
login(p)
check(p.premium == 1, "conta nova ganha 1 dia de VIP")
check(p.kvs:scoped("features"):get("autoloot") == 1, "loot automático ligado por padrão")
login(p)
check(p.premium == 1, "VIP de boas-vindas só uma vez por conta")
check(Gerivia.isNewbie(p), "conta de 2 dias é iniciante")
local veteran = newPlayer({ guid = 2, acc = 2, level = 22, bank = 10000, ip = 88 })
check(not Gerivia.isNewbie(veteran), "conta de 30 dias não é iniciante")
local alt = newPlayer({ guid = 3, acc = 1, level = 8, bank = 0 })
login(alt)
check(alt.premium == 0 or alt.premium == nil, "segundo personagem da mesma conta não ganha VIP de novo")

-- XP de iniciante na hunt ativa: o login grava prazo e bônus no kv, lidos pelo
-- Player:onGainExperience (data/events/scripts/player.lua)
check((p.kvs:scoped("gerivia"):get("newbie-until") or 0) > now, "kv newbie-until gravado para iniciante")
check(p.kvs:scoped("gerivia"):get("newbie-xp-bonus") == 50, "kv newbie-xp-bonus = 50")
login(veteran)
check(veteran.kvs:scoped("gerivia"):get("newbie-until") == nil, "veterano sem kv de iniciante")
check(veteran.premium == 0 or veteran.premium == nil, "conta antiga não ganha VIP de boas-vindas")

-- !idle sem parâmetro lista áreas
idle.onSay(p, "!idle", "")
check(p.msgs[#p.msgs]:find("Labirinto dos Minotauros"), "lista de áreas")

-- validações
p.pz = false
idle.onSay(p, "!idle", "bosque, 8")
check(p.msgs[#p.msgs]:find("zona protegida"), "exige zona protegida")
p.pz = true
idle.onSay(p, "!idle", "ruinas, 8")
check(p.msgs[#p.msgs]:find("nível"), "exige nível da área")
idle.onSay(p, "!idle", "bosque, 25")
check(p.msgs[#p.msgs]:find("entre 1 e 24"), "VIP limitado a 24 h por sessao")

-- início
idle.onSay(p, "!idle", "bosque, 8")
check(p.bank == 10000 - 1200, "cobra supplies (150 gp/h x 8 h)")
check(#rows == 1 and rows[1].status == "active", "grava a hunt ativa")
runEvents()
check(p.removed, "desloga o personagem")
idle.onSay(p, "!idle", "bosque, 8")

-- mesma conta, outro personagem: bloqueado
local alt = newPlayer({ guid = 3, acc = 1, level = 30, bank = 10000, kvs = p.kvs })
alt.premium, alt.vip = 0, false
idle.onSay(alt, "!idle", "bosque, 2")
check(alt.msgs[#alt.msgs]:find("já tem um personagem"), "conta grátis: uma hunt por conta")
alt.vip = true
check(Gerivia.Idle.check(alt, "bosque", 2) ~= nil, "conta VIP: outro personagem da conta pode ir junto")
alt.vip = false

-- limite por IP: 2 contas
local c3 = newPlayer({ guid = 4, acc = 3, level = 20, bank = 10000 })
accounts[3] = { creation = now - 40 * 86400 }
idle.onSay(c3, "!idle", "trigal, 2")
check(#rows == 2, "segunda conta no mesmo IP pode")
local c4 = newPlayer({ guid = 5, acc = 4, level = 20, bank = 10000 })
accounts[4] = { creation = now - 40 * 86400 }
idle.onSay(c4, "!idle", "trigal, 2")
check(c4.msgs[#c4.msgs]:find("Limite"), "terceira conta no mesmo IP bloqueada")

-- volta depois de 5 h: resultado aplicado, stamina e reembolso
now = now + 5 * 3600
local bankBefore = p.bank
login(p)
check(rows[1].status == "done", "hunt finalizada no login")
check(p.xp > 0, "XP aplicada")
check(p.bank > bankBefore + 900, "ouro e reembolso de 3 h de supplies no banco")
check(p.stamina == 2520 - 300, "stamina descontada pelas 5 h")
local inboxCount = 0
for _ in pairs(p.inbox) do
	inboxCount = inboxCount + 1
end
check(inboxCount > 0, "itens existentes vão para o inbox")
check(p.inbox[102] == nil, "item que não pode ser carregado vira ouro, não vai para o inbox")
check(rows[1].result:find('"goldFromMissingItems"'), "itens inexistentes viram ouro e ficam no relatório")

-- volta em menos de 10 min: cancela com reembolso total
local bk = c3.bank
now = now + 5 * 60 - 5 * 3600 -- relativo ao início da hunt de c3 seria negativo; recria cenário
rows[2].started_at = now - 5 * 60
login(c3)
check(rows[2].status == "cancelled" and c3.bank == bk + 50, "hunt curta cancelada com reembolso")

-- menu da hunt idle
local lastWindow = {}
ModalWindow = function(o)
	local w = { title = o.title, message = o.message, choices = {}, buttons = {} }
	function w:addChoice(text)
		self.choices[#self.choices + 1] = { id = #self.choices + 1, text = text }
	end
	function w:addButton(name, cb)
		self.buttons[#self.buttons + 1] = { name = name, callback = cb }
	end
	function w:setDefaultEnterButton() end
	function w:setDefaultEscapeButton() end
	function w:sendToPlayer(pl)
		lastWindow[pl:getGuid()] = self
	end
	return w
end
local function press(pl, buttonName, choiceText)
	local w = lastWindow[pl:getGuid()]
	local choice
	for _, c in ipairs(w.choices) do
		if choiceText and c.text:find(choiceText, 1, true) then
			choice = c
			break
		end
	end
	for _, b in ipairs(w.buttons) do
		if b.name == buttonName then
			return b.callback(pl, b, choice)
		end
	end
	error("botão não encontrado: " .. buttonName)
end
dofile(root .. "/gerivia/menus.lua")
accounts[5] = { creation = now - 40 * 86400 }
local mp = newPlayer({ guid = 6, acc = 5, level = 30, bank = 10000, ip = 99 })
idle.onSay(mp, "!idle", "")
check(lastWindow[6] and lastWindow[6].title == "Hunts idle", "!idle abre o menu de hunts")
local locked = false
for _, c in ipairs(lastWindow[6].choices) do
	if c.text:find("Aranhas Gigantes (nível 65+)", 1, true) then
		locked = true
	end
end
check(locked, "hunt acima do nível aparece bloqueada")
press(mp, "Ver", "Labirinto dos Minotauros")
check(lastWindow[6].title == "Labirinto dos Minotauros" and lastWindow[6].message:find("Minotaur, Minotaur Archer"), "detalhes da hunt")
local before = #rows
press(mp, "Iniciar", "2 horas")
check(#rows == before + 1 and rows[#rows].max_seconds == 7200, "menu inicia a hunt com as horas escolhidas")

-- VIP session boundary: exactly 24h accepted, 25h already rejected above.
local dayPlayer=newPlayer({guid=80,acc=80,level=30,bank=1000000,ip=80})
function dayPlayer:isVip() return true end
local previousRows=#rows
idle.onSay(dayPlayer,"!idle","bosque, 24")
check(#rows==previousRows+1 and rows[#rows].max_seconds==86400,"VIP inicia sessao offline de exatamente 24h")

-- VIP: o loot marcado para vender vira ouro na volta; o resto vai para o DP (13/12)
do
	local oldBot, oldBC = Gerivia.Bot, Gerivia.BotConfig
	local sellSet = {}
	Gerivia.BotConfig = { vip = { autoSell = true } }
	Gerivia.Bot = {
		getSettings = function() return {} end,
		sellWants = function() return function(name) return sellSet[name] == true end end,
		sellPriceByName = function(name) return 7 end,
	}
	local area = Gerivia.getIdleArea("bosque")
	for _, l in ipairs(area.loot) do sellSet[l.name:lower()] = true end
	local seller = newPlayer({ guid = 40, acc = 40, level = 22, bank = 10000, ip = 140 })
	accounts[40] = { creation = now - 40 * 86400 }
	seller.vip, seller.pz = true, true
	local ch = Gerivia.Idle.sellChoice(seller, area)
	check(next(ch) ~= nil, "VIP: a escolha de venda lista os itens marcados")
	idle.onSay(seller, "!idle", "bosque, 8")
	local row = rows[#rows]
	check(row.snapshot:find("sell"), "VIP: o que vende fica gravado na saída")
	sellSet = {} -- mudar depois de sair não muda esta hunt
	runEvents()
	now = now + 5 * 3600
	local before = seller.bank
	login(seller)
	local n = 0
	for _ in pairs(seller.inbox) do n = n + 1 end
	local res = row.result or ""
	check(row.status == "done" and n == 0, "VIP: tudo marcado para vender, nada vai para o inbox")
	check(res:find('"soldGold":%d') and not res:find('"soldGold":0[,}]'), "VIP: o relatório tem o ouro da venda")
	check(seller.bank > before, "VIP: o ouro da venda vai para o banco")
	-- quem não é VIP: nada vende
	local free = newPlayer({ guid = 41, acc = 41, level = 22, bank = 10000, ip = 141 })
	free.vip, free.premium = false, 0
	check(next(Gerivia.Idle.sellChoice(free, area)) == nil, "grátis: hunt idle não vende nada")
	Gerivia.Bot, Gerivia.BotConfig = oldBot, oldBC
end

-- Hunt idle pelo site/app (idle_remote.lua): pedidos com o personagem fora do jogo
do
	local globals = {}
	function GlobalEvent(name)
		local e = { name = name }
		function e:interval() end
		function e:register()
			globals[self.name] = self
		end
		return e
	end
	configKeys.STAMINA_SYSTEM = "staminaSystem"
	Game = Game or {}
	function Game.getOfflinePlayer(guid)
		return players[guid]
	end
	local reqs, reqId, saved, lastlogout, rotation = {}, 1, {}, {}, {}
	local baseQuery, baseStore = db.query, db.storeQuery
	function db.query(q)
		if q:find("`gerivia_idle_requests`") and q:find("^UPDATE") then
			local st, msg, id = q:match("`status` = '(%w+)', `message` = '(.-)', `done_at` = %d+ WHERE `id` = (%d+)")
			local r = reqs[tonumber(id)]
			if r and r.status == "pending" then
				r.status, r.message = st, msg
			end
			return true
		elseif q:find("^UPDATE `players` SET `lastlogout`") then
			local t, id = q:match("= (%d+) WHERE `id` = (%d+)")
			lastlogout[tonumber(id)] = tonumber(t)
			return true
		elseif q:find("gerivia_idle_estimates") or q:find("gerivia_idle_areas") then
			return true
		end
		return baseQuery(q)
	end
	function db.storeQuery(q)
		if q:find("FROM `gerivia_idle_requests`") then
			local list = {}
			for _, r in pairs(reqs) do
				if r.status == "pending" then
					list[#list + 1] = r
				end
			end
			table.sort(list, function(x, y)
				return x.id < y.id
			end)
			if #list == 0 then
				return false
			end
			local cur = { i = 1, list = list }
			results[nextRes] = setmetatable({}, { __index = function(_, k)
				return cur.list[cur.i][k]
			end })
			results[nextRes].__cur = cur
			nextRes = nextRes + 1
			return nextRes - 1
		elseif q:find("SELECT `lastip` FROM `players`") then
			results[nextRes] = { lastip = 77 }
			nextRes = nextRes + 1
			return nextRes - 1
		elseif q:find("FROM `gerivia_bot_rotation`") then
			local st = rotation[tonumber(q:match("`account_id` = (%d+)"))]
			if not st then
				return false
			end
			results[nextRes] = { status = st }
			nextRes = nextRes + 1
			return nextRes - 1
		end
		return baseStore(q)
	end
	local baseNext = Result.next
	function Result.next(id)
		local r = results[id]
		local cur = r and rawget(r, "__cur")
		if cur then
			cur.i = cur.i + 1
			return cur.i <= #cur.list
		end
		return baseNext and baseNext(id) or false
	end
	dofile(root .. "/gerivia/idle_remote.lua")
	local tick = globals.GeriviaIdleRemote
	local function ask(acc, pid, action, area, hours)
		reqs[reqId] = { id = reqId, account_id = acc, player_id = pid, action = action, area_id = area or "", hours = hours or 0, created_at = now, status = "pending" }
		reqId = reqId + 1
		tick.onThink(5000)
		return reqs[reqId - 1]
	end
	local function offline(o)
		accounts[o.acc] = accounts[o.acc] or { creation = now - 40 * 86400 }
		local pl = newPlayer(o)
		pl.removed = true
		pl.lastLogout = now - 3 * 3600
		function pl:getLastLogout()
			return self.lastLogout
		end
		function pl:saveNow()
			saved[self.guid] = (saved[self.guid] or 0) + 1
			return true
		end
		return pl
	end

	-- conta grátis: um personagem vai, o segundo não
	local r1 = offline({ guid = 90, acc = 90, level = 30, bank = 10000, stamina = 2000 })
	local r2 = offline({ guid = 91, acc = 90, level = 30, bank = 10000, stamina = 2000 })
	local q = ask(90, 90, "start", "bosque", 2)
	check(q.status == "done", "site: inicia hunt com o personagem fora do jogo (" .. tostring(q.message) .. ")")
	-- 05/12: economia (#50) cortou suppliesPerHour pela metade: bosque 150/h x 2 h
	check(r1.bank == 10000 - 300, "site: cobra os supplies do banco")
	check(r1.stamina == 2056, "site: conta a stamina recuperada fora do jogo antes de partir")
	check(lastlogout[90] == now and saved[90] == 1, "site: salva o personagem e marca o início")
	check(rows[#rows].player_id == 90 and rows[#rows].status == "active" and rows[#rows].ip == 77, "site: hunt ativa com o último IP")
	q = ask(90, 91, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("já tem um personagem"), "site: conta grátis só com 1 em idle")
	q = ask(90, 90, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("já está em hunt"), "site: personagem já em hunt recusa")
	q = ask(91, 90, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("não encontrado"), "site: personagem de outra conta recusa")

	-- conta VIP: todos os personagens juntos
	local v1 = offline({ guid = 92, acc = 92, level = 30, bank = 10000, stamina = 2520, vip = true })
	local v2 = offline({ guid = 93, acc = 92, level = 30, bank = 10000, stamina = 2520, vip = true })
	local v3 = offline({ guid = 94, acc = 92, level = 30, bank = 10000, stamina = 2520, vip = true })
	check(ask(92, 92, "start", "bosque", 3).status == "done" and ask(92, 93, "start", "bosque", 3).status == "done", "site: VIP põe 2 personagens juntos")
	-- o IP 77 já tem 2 contas: a terceira conta no mesmo IP é barrada, mas a mesma conta VIP não conta de novo
	check(ask(92, 94, "start", "bosque", 3).status == "done", "site: VIP põe o 3º personagem (mesma conta no IP)")
	local o1 = offline({ guid = 95, acc = 95, level = 30, bank = 10000, stamina = 2520 })
	q = ask(95, 95, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("Limite"), "site: limite de contas por IP vale")

	-- personagem no jogo e revezamento ligado
	local on = offline({ guid = 96, acc = 96, level = 30, bank = 10000, stamina = 2520 })
	on.removed = false
	q = ask(96, 96, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("no jogo"), "site: personagem online não é mexido")
	on.removed = true
	rotation[96] = "running"
	q = ask(96, 96, "start", "bosque", 2)
	check(q.status == "failed" and q.message:find("revezamento"), "site: revezamento ligado bloqueia")

	-- resgatar: entrega na hora, sem logar
	now = now + 3600
	local xp0, bank0 = r1.xp, r1.bank
	q = ask(90, 90, "stop", nil, nil)
	check(q.status == "done" and q.message:find("Hunt idle em"), "site: resgata a hunt (" .. tostring(q.message) .. ")")
	check(r1.xp > xp0 and r1.bank > bank0, "site: XP e ouro entregues fora do jogo")
	check(r1.stamina == 2056 - 60, "site: stamina gravada direto (1 h de hunt)")
	check(lastlogout[90] == now and saved[90] == 2, "site: salva e zera a recuperação de stamina")
	check(ask(90, 90, "stop").status == "failed", "site: resgatar sem hunt recusa")
	-- pedido velho expira
	reqs[reqId] = { id = reqId, account_id = 90, player_id = 91, action = "start", area_id = "bosque", hours = 1, created_at = now - 3600, status = "pending" }
	reqId = reqId + 1
	tick.onThink(5000)
	check(reqs[reqId - 1].status == "failed", "site: pedido velho expira")
end

print(string.format("%d/%d verificações de integração passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
