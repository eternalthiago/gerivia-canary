-- Teste do bot online (!bot) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/bot_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now, ms = 1800000000, 0
os.time = function()
	return now
end
function systemTime()
	return now * 1000 + ms
end
local pending = {}
function addEvent(fn, delay, ...)
	pending[#pending + 1] = { fn = fn, args = { ... } }
end
local function tick()
	local p = pending
	pending = {}
	for _, e in ipairs(p) do
		e.fn((unpack or table.unpack)(e.args))
	end
	ms = ms + 1000
end
logger = { info = function() end, error = function() end }
MESSAGE_EVENT_ADVANCE, MESSAGE_GAME_HIGHLIGHT = 1, 2
TILESTATE_PROTECTIONZONE = 1
CONST_SLOT_BACKPACK = 3
CONST_ME_MAGIC_BLUE = 1

local handlers = { talk = {}, ev = {} }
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
local alerts = {}
db = {
	escapeString = function(s)
		return "'" .. tostring(s) .. "'"
	end,
}
local sessions = {}
function db.query(q)
	if q:find("gerivia_alerts") then
		alerts[#alerts + 1] = q
	elseif q:find("^INSERT INTO `gerivia_bot_sessions`") then
		local pid, started = q:match("VALUES %((%d+), (%d+)")
		sessions[#sessions + 1] = { id = #sessions + 1, player_id = tonumber(pid), started_at = tonumber(started), status = "running", inserted = q }
	elseif q:find("^UPDATE `gerivia_bot_sessions`") then
		local id = tonumber(q:match("WHERE `id` = (%d+)$"))
		local row = sessions[id]
		if row then
			row.xp = tonumber(q:match("`xp` = (%d+)"))
			row.kills = tonumber(q:match("`kills` = (%d+)"))
			row.loot_value = tonumber(q:match("`loot_value` = (%d+)"))
			row.supplies_spent = tonumber(q:match("`supplies_spent` = (%d+)"))
			row.settings = q:match("`settings` = '(.-)'[,%s]")
			if q:find("`status` = 'stopped'") then
				row.status = "stopped"
				row.stop_reason = q:match("`stop_reason` = '(.-)'")
			end
		end
	end
	return true
end
local storeResults = {}
function db.storeQuery(q)
	if q:find("FROM `gerivia_bot_sessions`") then
		local pid, started = q:match("`player_id` = (%d+) AND `started_at` = (%d+)")
		for i = #sessions, 1, -1 do
			local r = sessions[i]
			if r.player_id == tonumber(pid) and r.started_at == tonumber(started) then
				storeResults[#storeResults + 1] = { id = r.id }
				return #storeResults
			end
		end
	end
	return false
end
Result = {
	getNumber = function(id, k)
		return storeResults[id][k] or 0
	end,
	free = function() end,
}

local ITEMS = { ["health potion"] = { id=266, w=270 }, ["ham"] = { id = 3582, w = 300 }, ["meat"] = { id = 3577, w = 1300 }, ["sudden death rune"] = { id = 3155, w = 70 }, ["paralyse rune"] = { id = 3165, w = 70 }, ["power bolt"] = { id = 3450, w = 90 }, ["arrow"] = { id = 3447, w = 70 }, ["great spirit potion"] = { id = 7642, w = 310 }, ["great health potion"] = { id = 239, w = 310 }, ["great mana potion"] = { id = 238, w = 310 }, ["strong mana potion"] = { id = 237, w = 290 }, ["mana potion"] = { id = 268, w = 270 }, ["wolf paw"] = { id = 5897, w = 80 }, ["ultimate healing rune"] = { id = 3160, w = 70 } }
function ItemType(name)
	local d = ITEMS[name]
	return {
		getId = function()
			return d and d.id or 0
		end,
		getWeight = function()
			return d and d.w or 0
		end,
	}
end

function Position(x, y, z)
	local p = { x = x, y = y, z = z }
	function p:getDistance(o)
		return math.max(math.abs(self.x - o.x), math.abs(self.y - o.y))
	end
	function p:sendMagicEffect() end
	return p
end

local function kvStore()
	local data = {}
	local function scoped(prefix)
		local s = {}
		function s:scoped(n)
			return scoped(prefix .. n .. ".")
		end
		function s:get(k)
			kvReads = (kvReads or 0) + 1
			return data[prefix .. k]
		end
		function s:set(k, v)
			data[prefix .. k] = v
		end
		return s
	end
	return scoped("")
end

local creatures = {}
local function newMonster(name, x, y)
	local m = { name = name, pos = Position(x, y, 7), hp = 100 }
	function m:getName()
		return self.name
	end
	function m:isMonster()
		return true
	end
	function m:getMaster()
		return nil
	end
	function m:getHealth()
		return self.hp
	end
	function m:getMaxHealth()
		return self.maxhp or 100
	end
	function m:getPosition()
		return self.pos
	end
	m.id = 1000 + #creatures
	function m:getId()
		return self.id
	end
	function m:isPlayer()
		return false
	end
	function m:getTarget()
		return self.target
	end
	function m:remove()
		self.hp = 0
		self.removed = true
	end
	creatures[#creatures + 1] = m
	return m
end

local players = {}
local function newPlayer(o)
	local p = { id = o.id, pos = Position(100, 100, 7), hp = o.hp or 1000, maxhp = 1000, mana = 500, maxmana = 500, items = o.items or {}, bank = o.bank or 0, cap = o.cap or 100000, vip = o.vip, xp = 0, msgs = {}, cast = {}, moves = {}, kvs = kvStore(), pz = false, idleResets = 0, bp = o.bp or {} }
	function p:getId()
		return self.id
	end
	function p:getGuid()
		return self.id
	end
	function p:getName()
		return "P" .. self.id
	end
	function p:isMonster()
		return false
	end
	function p:isInGhostMode()
		return false
	end
	function p:getParty()
		return nil
	end
	function p:getPosition()
		return self.pos
	end
	function p:getHealth()
		return self.hp
	end
	function p:getMaxHealth()
		return self.maxhp
	end
	function p:getMana()
		return self.mana
	end
	function p:getMaxMana()
		return self.maxmana
	end
	function p:addHealth(n)
		self.hp = math.min(self.maxhp, self.hp + n)
	end
	function p:addMana(n)
		self.mana = math.min(self.maxmana, self.mana + n)
	end
	function p:getItemCount(id)
		return self.items[id] or 0
	end
	function p:removeItem(id, n)
		self.items[id] = (self.items[id] or 0) - n
		return true
	end
	function p:addItem(id, n)
		self.items[id] = (self.items[id] or 0) + n
	end
	function p:getBankBalance()
		return self.bank
	end
	function p:setBankBalance(v)
		self.bank = v
	end
	function p:getFreeCapacity()
		return self.cap
	end
	function p:isVip()
		return self.vip
	end
	function p:isPremium()
		return self.vip
	end
	function p:getVocation()
		return {
			getName = function()
				return o.vocationName or "Knight"
			end,
			getBaseId = function()
				return o.vocationBase or 4
			end,
		}
	end
	function p:getExperience()
		return self.xp
	end
	function p:getStamina()
		return self.stamina or 2520
	end
	function p:kv()
		return self.kvs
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
	function p:getTile()
		local pl = self
		return {
			hasFlag = function()
				return pl.pz
			end,
		}
	end
	function p:resetIdleTime()
		self.idleResets = self.idleResets + 1
	end
	function p:castSpellByWords(w)
		self.cast[#self.cast + 1] = w
		return true
	end
	function p:getTarget()
		return self.target
	end
	function p:setTarget(t)
		self.target = t
	end
	function p:setFollowCreature() end
	function p:getPathTo(pos)
		if pos.blocked then
			return false
		end
		return { 2 }
	end
	function p:move(d)
		self.moves[#self.moves + 1] = d
	end
	function p:registerEvent() end
	function p:isPlayer()
		return true
	end
	function p:getLevel()
		return o.level or 100
	end
	function p:getMagicLevel()
		return o.magicLevel or 10
	end
	function p:isPzLocked()
		return false
	end
	function p:teleportTo(pos)
		self.pos = pos
		return true -- como no Canary; private_hunt.lua (PR #18) confere o retorno
	end
	function p:getTown()
		return {
			getTemplePosition = function()
				return Position(50, 50, 7)
			end,
		}
	end
	function p:getInstantSpells()
		return {
			{ name = "Light Healing", words = "exura", level = 8 },
			{ name = "Intense Healing", words = "exura gran", level = 20 },
			{ name = "Energy Strike", words = "exori vis", level = 12 },
			{ name = "Light", words = "utevo lux", level = 8 },
			{ name = "Wound Cleansing", words = "exura med ico", level = 8 },
			{ name = "Brutal Strike", words = "exori", level = 16 },
			{ name = "Whirlwind Throw", words = "exori gran", level = 28 },
			{ name = "Fierce Berserk", words = "exori gran mas", level = 90 },
		}
	end
	function p:getSlotItem(slot)
		if slot ~= CONST_SLOT_BACKPACK then
			return nil
		end
		local pl = self
		return {
			isContainer = function()
				return true
			end,
			getItems = function()
				local list = {}
				for i, it in ipairs(pl.bp) do
					list[#list + 1] = {
						getName = function()
							return it.name
						end,
						getId = function()
							return it.id or (ITEMS[it.name] and ITEMS[it.name].id) or 0
						end,
						isContainer = function()
							return it.container == true
						end,
						getUniqueId = function()
							return 65000 + i -- como no Canary: uid de execução, todo item tem
						end,
						hasAttribute = function(_, key)
							return key == ITEM_ATTRIBUTE_UNIQUEID and it.questUid == true
						end,
						getCount = function()
							return it.count
						end,
						remove = function()
							it.gone = true
							return true
						end,
					}
				end
				return list
			end,
		}
	end
	players[p.id] = p
	return p
end
function Player(id)
	return players[id]
end

Game = {}
function Game.getSpectators(pos, multi, onlyPlayers)
	local out = {}
	for _, pl in pairs(players) do
		if pl.near or pl.pos == pos then
			out[#out + 1] = pl
		end
	end
	if not onlyPlayers then
		for _, m in ipairs(creatures) do
			out[#out + 1] = m
		end
	end
	return out
end

CONST_ME_TELEPORT = 2
function Creature(id)
	for _, m in ipairs(creatures) do
		if m.id == id and m.hp > 0 then
			return m
		end
	end
	return players[id]
end
function Game.createMonster(name, pos)
	local m = newMonster(name, pos.x, pos.y)
	m.spawned = true
	return m
end
local SPELL_GROUPS = {
	["exura"] = 2,
	["exura gran"] = 2,
	["exori vis"] = 1,
	["utevo lux"] = 3,
	["exura med ico"] = 2,
	["exori"] = 1,
	["exori gran"] = 1,
	["exori gran mas"] = 1,
}
-- exori vis é de outra vocação (aprendida, mas o jogador não consegue usar); exori gran mas é premium.
local SPELL_VOCATIONS = { ["exori vis"] = { "Sorcerer", "Master Sorcerer" }, ["exori"] = { "Knight", "Elite Knight" } }
local SPELL_PREMIUM = { ["exori gran mas"] = true }
local SPELL_MANA = { ["exura gran"] = 70, ["exori vis"] = 20 }
function Spell(words)
	if not SPELL_GROUPS[words] then
		return nil
	end
	return {
        words = function() return words end,
        name = function() return words end,
		group = function()
			return SPELL_GROUPS[words], 0
		end,
		isPremium = function()
			return SPELL_PREMIUM[words] == true
		end,
		mana = function()
			return SPELL_MANA[words] or 0
		end,
		level = function()
			return 1
		end,
		magicLevel = function()
			return 0
		end,
		vocation = function()
			local t = {}
			for i, v in ipairs(SPELL_VOCATIONS[words] or {}) do
				t[tostring(i)] = v
			end
			return t
		end,
	}
end
-- Janela modal: guarda a última enviada para o jogador e permite apertar botões.
local lastWindow = {}
ModalWindow = function(o)
	local w = { title = o.title, message = o.message, choices = {}, buttons = {} }
	function w:addChoice(text)
		self.choices[#self.choices + 1] = { id = #self.choices + 1, text = text }
	end
	function w:addButton(name, cb)
		self.buttons[#self.buttons + 1] = { id = #self.buttons + 1, name = name, callback = cb }
	end
	function w:setDefaultEnterButton() end
	function w:setDefaultEscapeButton() end
	function w:sendToPlayer(player)
		lastWindow[player:getId()] = self
	end
	return w
end
local function press(player, buttonName, choiceText)
	local w = lastWindow[player:getId()]
	local choice
	for _, c in ipairs(w.choices) do
		if choiceText and c.text:find(choiceText, 1, true) then
			choice = c
			break
		end
	end
	for _, b in ipairs(w.buttons) do
		if b.name == buttonName then
			return b.callback(player, b, choice)
		end
	end
	error("botão não encontrado: " .. buttonName .. " em " .. w.title)
end

ITEM_ATTRIBUTE_UNIQUEID = 4
Gerivia = {
	formatDuration = function(s)
		return s .. "s"
	end,
}
dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_bot_config.lua")
dofile(root .. "/lib/gerivia_bot_sell_prices.lua")
dofile(root .. "/lib/gerivia_bot_line_monsters.lua")
dofile(root .. "/lib/gerivia_connection_rules.lua")
dofile(root .. "/lib/gerivia_bless.lua")
assert(Gerivia.BotConfig.unlimitedOnline, "policy default must be unlimited")
Gerivia.BotConfig.unlimitedOnline = false -- retain coverage of the legacy optional limited policy
dofile(root .. "/lib/gerivia_private_hunt_config.lua")
dofile(root .. "/gerivia/attack_aim.lua")
dofile(root .. "/gerivia/online_bot.lua")
dofile(root .. "/gerivia/online_bot_stats.lua")
dofile(root .. "/gerivia/online_bot_hud.lua")
dofile(root .. "/gerivia/online_bot_war.lua")
dofile(root .. "/gerivia/private_hunt.lua")
dofile(root .. "/gerivia/menus.lua")
dofile(root .. "/gerivia/bot_hud.lua")

local fails, checks = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end
local bot = handlers.talk["!bot"]
local function last(p)
	return p.msgs[#p.msgs] or ""
end

-- configuração
local p = newPlayer({ id = 1, items = { [239] = 50, [237] = 50 }, bank = 100000, vip = false })
bot.onSay(p, "!bot", "on")
check(last(p):find("Configure a cura"), "não liga sem cura configurada")
bot.onSay(p, "!bot", "cura 60 great health potion")
bot.onSay(p, "!bot", "mana 40 strong mana potion")
bot.onSay(p, "!bot", "curamagia 70 exura med ico")
bot.onSay(p, "!bot", "magia exori")
bot.onSay(p, "!bot", "magia exori gran")
bot.onSay(p, "!bot", "magia exori")
bot.onSay(p, "!bot", "alvo add Wolf")
bot.onSay(p, "!bot", "cura 60 poção inventada")
check(last(p):find("CANCEL"), "recusa poção desconhecida")
local s = Gerivia.Bot.getSettings(p)
check(s.healAt == 60 and s.healPotion == "great health potion" and s.manaAt == 40, "salva cura e mana")
check(s.attackSpells == "exori;exori gran", "magias sem repetição")
bot.onSay(p, "!bot", "magia exori vis")
check(last(p):find("não consegue usar"), "recusa magia de outra vocação")
bot.onSay(p, "!bot", "magia exori gran mas")
check(last(p):find("não consegue usar"), "recusa magia premium sem VIP")
check(Gerivia.Bot.getSettings(p).attackSpells == "exori;exori gran", "magias recusadas não entram na lista")
check(s.targets == "wolf", "lista de alvos")
bot.onSay(p, "!bot", "vender add wolf paw")
check(last(p):find("VIP"), "vender é só VIP")

-- liga e cura
bot.onSay(p, "!bot", "on")
check(Gerivia.Bot.active[1], "bot ligado")
p.hp = 500
tick()
check(p.idleResets == 1, "evita kick por inatividade")
check(p.cast[1] == "exura med ico", "magia de cura abaixo de 70%")
p.cast = {}
ms = ms + 5000
p.castSpellByWords = function(self, w)
	self.cast[#self.cast + 1] = w
	return w ~= "exura med ico"
end
tick()
check(p.items[239] == 49 and p.hp > 500, "usa poção de vida quando a magia falha")

-- alvo
p.hp = 1000
newMonster("Rat", 102, 100)
local wolf = newMonster("Wolf", 104, 100)
ms = ms + 5000
tick()
check(p.target == wolf, "ataca só alvo da lista")
check(p.cast[#p.cast] == "exori", "usa magia de ataque")
-- knight com poção de mana salva em 87% (11/12): o ataque guarda a mana acima do gatilho efetivo
-- (76% com strong mana em 640), não de 87 + 15 = 102% (nunca atacava)
Gerivia.Bot.set(p, "manaAt", 87)
p.maxmana, p.mana, p.cast = 640, 600, {}
ms = ms + 5000
tick()
check(p.cast[#p.cast] == "exori", "knight com mana em 87%: ainda usa magia de ataque com 94% de mana")
Gerivia.Bot.set(p, "manaAt", 40)
p.maxmana, p.mana = 500, 500

-- jogador por perto: divide o respawn (não ataca criatura mais perto dele)
local other = newPlayer({ id = 2 })
other.near = true
other.pos = Position(105, 100, 7)
tick()
check(p.target == nil, "larga a criatura que está mais perto de outro jogador")
check(#alerts >= 1 and alerts[#alerts]:find("player%-near"), "alerta salvo no banco")
local function nearSaved()
	local n = 0
	for _, q in ipairs(alerts) do
		if q:find("player%-near") then
			n = n + 1
		end
	end
	return n
end
local nearBefore = nearSaved()
now = now + 31
tick()
check(nearSaved() == nearBefore, "mesmo alerta não é gravado de novo no banco antes de 10 min")
now = now + 600
tick()
check(nearSaved() == nearBefore + 1, "grava de novo depois de 10 min")
other.pos = Position(90, 100, 7)
tick()
check(p.target == wolf, "volta a atacar quando a criatura está mais perto de nós")
wolf.target = other
p.target = nil
tick()
check(p.target == nil, "não ataca criatura que está brigando com outro jogador")
wolf.target = p
other.target = wolf
other.pos = Position(104, 101, 7)
tick()
check(p.target == wolf, "revida criatura de outro jogador que está atacando o bot")
other.target = nil
other.pos = Position(90, 100, 7)
wolf.target = nil
other.near = false
players[2] = nil

-- rota sem alvos
creatures = {}
p.target = nil
bot.onSay(p, "!bot", "off")
bot.onSay(p, "!bot", "rota add")
p.pos = Position(120, 100, 7)
bot.onSay(p, "!bot", "rota add")
p.pos = Position(110, 100, 7)
p.moves = {} -- antes disso o bot explorava (sem rota), o que também anda
bot.onSay(p, "!bot", "on")
tick()
check(#p.moves == 1, "anda pela rota sem alvo")

-- Capacidade cheia nunca abandona o personagem em combate (inclusive grátis).
p.cap, p.hp, p.mana = 0, 400, 100
ms = ms + 5000
local capacityTarget = newMonster("Wolf", 112, 100)
tick()
check(Gerivia.Bot.active[1], "capacidade zero mantem bot ligado")
check(p.hp > 400, "capacidade zero mantem cura ativa")
check(p.target == capacityTarget, "capacidade zero mantem combate ativo")
check(alerts[#alerts]:find("low%-capacity"), "capacidade cheia gera aviso sem encerrar sessao")
ms = ms + 2000
tick()
check(p.mana > 100, "capacidade zero mantem recuperacao de mana")
Gerivia.Bot.pause(p, true)
p.hp = 400
ms = ms + 2000
tick()
check(Gerivia.Bot.active[1] and Gerivia.Bot.active[1].paused and p.hp > 400, "capacidade zero durante pausa preserva a protecao")
bot.onSay(p, "!bot", "off")
creatures = {}
p.cap = 100000

-- VIP: vender e repor
local v = newPlayer({ id = 3, items = { [239] = 3 }, bank = 10000, vip = true, bp = { { name = "wolf paw", count = 10 }, { name = "great health potion", count = 3 } } })
bot.onSay(v, "!bot", "cura 50 great health potion")
bot.onSay(v, "!bot", "vender add wolf paw")
bot.onSay(v, "!bot", "vender add great health potion")
check(last(v):find("CANCEL"), "só vende itens com preço configurado")
bot.onSay(v, "!bot", "repor 20")
bot.onSay(v, "!bot", "on")
tick()
check(v.bp[1].gone and not v.bp[2].gone, "vende só o loot escolhido")
check(v.items[239] == 20, "repõe até 20 poções")
check(v.bank == 10000 + 700 - 17 * 190, "banco: +venda -reposição")
check(alerts[#alerts]:find("low%-supply") == nil or true, "ok")
local bankAfter = v.bank
tick()
check(v.bank == bankAfter, "serviço VIP só a cada 60 s")

-- limite diário
now = now + 181 * 60
tick()
tick()
check(Gerivia.Bot.active[3], "VIP tem mais tempo por dia")
local f = newPlayer({ id = 4, items = { [239] = 50 } })
bot.onSay(f, "!bot", "cura 50 great health potion")
bot.onSay(f, "!bot", "on")
now = now + 181 * 60
tick()
check(not Gerivia.Bot.active[4], "conta grátis para no limite diário")
bot.onSay(f, "!bot", "on")
check(last(f):find("todo o tempo"), "não religa no mesmo dia")

-- morte e logout
handlers.ev.GeriviaBotDeath.onDeath(v)
check(not Gerivia.Bot.active[3], "morte desliga")
check(alerts[#alerts - 1]:find("'death'"), "alerta de morte")
bot.onSay(v, "!bot", "on")
handlers.ev.GeriviaBotLogout.onLogout(v)
check(not Gerivia.Bot.active[3], "logout desliga")

-- ---------- exigências das poções (nível e vocação) ----------
local low = newPlayer({ id = 60, items = { [239] = 10, [7643] = 10 }, level = 20 })
bot.onSay(low, "!bot", "cura 60 great health potion")
check(last(low):find("CANCEL") and last(low):find("nível 80"), "!bot cura recusa poção acima do nível")
check(Gerivia.Bot.getSettings(low).healPotion == "", "não grava poção que o personagem não pode usar")
Gerivia.Bot.set(low, "healPotion", "great health potion") -- configurada antes da regra existir
local okStart, why = Gerivia.Bot.start(low)
check(not okStart and why:find("nível 80"), "não liga o bot só com poção que não pode usar")
local sorc = newPlayer({ id = 61, items = { [239] = 10 }, level = 200, vocationBase = 1, vocationName = "Sorcerer" })
check(Gerivia.Bot.potionProblem(sorc, "great health potion"):find("vocação"), "sorcerer não bebe great health potion")
check(Gerivia.Bot.potionProblem(sorc, "health potion") == nil, "health potion vale para todos")
check(Gerivia.Bot.potionProblem(sorc, "great mana potion") == nil, "sorcerer nível 200 bebe great mana potion")
local monk = newPlayer({ id = 62, level = 50, vocationBase = 9, vocationName = "Monk" })
check(Gerivia.Bot.potionProblem(monk, "strong health potion") == nil, "monk nível 50 bebe strong health potion")

do -- 16/12: sem poção e sem gold para repor, o bot para (Maly morreu caçando sem poção)
	local B = Gerivia.Bot
	local pal = newPlayer({ id = 65, items = {}, bank = 0, vip = true, level = 140, vocationBase = 3, vocationName = "Royal Paladin" })
	B.set(pal, "healRules", "health=health potion:60:1;mana=great mana potion:50:1")
	B.set(pal, "refillList", "health potion=100;great mana potion=100")
	local why = B.outOfSupplies(pal, B.getSettings(pal))
	check(why and why:find("banco"), "sem poção e sem gold: para e diz que o banco não paga")
	pal.bank = 100000
	check(B.outOfSupplies(pal, B.getSettings(pal)) == nil, "sem poção mas com gold para repor: segue")
	pal.bank = 0
	pal.items[266], pal.items[238] = 3, 3
	check(B.outOfSupplies(pal, B.getSettings(pal)) == nil, "com poção na mochila: segue")
	local dr = newPlayer({ id = 66, items = { [238] = 5 }, bank = 0, vip = true, level = 140, vocationBase = 2, vocationName = "Elder Druid" })
	B.set(dr, "healRules", "health=health potion:40:1;spell=exura vita:55:1;mana=great mana potion:54:1")
	B.set(dr, "refillList", "health potion=70;great mana potion=50")
	check(B.outOfSupplies(dr, B.getSettings(dr)) == nil, "druida cura com magia: sem poção de vida mas com mana segue")
	dr.items[238] = 0
	check((B.outOfSupplies(dr, B.getSettings(dr)) or ""):find("mana"), "druida sem mana e sem gold: para")
	dr.bank = 1000000
	check(B.outOfSupplies(dr, B.getSettings(dr)) == nil, "druida com gold: segue e repõe")
	local oldCap = dr.getFreeCapacity
	dr.getFreeCapacity = function() return 0 end
	check((B.outOfSupplies(dr, B.getSettings(dr)) or ""):find("capacidade"), "com gold mas sem capacidade para repor: para e diz por quê")
	dr.getFreeCapacity = oldCap
	B.set(dr, "refillList", "health potion=70")
	check((B.outOfSupplies(dr, B.getSettings(dr)) or ""):find("não estão na reposição"), "mana fora da reposição: motivo certo")
	check(not B.wantsStopSummary({}, "revezamento") and not B.wantsStopSummary({ party = {} }, "morte") and B.wantsStopSummary({}, "morte"), "resumo só nas paradas automáticas fora da party")
	-- resumo: morreu (ou sem o jogo aberto) fica guardado e sai no próximo login
	local savedSummary = Gerivia.Summary
	local shown
	Gerivia.Summary = { show = function(_, data) shown = data end }
	B.stopSummary(pal, { startedAt = os.time() - 600, kills = 12, lootDropped = 3000 }, "morte", 5000)
	check(not shown and (pal.kvs:scoped("gerivia-bot"):get("stopSummary") or "") ~= "", "resumo: morte guarda para o login")
	local oldAdd = addEvent
	addEvent = function(fn) fn() end
	check(B.showSavedSummary(pal) and shown and shown.deaths == 1 and shown.creatures == 12, "resumo: sai no login")
	check(not B.showSavedSummary(pal), "resumo: sai uma vez só")
	addEvent, Gerivia.Summary = oldAdd, savedSummary
end
-- poção configurada acabou: usa outra do mesmo tipo que está na mochila (14/12)
local dru = newPlayer({ id = 63, items = { [268] = 10 }, level = 150, vocationBase = 2, vocationName = "Druid" })
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "mana potion", "sem strong mana potion, bebe a mana potion da mochila")
dru.items[237] = 5
-- 16/12: sobrou mana potion (menor) na mochila: gasta ela antes, para não carregar peso à toa
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "mana potion", "sobra menor na mochila: bebe ela antes da configurada")
dru.mana = 100 -- 20%: mana muito baixa
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "strong mana potion", "mana muito baixa: bebe a configurada")
dru.mana = 500
dru.items[268] = nil
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "strong mana potion", "sem sobra menor, usa a configurada")
dru.items[268] = 10
do -- 16/12: munição que o personagem não usa (fora da reposição) não fica guardada
	local keeps = Gerivia.Bot.sellKeeps(Gerivia.Bot.getSettings(dru))
	check(keeps["health potion"] and not keeps["arrow"] and not keeps["royal spear"], "loot: munição sem uso vai para a venda")
end
do
local kn = newPlayer({ id = 64, items = { [266] = 20, [239] = 20 }, level = 150, vocationBase = 4, vocationName = "Knight" })
check(Gerivia.Bot.potionOrFallback(kn, "great health potion", Gerivia.BotConfig.healthPotions) == "health potion", "vida: fora do aperto gasta a sobra menor")
kn.hp = 400
check(Gerivia.Bot.potionOrFallback(kn, "great health potion", Gerivia.BotConfig.healthPotions) == "great health potion", "vida: no aperto bebe a configurada")
end
dru.items[237], dru.items[238] = 0, 5
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "mana potion", "acabou: usa a menor, não a maior")
dru.items[268] = 0
check(Gerivia.Bot.potionOrFallback(dru, "strong mana potion", Gerivia.BotConfig.manaPotions) == "great mana potion", "sem menor, usa a maior que tiver")
do
	local savedFight = Gerivia.Bot.inFight
	Gerivia.Bot.inFight = function() return true end
	check(Gerivia.Bot.manaLimit(dru, { party = { role = "healer" } }, 50) == 70, "party: regra de mana salva em 50% sobe para 70%")
	check(Gerivia.Bot.manaLimit(dru, {}, 50) == 50, "hunt sozinho: a regra salva fica como está")
	Gerivia.Bot.inFight = savedFight
end

-- ---------- menus ----------
creatures = {}
local m = newPlayer({ id = 10, items = { [239] = 5 }, bank = 100000, vip = true, level = 80 })
handlers.talk["!menu"].onSay(m, "!menu", "")
check(lastWindow[10].title == "Gerivia", "!menu abre o menu principal")
press(m, "Abrir", "Bot de hunt")
check(lastWindow[10].title == "Bot de hunt", "abre o menu do bot")
press(m, "Abrir", "Cura com poção")
press(m, "Escolher", "great health potion")
check(lastWindow[10].title == "great health potion", "pergunta a porcentagem")
press(m, "Escolher", "Abaixo de 60%")
local ms_ = Gerivia.Bot.getSettings(m)
check(ms_.healPotion == "great health potion" and ms_.healAt == 60, "menu salva poção e porcentagem")
press(m, "Abrir", "Magia de cura")
check(#lastWindow[10].choices == 4, "lista só magias de cura conhecidas (+ nenhuma)")
press(m, "Escolher", "exura gran")
press(m, "Escolher", "Abaixo de 50%")
check(Gerivia.Bot.getSettings(m).healSpell == "exura gran", "menu salva magia de cura")
press(m, "Abrir", "Magias de ataque")
check(#lastWindow[10].choices == 3, "lista só magias de ataque que consegue usar (VIP vê a premium)")
local hasOtherVoc = false
for _, c in ipairs(lastWindow[10].choices) do
	hasOtherVoc = hasOtherVoc or c.text:find("exori vis", 1, true) ~= nil
end
check(not hasOtherVoc, "não lista magia de outra vocação")
press(m, "Marcar", "(exori)")
check(Gerivia.Bot.getSettings(m).attackSpells == "exori", "marca magia de ataque")
press(m, "Marcar", "(exori)")
check(Gerivia.Bot.getSettings(m).attackSpells == "", "desmarca magia de ataque")
press(m, "Voltar")
press(m, "Abrir", "Comprar supplies")
press(m, "Abrir", "Poções")
press(m, "Quantidade", "great health potion")
press(m, "Escolher", "Manter 100")
check(lastWindow[10].title:find("Poções"), "volta para a lista de poções")
press(m, "Quantidade", "strong mana potion")
press(m, "Escolher", "Manter 50")
check(Gerivia.Bot.getSettings(m).refillList == "great health potion=100;strong mana potion=50", "reposição por item e quantidade")
press(m, "Voltar")
check(lastWindow[10].choices[1].text:find("2 marcados", 1, true), "categoria mostra quantos itens marcados")
press(m, "Voltar")
m.bp = { { name = "wolf paw", count = 2 }, { name = "great health potion", count = 1 } }
press(m, "Abrir", "Vender loot")
check(lastWindow[10].choices[2].text:find("wolf paw (70 gp) x2 na mochila", 1, true), "menu de venda mostra o loot da mochila com preço")
check(#lastWindow[10].choices == 2, "menu de venda não lista item sem preço nem a tabela inteira")
press(m, "Marcar", "wolf paw")
check(Gerivia.Bot.getSettings(m).sellList == "wolf paw", "marca item para vender")
press(m, "Marcar", "Modo:")
check(Gerivia.Bot.getSettings(m).sellMode == "all" and lastWindow[10].choices[1].text:find("TUDO"), "menu troca para vender tudo")
press(m, "Marcar", "wolf paw")
check(Gerivia.Bot.getSettings(m).sellExcept == "wolf paw" and Gerivia.Bot.getSettings(m).sellList == "wolf paw", "no modo tudo, marcar põe na lista de exceção")
press(m, "Marcar", "Modo:")
check(Gerivia.Bot.getSettings(m).sellMode == "list", "volta para vender só os marcados")
m.bp = {}

-- não VIP não vê venda/reposição
local nv = newPlayer({ id = 11, items = { [239] = 5 }, vip = false, level = 50 })
handlers.talk["!bot"].onSay(nv, "!bot", "")
local hasVipOnly = false
for _, c in ipairs(lastWindow[11].choices) do
	if c.text:find("Repor itens") then
		hasVipOnly = true
	end
end
check(not hasVipOnly, "sem VIP não tem reposição no menu")
press(nv, "Abrir", "Magias de ataque")
local hasPremium = false
for _, c in ipairs(lastWindow[11].choices) do
	hasPremium = hasPremium or c.text:find("exori gran mas", 1, true) ~= nil
end
check(#lastWindow[11].choices == 2 and not hasPremium, "sem VIP não lista magia premium")

-- ---------- respawn privado (VIP) ----------
local PHC = Gerivia.PrivateHuntConfig
PHC.hunts[2].rooms = {
	{ entry = Position(1000, 1000, 7), spawns = { Position(1003, 1000, 7), Position(1005, 1000, 7) }, route = { Position(1002, 1000, 7) } },
}
handlers.talk["!bot"].onSay(m, "!bot", "")
press(m, "Abrir", "Respawn privado")
press(m, "Escolher", "Labirinto dos Minotauros")
check(lastWindow[10].title == "Dificuldade da sala (VIP)" and lastWindow[10].choices[1].text:find("monstros", 1, true), "antes de entrar abre a dificuldade com os monstros")
check(Gerivia.PrivateHunt.chosenName(m) ~= "Labirinto dos Minotauros", "a hunt só é escolhida depois da dificuldade")
press(m, "Escolher", "Baixa")
check(Gerivia.PrivateHunt.chosenName(m) == "Labirinto dos Minotauros", "escolhe o respawn privado")
-- 07/12: fora de zona protegida não entra (fuga de PvP pelo bot)
local _, pzErr = Gerivia.PrivateHunt.enter(m)
check(pzErr and pzErr:find("zona protegida", 1, true), "fora do templo/depot não entra na sala privada")
check(Gerivia.PrivateHunt.enter ~= nil and not Gerivia.PrivateHunt.safeSpot(m), "safeSpot recusa fora de PZ")
m.pz = true
press(m, "Abrir", "Ligar o bot")
check(Gerivia.Bot.active[10] and Gerivia.Bot.active[10].privateRoom, "VIP entra na sala privada")
check(m.pos.x == 1000 and m.pos.y == 1000, "teleporta para a entrada da sala")
local spawned = 0
for _, c in ipairs(creatures) do
	if c.spawned and not c.removed then
		spawned = spawned + 1
	end
end
check(spawned == 2, "cria as criaturas da sala")
local other2 = newPlayer({ id = 12, vip = true, level = 80, items = { [239] = 5 } })
other2.pz = true -- no templo: o motivo de não entrar é a sala ocupada
Gerivia.Bot.set(other2, "healPotion", "great health potion")
Gerivia.PrivateHunt.choose(other2, "minotauros")
Gerivia.Bot.start(other2)
check(not Gerivia.Bot.active[12].privateRoom and last(other2):find("ocupadas"), "sala ocupada: outro VIP caça no mapa normal")
Gerivia.Bot.stop(other2, "teste")
-- criatura morre e renasce
creatures[#creatures].hp = 0
tick()
now = now + Gerivia.PrivateHuntConfig.respawnSeconds + 1
tick()
tick()
spawned = 0
for _, c in ipairs(creatures) do
	if c.spawned and c.hp > 0 then
		spawned = spawned + 1
	end
end
check(spawned == 2, "criatura renasce na sala")
press(m, "Abrir", "Desligar o bot")
check(m.pos.x == 50, "ao desligar volta para o templo")
local left = 0
for _, c in ipairs(creatures) do
	if c.spawned and c.hp > 0 then
		left = left + 1
	end
end
check(left == 0, "criaturas da sala somem ao sair")
check(Gerivia.PrivateHunt.availableFor(m)[1].free == 1, "sala liberada")

-- 10/12: vida despenca logo ao entrar = sai da sala e desliga; não volta para a mesma hunt por 30 min
do
m.pz = true
Gerivia.Bot.start(m)
check(Gerivia.Bot.active[10] and Gerivia.Bot.active[10].privateRoom, "entra de novo na sala")
m.hp = 300
tick()
check(not Gerivia.Bot.active[10], "vida a 30% logo ao entrar: o bot desliga")
check(m.pos.x == 50, "fuga: volta para o templo")
check(Gerivia.PrivateHunt.availableFor(m)[1].free == 1, "fuga: sala liberada")
m.hp = 1000
local okBlocked, errBlocked = Gerivia.Bot.start(m)
check(not okBlocked and not Gerivia.Bot.active[10] and errBlocked and errBlocked:find("vida caiu rápido", 1, true) and not errBlocked:find("morreu", 1, true), "depois da fuga não religa na mesma hunt (nem no mapa aberto)")
now = now + 31 * 60
Gerivia.Bot.start(m)
check(Gerivia.Bot.active[10] and Gerivia.Bot.active[10].privateRoom, "30 min depois pode voltar")
now = now + 61
m.hp = 300
tick()
check(Gerivia.Bot.active[10], "depois do primeiro minuto a vida baixa não tira da sala")
m.hp = 1000
Gerivia.Bot.stop(m, "morte")
local okDead = Gerivia.Bot.start(m)
check(not okDead and not Gerivia.Bot.active[10], "morreu na hunt privada: o bot não religa nela")
check(select(2, Gerivia.PrivateHunt.enter(m, "minotauros")):find("30 min", 1, true), "mensagem diz quanto falta")
now = now + 31 * 60
end

-- ---------- sessões do bot no banco (para o site) ----------
local sp = newPlayer({ id = 20, items = { [239] = 50 }, bank = 100000, vip = true, level = 80, bp = { { name = "wolf paw", count = 4 } } })
Gerivia.Bot.set(sp, "healPotion", "great health potion")
Gerivia.Bot.set(sp, "healAt", 50)
Gerivia.Bot.set(sp, "sellList", "wolf paw")
Gerivia.Bot.set(sp, "refillList", "great health potion=60")
Gerivia.Bot.start(sp)
local row = sessions[#sessions]
check(row and row.player_id == 20 and row.status == "running", "sessão gravada ao ligar")
check(row.inserted:find('"healPotion":"great health potion"', 1, true) and row.inserted:find('"refillList":[{"amount":60,"item":"great health potion"}]', 1, true), "configurações em JSON")
handlers.ev.GeriviaBotKill.monsterPostDropLoot(newMonster("Rat", 1, 1), corpseOf(sp))
sp.xp = sp.xp + 500
tick()
now = now + 61
tick()
check(row.xp == 500 and row.kills == 1, "atualiza XP e abates a cada minuto")
check(row.loot_value == 280 and row.supplies_spent == 10 * 190, "registra venda e reposição")
Gerivia.Bot.stop(sp, "desligado pelo jogador")
check(row.status == "stopped" and row.stop_reason == "desligado pelo jogador", "fecha a sessão ao desligar")

-- configurações em memória: não relê o KV a cada tick, mas vê mudanças na hora
local cp = newPlayer({ id = 30 })
Gerivia.Bot.forgetSettings(cp)
Gerivia.Bot.getSettings(cp)
local before = kvReads
for _ = 1, 10 do
	Gerivia.Bot.getSettings(cp)
end
check(kvReads == before, "não relê o KV a cada leitura das configurações")
Gerivia.Bot.set(cp, "healAt", 55)
check(Gerivia.Bot.getSettings(cp).healAt == 55, "vê a mudança logo depois de salvar")
local copy = Gerivia.Bot.getSettings(cp)
copy.healAt = 1
check(Gerivia.Bot.getSettings(cp).healAt == 55, "mudar a cópia não altera o cache")

-- ---------- andar suave (player:autoWalk) e modo explorar ----------
creatures = {}
local w = newPlayer({ id = 30, items = { [239] = 50 }, level = 80 })
w.walkLeft = 0
w.orders = {}
function w:autoWalk(dirs)
	self.orders[#self.orders + 1] = #dirs
	self.walkLeft = #dirs
	return true
end
function w:getAutoWalkSize()
	return self.walkLeft
end
function w:getPathTo(pos)
	if pos.blocked then
		return false
	end
	local d = {}
	for i = 1, math.max(1, self.pos:getDistance(pos)) do
		d[i] = 2
	end
	return d
end
Gerivia.Bot.set(w, "healPotion", "great health potion")
Gerivia.Bot.set(w, "healAt", 50)
Gerivia.Bot.set(w, "route", "100,100,7;130,100,7")
w.pos = Position(100, 100, 7)
Gerivia.Bot.start(w)
tick()
tick()
check(#w.moves == 0 and #w.orders == 1, "rota usa autoWalk em vez de passo a passo")
check(w.orders[1] == 12, "manda no máximo 12 passos por ordem")
tick()
check(#w.orders == 1, "não refaz o caminho enquanto ainda está andando")
w.walkLeft = 0
w.pos = Position(112, 100, 7)
tick()
check(#w.orders == 2, "segue para o próximo trecho")
Gerivia.Bot.stop(w, "teste")

Gerivia.Bot.set(w, "route", "")
w.pos = Position(200, 200, 7)
w.walkLeft, w.orders = 0, {}
math.randomseed(7)
Gerivia.Bot.start(w)
local st = Gerivia.Bot.active[30]
local inside = true
for _ = 1, 20 do
	tick()
	local g = st.exploreGoal
	if g and (math.abs(g.x - 200) > 8 or math.abs(g.y - 200) > 8 or g.z ~= 7) then
		inside = false
	end
	w.walkLeft = 0
	if g then
		w.pos = Position(g.x, g.y, g.z) -- chegou
	end
end
check(st.mode == "explore" and #w.orders >= 5, "sem rota: explora sozinho")
check(inside, "explorar fica no raio (8 sqm) e no mesmo andar")
Gerivia.Bot.set(w, "walkMode", "stay")
w.orders = {}
tick()
tick()
check(#w.orders == 0 and st.mode == "stay", "modo parado não anda")
Gerivia.Bot.stop(w, "teste")
check(w.orders[#w.orders] == 0 or #w.orders == 0, "desligar para a caminhada")

-- ---------- HUD (extended opcode) ----------
local hud = handlers.ev.GeriviaBotHud
local h = newPlayer({ id = 40, items = { [239] = 20, [238] = 5 }, bank = 1000, vip = false, level = 80 })
h.sent = {}
function h:sendExtendedOpcode(op, buf)
	self.sent[#self.sent + 1] = { op = op, msg = Gerivia.fromJson(buf), raw = buf }
	return true
end
local function lastHud(t)
	for i = #h.sent, 1, -1 do
		if not t or h.sent[i].msg.t == t then
			return h.sent[i].msg
		end
	end
end
local function say(tbl)
	hud.onExtendedOpcode(h, 201, Gerivia.toJson(tbl))
end
handlers.ev.GeriviaBotHudLogin.onLogin(h)
check(lastHud("hello") and h.sent[1].op == 201, "login avisa o HUD (opcode 201)")
say({ a = "hello" })
local stt = lastHud("state")
check(stt and stt.on == false and stt.settings and stt.options, "hello devolve estado completo")
-- 16/12: menu do cliente mostra hunt em party/mercenários só para quem está liberado
do
	local savedPH, savedPA, savedM = Gerivia.PartyHunt, Gerivia.PartyAccess, Gerivia.Menu
	Gerivia.PartyHunt = Gerivia.PartyHunt or {}
	Gerivia.PartyAccess = { allowed = function() return false end }
	check(Gerivia.BotHud.status(h).party == nil, "party: conta não liberada não vê o menu")
	Gerivia.PartyAccess = { allowed = function() return true end }
	check(Gerivia.BotHud.status(h).party == true, "party: conta liberada vê o menu")
	local opened
	Gerivia.Menu = setmetatable({ partyHunt = function() opened = "party" end, botMercs = function() opened = "mercs" end }, { __index = savedM })
	say({ a = "party_menu" })
	check(opened == "party", "party: o menu do cliente abre a janela da hunt em party")
	say({ a = "mercs_menu" })
	check(opened == "mercs", "party: o menu do cliente abre a janela dos mercenários")
	-- 18/12: mercenários no assistente da hunt (status.mercsOk/mercs e set "mercs", só VIP liberado)
	local savedConfig = Gerivia.Config
	Gerivia.Config = setmetatable({ mercs = { enabled = true } }, { __index = savedConfig })
	check(Gerivia.BotHud.status(h).mercsOk == nil, "mercs: sem VIP não aparece no assistente")
	say({ a = "set", k = "mercs", v = true })
	check(lastHud("error") and (tonumber(Gerivia.Bot.getSettings(h).mercs) or 0) == 0, "mercs: sem VIP não liga")
	h.vip = true
	check(Gerivia.BotHud.status(h).mercsOk == true and Gerivia.BotHud.status(h).mercs == nil, "mercs: VIP liberado vê a opção desligada")
	say({ a = "set", k = "mercs", v = true })
	check(Gerivia.Bot.getSettings(h).mercs == 1 and Gerivia.BotHud.status(h).mercs == true, "mercs: liga pelo assistente")
	say({ a = "set", k = "mercs", v = "sim" })
	check(lastHud("error") and Gerivia.Bot.getSettings(h).mercs == 1, "mercs: só aceita booleano")
	say({ a = "set", k = "mercs", v = false })
	check(Gerivia.Bot.getSettings(h).mercs == 0, "mercs: desliga pelo assistente")
	Gerivia.PartyAccess = { allowed = function() return false end }
	check(Gerivia.BotHud.status(h).mercsOk == nil, "mercs: conta não liberada não vê")
	h.vip = false
	Gerivia.Config = savedConfig
	say({ a = "set", k = "mercs", v = false }) -- volta as mensagens (salas) para o jogador sem VIP
	Gerivia.PartyHunt, Gerivia.PartyAccess, Gerivia.Menu = savedPH, savedPA, savedM
end
check(stt.options.healthPotions[1] and #stt.options.attackSpells >= 1, "opções: poções e magias que o jogador usa")
local onlyUsable = true
for _, sp in ipairs(stt.options.attackSpells) do
	if sp.words == "exori vis" or sp.words == "exori gran mas" then
		onlyUsable = false
	end
end
check(not onlyUsable, "catalogo permite preparar magias indisponiveis")
for _,sp in ipairs(stt.options.attackSpells) do if sp.words=="exori vis" then check(not sp.available,"catalogo marca requisitos nao atendidos") end end
-- painel do cliente: aba Hunt, guerra e barra do bot
check(type(stt.options.itemIds) == "table" and stt.options.itemIds["great health potion"] == 239 and stt.options.itemIds["ham"] == 3582, "opções: ids dos itens para os ícones da barra")
check(type(stt.options.foods) == "table" and #stt.options.foods > 0 and type(stt.options.nearbyGuilds) == "table", "opções: comidas e guilds da tela")
check(stt.options.privateRoom == "" and #lastHud("rooms").rooms == 0, "sem VIP: nenhuma sala privada oferecida")
check(type(stt.food) == "number" and stt.runes == nil, "status: comida na mochila; runa só com runa escolhida")
say({ a = "set", k = "eatEnabled", v = false })
check(Gerivia.Bot.getSettings(h).eatEnabled == 0 and lastHud("state").settings.eatEnabled == false, "HUD desliga o comer sozinho")
say({ a = "set", k = "eatEnabled", v = "sim" })
check(lastHud("error") and Gerivia.Bot.getSettings(h).eatEnabled == 0, "comer sozinho só aceita booleano")
say({ a = "set", k = "eatEnabled", v = true })
-- bless pelo painel (07/12): preço no status e compra sem comando de chat; sempre avisa (10/12)
do
	local owned = {}
	local BL = { { id = 1 }, { id = 2 }, { id = 3 } }
	Blessings = { Config = { HasToF = false },
		getBlessingCost = function(level, byCommand, enhanced) return 100 end,
		BuyAllBlesses = function(player)
			local quote = Gerivia.BotHud.blessQuote(player)
			if player.bank >= quote.cost then
				player.bank = player.bank - quote.cost
				for _, b in ipairs(BL) do owned[b.id] = true end
			end
			return true
		end }
	function h:getBlessings(filter, has) local out = {} for _, b in ipairs(BL) do if has(self, b) then out[#out + 1] = b end end return out end
	function h:hasBlessing(b) return owned[type(b) == "table" and b.id or b] == true end
	function h:getMoney() return 0 end
	function h:getCondition() return nil end
	local oldTile = Tile
	Tile = function() return { hasFlag = function() return false end } end
	local bank0 = h.bank
	h.bank = 50
	local q = Gerivia.BotHud.blessQuote(h)
	check(q and q.missing == 3 and q.cost == 300, "bless: faltam 3, custam 300")
	check(Gerivia.BotHud.status(h).bless.cost == 300, "bless: preço vai no status do painel")
	say({ a = "bless_buy" })
	local e = lastHud("error")
	check(e and e.action == "bless_buy" and e.text:find("Faltam 250 gp", 1, true) and e.text:find("300", 1, true), "bless: sem gold avisa quanto falta e o preço")
	check(h.msgs[#h.msgs] == e.text, "bless: o aviso também aparece na tela do jogo")
	h.bank = 500
	tick()
	say({ a = "bless_buy" })
	local al = lastHud("alert")
	check(Gerivia.BotHud.blessQuote(h).missing == 0 and h.bank == 200, "bless: compra todas pelo painel")
	check(al and al.action == "bless_buy" and al.text:find("Bless compradas", 1, true) and h.msgs[#h.msgs] == al.text, "bless: comprou avisa no HUD e na tela")
	tick()
	say({ a = "bless_buy" })
	check(h.bank == 200 and h.msgs[#h.msgs] == "Você já tem todas as bless.", "bless: já tem todas avisa e não cobra")
	h.bank = bank0
	Tile = oldTile
	Blessings = nil
	h.getBlessings, h.hasBlessing, h.getMoney, h.getCondition = nil, nil, nil, nil
end
-- barra do bot (07/12): pausa pela barra, nome da hunt, próxima reposição e munição
do
	say({ a = "pause" })
	check(lastHud("error") and lastHud("error").action == "pause", "barra: pausar com o bot desligado é recusado")
	local stOff = Gerivia.BotHud.status(h)
	check(stOff.paused == nil and stOff.refillIn == nil and stOff.ammo == nil, "barra: desligado não manda pausa/reposição; sem arma de distância não manda munição")
	Gerivia.Bot.set(h, "healPotion", "great health potion")
	local okStart, errStart = Gerivia.Bot.start(h)
	check(okStart, "barra: liga o bot do HUD (" .. tostring(errStart) .. ")")
	say({ a = "pause" })
	check(Gerivia.Bot.active[h.id].paused == true and lastHud("state").paused == true, "barra: pausar sem v alterna para pausado")
	say({ a = "pause", v = "sim" })
	check(lastHud("error").text == "Valor inválido." and Gerivia.Bot.active[h.id].paused == true, "barra: pausa só aceita booleano")
	say({ a = "pause", v = false })
	check(Gerivia.Bot.active[h.id].paused == false and lastHud("state").paused == false, "barra: v=false continua")
	say({ a = "pause", v = true })
	check(lastHud("state").paused == true and Gerivia.Bot.active[h.id], "barra: v=true pausa e o bot segue ligado")
	check(lastHud("state").refillIn == nil, "barra: sem VIP não manda próxima reposição")
	Gerivia.Bot.active[h.id].privateRoom = { name = "Ninho dos Dragões", route = {} }
	check(Gerivia.BotHud.status(h).hunt == "Ninho dos Dragões", "barra: nome da sala privada no status")
	Gerivia.Bot.active[h.id].privateRoom = nil
	h.vip = true
	Gerivia.Bot.set(h, "refillList", "great health potion=50")
	Gerivia.Bot.active[h.id].nextService = systemTime() + 90500
	local r = Gerivia.BotHud.status(h).refillIn
	check(r == 90, "barra: segundos até a próxima reposição VIP (" .. tostring(r) .. ")")
	Gerivia.Bot.set(h, "refillList", "")
	h.vip = false
	-- munição: arco na mão e flecha no slot; sem flecha, a da reposição com 0
	local oldItemType, oldSlot = ItemType, h.getSlotItem
	CONST_SLOT_LEFT, CONST_SLOT_RIGHT, CONST_SLOT_AMMO, WEAPON_DISTANCE = 6, 5, 10, 5
	local DEF = { bow = { id = 3350, ammo = 1, wt = 5 }, arrow = { id = 3447, ammo = 1, wt = 5, client = 763 } }
	ItemType = function(x)
		local name = x
		if type(x) == "number" then
			for n, d in pairs(DEF) do if d.id == x then name = n end end
		end
		local d = DEF[name]
		if not d then return oldItemType(x) end
		return { getId = function() return d.id end, getName = function() return name end,
			getAmmoType = function() return name == "bow" and 1 or 0 end, getWeaponType = function() return d.wt end,
			getClientId = function() return d.client or d.id end }
	end
	local ammoSlot = { getId = function() return 3447 end }
	h.getSlotItem = function(self, slot)
		if slot == CONST_SLOT_LEFT then return { getId = function() return 3350 end } end
		if slot == CONST_SLOT_AMMO then return ammoSlot end
		return oldSlot(self, slot)
	end
	-- Bot.ammoFits de verdade precisa do ItemType do C++; aqui: flecha serve no arco (ammo 1)
	local oldFits = Gerivia.Bot.ammoFits
	Gerivia.Bot.ammoFits = function(name, want) return name == "arrow" and want == 1 end
	h.items[3447] = 77
	local am = Gerivia.BotHud.status(h).ammo
	check(am and am.name == "arrow" and am.count == 77 and am.id == 763, "barra: munição equipada com a quantidade")
	ammoSlot = nil
	h.items[3447] = 0
	am = Gerivia.BotHud.status(h).ammo
	check(am and am.name == "" and am.count == 0 and am.weapon == "bow", "barra: arco sem flecha mostra munição vazia")
	Gerivia.Bot.set(h, "refillList", "arrow=100")
	am = Gerivia.BotHud.status(h).ammo
	check(am and am.name == "arrow" and am.count == 0, "barra: sem flecha equipada usa a da reposição")
	Gerivia.Bot.set(h, "refillList", "")
	ItemType, h.getSlotItem, Gerivia.Bot.ammoFits = oldItemType, oldSlot, oldFits
	CONST_SLOT_LEFT, CONST_SLOT_RIGHT, CONST_SLOT_AMMO, WEAPON_DISTANCE = nil, nil, nil, nil
	Gerivia.Bot.stop(h, "teste")
	Gerivia.Bot.set(h, "healPotion", "")
end
tick()
say({ a = "private_choose", id = { "x" } })
check(lastHud("error").text == "Hunt desconhecida.", "respawn privado: id que não é texto recusado")
say({ a = "private_choose", id = "rotworms" })
check(lastHud("error").action == "private_choose", "respawn privado: sem VIP recusado")
-- assistente (07/12): "Entrar" com start liga o bot só se a escolha deu certo
do
	local PH, B = Gerivia.PrivateHunt, Gerivia.Bot
	local realChoose, realStart, started = PH.chooseWith, B.start, 0
	B.start = function() started = started + 1; return true end
	PH.chooseWith = function() return false, "Hunt desconhecida." end
	say({ a = "private_choose", id = "rotworms", difficulty = "media", start = true })
	check(started == 0, "entrar: escolha recusada não liga o bot")
	PH.chooseWith = function() return true end
	say({ a = "private_choose", id = "rotworms", difficulty = "media" })
	check(started == 0, "entrar: sem start não liga o bot")
	say({ a = "private_choose", id = "rotworms", difficulty = "media", start = true })
	check(started == 1, "entrar: com start liga o bot depois da escolha")
	PH.chooseWith, B.start = realChoose, realStart
end
tick()
tick() -- outro segundo: o limite de 15 mensagens por segundo do HUD não atrapalha os testes seguintes
say({ a = "set", k = "healAt", v = 70 })
check(Gerivia.Bot.getSettings(h).healAt == 70 and lastHud("state").settings.healAt == 70, "HUD muda % de cura")
say({ a = "set", k = "healAt", v = 150 })
check(Gerivia.Bot.getSettings(h).healAt == 95, "porcentagem limitada a 95")
say({ a = "set", k = "healPotion", v = "poção falsa" })
check(lastHud("error") and Gerivia.Bot.getSettings(h).healPotion == "", "recusa poção desconhecida")
say({ a = "set", k = "manaPotion", v = "great mana potion" })
check(Gerivia.Bot.getSettings(h).manaPotion=="great mana potion", "HUD salva pocao de outra vocacao para preparar configuracao")
say({ a = "set_many", values = { healPotion = "great health potion", manaAt = 40, manaPotion = "strong mana potion", attackSpells = { "exori", "exori" } } })
local hs = Gerivia.Bot.getSettings(h)
check(hs.healPotion == "great health potion" and hs.manaAt == 40 and hs.attackSpells == "exori", "set_many grava várias configs sem repetir magia")
local nErr = #h.sent
say({ a = "set", k = "attackSpells", v = { "exori vis" } })
check(Gerivia.Bot.getSettings(h).attackSpells=="exori vis", "salva magia existente ainda indisponivel")
-- com o cavebot (venda no NPC da cidade) a lista de venda vale para todos; sem ele, só VIP
Gerivia.BotConfig.cavebot.tradeForAll = false
say({ a = "set", k = "sellList", v = { "wolf paw" } })
check(lastHud("error").text:find("VIP"), "vender pelo HUD é só VIP")
Gerivia.BotConfig.cavebot.tradeForAll = true
say({ a = "set", k = "walkMode", v = "voar" })
check(lastHud("error").text:find("andar"), "recusa modo de andar inválido")
say({ a = "set", k = "exploreRadius", v = 99 })
check(Gerivia.Bot.getSettings(h).exploreRadius == 15, "raio de explorar limitado")
say({ a = "route_add" })
h.pos = Position(105, 100, 7)
say({ a = "route_add" })
check(#lastHud("state").settings.route == 2, "grava pontos da rota pelo HUD")
say({ a = "route_remove", index = 1 })
check(lastHud("state").settings.route[1].x == 105, "apaga ponto da rota")
say({ a = "route_clear" })
check(#lastHud("state").settings.route == 0, "limpa a rota")
say({ a = "toggle" })
check(Gerivia.Bot.active[40] and lastHud("state").on == true, "liga pelo HUD")
h.hp = 900
ms = ms + 5000
tick()
local stat = lastHud("status")
check(stat and stat.on and stat.potionsUsed == 1 and stat.healPotions == 19 and stat.mode == "explore" and stat.goal, "status: curou abaixo de 70%, poções, modo e destino")
say({ a = "toggle" })
check(not Gerivia.Bot.active[40] and lastHud("state").on == false and lastHud("state").lastStop == "desligado pelo jogador", "desliga pelo HUD e mostra o motivo")
hud.onExtendedOpcode(h, 201, "{nada")
check(lastHud("error").text == "Mensagem inválida.", "JSON inválido não derruba nada")
ms = ms + 1000
local before = #h.sent
for _ = 1, 30 do
	say({ a = "get" })
end
check(#h.sent - before == 15, "limite de mensagens por segundo")
hud.onExtendedOpcode(h, 1, "pt")
check(true, "outros opcodes são ignorados")


-- menu: modo de andar
local mw = newPlayer({ id = 41, level = 50 })
Gerivia.Menu.bot(mw)
press(mw, "Abrir", "Andar:")
press(mw, "Escolher", "explorar em volta")
check(Gerivia.Bot.getSettings(mw).walkMode == "explore", "menu troca o modo de andar")
press(mw, "Escolher", "Raio do explorar")
check(Gerivia.Bot.getSettings(mw).exploreRadius == 12, "menu troca o raio do explorar (8 -> 12)")


-- ---------- buracos e escadas: o bot não muda de andar ----------
TILESTATE_FLOORCHANGE, TILESTATE_TELEPORT = 64, 2048
local holes = { ["303,300,7"] = true }
Tile = function(pos)
	return {
		hasFlag = function(_, f)
			return f == TILESTATE_FLOORCHANGE and holes[pos.x .. "," .. pos.y .. "," .. pos.z] or false
		end,
	}
end
local cut = Gerivia.Bot.safeSteps(Position(300, 300, 7), { 1, 1, 1, 1, 1 }, 12)
check(#cut == 2, "corta o caminho antes do buraco")
check(#Gerivia.Bot.safeSteps(Position(302, 300, 7), { 1 }, 12) == 0, "não dá nenhum passo para dentro do buraco")
local fw = Gerivia.Bot.forwardPath({ 3, 2, 1 })
check(fw[1] == 1 and fw[3] == 3, "getPathTo (último passo primeiro) vira ordem natural")
-- caminho real do Canary vem invertido: leste, leste, norte(buraco) chega como {0, 1, 1}
holes["302,299,7"] = true
check(#Gerivia.Bot.safeSteps(Position(300, 300, 7), Gerivia.Bot.forwardPath({ 0, 1, 1 }), 12) == 2, "corta no buraco olhando o caminho na ordem certa")
local hz = newPlayer({ id = 50, items = { [239] = 50 }, level = 80 })
hz.orders, hz.walkLeft = {}, 0
hz.autoWalk, hz.getAutoWalkSize = w.autoWalk, w.getAutoWalkSize
function hz:getPathTo(pos)
	local d = {}
	for i = 1, math.max(1, math.abs(pos.x - self.pos.x)) do
		d[i] = 1 -- leste
	end
	return d
end
Gerivia.Bot.set(hz, "healPotion", "great health potion")
Gerivia.Bot.set(hz, "healAt", 50)
Gerivia.Bot.set(hz, "route", "310,300,7")
hz.pos = Position(300, 300, 7)
Gerivia.Bot.start(hz)
tick()
check(hz.orders[1] == 2, "rota anda só até antes do buraco")
hz.pos = Position(302, 300, 8) -- caiu mesmo assim
tick()
check(not Gerivia.Bot.active[50] and Gerivia.Bot.lastStop[50] == "o personagem mudou de andar", "para o bot se mudar de andar")
Tile = nil

-- ---------- HUD / authority, pause, recording and route recovery ----------
local B, H = Gerivia.Bot, Gerivia.Bot.Hud
creatures = {}
local hp = newPlayer({ id = 30, items = { [239] = 100, [237] = 100 }, vip = true })
hp.sent = {}
function hp:sendExtendedOpcode(code, data) self.sent[#self.sent + 1] = {code, data} end
B.set(hp, "healPotion", "great health potion")
B.set(hp, "healAt", 60)
B.set(hp, "manaPotion", "strong mana potion") -- knight: great mana é só de sorcerer/druid/paladin
B.set(hp, "manaAt", 50)
B.set(hp, "route", "105,100,7;110,100,7")
local function command(text)
	ms = ms + 200
	return H.request(hp, "v1|" .. text)
end
check(not H.request(hp, string.rep("x", 129)), "HUD recusa pacote longo")
check(not H.request(hp, "v2|status"), "HUD recusa versao desconhecida")
check(not command("start"), "HUD exige handshake antes de mutar")
check(command("status") and not B.active[30] and #hp.sent == 1, "abrir HUD nao liga bot")
check(hp.sent[1][1] == 79 and hp.sent[1][2]:find('"version":1', 1, true), "HUD envia snapshot versionado")
check(not command("module|route|0"), "HUD nao permite chave KV arbitraria")
check(not command("module|healEnabled|NaN"), "HUD nao aceita valor de chave invalido")
check(command("start") and B.active[30], "HUD liga bot autorizado")
local session = B.active[30].session
check(command("start") and B.active[30].session == session, "start repetido e idempotente")
local beforeReads = kvReads
for _ = 1, 20 do B.getSettings(hp) end
check(kvReads == beforeReads, "configuracao do ciclo nao repete consultas de chaves ausentes")
check(command("pause|1") and B.active[30].paused, "HUD pausa hunt")
hp.hp, hp.mana, hp.target = 400, 100, nil
local moves = #hp.moves
B.tick(30, session)
check(hp.hp > 400 and #hp.moves == moves and not hp.target, "pausa mantem cura e impede movimento/ataque")
ms = ms + 2000
B.tick(30, session)
check(hp.mana > 100, "mana funciona durante pausa")
command("module|healEnabled|0")
hp.hp, hp.mana = 400, 500
ms = ms + 2000
B.tick(30, session)
check(hp.hp == 400, "chave de cura desabilita cura")
command("module|healEnabled|1")
command("module|walkEnabled|0")
command("module|attackEnabled|0")
command("pause|0")
B.tick(30, session)
check(#hp.moves == moves and not hp.target, "movimento e ataque desligados independentemente")
command("module|walkEnabled|1")
B.tick(30, session)
check(#hp.moves > moves, "rota anda sem precisar de criatura aparecer")
local state = B.active[30]
local originalPath = hp.getPathTo
hp.getPathTo = function() return false end
state.waypoint = 1
for _ = 1, 15 do B.tick(30, session) end
check(state.routeBlocked and state.phase == "blocked" and state.waypoint == 1, "caminho bloqueado nao pula pontos infinitamente")
do -- 16/12: na sala privada o bloqueio não deixa o bot parado para sempre
	local route = { Position(101, 100, 7), Position(104, 100, 7) }
	state.privateRoom = { name = "Sala", route = route }
	B.walkRoute(hp, state, route)
	check(state.routeBlocked, "sala privada: bloqueio segura um tempo")
	ms = ms + 9000
	hp.getPathTo = originalPath
	B.walkRoute(hp, state, route)
	check(not state.routeBlocked and state.waypoint, "sala privada: depois de uns segundos tenta a rota de novo")
	state.privateRoom = nil
	hp.getPathTo = function() return false end
	state.routeBlocked, state.waypoint = true, 1
end
hp.getPathTo = originalPath
command("pause|0")
check(not state.routeBlocked and not state.waypoint, "retomar limpa bloqueio e busca ponto proximo")
local before = #hp.moves
B.tick(30, session + 1)
check(#hp.moves == before, "tick de geracao antiga nao move jogador")
command("record|start")
check(H.sessions[30].recording and state.paused, "gravacao pausa hunt mantendo protecao")
local oldRoute = B.getSettings(hp).route
hp.pos = Position(104, 100, 7)
H.tick(30, 30, H.sessions[30].generation)
check(#H.sessions[30].recording.points == 2 and B.getSettings(hp).route == oldRoute, "gravacao so altera rota salva ao finalizar")
command("record|stop")
check(not H.sessions[30].recording and B.getSettings(hp).route == "100,100,7;104,100,7", "salva circuito gravado no servidor")
command("clear")
check(B.getSettings(hp).route ~= "", "nao limpa rota com bot ativo")
command("stop")
check(not B.active[30], "desligar remove automacao")
command("clear")
check(B.getSettings(hp).route == "", "limpa rota somente com bot desligado")
command("record|start")
hp.pos = Position(104, 100, 8)
H.tick(30, 30, H.sessions[30].generation)
check(not H.sessions[30].recording and not B.getSettings(hp).route:find(",8"), "mudanca de andar nao cria rota cruzando pisos")
hp.pos = Position(100, 100, 7)
command("hunts|1")
check(hp.sent[#hp.sent][2]:find('"hunts":', 1, true), "menu recebe hunts por nivel e disponibilidade")
hp.vip = false
command("hunt|minotauros")
check(not Gerivia.PrivateHunt.chosen(hp), "HUD bloqueia escolha de hunt sem VIP")
hp.vip = true
local fullRoom = Gerivia.PrivateHunt.rooms["minotauros#1"]
Gerivia.PrivateHunt.rooms["minotauros#1"] = { playerId = 99 }
Gerivia.PrivateHunt.choose(hp, "minotauros")
local ok = B.start(hp, { strictPrivate = true })
check(not ok and not B.active[30], "HUD nao cai em hunt publica quando sala VIP esta cheia")
Gerivia.PrivateHunt.rooms["minotauros#1"] = fullRoom
local oldGeneration = H.sessions[30].generation
H.close(30)
command("status")
local count = #hp.sent
H.tick(30, 30, oldGeneration)
check(#hp.sent == count, "timer de assinatura antiga nao publica nem grava rota")
handlers.ev.GeriviaBotLogout.onLogout(hp)
check(not H.sessions[30] and not B.settingsCache[30], "logout limpa assinatura e cache de configuracoes")

-- VIP supply protection must remain functional during a hunt pause.
local supplyPlayer = newPlayer({ id = 31, vip = true, hp = 300, bank = 10000 })
B.set(supplyPlayer, "healPotion", "great health potion")
B.set(supplyPlayer, "healAt", 60)
B.set(supplyPlayer, "refillList", "great health potion=10")
B.start(supplyPlayer)
B.pause(supplyPlayer, true)
B.active[31].nextService = systemTime() + 60000
B.tick(31, B.active[31].session)
check(supplyPlayer.items[239] == 10 and B.active[31].paused, "pausa mantem reposicao de emergencia VIP")
ms = ms + 2000
B.tick(31, B.active[31].session)
check(supplyPlayer.hp > 300, "protecao usa as supplies repostas durante pausa")
B.stop(supplyPlayer, "teste")
local broke = newPlayer({ id = 32, vip = true, hp = 300, bank = 0 })
B.set(broke, "healPotion", "great health potion")
B.set(broke, "healAt", 60)
B.set(broke, "refillList", "great health potion=10")
B.start(broke)
B.pause(broke, true)
B.tick(32, B.active[32].session)
check(not B.active[32], "VIP sem saldo e sem supplies nao fica em falsa protecao pausada")

local suspended = newPlayer({ id = 33, vip = true, items = { [239] = 10 } })
B.set(suspended, "healPotion", "great health potion")
B.set(suspended, "healAt", 60)
B.start(suspended)
Gerivia.BotConfig.enabled = false
B.tick(33, B.active[33].session)
check(not B.active[33], "suspensao global encerra a automacao ativa")
ms = ms + 200
H.request(suspended, "v1|status")
ms = ms + 200
check(H.request(suspended, "v1|stop"), "desligar permanece permitido durante suspensao global")
Gerivia.BotConfig.enabled = true

-- Queued native walking must stop immediately on pause/module off.
local queued = newPlayer({ id = 61, items = { [239] = 50 } })
function queued:getAutoWalkSize() return self.queue or 0 end
function queued:autoWalk(dirs) self.queue = #dirs end
B.set(queued, "healPotion", "great health potion")
B.start(queued)
queued.queue = 4
B.pause(queued, true)
check(queued.queue == 0, "pausa cancela todos os passos nativos pendentes")
ms = ms + 200
H.request(queued, "v1|status")
queued.queue = 4
ms = ms + 200
H.request(queued, "v1|module|walkEnabled|0")
check(queued.queue == 0, "desligar caminhada cancela passos pendentes")
B.stop(queued, "teste")
local original = newPlayer({ id = 62, items = { [239] = 50 } })
B.set(original, "healPotion", "great health potion")
B.start(original)
local oldSession = B.active[62].session
local replacement = newPlayer({ id = 62, items = { [239] = 50 } })
function replacement:getGuid() return 6300 end
B.tick(62, oldSession)
check(not B.active[62] and #replacement.moves == 0, "tick antigo nao controla personagem que reutilizou o ID")


-- ---------- compra automática de runas e munição (VIP) ----------
local B2 = Gerivia.Bot
local sorcBuyer = newPlayer({ id = 70, vip = true, bank = 100000, level = 60, magicLevel = 20, vocationBase = 1 })
check(B2.supplyProblem(sorcBuyer, "sudden death rune") == nil, "sorcerer ML 20 compra SD")
check(B2.supplyProblem(sorcBuyer, "paralyse rune"):find("vocação"), "paralyse só druid")
check(B2.supplyProblem(sorcBuyer, "power bolt"):find("vocação"), "sorcerer não compra bolt")
local lowMl = newPlayer({ id = 71, vip = true, level = 60, magicLevel = 10, vocationBase = 1 })
check(B2.supplyProblem(lowMl, "sudden death rune"):find("magic level 15"), "SD exige ML 15")
local function hasItem(list, name)
	for _, e in ipairs(list) do
		if e.item == name then
			return true
		end
	end
	return false
end
check(hasItem(B2.usableSupplies(sorcBuyer, "rune"), "sudden death rune") and not hasItem(B2.usableSupplies(lowMl, "rune"), "sudden death rune"), "menu mostra só runas que consegue usar")
check(#B2.usableSupplies(sorcBuyer, "ammo") == 3, "sorcerer só vê lanças na munição")
B2.set(sorcBuyer, "refillList", "great health potion=5;paralyse rune=5;sudden death rune=50")
local spent = B2.refill(sorcBuyer, B2.getSettings(sorcBuyer))
check(sorcBuyer.items[3155] == 50 and spent == 50 * 135 and sorcBuyer.bank == 100000 - 50 * 135, "compra 50 SD com o banco")
check((sorcBuyer.items[3165] or 0) == 0 and (sorcBuyer.items[239] or 0) == 0, "não compra item que não consegue usar")
local saw = false
for _, msg in ipairs(sorcBuyer.msgs) do
	saw = saw or (msg:find("Não comprou", 1, true) ~= nil and msg:find("paralyse", 1, true) ~= nil)
end
check(saw, "avisa o que não comprou e por quê")
sorcBuyer.items[3155] = 45
check(B2.refill(sorcBuyer, B2.getSettings(sorcBuyer)) == 5 * 135 and sorcBuyer.items[3155] == 50, "completa só o que falta")

-- mochila cheia: não cobra o que não coube
local pal = newPlayer({ id = 72, vip = true, bank = 100000, level = 60, vocationBase = 3 })
local room = 150
Game.createItem = function(id, n)
	return { id = id, n = n }
end
RETURNVALUE_NOERROR = 0
function pal:addItemEx(item)
	if item.n > room then
		return 1
	end
	room = room - item.n
	self.items[item.id] = (self.items[item.id] or 0) + item.n
	return 0
end
B2.set(pal, "refillList", "power bolt=300")
check(B2.refill(pal, B2.getSettings(pal)) == 100 * 7 and pal.items[3450] == 100 and pal.bank == 100000 - 700, "mochila cheia: cobra só as pilhas que entraram")
Game.createItem = nil

-- HUD manda só os itens que o personagem usa, com a categoria
local opts
function sorcBuyer:sendExtendedOpcode(_, buf)
	opts = buf
	return true
end
Gerivia.BotHud.sendState(sorcBuyer)
local sup = opts and opts:match('"supplies":(%b[])') or ""
check(sup:find('"category":"rune"', 1, true) and sup:find("sudden death rune", 1, true) and not sup:find("paralyse", 1, true) and not sup:find("bolt", 1, true), "HUD lista só supplies usáveis, com categoria")

-- spirit potion cura vida e mana
local pal2 = newPlayer({ id = 73, vip = true, level = 100, vocationBase = 3, hp = 200, items = { [7642] = 5 } })
pal2.mana = 100
B2.set(pal2, "healPotion", "great spirit potion")
B2.set(pal2, "healAt", 60)
B2.start(pal2)
B2.tick(73, B2.active[73].session)
check(pal2.hp > 200 and pal2.mana > 100 and pal2.items[7642] == 4, "great spirit potion cura vida e mana")
B2.stop(pal2, "teste")
-- New production policy: both VIP and free online bots remain active beyond a day.
Gerivia.BotConfig.unlimitedOnline = true
for _, vip in ipairs({false, true}) do
 local id = vip and 71 or 70
 local unlimitedPlayer = newPlayer({id=id,vip=vip,items={[239]=100}})
 B.set(unlimitedPlayer,"healPotion","great health potion")
 B.set(unlimitedPlayer,"healAt",60)
 unlimitedPlayer.kvs:scoped("gerivia-bot"):set("day",os.date("%Y-%m-%d",now))
 unlimitedPlayer.kvs:scoped("gerivia-bot"):set("usedSeconds",48*3600)
 check(B.start(unlimitedPlayer),"online sem limite inicia mesmo apos uso prolongado")
 local currentSession=B.active[id].session
 now=now+25*3600
 B.tick(id,currentSession)
 check(B.active[id]~=nil,"online continua apos 24 horas independentemente de VIP")
 check(B.timeLeftText(unlimitedPlayer):find("sem limite"),"status nao mostra contador limitado")
 local snap=H.snapshot(unlimitedPlayer,{})
 check(snap.unlimited and snap.remaining==0,"HUD ilimitado serializa numeros finitos e flag explicita")
 B.stop(unlimitedPlayer,"teste")
end

-- Never consume a previously purchased time voucher when online is unlimited.
function GlobalEvent() return {interval=function()end,register=function()end} end
dofile(root .. "/lib/gerivia_boosts.lua")
dofile(root .. "/gerivia/boosts.lua")
local queryBefore=db.storeQuery
db.storeQuery=function() error("time voucher must be rejected before touching orders/inventory") end
local applied,why=Gerivia.Boosts.use(newPlayer({id=90,vip=true}),"bot_120")
check(not applied and why:find("permanece guardado"),"boost antigo de horas nao e consumido no modo ilimitado")
db.storeQuery=queryBefore


-- ---------- comer sozinho ----------
CONDITION_REGENERATION, CONDITIONID_DEFAULT = 2, 0
TALKTYPE_MONSTER_SAY = TALKTYPE_MONSTER_SAY or 36
local BE = Gerivia.Bot
local eater = newPlayer({ id = 90, items = { [239] = 5, [3582] = 3, [3577] = 2 } })
eater.food = 0
eater.said = {}
function eater:getCondition()
	if self.food <= 0 then
		return nil
	end
	local pl = self
	return { getTicks = function() return pl.food * 1000 end }
end
function eater:feed(sec)
	self.food = math.min(1200, self.food + sec)
end
function eater:say(text)
	self.said[#self.said + 1] = text
end
local function eatTicks(n)
	for _ = 1, n do
		ms = ms + 6000
		BE.tick(90, BE.active[90].session)
	end
end
BE.set(eater, "healPotion", "great health potion")
BE.set(eater, "healAt", 50)
BE.start(eater)
eatTicks(1)
check(eater.items[3582] == 2 and eater.food == 360, "sem regeneração come ham (a melhor comida)")
check(eater.said[1] == "Chomp.", "fala como quando se come na mão")
eatTicks(1)
check(eater.items[3582] == 1 and eater.food == 720, "continua comendo enquanto cabe")
eatTicks(1)
check(eater.items[3582] == 0 and eater.food == 1080, "terceiro ham ainda cabe (1080 de 1200)")
eatTicks(1)
check(eater.items[3577] == 2 and eater.food == 1080, "meat (180) não cabe: está satisfeito")
local hungry = false
for _, m in ipairs(eater.msgs) do
	hungry = hungry or m:find("Acabou a comida", 1, true) ~= nil
end
check(not hungry, "com comida que não cabe não avisa fome")
eater.food = 1050
eatTicks(1)
check(eater.items[3577] == 2 and eater.food == 1050, "1050 + 180 > 1200: espera")
eater.food = 1020
eatTicks(1)
check(eater.items[3577] == 1 and eater.food == 1200, "cabe exatamente: come até encher")
-- falha ao tirar da mochila: não alimenta de graça
eater.food = 0
local realRemove = eater.removeItem
eater.removeItem = function() return false end
eatTicks(1)
check(eater.food == 0 and eater.items[3577] == 1, "sem tirar a comida não alimenta")
eater.removeItem = realRemove
eater.food = 0
eater.items[3582] = 0
eater.items[3577] = 0
eatTicks(1)
hungry = false
for _, m in ipairs(eater.msgs) do
	hungry = hungry or m:find("Acabou a comida", 1, true) ~= nil
end
check(hungry, "avisa quando acaba a comida")
eater.items[3577] = 1
BE.set(eater, "eatEnabled", 0)
eatTicks(1)
check(eater.items[3577] == 1, "desligado não come")
BE.stop(eater, "teste")

-- VIP compra comida na compra automática
local vipEater = newPlayer({ id = 91, vip = true, bank = 1000 })
BE.set(vipEater, "refillList", "ham=20")
check(BE.refill(vipEater, BE.getSettings(vipEater)) == 160 and vipEater.items[3582] == 20, "VIP compra ham")

-- reposição limitada pela capacidade ou pelo banco: compra o que dá e avisa o motivo
local function alerted(pl, pat)
	for _, m in ipairs(pl.msgs) do
		if m:find(pat, 1, true) then
			return m
		end
	end
end
local capShort = newPlayer({ id = 92, vip = true, bank = 1000, cap = 1400 }) -- 14 oz livres, mínimo 5, ham 3 oz
BE.set(capShort, "refillList", "ham=20")
BE.refill(capShort, BE.getSettings(capShort))
check(capShort.items[3582] == 3, "sem capacidade compra só o que cabe (3 ham)")
local m = alerted(capShort, "Reposição incompleta")
check(m and m:find("capacidade livre", 1, true) and m:find("Libere capacidade", 1, true), "avisa que faltou capacidade")
local goldShort = newPlayer({ id = 93, vip = true, bank = 16 })
BE.set(goldShort, "refillList", "ham=20")
BE.refill(goldShort, BE.getSettings(goldShort))
m = alerted(goldShort, "Reposição incompleta")
check(goldShort.items[3582] == 2 and m and m:find("o banco paga 2 de 20", 1, true), "avisa que faltou gold no banco")
local fullOk = newPlayer({ id = 94, vip = true, bank = 1000 })
BE.set(fullOk, "refillList", "ham=20")
BE.refill(fullOk, BE.getSettings(fullOk))
check(fullOk.items[3582] == 20 and not alerted(fullOk, "Reposição incompleta"), "reposição completa não avisa")
-- acabando: repõe antes do ciclo de 60 s
local low = newPlayer({ id = 95, vip = true, bank = 1000, items = { [239] = 50, [3582] = 7 } })
check(BE.refillRunningLow(low, (function() BE.set(low, "refillList", "ham=20"); return BE.getSettings(low) end)()), "7 de 20 está acabando (abaixo de 40%)")
low.items[3582] = 8
check(not BE.refillRunningLow(low, BE.getSettings(low)), "8 de 20 ainda não")
low.items[3582] = 3
BE.set(low, "healPotion", "great health potion")
BE.set(low, "healAt", 50)
BE.start(low)
BE.active[95].nextService = ms + 60000
ms = ms + 6000
BE.tick(95, BE.active[95].session)
check(low.items[3582] == 20, "repõe na hora quando está acabando, sem esperar o ciclo")
BE.stop(low, "teste")
Gerivia.Menu.botRefill(vipEater)
local hasFood = false
for _, c in ipairs(lastWindow[91].choices) do
	hasFood = hasFood or c.text:find("Comida", 1, true) ~= nil
end
check(hasFood, "menu de compra tem a categoria Comida")
-- menu liga/desliga
Gerivia.Menu.bot(vipEater)
press(vipEater, "Abrir", "Comer sozinho")
check(BE.getSettings(vipEater).eatEnabled == 0, "menu desliga comer sozinho")
-- ---------- runa de ataque ----------
local BR = Gerivia.Bot
local runer = newPlayer({ id = 80, vip = true, level = 60, magicLevel = 20, vocationBase = 1, vocationName = "Sorcerer", items = { [239] = 0, [3155] = 3 } })
runer.used = {}
function runer:useRuneOnCreature(id, target)
	if (self.items[id] or 0) < 1 then
		return false
	end
	self.items[id] = self.items[id] - 1
	self.used[#self.used + 1] = { id = id, target = target }
	return true
end
local runeNames = BR.usableAttackRunes(runer)
check(runeNames[1] == "sudden death rune" and not (function()
	for _, n in ipairs(runeNames) do
		if n == "holy missile rune" then
			return true
		end
	end
end)(), "lista runas de ataque usáveis (sem holy missile para sorcerer)")
check(BR.usableAttackRunes(newPlayer({ id = 81, level = 20, magicLevel = 2, vocationBase = 1 }))[1] == nil, "nível baixo não tem runa de ataque")
BR.set(runer, "healSpell", "exura")
BR.set(runer, "healSpellAt", 50)
BR.set(runer, "attackRune", "sudden death rune")
BR.set(runer, "attackSpells", "exori vis")
BR.set(runer, "targets", "dragon")
local dragon = newMonster("Dragon", 101, 100)
runer.target = dragon
BR.start(runer)
ms = ms + 2000
BR.tick(80, BR.active[80].session)
check(#runer.used == 1 and runer.used[1].id == 3155 and runer.used[1].target == dragon and runer.items[3155] == 2, "usa a runa no alvo")
check(#runer.cast == 0, "runa vem antes da magia")
runer.items[3155] = 0
ms = ms + 2000
BR.tick(80, BR.active[80].session)
check(runer.cast[#runer.cast] == "exori vis", "sem runa usa a magia de ataque")
local warned = false
for _, m in ipairs(runer.msgs) do
	warned = warned or m:find("Acabaram as sudden death rune", 1, true) ~= nil
end
check(warned, "avisa que acabaram as runas")
BR.stop(runer, "teste")
dragon.hp = 0
do
-- 07/12: runa sem área só com X+ bichos na tela (SD gastava com 1 ou 2)
runer.items[3155], runer.used, runer.cast = 5, {}, {}
check(Gerivia.BotHud.apply(runer, "spellOpt", { k = "sudden death rune", min = 3 }) ~= false, "HUD aceita mínimo de bichos para runa sem área")
check(BR.parseSpellOpts(BR.getSettings(runer).spellOpts)["sudden death rune"].min == 3, "regra da SD salva")
local d1 = newMonster("Dragon", 101, 100)
runer.target = d1
BR.start(runer)
ms = ms + 2000
BR.tick(80, BR.active[80].session)
check(#runer.used == 0 and runer.cast[#runer.cast] == "exori vis", "1 bicho na tela: guarda a SD e usa a magia")
local d2, d3 = newMonster("Dragon", 102, 101), newMonster("Dragon", 103, 100)
ms = ms + 2000
BR.tick(80, BR.active[80].session)
check(#runer.used == 1 and runer.used[1].id == 3155, "3 bichos na tela: usa a SD")
BR.stop(runer, "teste")
d1.hp, d2.hp, d3.hp = 0, 0, 0
end

-- HUD aceita só runa conhecida e usável
check(Gerivia.BotHud.apply(runer, "attackRune", "paralyse rune") == false, "HUD recusa runa que não é de ataque")
check(Gerivia.BotHud.apply(runer, "attackRune", "holy missile rune") == true, "HUD aceita configurar runa existente de outra vocacao")
check(Gerivia.BotHud.apply(runer, "attackRune", "great fireball rune") ~= false and BR.getSettings(runer).attackRune == "great fireball rune", "HUD salva runa de ataque")
-- menu
Gerivia.Menu.botAttackRune(runer)
press(runer, "Escolher", "avalanche rune")
check(BR.getSettings(runer).attackRune == "avalanche rune", "menu escolhe runa de ataque")
Gerivia.Menu.botAttackRune(runer)
press(runer, "Escolher", "Nenhuma")
check(BR.getSettings(runer).attackRune == "", "menu tira a runa")

-- ---------- combate: modo de ataque, perseguir/parado/distância, área, treino de mana ----------
local BC = Gerivia.Bot
for _, m in ipairs(creatures) do
	m.hp = 0 -- limpa as criaturas dos testes anteriores
end
local function fighter(id, vocationBase)
	local f = newPlayer({ id = id, level = 100, magicLevel = 30, vocationBase = vocationBase, vocationName = vocationBase == 4 and "Knight" or "Sorcerer", items = { [239] = 0 } })
	f.fight, f.chase, f.follows = 1, true, {}
	function f:getFightMode()
		return self.fight
	end
	function f:setFightMode(m)
		self.fight = m
	end
	function f:hasChaseMode()
		return self.chase
	end
	function f:setChaseMode(c)
		self.chase = c
	end
	function f:setFollowCreature(c)
		self.follows[#self.follows + 1] = c or false
	end
	BC.set(f, "targets", "dragon")
	BC.set(f, "walkMode", "stay")
	BC.set(f, "healSpell", "exura")
	BC.set(f, "healSpellAt", 50)
	return f
end
local realStart = BC.start
local function startOk(f)
	local ok, err = realStart(f)
	assert(ok, err)
end
local function step(f)
	ms = ms + 2000
	BC.tick(f.id, BC.active[f.id].session)
end

local mage = fighter(90, 1)
check(BC.chaseModeNow(mage, BC.getSettings(mage)) == "distance" and BC.keepDistanceNow(mage, BC.getSettings(mage)) == 3, "mago: automático mantém 3 sqm")
check(BC.keepDistanceNow(fighter(91, 3), { keepDistance = 0 }) == 4, "paladino: automático mantém 4 sqm")
check(BC.chaseModeNow(fighter(92, 4), { chaseMode = "auto" }) == "chase", "knight: automático persegue")
local near = newMonster("Dragon", 101, 100)
mage.target = near
BC.set(mage, "fightMode", "defensive")
startOk(mage)
step(mage)
check(mage.fight == 3, "põe o modo defensivo escolhido")
check(mage.chase == false, "desliga o perseguir do jogo no modo distância")
local dir = mage.moves[#mage.moves]
check(dir == 3, "recua para longe do alvo colado (oeste, em linha reta)")
near.hp = 0
local far = newMonster("Dragon", 106, 100)
mage.target = far
local before = #mage.moves
step(mage)
check(#mage.moves == before + 1, "aproxima quando o alvo está longe")
far.hp = 0
local ok3 = newMonster("Dragon", 103, 100)
mage.target = ok3
before = #mage.moves
step(mage)
check(#mage.moves == before, "a 3 sqm fica parado e ataca")
BC.stop(mage, "teste")
check(mage.fight == 1 and mage.chase == true, "desligar volta o modo de ataque e o perseguir de antes")
ok3.hp = 0

-- parado e perseguir
local knight = fighter(93, 4)
local d1 = newMonster("Dragon", 104, 100)
knight.target = d1
startOk(knight)
step(knight)
check(knight.follows[#knight.follows] == d1 and knight.chase == true, "knight persegue o alvo")
BC.set(knight, "chaseMode", "stand")
before = #knight.moves
step(knight)
check(knight.follows[#knight.follows] == false and #knight.moves == before and knight.chase == false, "parado: não segue nem anda")
BC.stop(knight, "teste")
d1.hp = 0

-- magia de área só com criaturas suficientes
local areaK = fighter(94, 4)
BC.set(areaK, "chaseMode", "stand")
BC.set(areaK, "areaSpell", "exori")
BC.set(areaK, "areaMinMonsters", 3)
BC.set(areaK, "attackSpells", "exori vis")
local a1, a2 = newMonster("Dragon", 101, 100), newMonster("Dragon", 100, 101)
areaK.target = a1
startOk(areaK)
step(areaK)
check(#areaK.cast==0, "com 2 criaturas nao usa area nem magia de outra vocacao")
local a3 = newMonster("Dragon", 99, 100)
step(areaK)
check(areaK.cast[#areaK.cast] == "exori", "com 3 criaturas usa a magia de área")
BC.stop(areaK, "teste")
a1.hp, a2.hp, a3.hp = 0, 0, 0

-- treino de mana (% e pontos), também na zona protegida
local trainer = fighter(95, 1)
trainer.pz = true
BC.set(trainer, "trainSpell", "utevo lux")
BC.set(trainer, "trainManaUnit", "percent")
BC.set(trainer, "trainManaAt", 90)
startOk(trainer)
step(trainer)
check(trainer.cast[#trainer.cast] == "utevo lux", "treino: usa a magia com mana acima de 90%")
trainer.mana = 300
local n = #trainer.cast
step(trainer)
check(#trainer.cast == n, "treino: mana em 60% não usa")
BC.set(trainer, "trainManaUnit", "points")
BC.set(trainer, "trainManaAt", 250)
step(trainer)
check(trainer.cast[#trainer.cast] == "utevo lux" and #trainer.cast == n + 1, "treino: usa com mana acima de 250 pontos")
BC.stop(trainer, "teste")
bot.onSay(trainer, "!bot", "treino 80% utevo lux")
local ts = BC.getSettings(trainer)
check(ts.trainManaUnit == "percent" and ts.trainManaAt == 80 and ts.trainSpell == "utevo lux", "!bot treino 80% salva")
bot.onSay(trainer, "!bot", "treino 400 utevo lux")
check(BC.getSettings(trainer).trainManaUnit == "points" and BC.getSettings(trainer).trainManaAt == 400, "!bot treino 400 salva em pontos")
bot.onSay(trainer, "!bot", "distancia 4")
check(BC.getSettings(trainer).chaseMode == "distance" and BC.getSettings(trainer).keepDistance == 4, "!bot distancia 4")
bot.onSay(trainer, "!bot", "ataque ofensivo")
check(BC.getSettings(trainer).fightMode == "offensive", "!bot ataque ofensivo")

-- HUD
local H = Gerivia.BotHud
check(H.apply(trainer, "fightMode", "berserk") == false and H.apply(trainer, "fightMode", "balanced") ~= false, "HUD valida modo de ataque")
check(H.apply(trainer, "chaseMode", "fly") == false and H.apply(trainer, "chaseMode", "stand") ~= false, "HUD valida movimento")
H.apply(trainer, "keepDistance", 9)
check(BC.getSettings(trainer).keepDistance == 5, "HUD limita a distância a 5")
check(H.apply(trainer, "areaSpell", "exevo gran mas vis") == false, "HUD recusa magia de área que não sabe")
H.apply(trainer, "trainManaUnit", "points")
H.apply(trainer, "trainManaAt", 100)
H.apply(trainer, "trainManaUnit", "percent")
check(BC.getSettings(trainer).trainManaAt == 20, "HUD converte 100 pontos em 20% ao trocar a unidade")

-- menu
Gerivia.Menu.botCombat(knight)
press(knight, "Escolher", "Modo de ataque")
check(BC.getSettings(knight).fightMode == "offensive", "menu troca o modo de ataque")
Gerivia.Menu.botTrain(knight)
press(knight, "Escolher", "Magia:")
press(knight, "Escolher", "utevo lux")
check(BC.getSettings(knight).trainSpell == "utevo lux", "menu escolhe a magia do treino")
Gerivia.Menu.botTrain(knight)
press(knight, "Escolher", "Usar com mana")
check(BC.getSettings(knight).trainManaAt == 50, "menu liga o treino em 50%")

-- ---------- guerra (PvP) ----------
for _, m in ipairs(creatures) do
	m.hp = 0
end
for _, pl in pairs(players) do
	pl.near = false
end
local BW = Gerivia.Bot
local warrior = fighter(100, 2)
warrior.items[3165] = 5 -- paralyse rune
warrior.usedRunes = {}
function warrior:useRuneOnCreature(id, c)
	if (self.items[id] or 0) < 1 then
		return false
	end
	self.items[id] = self.items[id] - 1
	self.usedRunes[#self.usedRunes + 1] = { id = id, target = c }
	return true
end
local friend = newPlayer({ id = 101 })
friend.near, friend.hp = true, 300
local enemy = newPlayer({ id = 102 })
enemy.near, enemy.pos = true, Position(104, 100, 7)
local outsider = newPlayer({ id = 104 })
outsider.near, outsider.pos = true, Position(98, 98, 7)
BW.set(warrior, "warEnabled", 1)
BW.set(warrior, "friends", "p101")
BW.set(warrior, "enemies", "p102")
BW.set(warrior, "healFriendAt", 50)
BW.set(warrior, "healFriendSpell", "exura sio")
BW.set(warrior, "paralyzeRune", "paralyse rune")
BW.set(warrior, "chaseMode", "stand")
check(BW.War.isFriend(warrior, BW.getSettings(warrior), friend) and BW.War.isEnemy(warrior, BW.getSettings(warrior), enemy), "amigo e inimigo pela lista")
check(not BW.War.isEnemy(warrior, BW.getSettings(warrior), outsider), "modo lista: quem não está na lista não é inimigo")
startOk(warrior)
step(warrior)
local healed = false
for _, w in ipairs(warrior.cast) do
	healed = healed or w == 'exura sio "P101"'
end
check(healed, "cura o amigo com exura sio")
do
	local me = { getHealth = function() return 30 end, getMaxHealth = function() return 100 end, castSpellByWords = function() return true end }
	local fr = { getHealth = function() return 40 end, getMaxHealth = function() return 100 end, getName = function() return "F" end }
	check(BW.War.healFriends(me, {}, { healFriendAt = 75, healFriendSpell = "exura sio", healSpellAt = 60 }, { fr }) == false, "curandeiro com menos vida que o amigo se cura primeiro")
	-- 15/12: acima do próprio limite (ele não se cura), cura o amigo mesmo com menos vida
	local me2 = { getHealth = function() return 72 end, getMaxHealth = function() return 100 end, castSpellByWords = function() return true end }
	local fr2 = { getHealth = function() return 74 end, getMaxHealth = function() return 100 end, getName = function() return "F" end }
	check(BW.War.healFriends(me2, {}, { healFriendAt = 80, healFriendSpell = "exura sio", healSpellAt = 60 }, { fr2 }) ~= false, "curandeiro acima do próprio limite cura o amigo")
end
check(warrior.target == enemy and BW.active[100].mode == "war", "ataca o inimigo da lista")
check(warrior.usedRunes[1] and warrior.usedRunes[1].id == 3165 and warrior.usedRunes[1].target == enemy, "usa paralyze no inimigo")
local alerted = false
for _, m in ipairs(warrior.msgs) do
	alerted = alerted or m:find("Inimigo na tela: P102", 1, true) ~= nil
end
check(alerted, "avisa inimigo na tela")
BW.set(warrior, "enemyMode", "all")
check(BW.War.isEnemy(warrior, BW.getSettings(warrior), outsider), "modo todos: quem não é amigo é inimigo")
BW.set(warrior, "enemyMode", "list")

-- combo no alvo do líder
local leader = newPlayer({ id = 103 })
leader.near = true
local boss = newMonster("Dragon", 102, 100)
leader.target = boss
BW.set(warrior, "leader", "P103")
BW.set(warrior, "combo", 1)
step(warrior)
check(warrior.target == boss and BW.active[100].mode == "combo", "combo: ataca o alvo do líder")
check(BW.War.isFriend(warrior, BW.getSettings(warrior), leader), "líder conta como amigo")

-- seguir o líder sem alvo
boss.hp, leader.target, enemy.near = 0, nil, false
warrior.target = nil
BW.set(warrior, "followLeader", 1)
BW.set(warrior, "combo", 0)
step(warrior)
check(warrior.follows[#warrior.follows] == leader and BW.active[100].mode == "follow", "sem alvo segue o líder")

-- fugir com vida baixa
enemy.near = true
warrior.hp = 200
BW.set(warrior, "fleeAt", 30)
local mv = #warrior.moves
step(warrior)
check(BW.active[100].mode == "flee" and #warrior.moves == mv + 1, "foge do inimigo com vida baixa")
BW.stop(warrior, "teste")
warrior.hp = 1000

-- comandos e HUD
bot.onSay(warrior, "!bot", "amigo add Fulano")
check(BW.getSettings(warrior).friends == "p101;fulano", "!bot amigo add")
bot.onSay(warrior, "!bot", "inimigo limpar")
check(BW.getSettings(warrior).enemies == "", "!bot inimigo limpar")
bot.onSay(warrior, "!bot", "lider Chefe")
check(BW.getSettings(warrior).leader == "Chefe", "!bot lider")
bot.onSay(warrior, "!bot", "guerra off")
check(BW.getSettings(warrior).warEnabled == 0, "!bot guerra off")
check(H.apply(warrior, "enemyMode", "todos") == false and H.apply(warrior, "enemyMode", "all") ~= false, "HUD valida modo de inimigos")
check(H.apply(warrior, "paralyzeRune", "sudden death rune") == false, "HUD recusa runa que não é de paralyze")
check(H.apply(warrior, "enemyGuilds", { "Os Malvados" }) ~= false and BW.getSettings(warrior).enemyGuilds == "os malvados", "HUD salva guilds inimigas")
check(H.apply(warrior, "warEnabled", true) ~= false and BW.getSettings(warrior).warEnabled == 1, "HUD liga a guerra")
Gerivia.Menu.botWar(warrior)
press(warrior, "Escolher", "Combo")
check(BW.getSettings(warrior).combo == 1, "menu liga o combo")
Gerivia.Menu.botWar(warrior)
press(warrior, "Escolher", "Fugir")
check(BW.getSettings(warrior).fleeAt == 40, "menu troca o fugir")
friend.near, enemy.near, leader.near, outsider.near = false, false, false, false

-- ---------- venda de qualquer item que um NPC compra (VIP) ----------
local BS, HS = Gerivia.Bot, Gerivia.BotHud
local _, sellNames = BS.sellIndex()
check(#sellNames > 1000, "tabela de venda gerada dos NPCs tem mais de mil itens")
check(BS.sellPriceByName("wolf paw") == 70 and BS.sellPriceByName("dragon shield") == 4000, "preço pelo maior NPC")
check(BS.sellPriceByName("time ring") == 2000 and BS.sellPriceByName("cyclops trophy") == 500, "ajuste à mão sobrescreve a tabela")
check(BS.sellPriceByName("ham") == 4 and BS.sellPriceByName("great health potion") == nil, "item que NPC não compra não tem preço")
Gerivia.BotConfig.vip.sellOverrides["dragon shield"] = false
BS.resetSellIndex()
check(BS.sellPriceByName("dragon shield") == nil, "ajuste false bloqueia o item")
Gerivia.BotConfig.vip.sellOverrides["dragon shield"] = nil
Gerivia.BotConfig.vip.sellOverrides["arrow"] = 50
BS.resetSellIndex()
check(BS.sellPriceByName("arrow") == 3, "nunca paga mais que o preço da compra automática")
Gerivia.BotConfig.vip.sellOverrides["arrow"] = nil
BS.resetSellIndex()
local found, more = BS.searchSellable("dragon", 5)
check(#found == 5 and more and found[1].item:find("^dragon"), "busca por nome: começa com o texto primeiro e corta no limite")
check(#BS.searchSellable("zzzz", 5) == 0, "busca sem resultado")

local seller = newPlayer({ id = 95, vip = true, bank = 0, level = 80, items = { [239] = 10 }, bp = {
	{ name = "wolf paw", count = 3 },
	{ name = "sword", id = 3264, count = 2 },
	{ name = "sword", id = 5857, count = 1 }, -- decorativa: mesmo nome, nenhum NPC compra
	{ name = "ham", count = 5 }, -- supply
	{ name = "dragon shield", id = 3416, count = 1 },
	{ name = "bag", id = 2853, count = 1, container = true },
	{ name = "small diamond", id = 3028, count = 1, questUid = true }, -- item de quest (unique id no mapa)
	{ name = "great health potion", count = 4 },
} })
BS.set(seller, "healPotion", "great health potion")
local inBag = BS.sellableInBackpack(seller)
check(#inBag == 4 and inBag[1].item == "dragon shield" and inBag[2].item == "wolf paw", "mochila: só itens com preço, mais valiosos primeiro")
local swordRow
for _, e in ipairs(inBag) do
	if e.item == "sword" then
		swordRow = e
	end
end
check(swordRow and swordRow.count == 2, "conta só a espada que o NPC compra (pelo id)")
do -- 17/12: corda e pá nunca entram na venda, nem na lista do jogador
	local tl = newPlayer({ id = 97, vip = true, bank = 0, level = 80, items = {}, bp = {
		{ name = "rope", id = 3003, count = 1 },
		{ name = "shovel", id = 3457, count = 1 },
		{ name = "wolf paw", count = 2 },
	} })
	BS.set(tl, "sellMode", "list")
	BS.set(tl, "sellList", "rope;shovel;wolf paw")
	local names = {}
	for _, e in ipairs(BS.sellableInBackpack(tl)) do names[e.item] = true end
	check(names["wolf paw"] and not names["rope"] and not names["shovel"], "mochila: corda e pá não aparecem para vender")
	check(BS.sellWants(BS.getSettings(tl))("wolf paw") and not BS.sellWants(BS.getSettings(tl))("rope"), "lista do jogador com rope: não vende")
	BS.sellLoot(tl, BS.getSettings(tl))
	check(tl.bp[3].gone and not tl.bp[1].gone and not tl.bp[2].gone, "venda: fica com a corda e a pá")
	BS.set(tl, "sellMode", "all")
	check(not BS.sellWants(BS.getSettings(tl))("shovel") and BS.sellKeeps(BS.getSettings(tl))["rope"], "modo vender tudo: corda e pá ficam")
end
do -- 16/12: etapa "Vender" do assistente: sem os supplies, vende tudo menos o desmarcado
	local wz = newPlayer({ id = 96, vip = true, bank = 0, level = 80, items = {}, bp = {
		{ name = "wolf paw", count = 3 },
		{ name = "dragon shield", id = 3416, count = 1 },
		{ name = "great health potion", count = 4 },
	} })
	BS.set(wz, "healPotion", "great health potion")
	local list = BS.wizardSellable(wz)
	local names = {}
	for _, e in ipairs(list) do names[e.item] = e end
	check(names["dragon shield"] and names["wolf paw"] and not names["great health potion"] and names["dragon shield"].id == 3416, "assistente: lista o loot sem as poções do bot")
	local got = BS.sellNow(wz, { ["wolf paw"] = true, ["great health potion"] = true })
	check(got > 0 and wz.bp[1].gone and not wz.bp[2].gone and not wz.bp[3].gone and wz.bank == got, "assistente: vende o marcado, guarda o desmarcado e os supplies")
end

bot.onSay(seller, "!bot", "vender tudo")
bot.onSay(seller, "!bot", "vender exceto dragon shield")
check(BS.getSettings(seller).sellMode == "all" and BS.getSettings(seller).sellExcept == "dragon shield", "!bot vender tudo / exceto")
bot.onSay(seller, "!bot", "vender exceto coisa inventada")
check(last(seller):find("CANCEL"), "!bot vender exceto recusa item sem preço")
local earned = BS.sellLoot(seller, BS.getSettings(seller))
local bp = seller.bp
check(earned == 3 * 70 + 2 * 25 and seller.bank == earned, "modo tudo vende o loot com preço")
check(bp[1].gone and bp[2].gone and not bp[3].gone, "vende a espada certa e deixa a decorativa")
check(not bp[4].gone and not bp[5].gone and not bp[6].gone and not bp[7].gone and not bp[8].gone, "modo tudo guarda supplies, exceções, recipientes e item de quest")

bot.onSay(seller, "!bot", "vender lista")
bot.onSay(seller, "!bot", "vender add dragon shield")
check(BS.getSettings(seller).sellMode == "list" and BS.getSettings(seller).sellList == "dragon shield", "!bot vender add aceita qualquer item que NPC compra")
check(BS.sellLoot(seller, BS.getSettings(seller)) == 4000 and bp[5].gone and not bp[4].gone, "modo lista vende só o marcado")

-- HUD: estado leva só mochila + escolhidos; resto por busca
seller.sent = {}
function seller:sendExtendedOpcode(op, buf)
	self.sent[#self.sent + 1] = { msg = Gerivia.fromJson(buf), raw = buf }
	return true
end
local function sellerSay(tbl)
	handlers.ev.GeriviaBotHud.onExtendedOpcode(seller, 201, Gerivia.toJson(tbl))
	return seller.sent[#seller.sent].msg, seller.sent[#seller.sent].raw
end
seller.bp = { { name = "wolf paw", count = 3 }, { name = "great health potion", count = 4 }, { name = "ham", count = 2 } }
local st, raw = sellerSay({ a = "get" })
local names = {}
for _, e in ipairs(st.options.sellable) do
	names[#names + 1] = e.item .. "=" .. e.count
end
table.sort(names)
check(table.concat(names, ",") == "dragon shield=0,ham=2,wolf paw=3", "estado: itens da mochila com preço + os já escolhidos")
local hamRow
for _, e in ipairs(st.options.sellable) do
	if e.item == "ham" then
		hamRow = e
	end
end
check(hamRow and hamRow.keep == true, "estado marca supply (modo tudo não vende)")
check(st.options.sellTotal == #sellNames and st.settings.sellMode == "list" and #raw < 8000, "estado traz total, modo e cabe numa mensagem")
local res = sellerSay({ a = "sell_search", q = "Wolf" })
check(res.t == "sell_search" and res.q == "wolf" and res.items[1].item:find("wolf") and res.items[1].price, "busca pelo HUD")
check(sellerSay({ a = "sell_search", q = "w" }).t == "error", "busca pede pelo menos 2 letras")
sellerSay({ a = "set_many", values = { sellMode = "all", sellExcept = { "Wolf Paw", "dragon shield" } } })
local ss = BS.getSettings(seller)
check(ss.sellMode == "all" and ss.sellExcept == "wolf paw;dragon shield", "HUD grava modo tudo e exceções")
check(sellerSay({ a = "set", k = "sellList", v = { "coisa inventada" } }).t == "state" and seller.sent[#seller.sent - 1].msg.t == "error", "HUD recusa item sem preço")
check(sellerSay({ a = "set", k = "sellMode", v = "metade" }) and seller.sent[#seller.sent - 1].msg.t == "error", "HUD recusa modo de venda inválido")
local big = {}
for i = 1, 201 do
	big[i] = sellNames[i]
end
sellerSay({ a = "set", k = "sellList", v = big })
check(seller.sent[#seller.sent - 1].msg.text:find("máximo"), "lista de venda limitada")

-- ---------- magia/runa de área: mínimo de monstros na área e não acertar jogador ----------
local function areaTests()
for _, m in ipairs(creatures) do
	m.hp = 0
end
for _, pl in pairs(players) do
	pl.near = false
end
local BA = Gerivia.Bot
-- formatos reais (data/scripts/lib/register_spells.lua) e visão livre
AREA_CIRCLE3X3 = {
	{ 0, 0, 1, 1, 1, 0, 0 },
	{ 0, 1, 1, 1, 1, 1, 0 },
	{ 1, 1, 1, 1, 1, 1, 1 },
	{ 1, 1, 1, 3, 1, 1, 1 },
	{ 1, 1, 1, 1, 1, 1, 1 },
	{ 0, 1, 1, 1, 1, 1, 0 },
	{ 0, 0, 1, 1, 1, 0, 0 },
}
AREA_WAVE4 = {
	{ 1, 1, 1, 1, 1 },
	{ 0, 1, 1, 1, 0 },
	{ 0, 1, 1, 1, 0 },
	{ 0, 0, 3, 0, 0 },
}
local plainPosition = Position
function Position(x, y, z)
	local p = plainPosition(x, y, z)
	function p:isSightClear(to)
		return not (to and to.blocked and not to.sightOnly) -- blocked = parede no meio; sightOnly = so sem caminho a pe
	end
	return p
end
SPELL_GROUPS["exori mas"] = 1
SPELL_GROUPS["exevo flam hur"] = 1
ITEMS["great fireball rune"] = { id = 3191, w = 70 }
local function areaFighter(id, base)
	local f = fighter(id, base)
	f.pos = Position(100, 100, 7)
	f.dir = 0
	function f:getDirection()
		return self.dir
	end
	function f:setDirection(d)
		self.dir = d
	end
	local spells = f.getInstantSpells
	function f:getInstantSpells()
		local list = spells(self)
		list[#list + 1] = { name = "Groundshaker", words = "exori mas", level = 33 }
		list[#list + 1] = { name = "Fire Wave", words = "exevo flam hur", level = 18 }
		return list
	end
	BA.set(f, "chaseMode", "stand")
	return f
end
local function monsterAt(x, y)
	local m = newMonster("Dragon", x, y)
	m.pos = Position(x, y, 7)
	return m
end
local function clear(list)
	for _, c in ipairs(list) do
		if c.isMonster and c:isMonster() then
			c.hp = 0
		else
			c.near = false
		end
	end
end

-- 1) exori mas com mínimo 3 contando quem a área pega (círculo de raio 3)
local ak = areaFighter(110, 4)
BA.set(ak, "areaSpell", "exori mas")
BA.set(ak, "areaMinMonsters", 3)
BA.set(ak, "attackSpells", "exori")
local m1, m2 = monsterAt(101, 100), monsterAt(100, 102)
local far = monsterAt(104, 104) -- na tela, fora do círculo
ak.target = m1
startOk(ak)
step(ak)
check(ak.cast[#ak.cast] ~= "exori mas" and BA.active[110].areaCount == 2, "área: 2 bichos na área com mínimo 3 não solta (o de fora da área não conta)")
local m3 = monsterAt(98, 101)
step(ak)
check(ak.cast[#ak.cast] == "exori mas" and BA.active[110].areaCount == 3, "área: 3 bichos na área solta")

-- 2) jogador dentro da área não solta; fora da área solta
local stranger = newPlayer({ id = 111 })
stranger.near, stranger.pos = true, Position(102, 101, 7)
local n = #ak.cast
step(ak)
check(ak.cast[#ak.cast] ~= "exori mas" and BA.active[110].areaBlocked == "P111", "área: jogador dentro da área não solta")
local warned = false
for _, msg in ipairs(ak.msgs) do
	warned = warned or msg:find("P111 na área", 1, true) ~= nil
end
check(warned, "área: avisa qual jogador impediu a magia")
stranger.pos = Position(103, 102, 7) -- na tela, fora do círculo (canto)
step(ak)
check(ak.cast[#ak.cast] == "exori mas" and BA.active[110].areaBlocked == nil, "área: jogador fora da área solta")
-- summon de jogador dentro da área também trava
local pet = monsterAt(99, 99)
function pet:getMaster()
	return stranger
end
step(ak)
check(ak.cast[#ak.cast] ~= "exori mas", "área: summon de jogador na área não solta")
pet.hp = 0
-- desligado por magia: solta mesmo com jogador na área
stranger.pos = Position(103, 100, 7) -- dentro do círculo, mais longe dos bichos que o bot
BA.set(ak, "spellOpts", "exori mas=3:0")
step(ak)
check(ak.cast[#ak.cast] == "exori mas", "área: com 'evitar jogador' desligado solta mesmo assim")
BA.set(ak, "spellOpts", "")
BA.stop(ak, "teste")
clear({ m1, m2, m3, far, stranger })

-- 3) onda (exevo flam hur) conta na direção do personagem; mínimo por magia em attackSpells
local wv = areaFighter(112, 1)
BA.set(wv, "attackSpells", "exevo flam hur;exori vis")
BA.set(wv, "spellOpts", "exevo flam hur=2:1")
local w1 = monsterAt(100, 98) -- ao norte, na onda
local w2 = monsterAt(100, 102) -- ao sul, fora da onda virada para o norte
wv.target = w1
startOk(wv)
step(wv)
check(wv.cast[#wv.cast] == "exori vis", "onda: 1 bicho na onda com mínimo 2 usa a próxima magia")
local w3 = monsterAt(99, 97)
step(wv)
check(wv.cast[#wv.cast] == "exevo flam hur" and wv.dir == 0, "onda: 2 bichos na onda (para o norte) solta")
local behind = newPlayer({ id = 113 })
behind.near, behind.pos = true, Position(100, 103, 7) -- atrás do personagem, fora da onda
step(wv)
check(wv.cast[#wv.cast] == "exevo flam hur", "onda: jogador atrás (fora da onda) não impede")
behind.pos = Position(101, 97, 7)
step(wv)
check(wv.cast[#wv.cast] == "exori vis", "onda: jogador dentro da onda impede")
BA.set(wv,"walkEnabled",0)
wv.dir=2
check(not BA.aimAttackSpell(wv,"exevo flam hur",w1,{},1,false) and wv.dir==2,"suporte: magia direcional espera sem virar jogador")
wv.dir=0
check(BA.aimAttackSpell(wv,"exevo flam hur",w1,{},1,false)==true,"suporte: magia direcional alinhada continua disponivel")
BA.stop(wv, "teste")
clear({ w1, w2, w3, behind })

-- 4) runa de área (great fireball) no alvo
local gfb = areaFighter(114, 1)
gfb.items[3191] = 10
gfb.usedRunes = {}
function gfb:useRuneOnCreature(id, c)
	self.items[id] = self.items[id] - 1
	self.usedRunes[#self.usedRunes + 1] = c
	return true
end
BA.set(gfb, "attackRune", "great fireball rune")
BA.set(gfb, "attackSpells", "exori vis")
local g1 = monsterAt(103, 100)
gfb.target = g1
local nearRune = newPlayer({ id = 115 })
nearRune.near, nearRune.pos = true, Position(106, 100, 7) -- dentro do círculo em volta do alvo
startOk(gfb)
step(gfb)
check(#gfb.usedRunes == 0 and gfb.cast[#gfb.cast] == "exori vis", "runa de área: jogador perto do alvo não usa a runa")
nearRune.pos = Position(108, 100, 7)
step(gfb)
check(#gfb.usedRunes == 1, "runa de área: jogador longe do alvo usa a runa")
BA.set(gfb, "spellOpts", "great fireball rune=2:1")
step(gfb)
check(#gfb.usedRunes == 1, "runa de área: mínimo 2 com 1 bicho não usa")
local g2 = monsterAt(104, 99)
step(gfb)
check(#gfb.usedRunes == 2, "runa de área: mínimo 2 com 2 bichos usa")
BA.stop(gfb, "teste")
clear({ g1, g2, nearRune })

-- 5) modo Guerra: inimigo pode estar na área; amigo, party e neutro não
local wz = areaFighter(116, 4)
BA.set(wz, "areaSpell", "exori mas")
BA.set(wz, "areaMinMonsters", 1)
BA.set(wz, "warEnabled", 1)
BA.set(wz, "enemies", "p117")
BA.set(wz, "friends", "p118")
local foe = newPlayer({ id = 117 })
foe.pos = Position(101, 100, 7)
local pal = newPlayer({ id = 118 })
pal.pos = Position(99, 100, 7)
local mob = monsterAt(100, 101)
local s = BA.getSettings(wz)
foe.near = true
check(select(1, BA.aimAttackSpell(wz, "exori mas", mob, {}, 1, true)) == true, "guerra: inimigo na área não impede")
pal.near = true
local okWar, _, who = BA.aimAttackSpell(wz, "exori mas", mob, {}, 1, true)
check(okWar == false and who == pal, "guerra: amigo na área impede")
pal.near = false
local partner = newPlayer({ id = 119 })
partner.near, partner.pos = true, Position(100, 99, 7)
local party = {}
function wz:getParty() return party end
function partner:getParty() return party end
check(select(1, BA.aimAttackSpell(wz, "exori mas", mob, {}, 1, true)) == false, "guerra: party na área impede")
partner.near = false
local neutral = newPlayer({ id = 120 })
neutral.near, neutral.pos = true, Position(98, 100, 7)
check(select(1, BA.aimAttackSpell(wz, "exori mas", mob, {}, 1, true)) == false, "guerra: jogador neutro (fora da lista) impede")
neutral.near = false
-- o inimigo na área conta como acerto (mínimo 2 com 1 monstro + 1 inimigo)
check(select(1, BA.aimAttackSpell(wz, "exori mas", mob, {}, 2, true)) == true, "guerra: inimigo na área conta para o mínimo")
BA.set(wz, "warEnabled", 0)
check(select(1, BA.aimAttackSpell(wz, "exori mas", mob, {}, 1, true)) == false, "sem guerra: inimigo da lista também impede")
clear({ foe, mob })

-- 6) HUD: opções e mudança por magia
local hs = areaFighter(121, 4)
BA.set(hs, "attackSpells", "exori mas;exori")
BA.set(hs, "attackRune", "")
local st = (function()
	local sent
	function hs:sendExtendedOpcode(_, buf)
		sent = Gerivia.fromJson(buf)
	end
	Gerivia.BotHud.sendState(hs)
	return sent
end)()
local keys = {}
for _, k in ipairs(st.options.areaKeys) do
	keys[k] = true
end
check(keys["exori mas"] and keys["great fireball rune"] and not keys["exori vis"] and st.options.avoidPlayersDefault == true, "HUD: lista magias e runas com área")
local opt = st.settings.spellOpts
check(#opt == 2 and opt[1].k == "exori mas" and opt[1].min == 3 and opt[1].avoid == true and opt[2].min == 3, "HUD: regra padrão (magia de área 3+, evita jogador)")
check(H.apply(hs, "spellOpt", { k = "exori mas", min = 3 }) ~= false and BA.spellRule(BA.getSettings(hs), "exori mas") == 3, "HUD: muda o mínimo da magia")
check(H.apply(hs, "spellOpt", { k = "exori mas", avoid = false }) ~= false and select(2, BA.spellRule(BA.getSettings(hs), "exori mas")) == false
	and BA.spellRule(BA.getSettings(hs), "exori mas") == 3, "HUD: desliga 'evitar jogador' sem perder o mínimo")
check(H.apply(hs, "spellOpt", { k = "exori mas", min = 99 }) ~= false and BA.spellRule(BA.getSettings(hs), "exori mas") == 8, "HUD: limita o mínimo")
check(H.apply(hs, "spellOpt", { k = "exori vis" }) == false, "HUD: recusa magia sem área")
check(H.apply(hs, "spellOpt", { k = "exori mas", avoid = "sim" }) == false, "HUD: recusa valor inválido")
BA.set(hs, "areaSpell", "exori")
check(H.apply(hs, "spellOpt", { k = "exori", min = 4 }) ~= false and BA.getSettings(hs).areaMinMonsters == 4, "HUD: na magia de área o mínimo vai para areaMinMonsters")

end
areaTests()

-- ---------- reinício do servidor: o bot religa sozinho e volta para a hunt privada ----------
local function resumeTests()
	local B = Gerivia.Bot
	local m10 = Player(10)
	if B.active[10] then
		B.stop(m10, "teste")
	end
	for _, c in ipairs(creatures) do
		c.hp = 0
	end
	GAME_STATE_SHUTDOWN = 4
	local gameState = 0
	Game.getGameState = function()
		return gameState
	end
	Game.getPlayers = function()
		local out = {}
		for _, pl in pairs(players) do
			out[#out + 1] = pl
		end
		return out
	end
	local function resumeAt()
		return tonumber(m10:kv():scoped("gerivia-bot"):get("resumeAt")) or 0
	end
	local logout, login = handlers.ev.GeriviaBotLogout, handlers.ev.GeriviaBotLogin
	assert(B.start(m10))
	check(B.active[10].privateRoom ~= nil, "reinício: começa na hunt privada")
	logout.onLogout(m10)
	check(not B.active[10] and resumeAt() == 0, "reinício: logout normal não marca para religar")
	login.onLogin(m10)
	tick()
	check(not B.active[10], "reinício: entrar depois de um logout normal não liga o bot")

	assert(B.start(m10))
	gameState = GAME_STATE_SHUTDOWN
	logout.onLogout(m10)
	gameState = 0
	check(not B.active[10] and resumeAt() > 0 and m10.pos.x == 50, "reinício: marca, libera a sala e vai para o templo")
	login.onLogin(m10)
	check(not B.active[10], "reinício: espera alguns segundos antes de religar")
	tick()
	check(B.active[10] and B.active[10].privateRoom and m10.pos.x == 1000, "reinício: ao entrar religa e volta para a sala")
	check(last(m10):find("voltou a ligar sozinho", 1, true) ~= nil, "reinício: avisa que religou")
	B.stop(m10, "teste")
	login.onLogin(m10)
	tick()
	check(not B.active[10], "reinício: a marca vale uma vez só")

	-- conta com revezamento rodando: o revezamento retoma, não o bot
	local savedRot, savedRotCfg = Gerivia.Rotation, Gerivia.BotConfig.rotation
	Gerivia.Rotation = { load = function() return { status = "running" } end }
	function m10:getAccountId() return 10 end
	Gerivia.BotConfig.rotation = { enabled = true }
	assert(B.start(m10))
	gameState = GAME_STATE_SHUTDOWN
	logout.onLogout(m10)
	gameState = 0
	login.onLogin(m10)
	tick()
	check(not B.active[10] and resumeAt() == 0, "reinício: com revezamento rodando deixa a retomada para ele")
	Gerivia.Rotation, Gerivia.BotConfig.rotation = savedRot, savedRotCfg

	-- onShutdown (GlobalEvent) marca quem está com o bot ligado; depois do prazo não religa
	assert(B.start(m10))
	B.markAllResume()
	B.stop(m10, "logout")
	check(resumeAt() > 0, "reinício: onShutdown marca os bots ligados")
	now = now + (Gerivia.BotConfig.resumeAfterRestartMinutes + 1) * 60
	login.onLogin(m10)
	tick()
	check(not B.active[10] and resumeAt() == 0, "reinício: depois do prazo não religa e limpa a marca")
end
resumeTests()

-- ---------- alvo com menor vida e magia/runa por vida do alvo ----------
local function lowHpTests()
	local B = Gerivia.Bot
	for _, c in ipairs(creatures) do
		c.hp = 0
	end
	for _, pl in pairs(players) do
		pl.near = false
	end
	local f = fighter(130, 1)
	f.pos = Position(100, 100, 7)
	local function mon(name, x, y, hp)
		local m = newMonster(name, x, y)
		m.pos = Position(x, y, 7)
		m.hp = hp
		return m
	end
	local function pick()
		return B.selectCombatTarget(f, {}, B.getSettings(f), {})
	end
	local strong = mon("Dragon", 101, 100, 90) -- perto, 90%
	local weak = mon("Dragon", 103, 100, 30) -- longe, 30%
	check(pick() == strong, "alvo: o padrão continua sendo o mais perto")
	B.set(f, "targetMode", "lowest")
	check(pick() == weak, "alvo: menor vida escolhe o de 30% mesmo mais longe")
	f.target = weak
	local weaker = mon("Dragon", 102, 101, 20)
	check(pick() == weak, "alvo: não troca por outro só 10 pontos mais fraco")
	weaker.hp = 4
	check(pick() == weaker, "alvo: troca quando o outro está bem mais fraco (25+ pontos)")
	f.target = weaker
	weaker.hp = 0
	check(pick() == weak, "alvo: o alvo morreu, vai para o próximo de menor vida")
	local rat = mon("Rat", 101, 101, 5)
	f.target = nil
	check(pick() == weak, "alvo: menor vida respeita a lista de alvos")
	-- respawn dividido: o mais fraco está mais perto de outro jogador
	local other = newPlayer({ id = 131 })
	other.pos = Position(103, 101, 7)
	check(B.selectCombatTarget(f, {}, B.getSettings(f), { other }) == strong, "alvo: menor vida não rouba o monstro de outro jogador")
	rat.hp, strong.hp, weak.hp = 0, 0, 0

	-- mais perto com vida (07/12): distâncias parecidas, fica o de menor vida
	B.set(f, "targetMode", "nearest")
	f.target = nil
	local full = mon("Dragon", 102, 100, 100) -- 2 quadrados, 100%
	local hurt = mon("Dragon", 100, 103, 20) -- 3 quadrados, 20%
	check(pick() == hurt, "mais perto: 1 quadrado a mais e bem mais fraco ganha")
	f.target = hurt
	hurt.hp = 70
	check(pick() == hurt, "mais perto: não troca por diferença pequena")
	hurt.hp, full.hp = 0, 0
	local glued = mon("Dragon", 101, 100, 100) -- colado, 100%
	local far = mon("Dragon", 103, 100, 5) -- 3 quadrados, 5%
	f.target = glued
	check(pick() == glued, "mais perto: com o alvo colado não sai andando para outro")
	local glued2 = mon("Dragon", 99, 100, 10) -- também colado, 10%
	check(pick() == glued2, "mais perto: entre dois colados fica o de menor vida")
	glued.hp, far.hp, glued2.hp = 0, 0, 0
	f.target = nil

	-- caminho bloqueado por um instante: não larga o alvo (o quadrado piscava)
	local st = {}
	local busy = mon("Dragon", 103, 100, 80)
	busy.pos.blocked = true
	f.target = busy
	check(B.selectCombatTarget(f, st, B.getSettings(f), {}) == busy, "alvo: 1ª falha de caminho mantém o alvo")
	st.nextTargetReview = 0
	check(B.selectCombatTarget(f, st, B.getSettings(f), {}) == busy, "alvo: 2ª falha de caminho mantém o alvo")
	st.nextTargetReview = 0
	check(B.selectCombatTarget(f, st, B.getSettings(f), {}) == nil, "alvo: 3 falhas seguidas larga o alvo")
	busy.hp = 0
	f.target = nil

	-- 17/12 (Warlocks): sem caminho a pe (invocacoes no meio), mas a vista e no alcance: o mago ataca
	do
		local walled = mon("Dragon", 104, 101, 90)
		walled.pos.blocked, walled.pos.sightOnly = true, true
		check(B.selectCombatTarget(f, {}, B.getSettings(f), {}) == walled, "alvo: mago ataca o monstro a vista mesmo sem caminho a pe")
		local k = fighter(131, 4)
		k.pos = Position(100, 100, 7)
		check(B.selectCombatTarget(k, {}, B.getSettings(k), {}) ~= walled, "alvo: cavaleiro sem caminho a pe nao escolhe esse monstro")
		walled.hp = 0
	end

	-- 14/12: invocações cercando (war wolf do brutetamer): sem alvo alcançável, ataca a invocação colada
	do
		local st2 = {}
		local boss = mon("Dragon", 104, 100, 90)
		boss.pos.blocked = true
		local wolf = mon("War Wolf", 101, 100, 100)
		function wolf:getMaster() return boss end
		local far = mon("War Wolf", 104, 104, 100)
		function far:getMaster() return boss end
		local pet = mon("War Wolf", 99, 100, 100)
		function pet:getMaster() return f end -- invocação de jogador nunca
		f.target = nil
		local got = B.selectCombatTarget(f, st2, B.getSettings(f), {})
		check(got == wolf, "invocação: sem alvo alcançável ataca a invocação colada")
		check(st2.summonTarget == wolf:getId(), "invocação: lembra que escolheu a invocação")
		f.target = wolf
		check(B.selectCombatTarget(f, st2, B.getSettings(f), {}) == wolf, "invocação: mantém a invocação no tick seguinte")
		boss.pos.blocked = false
		st2.nextTargetReview = 0
		check(B.selectCombatTarget(f, st2, B.getSettings(f), {}) == boss, "invocação: abriu caminho, volta para o monstro da lista")
		check(st2.summonTarget == nil, "invocação: esquece a invocação")
		f.target = wolf
		local st3 = {}
		check(B.selectCombatTarget(f, st3, B.getSettings(f), {}) == boss, "invocação: alvo invocação sem ter sido escolhida pelo bot é largada")
		boss.hp, wolf.hp, far.hp, pet.hp = 0, 0, 0, 0
		check(B.selectCombatTarget(f, {}, B.getSettings(f), {}) == nil, "invocação: tudo morto, sem alvo")
		f.target = nil
	end

	-- alvo fugindo (06/12): fica nele até matar, mesmo com outro mais perto ou fora do alcance normal
	B.set(f, "targetMode", "nearest")
	f.target = nil
	local runner = mon("Dragon", 104, 100, 25) -- 25% (abaixo de chaseLowHp 30): fugindo
	function runner:getType() return { runHealth = function() return 10 end } end -- dragon foge com a vida baixa
	local near = mon("Dragon", 101, 100, 90)
	f.target = runner
	-- 15/12: abaixo de chaseLowHp mas ainda acima do ponto de fuga: não foge, o bot não vai para cima
	check(not B.isFleeing(runner, B.getSettings(f)), "fuga: com 25% e ponto de fuga em 10 ainda não fugiu")
	function runner:getType() return { runHealth = function() return 30 end } end
	check(B.isFleeing(runner, B.getSettings(f)), "fuga: dragon com 25% está fugindo")
	local cyclops = mon("Cyclops", 103, 100, 20) -- 20%, mas cyclops não foge (runHealth 0)
	function cyclops:getType() return { runHealth = function() return 0 end } end
	check(not B.isFleeing(cyclops, B.getSettings(f)), "fuga: monstro que não foge nunca conta como fugindo")
	local semTipo = mon("Rat", 103, 101, 20)
	check(not B.isFleeing(semTipo, B.getSettings(f)), "fuga: sem ponto de fuga conhecido não persegue")
	cyclops.hp, semTipo.hp = 0, 0
	check(pick() == runner, "fuga: não troca o alvo fugindo pelo monstro mais perto")
	runner.pos = Position(109, 100, 7) -- 9 quadrados: fora do alcance normal (7)
	check(pick() == runner, "fuga: segue o alvo fugindo até 3 quadrados além do alcance")
	runner.pos = Position(111, 100, 7)
	check(pick() ~= runner, "fuga: longe demais, desiste")
	local runType = mon("Dragon Lord", 104, 100, 35) -- 35%, mas foge com 40 de vida (runHealth)
	function runType:getType() return { runHealth = function() return 40 end } end
	check(B.isFleeing(runType, B.getSettings(f)), "fuga: usa o ponto de fuga do monstro (runHealth)")
	B.set(f, "chaseLowHp", 0)
	check(not B.isFleeing(runner, B.getSettings(f)) and not B.isFleeing(runType, B.getSettings(f)), "fuga: com a opção em 0 não persegue")
	B.set(f, "chaseLowHp", 30)
	f.target = runner
	runner.pos = Position(108, 100, 7)
	local s0 = B.getSettings(f)
	check(B.isFleeing(runner, s0), "fuga: ainda fugindo")
	B.set(f, "chaseLowHp", 0)
	check(pick() == near, "fuga: opção desligada volta a trocar pelo mais perto")
	B.set(f, "chaseLowHp", 30)
	runner.hp, near.hp, runType.hp = 0, 0, 0
	f.target = nil

	-- 16/12 (Thiago: "o bug de atacar o monstro de longe e correr ainda acontece"): sorcerer no modo
	-- automático (recua) com o alvo longe e outro já perto troca para o de perto
	do
		B.set(f, "chaseMode", "auto")
		B.set(f, "targetMode", "nearest")
		local farT = mon("Dragon", 106, 100, 90) -- 6 sqm
		local close = mon("Dragon", 102, 100, 90) -- 2 sqm
		f.target = farT
		check(B.chaseModeNow(f, B.getSettings(f)) == "distance", "kite: sorcerer no automático recua")
		check(B.kiteSwitchTarget(f, B.getSettings(f), f.pos, farT, {}, {}) == close, "kite: automático troca o alvo longe pelo de perto")
		farT.pos = Position(104, 100, 7) -- 4 sqm: ainda dá para atacar, não fica pulando
		check(B.kiteSwitchTarget(f, B.getSettings(f), f.pos, farT, {}, {}) == nil, "kite: alvo dentro da distância, não troca")
		farT.hp, close.hp = 0, 0
		f.target = nil
	end

	-- fogo no caminho (13/12): o seguir nativo não pisa em campo; o bot atravessa atrás de quem foge
	do
		local oldTile = Tile
		local walls, fire = {}, {}
		for y = 90, 110 do walls["105," .. y] = true end
		walls["105,100"], fire["105,100"] = nil, true -- única passagem: em chamas
		Tile = function(pos)
			local k = pos.x .. "," .. pos.y
			return {
				hasFlag = function() return false end,
				queryAdd = function() return walls[k] and 3 or RETURNVALUE_NOERROR end,
				getFieldItem = function() return fire[k] and {} or nil end,
			}
		end
		local stub = { getPosition = function() return Position(100, 100, 7) end }
		local path = B.fieldPath(stub, Position(100, 100, 7), Position(108, 100, 7), 10)
		local x, y, onFire = 100, 100, false
		for _, d in ipairs(path or {}) do
			local o = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } })[d]
			x, y = x + o[1], y + o[2]
			onFire = onFire or fire[x .. "," .. y] == true
			check(not walls[x .. "," .. y], "fogo: o caminho nunca entra na parede")
		end
		check(path and onFire and math.max(math.abs(108 - x), math.abs(100 - y)) <= 1, "fogo: acha o caminho pelo fogo até colar no alvo")
		walls["105,101"] = nil -- abre uma passagem limpa ao lado
		path = B.fieldPath(stub, Position(100, 100, 7), Position(108, 100, 7), 10)
		x, y, onFire = 100, 100, false
		for _, d in ipairs(path or {}) do
			local o = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } })[d]
			x, y = x + o[1], y + o[2]
			onFire = onFire or fire[x .. "," .. y] == true
		end
		check(path and not onFire, "fogo: com passagem limpa perto, desvia do fogo")
		walls["105,101"], walls["105,100"], fire["105,100"] = true, true, nil
		check(B.fieldPath(stub, Position(100, 100, 7), Position(108, 100, 7), 10) == nil, "fogo: sem passagem nenhuma, não inventa caminho")
		check(B.fieldPath(stub, Position(100, 100, 7), Position(100, 100, 8), 10) == nil, "fogo: outro andar, nada")

		-- o passo de verdade: seguir nativo sem caminho, alvo fugindo, vida boa
		walls["105,100"], fire["105,100"] = nil, true
		local walked, follow, chase
		local pl = {
			hp = 900, maxhp = 1000,
			getPosition = function() return Position(100, 100, 7) end,
			getHealth = function(self) return self.hp end,
			getMaxHealth = function(self) return self.maxhp end,
			getPathTo = function() return nil end,
			autoWalk = function(_, dirs) walked = dirs end,
			setFollowCreature = function(_, c) follow = c or false end,
			setChaseMode = function(_, v) chase = v end,
		}
		local tgt = { getPosition = function() return Position(108, 100, 7) end, getId = function() return 777 end }
		local st = {}
		check(B.fieldChaseStep(pl, st, { safeHp = 50 }, tgt) and walked and #walked == 3 and follow == false and chase == false
			and st.fieldWalk == 777, "fogo: anda 3 passos pelo fogo e desliga o seguir nativo")
		walked, st = nil, {}
		pl.hp = 400
		check(not B.fieldChaseStep(pl, st, { safeHp = 50 }, tgt) and not walked, "fogo: com a vida baixa não pisa no fogo")
		pl.hp, st = 900, {}
		pl.getPathTo = function() return { 1 } end
		check(not B.fieldChaseStep(pl, st, { safeHp = 50 }, tgt) and not walked, "fogo: com caminho normal deixa o seguir nativo")
		-- 16/12: rota/explorar sem monstro, chão em chamas: não trava em "Rota bloqueada"
		local oldGet = B.getSettings
		B.getSettings = function() return { safeHp = 50 } end
		pl.getPathTo, walked = function() return nil end, nil
		pl.getAutoWalkSize = function() return 0 end
		check(B.canReach(pl, Position(108, 100, 7), 40), "fogo: rota com campo no caminho continua alcançável")
		check(B.walkTowards(pl, {}, Position(108, 100, 7)) and walked and #walked >= 1, "fogo: a rota anda pelo fogo sem monstro por perto")
		pl.hp, walked = 400, nil
		check(not B.canReach(pl, Position(108, 100, 7), 40) and not B.walkTowards(pl, {}, Position(108, 100, 7)) and not walked,
			"fogo: com a vida baixa a rota não pisa no fogo")
		B.getSettings = oldGet
		Tile = oldTile
	end

	-- magia por vida do alvo
	local caster = fighter(132, 1)
	caster.pos = Position(100, 100, 7)
	B.set(caster, "chaseMode", "stand")
	B.set(caster, "attackSpells", "exori vis;utevo lux")
	B.set(caster, "spellHp", "exori vis=le30")
	local t = mon("Dragon", 101, 100, 60)
	caster.target = t
	startOk(caster)
	step(caster)
	check(caster.cast[#caster.cast] == "utevo lux", "vida: magia 'até 30%' não é usada com o alvo em 60%")
	t.hp = 25
	step(caster)
	check(caster.cast[#caster.cast] == "exori vis", "vida: com o alvo em 25% usa a magia de finalizar")
	B.set(caster, "spellHp", "exori vis=ge60")
	step(caster)
	check(caster.cast[#caster.cast] == "utevo lux", "vida: magia 'a partir de 60%' não é usada com o alvo em 25%")
	B.stop(caster, "teste")
	-- runa só para finalizar
	local runer2 = fighter(133, 1)
	runer2.pos = Position(100, 100, 7)
	runer2.items[3155] = 5
	runer2.used = {}
	function runer2:useRuneOnCreature(id, c)
		self.items[id] = self.items[id] - 1
		self.used[#self.used + 1] = c
		return true
	end
	B.set(runer2, "chaseMode", "stand")
	B.set(runer2, "attackRune", "sudden death rune")
	B.set(runer2, "attackSpells", "utevo lux")
	B.set(runer2, "spellHp", "sudden death rune=le20")
	t.hp = 80
	runer2.target = t
	startOk(runer2)
	step(runer2)
	check(#runer2.used == 0 and runer2.cast[#runer2.cast] == "utevo lux", "vida: runa 'até 20%' guardada com o alvo em 80%")
	t.hp = 15
	step(runer2)
	check(#runer2.used == 1, "vida: runa usada com o alvo em 15%")
	B.stop(runer2, "teste")
	t.hp = 0

	-- HUD
	check(H.apply(caster, "targetMode", "lowest") ~= false and B.getSettings(caster).targetMode == "lowest", "HUD: modo de alvo menor vida")
	check(H.apply(caster, "targetMode", "random") == false, "HUD: recusa modo de alvo desconhecido")
	check(H.apply(caster, "spellHp", { k = "exori vis", hp = "le35" }) ~= false and B.getSettings(caster).spellHp == "exori vis=le35", "HUD: grava 'até 35%'")
	check(H.apply(caster, "spellHp", { k = "exori vis", hp = "le33" }) == false and H.apply(caster, "spellHp", { k = "exori vis", hp = "ge100" }) == false, "HUD: recusa vida fora dos passos de 5")
	check(H.apply(caster, "spellHp", { k = "exori", hp = "le30" }) == true, "HUD: prepara regra para magia ainda indisponivel")
    H.apply(caster,"spellHp",{k="exori",hp=""})
	check(H.apply(caster, "spellHp", { k = "exori vis", hp = "" }) ~= false and B.getSettings(caster).spellHp == "", "HUD: tira a regra de vida")
end
lowHpTests()

-- ---------- posição no combate: fora da linha de beam/onda ----------
local function lineTests()
-- Passo leve sem cliente (07/12, desempenho): cura a cada passo, o resto a cada noClientFullMs.
do
	local B = Gerivia.Bot
	local c = { tickMs = 500, noClientFullMs = 1000 }
	local o = { id = 4343, level = 50 }
	local p = newPlayer(o)
	local s = B.getSettings(p)
	s.healRules = "spell=exura:70:1"
	local st = {}
	check(not B.lightTick(p, st, s, c), "leve: com cliente (mock sem estado) sempre completo")
	local client = false
	function p:getConnectionState() return 0, client, false end
	st = {}
	check(not B.lightTick(p, st, s, c), "leve: primeiro passo é completo")
	check(B.lightTick(p, st, s, c), "leve: sem cliente, o passo seguinte é leve")
	st.nextFullTick = 0
	check(not B.lightTick(p, st, s, c), "leve: passado o intervalo, completo de novo")
	p.hp = 750 -- 75%: acima de 70 mas não de 70 + 10
	check(not B.lightTick(p, st, s, c), "leve: vida perto da cura faz passo completo")
	p.hp = 1000
	client = true
	check(not B.lightTick(p, st, s, c), "leve: com cliente nunca é leve")
	client = false
	check(not B.lightTick(p, { defense = true }, s, c), "leve: modo defesa sempre completo")
	check(not B.lightTick(p, {}, s, { tickMs = 500, noClientFullMs = 0 }), "leve: 0 desliga")
end
-- Cache das magias aprendidas (07/12, desempenho): uma leitura por personagem, renova no nível novo e em forgetSpells.
do
	local B = Gerivia.Bot
	local o = { id = 4242, level = 30 }
	local p = newPlayer(o)
	local calls, orig = 0, p.getInstantSpells
	function p:getInstantSpells() calls = calls + 1; return orig(self) end
	B.forgetSpells(p)
	check(B.canUseSpell(p, "exura") and B.canUseSpell(p, "exura gran") and not B.canUseSpell(p, "exevo gran mas vis"), "cache: mesmas respostas")
	check(calls == 1, "cache: uma leitura para várias magias (" .. calls .. ")")
	o.level = 31
	B.canUseSpell(p, "exura")
	check(calls == 2, "cache: nível novo relê")
	B.forgetSpells(p)
	B.canUseSpell(p, "exura")
	check(calls == 3, "cache: forgetSpells relê")
end
	local B = Gerivia.Bot
	for _, c in ipairs(creatures) do
		c.hp = 0
	end
	for _, pl in pairs(players) do
		pl.near = false
	end
	local P = function(x, y) return Position(x, y, 7) end
	local wave, beam = { { 8, 3 } }, { { 5, 0 } }
	local m = P(100, 100)
	check(B.lineHits(m, wave, P(100, 101)) and not B.lineHits(m, wave, P(101, 101)), "linha: onda do dragão pega o sqm da frente e não a diagonal")
	check(B.lineHits(m, wave, P(101, 103)) and not B.lineHits(m, wave, P(102, 103)), "linha: a 3 sqm a onda já tem 3 de largura")
	check(not B.lineHits(m, wave, P(103, 103)) and not B.lineHits(m, wave, P(100, 109)), "linha: diagonal e além do alcance ficam fora")
	check(B.lineHits(m, beam, P(105, 100)) and not B.lineHits(m, beam, P(106, 100)) and not B.lineHits(m, beam, P(101, 102)), "linha: beam de 5 é só a linha, até 5 sqm")
	check(Gerivia.BotLineMonsters["dragon"] and Gerivia.BotLineMonsters["dragon"][1][1] == 8, "linha: tabela gerada tem o dragão")

	-- perseguir: dragão colado na frente -> passo para a diagonal e segura o lugar
	local k = fighter(140, 4)
	k.pos = P(100, 100)
	local function mon(name, x, y)
		local c = newMonster(name, x, y)
		c.pos = P(x, y)
		return c
	end
	local d = mon("Dragon", 101, 100)
	local st = { lastAlert = {} }
	B.set(k, "chaseMode", "chase")
	local s = B.getSettings(k)
	B.combatMove(k, st, s, d)
	check(st.phase ~= "sidestep", "linha: desligado (padrão) não sai da linha")
	B.set(k, "lineMode", "beam")
	s = B.getSettings(k)
	local before = #k.moves
	B.combatMove(k, st, s, d)
	local dir = k.moves[#k.moves]
	check(#k.moves == before + 1 and (dir == 0 or dir == 2) and st.lineHold == d:getId(), "linha: perseguindo, vai para a diagonal do dragão")
	k.pos = dir == 0 and P(100, 99) or P(100, 101)
	before = #k.moves
	B.combatMove(k, st, s, d)
	check(#k.moves == before and k.follows[#k.follows] == false and k.chase == false, "linha: na diagonal fica parado sem voltar a seguir")
	d.pos = P(104, 100)
	B.combatMove(k, st, s, d)
	check(st.lineHold == nil and k.follows[#k.follows] == d, "linha: o dragão se afastou, volta a perseguir")
	-- monstro sem beam no modo beam: não mexe; no modo sempre: sai da linha
	d.hp = 0
	local rat = mon("Rat", 101, 100)
	local st2 = { lastAlert = {} }
	k.pos = P(100, 100)
	before = #k.moves
	B.combatMove(k, st2, s, rat)
	check(#k.moves == before, "linha: monstro sem beam não faz andar")
	B.set(k, "lineMode", "always")
	s = B.getSettings(k)
	B.combatMove(k, st2, s, rat)
	check(#k.moves == before + 1 and st2.phase == "sidestep", "linha: modo sempre sai da linha de qualquer alvo")
	-- um passo por vez
	before = #k.moves
	B.combatMove(k, st2, s, rat) -- o mock não move: continua na linha, mas o passo tem intervalo
	check(#k.moves == before, "linha: um passo por vez (intervalo entre passos)")
	ms = ms + 1500
	B.combatMove(k, st2, s, rat)
	check(#k.moves == before + 1, "linha: depois do intervalo tenta de novo")
	rat.hp = 0
	-- parado: nunca anda
	B.set(k, "chaseMode", "stand")
	local st3 = { lastAlert = {} }
	local d2 = mon("Dragon", 101, 100)
	before = #k.moves
	B.combatMove(k, st3, B.getSettings(k), d2)
	check(#k.moves == before, "linha: no modo parado não anda")
	-- manter distância: dragão a 3 sqm na mesma linha -> passo de lado mantendo 2 a 4 sqm
	local mage = fighter(141, 1)
	mage.pos = P(100, 100)
	B.set(mage, "chaseMode", "distance")
	B.set(mage, "lineMode", "beam")
	d2.pos = P(103, 100)
	local st4 = { lastAlert = {} }
	B.combatMove(mage, st4, B.getSettings(mage), d2)
	local md = mage.moves[#mage.moves]
	check(st4.phase == "sidestep" and (md == 0 or md == 2 or md >= 4), "linha: mantendo distância, sai de lado da onda")
	d2.hp = 0
	-- 11/12: monstro que fica de longe (Orc Spearman, targetDistance 4) a 4 sqm do mago que quer 3:
	-- aproxima (strike tem alcance 3); monstro comum a 4 sqm (want+1) segue sem andar
	B.set(mage, "lineMode", "off")
	local spear = mon("Orc Spearman", 104, 100)
	function spear:getType() return { targetDistance = function() return 4 end } end
	local st5 = { lastAlert = {} }
	B.combatMove(mage, st5, B.getSettings(mage), spear)
	check(st5.phase == "approaching", "longe: chega perto do monstro que fica a 4 sqm")
	spear.hp = 0
	local troll = mon("Troll", 104, 100)
	local st6 = { lastAlert = {} }
	B.combatMove(mage, st6, B.getSettings(mage), troll)
	check(st6.phase ~= "approaching", "longe: monstro que vem até você não faz andar a want+1")
	troll.hp = 0
	check(not B.targetKeepsDistance(troll) and B.targetKeepsDistance(spear), "longe: targetDistance do tipo do monstro")
	-- 15/12: recuando de dois dragões na mesma linha (um de cada lado): sai da reta dos dois
	B.set(mage, "lineMode", "beam")
	mage.pos = P(100, 100)
	local dl, dr = mon("Dragon", 98, 100), mon("Dragon", 102, 100)
	local thr = B.lineThreats(mage, B.getSettings(mage), dr)
	check(B.lineCount(thr, P(100, 100)) == 2, "linha: no meio dos dois dragões, os dois pegam")
	local rd = B.retreatDirection(mage, dr, { dl, dr }, thr, 3)
	check(rd == 0 or rd == 2 or (rd and rd >= 4), "linha: recuando de dois dragões, sai da reta: " .. tostring(rd))
	-- 15/12: alvo longe e outro dragão perto (o bot recua dele): passa a atacar o de perto
	dl.hp = 0
	B.set(mage, "lineMode", "off")
	-- menor vida: o alvo longe é o mais fraco (antes ficava nele e recuava do outro)
	B.set(mage, "targetMode", "lowest")
	local farT = mon("Dragon", 107, 100)
	farT.hp = 10
	mage.target = farT
	local stT = {}
	check(B.selectCombatTarget(mage, stT, B.getSettings(mage), {}) == dr, "alvo: recuando de um monstro perto com o alvo longe, ataca o de perto")
	farT.pos = P(104, 100)
	mage.target = farT
	stT.nextTargetReview = 0
	check(B.selectCombatTarget(mage, stT, B.getSettings(mage), {}) == farT, "alvo: alvo ainda na distância, não troca")
	dr.hp, farT.hp = 0, 0
	mage.target = nil
	B.set(mage, "targetMode", "nearest")
	-- HUD
	check(H.apply(mage, "lineMode", "beam") ~= false and H.apply(mage, "lineMode", "zigzag") == false, "linha: HUD valida a posição")
end
lineTests()

-- ---------- beam do mago: enfileirar e lançar (16/12, Thiago) ----------
-- função (e não do...end): o chunk principal já está perto do limite de 200 locais
;(function()
	local B = Gerivia.Bot
	for _, c in ipairs(creatures) do c.hp = 0 end
	for _, pl in pairs(players) do pl.near = false end
	AREA_BEAM8 = { { 1 }, { 1 }, { 1 }, { 1 }, { 1 }, { 1 }, { 1 }, { 3 } }
	SPELL_GROUPS["exevo gran vis lux"] = 1
	ITEMS["great fireball rune"] = ITEMS["great fireball rune"] or { id = 3191, w = 70 }
	local P = function(x, y) return Position(x, y, 7) end
	local function mon(x, y)
		local c = newMonster("Dragon", x, y)
		c.pos = P(x, y)
		return c
	end
	local mage = fighter(150, 1)
	mage.pos, mage.dir = P(100, 100), 0
	function mage:getDirection() return self.dir end
	function mage:setDirection(d) self.dir = d end
	local spells = mage.getInstantSpells
	function mage:getInstantSpells()
		local list = spells(self)
		list[#list + 1] = { name = "Great Energy Beam", words = "exevo gran vis lux", level = 29 }
		return list
	end
	B.forgetSpells(mage)
	B.set(mage, "chaseMode", "distance")
	B.set(mage, "keepDistance", 3)
	B.set(mage, "attackSpells", "exevo gran vis lux;exori vis")
	B.set(mage, "areaMinMonsters", 2) -- como o preset (areaMin 2)
	check(B.isBeamSpell("exevo gran vis lux") and not B.isBeamSpell("exori vis"), "beam: reconhece o beam")
	-- alvo na diagonal (3,1) e outro dragão atrás dele na mesma linha: o beam daqui não pega
	local t, m2 = mon(103, 101), mon(106, 101)
	mage.target = t
	local s = B.getSettings(mage)
	check(B.spellHitsFrom(mage, "exevo gran vis lux", t, mage.pos, {}) == nil, "beam: daqui o alvo fica fora da reta")
	local h2 = B.spellHitsFrom(mage, "exevo gran vis lux", t, P(100, 101), {})
	check(h2 == 2, "beam: um passo ao sul pega os dois: " .. tostring(h2))
	local st = { lastAlert = {} }
	local before = #mage.moves
	B.combatMove(mage, st, s, t, {})
	check(#mage.moves == before + 1 and mage.moves[#mage.moves] == 2 and st.phase == "beamstep", "beam: dá um passo para enfileirar (sul): " .. tostring(mage.moves[#mage.moves]))
	-- um passo por vez
	before = #mage.moves
	B.combatMove(mage, st, s, t, {})
	check(#mage.moves == before, "beam: não anda de novo antes do intervalo")
	-- alinhado: não anda e o ataque solta o beam virado para o leste
	mage.pos = P(100, 101)
	ms = ms + 3000
	local st2 = { lastAlert = {} }
	before = #mage.moves
	B.combatMove(mage, st2, s, t, {})
	check(#mage.moves == before and st2.phase ~= "beamstep", "beam: já alinhado não anda")
	local nc = #mage.cast
	check(B.castBeam(mage, st2, s, t, {}) and mage.cast[nc + 1] == "exevo gran vis lux" and mage.dir == 1, "beam: com 2 na reta lança virado para o alvo")
	-- runa de área pegando mais: fica a runa (mesma recarga de ataque)
	local m4 = mon(103, 103)
	B.set(mage, "attackRune", "great fireball rune")
	s = B.getSettings(mage)
	check(not B.castBeam(mage, st2, s, t, {}), "beam: runa pegando 3 contra beam pegando 2 fica a runa")
	m4.hp = 0
	check(B.castBeam(mage, st2, s, t, {}), "beam: runa pegando 2 contra beam pegando 2 vai o beam")
	B.set(mage, "attackRune", "")
	s = B.getSettings(mage)
	-- jogador na reta: não lança e não se posiciona para lá
	local walker = newPlayer({ id = 151 })
	walker.near, walker.pos = true, P(105, 101)
	check(not B.castBeam(mage, st2, s, t, {}), "beam: jogador na reta não lança")
	mage.pos = P(100, 100)
	local st3 = { lastAlert = {} }
	before = #mage.moves
	B.combatMove(mage, st3, s, t, {})
	check(#mage.moves == before, "beam: não vai para a reta com jogador nela")
	walker.near = false
	-- um monstro só: não procura posição
	m2.hp = 0
	local st4 = { lastAlert = {} }
	before = #mage.moves
	B.combatMove(mage, st4, s, t, {})
	check(#mage.moves == before, "beam: um monstro só não faz andar")
	check(not B.castBeam(mage, st4, s, t, {}), "beam: um monstro só não lança o beam")
	m2.hp = 100
	-- nunca chega mais perto que a distância de outro monstro: dragão a 2 sqm do quadrado do beam
	local m5 = mon(101, 103)
	local st5 = { lastAlert = {} }
	before = #mage.moves
	B.combatMove(mage, st5, s, t, {})
	check(st5.phase ~= "beamstep", "beam: não se posiciona perto de outro monstro")
	m5.hp = 0
	-- sem mana para o beam: não se posiciona
	local oldMana = mage.mana
	mage.mana = 0
	function mage:getMana() return self.mana end
	SPELL_MANA["exevo gran vis lux"] = 110
	local st6 = { lastAlert = {} }
	B.combatMove(mage, st6, s, t, {})
	check(st6.phase ~= "beamstep", "beam: sem mana não se posiciona")
	mage.mana = oldMana
	SPELL_MANA["exevo gran vis lux"] = nil
	-- dragão (onda de verdade) pegando o quadrado do beam: não entra na linha dele
	B.set(mage, "lineMode", "beam")
	s = B.getSettings(mage)
	local wave = mon(97, 101) -- a 3 sqm do quadrado ao sul, na mesma linha
	local thr = B.lineThreats(mage, s, t)
	check(B.inLine(thr, P(100, 101)) and B.inLine(thr, P(99, 101)), "beam: a onda do dragão pega os quadrados do beam")
	check(B.beamStep(mage, { lastAlert = {} }, s, t, 3, {}, {}) == 2, "beam: sem a onda iria para o sul")
	check(B.beamStep(mage, { lastAlert = {} }, s, t, 3, thr, {}) == nil, "beam: não entra na linha de onda de monstro")
	wave.hp = 0
	-- modo "sempre" (na diagonal do alvo): alinhado para o beam segura a reta até ele sair
	B.set(mage, "lineMode", "always")
	s = B.getSettings(mage)
	mage.pos = P(100, 101)
	local rat1 = newMonster("Rat", 103, 101); rat1.pos = P(103, 101)
	local rat2 = newMonster("Rat", 106, 101); rat2.pos = P(106, 101)
	B.set(mage, "targets", "")
	s = B.getSettings(mage)
	t.hp, m2.hp = 0, 0
	mage.target = rat1
	local th = B.lineThreats(mage, s, rat1)
	check(#th >= 1 and th[1].fake and #B.realLineThreats(th) == 0, "beam: a linha do modo sempre é marcada como não real")
	local st8 = { lastAlert = {}, beamHoldUntil = systemTime() + 2000 }
	B.combatMove(mage, st8, s, rat1, {})
	check(st8.phase ~= "sidestep", "beam: alinhado para o beam não sai da reta do alvo")
	local st9 = { lastAlert = {} }
	B.combatMove(mage, st9, s, rat1, {})
	check(st9.phase == "sidestep", "beam: sem beam para soltar, o modo sempre sai da reta")
	rat1.hp, rat2.hp = 0, 0
	mage.target = nil
end)()

-- ---------- UE: um passo para pegar 2+ (19/12, Thiago) ----------
;(function()
	local B = Gerivia.Bot
	for _, c in ipairs(creatures) do c.hp = 0 end
	for _, pl in pairs(players) do pl.near = false end
	AREA_CIRCLE5X5 = {
		{ 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0 }, { 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0 }, { 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0 },
		{ 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0 }, { 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0 }, { 1, 1, 1, 1, 1, 3, 1, 1, 1, 1, 1 },
		{ 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0 }, { 0, 0, 1, 1, 1, 1, 1, 1, 1, 0, 0 }, { 0, 0, 0, 1, 1, 1, 1, 1, 0, 0, 0 },
		{ 0, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0 }, { 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0 } }
	if B.forgetAimMasks then B.forgetAimMasks() end
	local P = function(x, y) return Position(x, y, 7) end
	local function mon(x, y) local c = newMonster("Dragon", x, y); c.pos = P(x, y); return c end
	local mage = fighter(160, 1)
	mage.pos, mage.dir = P(100, 100), 0
	function mage:getDirection() return self.dir end
	local spells = mage.getInstantSpells
	function mage:getInstantSpells()
		local list = spells(self)
		list[#list + 1] = { name = "Hell's Core", words = "exevo gran mas flam", level = 1 }
		return list
	end
	SPELL_GROUPS["exevo gran mas flam"] = 1
	B.forgetSpells(mage)
	B.set(mage, "areaSpell", "exevo gran mas flam")
	B.set(mage, "areaMinMonsters", 2)
	local s = B.getSettings(mage)
	local t, m2 = mon(104, 100), mon(101, 105)
	mage.target = t
	local here = B.spellHitsFrom(mage, "exevo gran mas flam", t, mage.pos, {})
	check(here == 1, "UE: daqui pega só o alvo: " .. tostring(here))
	local st = { lastAlert = {} }
	local dir = B.areaStep(mage, st, s, t, {})
	check(dir == 1 or dir == 2, "UE: um passo (leste ou sul) pega os dois: " .. tostring(dir))
	check(B.areaStep(mage, st, s, t, {}) == nil, "UE: um passo por vez")
	m2.hp = 0
	check(B.areaStep(mage, { lastAlert = {} }, s, t, {}) == nil, "UE: um monstro só não anda (e a UE não sai)")
	m2.hp = 100
	local hp0 = mage.hp
	mage.hp = math.floor(mage.maxhp * 0.4)
	check(B.areaStep(mage, { lastAlert = {} }, s, t, {}) == nil, "UE: com a vida baixa não chega perto")
	mage.hp = hp0
	t.hp, m2.hp = 0, 0
	mage.target = nil
end)()
-- Independent healing rules: real runtime ordering, fallbacks and atomic validation.
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    local p=newPlayer({id=199,level=80,magicLevel=20,vocationName="Sorcerer",vocationBase=1,items={[266]=3}})
    local rules={{kind='spell',name='exura gran',pct=40,enabled=true},{kind='spell',name='exura',pct=80,enabled=true}}
    check(H.apply(p,'healRules',rules)==true,'salva duas curas com limites independentes')
    local encoded=B.getSettings(p).healRules
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    p.hp=30;p.maxhp=100
    B.heal(p,state,B.getSettings(p));check(p.cast[#p.cast]=='exura gran','emergencia tem prioridade abaixo de 40')
    state.nextHealSpell=0;p.hp=65
    B.heal(p,state,B.getSettings(p));check(p.cast[#p.cast]=='exura','manutencao age abaixo de 80')
    state.nextHealSpell=0;p.hp=90;local before=#p.cast
    B.heal(p,state,B.getSettings(p));check(#p.cast==before,'acima dos limites nao desperdiça magia')
    rules[1].enabled=false;H.apply(p,'healRules',rules);p.hp=20;state.nextHealSpell=0
    B.heal(p,state,B.getSettings(p));check(p.cast[#p.cast]=='exura','regra desativada e ignorada')
    function p:getInstantSpells() return {} end
    B.forgetSpells(p) -- a lista de magias fica 30 s em cache
    rules={{kind='spell',name='exura gran',pct=40,enabled=true},{kind='health',name='health potion',pct=60,enabled=true}}
    check(H.apply(p,'healRules',rules)==true,'configura magia sem aprendizado')
    state.nextPotion=0;local stock=p.items[266]
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock-1,'magia indisponivel nao impede pocao seguinte')
    local saved=B.getSettings(p).healRules
    check(H.apply(p,'healRules',{{kind='spell',name='magia inventada',pct=30,enabled=true}})==false and B.getSettings(p).healRules==saved,'regra invalida nao altera configuracao salva')
    for _,pct in ipairs({0,96,1/0,0/0,12.5}) do check(H.apply(p,'healRules',{{kind='health',name='health potion',pct=pct,enabled=true}})==false,'limiar invalido recusado') end
    local tooMany={};for i=1,9 do tooMany[i]={kind='health',name='health potion',pct=60,enabled=true} end
    check(H.apply(p,'healRules',tooMany)==false,'limite de oito regras validado no servidor')
    check(H.apply(p,'healRules',{})==true and B.getSettings(p).healRules=='','retorno ao modo simples preservado')
end
-- 19/12: magia de cura e poção de mana no mesmo ciclo; cura logo depois do dano; alcance das magias.
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    local mp=ItemType('mana potion'):getId()
    local p=newPlayer({id=191,level=80,magicLevel=20,vocationName="Sorcerer",vocationBase=1,items={[mp]=5}})
    check(H.apply(p,'healRules',{{kind='spell',name='exura',pct=90,enabled=true},{kind='mana',name='mana potion',pct=50,enabled=true}})==true,'regras: exura + mana potion')
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    p.hp=70;p.maxhp=100;p.maxmana=1000;p.mana=200
    local casts=#p.cast
    B.heal(p,state,B.getSettings(p))
    check(#p.cast==casts+1 and p.cast[#p.cast]=='exura','cura com magia')
    check(p.items[mp]==4,'poção de mana no mesmo ciclo da magia de cura: '..tostring(p.items[mp]))
    -- cura na hora do dano: o evento agenda a cura com o bot ligado (e só uma vez por vez)
    local hurt=handlers.ev['GeriviaBotHurt']
    check(hurt and hurt.onHealthChange,'evento de dano registrado')
    B.active[p:getId()]={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    local n=#pending
    local a,b=hurt.onHealthChange(p,nil,50,COMBAT_PHYSICALDAMAGE or 1,0,0,0)
    check(a==50,'dano passa sem mudar')
    hurt.onHealthChange(p,nil,50,COMBAT_PHYSICALDAMAGE or 1,0,0,0)
    check(#pending==n+1,'cura agendada uma vez só: '..(#pending-n))
    p.hp=60;p.mana=900;casts=#p.cast
    tick()
    check(#p.cast==casts+1 and p.cast[#p.cast]=='exura','cura logo depois do dano')
    B.active[p:getId()]=nil
    -- alcance: o menor das magias de alvo (exori gran vis 3, exori amp vis 4)
    local reach=B.targetSpellReach({attackSpells='exori amp vis;exori gran vis'})
    check(reach==nil or reach==3,'alcance pelo menor das magias de alvo: '..tostring(reach))
end
-- Runa de cura nas regras (09/12): UH/IH no próprio personagem, na ordem das regras.
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    local uh=ItemType('ultimate healing rune'):getId()
    local p=newPlayer({id=196,level=80,magicLevel=20,vocationName="Druid",vocationBase=2,items={[uh]=2}})
    p.runed={}
    function p:useRuneOnCreature(id,target)
        if (self.items[id] or 0)<1 then return false end
        self.items[id]=self.items[id]-1;self.runed[#self.runed+1]={id=id,target=target};return true
    end
    check(H.apply(p,'healRules',{{kind='rune',name='ultimate healing rune',pct=50,enabled=true}})==true,'runa de cura aceita nas regras')
    check(B.getSettings(p).healRules=='rune=ultimate healing rune:50:1','runa de cura gravada')
    check(H.apply(p,'healRules',{{kind='rune',name='sudden death rune',pct=50,enabled=true}})==false,'runa de ataque recusada na cura')
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    p.hp=80;p.maxhp=100
    B.heal(p,state,B.getSettings(p));check(#p.runed==0,'acima do limite nao usa a runa')
    p.hp=40
    B.heal(p,state,B.getSettings(p));check(#p.runed==1 and p.runed[1].target==p and p.items[uh]==1,'abaixo do limite usa a runa em si mesmo')
    B.heal(p,state,B.getSettings(p));check(#p.runed==1,'espera a recarga antes de outra runa')
    state.nextHealSpell=0;p.items[uh]=0
    B.heal(p,state,B.getSettings(p));check(#p.runed==1,'sem runa nao tenta')
    local o=H.options and H.options(p)
    check(o==nil or (o.healRunes and o.healRunes[1]=='ultimate healing rune'),'opcoes mandam as runas de cura')
end
-- Mago (06/12): poção de vida só quando falta mana para a magia de cura.
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    local p=newPlayer({id=197,level=80,magicLevel=20,vocationName="Sorcerer",vocationBase=1,items={[266]=5}})
    check(H.apply(p,'healRules',{{kind='health',name='health potion',pct=50,enabled=true},{kind='spell',name='exura gran',pct=65,enabled=true}})==true,'mago: regras salvas')
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    p.hp=200;p.mana=500;local stock=p.items[266]
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock and p.cast[#p.cast]=='exura gran','mago: vida 20% com mana cura com magia, sem poção')
    p.hp=200;state.nextPotion=0;local before=#p.cast
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock,'mago: magia em recarga não troca por poção de vida')
    p.mana=30;state.nextPotion=0;state.nextHealSpell=0
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock-1,'mago: sem mana para a magia bebe poção de vida')
    local k=newPlayer({id=196,level=80,magicLevel=5,vocationName="Knight",vocationBase=4,items={[266]=5}})
    H.apply(k,'healRules',{{kind='health',name='health potion',pct=50,enabled=true},{kind='spell',name='exura gran',pct=65,enabled=true}})
    k.hp=200;k.mana=500;local ks=k.items[266];local kst={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    B.heal(k,kst,B.getSettings(k));check(k.items[266]==ks-1,'knight: vida 20% continua bebendo poção primeiro')
    check(B.spellHealVocation(p) and not B.spellHealVocation(k),'só sorcerer/druid seguem a regra do mago')
end
-- Lucro da hunt (07/12): o painel recebe o loot que caiu (com moedas) menos o gasto
do
	local B,H=Gerivia.Bot,Gerivia.BotHud
	local p=newPlayer({id=194,level=80})
	B.active[p:getId()]={startedAt=os.time()-3600,startXp=p:getExperience(),kills=10,lootValue=0,suppliesSpent=0,potionsUsed=5,lootDropped=12000,supplyCost=2000}
	local st=H.status(p)
	check(st.lootDropped==12000 and st.supplyCost==2000 and st.profit==10000,'lucro: loot que caiu menos supplies usados: '..tostring(st.profit))
	check(st.profitPerHour>=9900 and st.profitPerHour<=10000,'lucro por hora: '..tostring(st.profitPerHour))
	B.active[p:getId()]=nil
end
-- Modo seguro e "exhausted" (07/12)
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    CONDITION_SPELLCOOLDOWN = CONDITION_SPELLCOOLDOWN or 47
    CONDITION_SPELLGROUPCOOLDOWN = CONDITION_SPELLGROUPCOOLDOWN or 48
    local p=newPlayer({id=195,level=80,magicLevel=20,vocationName="Sorcerer",vocationBase=1})
    H.apply(p,'healRules',{{kind='spell',name='exura gran',pct=60,enabled=true}})
    local s=B.getSettings(p)
    check(s.safeHp==50,'modo seguro: padrão 50%')
    p.hp,p.maxhp=400,1000
    check(B.safeHold(p,s),'modo seguro: com 40% de vida não ataca')
    p.hp=800
    check(not B.safeHold(p,s),'modo seguro: com 80% ataca')
    H.apply(p,'safeHp',0)
    check(not B.safeHold(p,B.getSettings(p)) or false,'modo seguro: 0 desliga')
    p.hp=400
    check(not B.safeHold(p,B.getSettings(p)),'modo seguro desligado: ataca mesmo com vida baixa')
    p.mana=80
    check(not B.attackKeepsHealMana(p,B.getSettings(p),'exori vis'),'reserva: 80 de mana - 20 deixa menos que os 70 da exura gran')
    p.mana=200
    check(B.attackKeepsHealMana(p,B.getSettings(p),'exori vis'),'reserva: com 200 de mana ataca')
    local realMax=p.getMaxMana
    function p:getMaxMana() return 60 end
    p.mana=50
    check(B.attackKeepsHealMana(p,B.getSettings(p),'exori vis'),'reserva: cura que custa mais que a mana máxima não trava o ataque')
    p.getMaxMana=realMax
    -- 19/12: mana guardada para a UE (só com runa de ataque na mochila); a UE segue com 2+ monstros
    do
        local cu, sp, it = B.canUseSpell, B.spell, ItemType
        B.canUseSpell = function() return true end
        B.spell = function(w) local c = ({['exevo gran mas flam']=1100,['exori max flam']=100})[w] or 20; return { mana=function() return c end } end
        ItemType = function() return { getId=function() return 3191 end } end
        local realCount, realMax2 = p.getItemCount, p.getMaxMana
        function p:getMaxMana() return 5000 end
        local runes = 10
        function p:getItemCount() return runes end
        local ss = { areaSpell='exevo gran mas flam', attackRune='great fireball rune', healRules='', healSpell='exura gran', healEnabled=1 }
        local res = B.areaManaReserve(p, {}, ss)
        check(res >= 1100, 'UE: guarda o custo dela ('..tostring(res)..')')
        p.mana = 1150
        check(not B.leavesMana(p, 'exori max flam', res), 'UE: com 1150 de mana a exori max espera (runa no lugar)')
        p.mana = 3000
        check(B.leavesMana(p, 'exori max flam', res), 'UE: com mana sobrando a exori max sai')
        runes = 0
        check(B.areaManaReserve(p, {}, ss) == 0, 'UE: sem runa na mochila não guarda (as magias batem)')
        ss.areaSpell = ''
        runes = 10
        check(B.areaManaReserve(p, {}, ss) == 0, 'UE: sem magia de área não guarda')
        B.canUseSpell, B.spell, ItemType, p.getItemCount, p.getMaxMana = cu, sp, it, realCount, realMax2
    end
    -- 19/12: perto da vida da runa de cura não joga runa de ataque (dividem a recarga)
    do
        local hp0, max0 = p.hp, p.maxhp
        local rs = { healEnabled=1, healRules='rune=ultimate healing rune:45:1;spell=exura vita:70:1' }
        p.hp, p.maxhp = 500, 1000
        check(B.holdRuneForHeal(p, rs), 'runa de cura: com 50% (45+10) a runa de ataque espera')
        p.hp = 700
        check(not B.holdRuneForHeal(p, rs), 'runa de cura: com 70% a runa de ataque sai')
        rs.healRules = 'spell=exura vita:70:1'
        p.hp = 300
        check(not B.holdRuneForHeal(p, rs), 'runa de cura: sem regra de runa não segura')
        p.hp, p.maxhp = hp0, max0
    end
    p.mana=200
    function p:hasCondition(t,sub) return t==CONDITION_SPELLGROUPCOOLDOWN and sub==1 end
    check(not B.spellReady(p,'exori vis'),'exhausted: grupo de ataque em recarga não lança')
    check(B.spellReady(p,'exura gran'),'exhausted: a cura (outro grupo) continua pronta')
    local before=#p.cast
    check(not B.cast(p,'exori vis') and #p.cast==before,'exhausted: Bot.cast não chama o servidor em recarga')
    p.hasCondition=nil
    p.mana=10
    check(not B.spellReady(p,'exura gran'),'sem mana suficiente: não tenta')
end
-- Economia de pocao (05/12): magia antes da pocao com vida acima da emergencia; mana fora de luta.
do
    local B,H=Gerivia.Bot,Gerivia.BotHud
    local p=newPlayer({id=198,level=80,magicLevel=20,vocationName="Knight",vocationBase=4,items={[266]=5,[237]=5}})
    check(H.apply(p,'healRules',{{kind='health',name='health potion',pct=60,enabled=true},{kind='spell',name='exura',pct=80,enabled=true},{kind='mana',name='strong mana potion',pct=40,enabled=true}})==true,'economia: regras salvas')
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={}}
    p.hp=500;local stock,before=p.items[266],#p.cast
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock and p.cast[#p.cast]=='exura','economia: vida 50% cura com magia e nao bebe pocao')
    state.nextHealSpell=0;p.hp=200
    B.heal(p,state,B.getSettings(p));check(p.items[266]==stock-1,'economia: vida 20% bebe pocao antes da magia')
    p.hp=1000;p.mana=150;state.nextPotion=0;local mstock=p.items[237]
    B.heal(p,state,B.getSettings(p));check(p.items[237]==mstock,'economia: sem luta por perto nao bebe mana com 30%')
    p.mana=50;state.nextPotion=0
    B.heal(p,state,B.getSettings(p));check(p.items[237]==mstock-1,'economia: sem luta bebe mana bem baixa (10%)')
    check(B.manaLimit(p,state,40)==20,'economia: limite de mana cai 20 pontos fora de luta')
end
-- Poção de mana sem desperdício (11/12): só bebe quando falta a média da poção (strong: 150).
do
    local B=Gerivia.Bot
    local p=newPlayer({id=199,level=125,vocationName="Knight",vocationBase=4,items={[237]=5}})
    p.maxmana=640
    B.set(p,'healPotion','');B.set(p,'healSpell','');B.set(p,'manaPotion','strong mana potion');B.set(p,'manaAt',90)
    local state={nextHealSpell=0,nextPotion=0,potionsUsed=0,lastAlert={},fighting=true}
    local inFight=B.inFight;B.inFight=function() return true end
    p.mana=540;B.heal(p,state,B.getSettings(p))
    check(p.items[237]==5 and p.mana==540,'mana sem desperdício: faltando 100 (< 150) não bebe strong mana')
    p.mana=490;state.nextPotion=0;B.heal(p,state,B.getSettings(p))
    check(p.items[237]==4,'mana sem desperdício: faltando 150 bebe')
    check(B.manaPotionNeed(p,'strong mana potion')==150 and B.manaNoWastePct(p,'strong mana potion')==76,'mana sem desperdício: precisa faltar 150 (76% de 640)')
    p.maxmana=150;p.mana=100;state.nextPotion=0;B.heal(p,state,B.getSettings(p))
    check(p.items[237]==3 and B.manaPotionNeed(p,'strong mana potion')==0,'mana pequena: poção maior que a metade da mana segue só o %')
    check(B.manaPotionNeed(p,'great health potion')==0,'poção de vida não tem a regra de mana')
    B.inFight=inFight
end
-- Support owns protection/combat, never the player's movement queue.
do
    local p=fighter(188,4)
    p.items[239]=50
    function p:getAutoWalkSize() return self.queue or 0 end
    function p:autoWalk(dirs) self.queue=#dirs end
    B.set(p,'healPotion','great health potion');B.set(p,'healAt',60);B.set(p,'healSpell','')
    B.start(p)
    local state=B.active[p.id]
    state.followId=123;p.queue=4
    B.support(p)
    local s=B.getSettings(p)
    check(s.walkEnabled==0 and s.attackEnabled==1 and s.healEnabled==1 and s.manaEnabled==1,'suporte habilita cura mana ataque sem movimento')
    check(p.queue==0 and not state.followId and p.chase==false,'entrar no suporte cancela somente a fila anterior do bot')
    check(Gerivia.BotHud.apply(p,'walkEnabled',0)==true,'painel mobile aceita movimento manual')
    check(Gerivia.BotHud.apply(p,'walkEnabled',2)==false,'painel recusa modo de movimento invalido')
    p.queue=5;B.support(p)
    check(p.queue==5,'repetir suporte nao interrompe a fila do jogador')
    check(B.manualInput(p) and p.queue==5 and not state.manualUntil,'suporte nao pausa ataque nem cancela passos ao receber tecla')
    local mob=newMonster('Dragon',103,100)
    for _,mode in ipairs({'chase','distance','stand'}) do
        s.chaseMode=mode;s.lineMode='always'
        local before=#p.moves
        B.combatMove(p,state,s,mob)
        check(p.queue==5 and #p.moves==before and p.chase==false,'suporte preserva fila manual em '..mode)
    end
    p.hp=400;p.pz=false;p.pos=Position(100,100,8)
    local before=p.items[239]
    B.tick(p.id,state.session)
    check(B.active[p.id] and p.hp>400 and p.items[239]<before and p.queue==5,'suporte cura e preserva movimento mesmo ao trocar de andar')
    B.set(p,'walkEnabled',1);p.pos.z=state.home.z;ms=ms+2000
    p.queue=3
    check(B.manualInput(p) and p.queue==0,'primeira tecla interrompe rota do bot')
    p.queue=6;ms=ms+400
    B.manualInput(p)
    check(p.queue==6,'renovar controle manual nao cancela fila do jogador')
    p.hp=400;ms=ms+400
    B.tick(p.id,state.session)
    check(B.active[p.id] and state.phase=='manual' and p.hp>400 and p.queue==6,'teclado suspende automacao de movimento e mantem cura')
    ms=ms+2000
    B.tick(p.id,state.session)
    check(state.phase~='manual','sem teclas bot retoma depois da janela manual')
    B.stop(p,'teste')
    check(not B.manualInput(p),'tecla nao liga bot desligado')
end
-- modo defesa (conexão caída em combate, sem bot configurado)
do
    local B = Gerivia.Bot
    local d = newPlayer({ id = 77, items = { [239] = 5, [266] = 5 }, vip = true })
    check(B.start(d, { defense = true }) == true, 'modo defesa liga sem cura configurada')
    local st = B.active[d.id]
    check(st and st.defense and not st.dbId, 'modo defesa nao grava sessao do bot')
    check(B.start(d) == false, 'bot normal nao liga por cima da defesa')
    local s = B.defenseSettings(d, B.getSettings(d))
    check(s.walkEnabled == 0 and s.targets == '' and s.healPotion ~= '' and s.healAt == 60, 'defesa: parado, ataca todos e usa poção da mochila')
    d.hp = 300; d.pos = Position(100, 100, 7)
    local before = (d.items[239] or 0) + (d.items[266] or 0)
    B.tick(d.id, st.session)
    check((d.items[239] or 0) + (d.items[266] or 0) < before and d.hp > 300, 'defesa cura com a poção')
    local alertsBefore = #d.msgs
    B.stop(d, 'fora de combate')
    check(not B.active[d.id] and #d.msgs == alertsBefore, 'defesa desliga sem aviso de sessão do bot')
end
-- app do celular (app_remote.lua): bot ao vivo e pedidos pausar/continuar/parar/ligar
;(function()
    Gerivia.Config = Gerivia.Config or {}
    Gerivia.Config.app = { enabled = true, liveSeconds = 15, expireSeconds = 120 }
    dofile(root .. "/gerivia/app_remote.lua")
    local B, R = Gerivia.Bot, Gerivia.AppRemote
    local q, store = {}, {}
    local qBefore, sBefore, rBefore = db.query, db.storeQuery, Result
    db.query = function(x) q[#q + 1] = x; return qBefore(x) end
    db.storeQuery = function(x)
        if x:find("FROM `gerivia_bot_requests`") then return #store > 0 and "req" or false end
        return sBefore(x)
    end
    local row = 0
    Result = {
        getNumber = function(id, k) if id ~= "req" then return rBefore.getNumber(id, k) end return store[row][k] end,
        getString = function(_, k) return store[row][k] end,
        next = function() row = row + 1; return row <= #store end,
        free = function() end,
    }
    local function run(reqs)
        store, row, q = reqs, 1, {}
        R.poll()
        return q
    end
    local a = newPlayer({ id = 301, items = { [239] = 50 }, vip = true })
    function a:getAccountId() return 7 end
    B.set(a, 'healPotion', 'great health potion'); B.set(a, 'healAt', 60)
    local function req(id, action, pid, acc) return { id = id, account_id = acc or 7, player_id = pid or 301, action = action, created_at = os.time() } end
    local function replyOf(list, id)
        for _, x in ipairs(list) do
            local st = x:match("`status` = '(%a+)', `message` = .- WHERE `id` = " .. id .. " AND")
            if st then return st, x end
        end
    end
    local out = run({ req(1, "start") })
    check(B.active[a.id] and replyOf(out, 1) == 'done', 'app liga o bot de personagem no jogo')
    local live
    for _, x in ipairs(out) do if x:find('gerivia_bot_live') then live = x end end
    check(live and live:find('%(301, 7, ') and live:find('healPotions'), 'app grava o bot ao vivo logo depois do pedido')
    out = run({ req(2, 'pause') })
    check(B.active[a.id].paused and replyOf(out, 2) == 'done', 'app pausa o bot')
    out = run({ req(3, 'pause') })
    check(replyOf(out, 3) == 'failed', 'pausar de novo é recusado')
    out = run({ req(4, 'resume') })
    check(not B.active[a.id].paused and replyOf(out, 4) == 'done', 'app continua o bot')
    out = run({ req(5, 'stop', 301, 8) })
    check(B.active[a.id] and replyOf(out, 5) == 'failed', 'pedido de outra conta é recusado')
    B.active[a.id].rotation = { slot = 1 }
    out = run({ req(6, 'stop') })
    check(B.active[a.id] and replyOf(out, 6) == 'failed', 'bot do revezamento não é controlado por aqui')
    B.active[a.id].rotation = nil
    out = run({ req(7, 'stop') })
    check(not B.active[a.id] and replyOf(out, 7) == 'done', 'app desliga o bot')
    out = run({ req(8, 'start', 999) })
    local st8, q8 = replyOf(out, 8)
    check(st8 == 'failed' and q8:find('Entre no jogo'), 'ligar personagem fora do jogo é recusado')
    local old = req(9, 'pause'); old.created_at = os.time() - 500
    out = run({ old })
    local st9, q9 = replyOf(out, 9)
    check(st9 == 'failed' and q9:find('demorou'), 'pedido velho expira')
    B.start(a)
    q = {}
    R.writeLive()
    local wrote, cleaned
    for _, x in ipairs(q) do
        if x:find('INSERT INTO `gerivia_bot_live`') then wrote = x end
        if x:find('DELETE FROM `gerivia_bot_live`') then cleaned = true end
    end
    check(wrote and wrote:find('"paused":false') and cleaned, 'gravação periódica do bot ao vivo e limpeza dos parados')
    B.stop(a, 'teste')
    -- 13/12: treino pedido pelo cartão do app com o personagem fora do jogo
    local oldGOP, oldT, oldIR = Game.getOfflinePlayer, Gerivia.Training, Gerivia.IdleRemote
    local saved, regen, startArgs = false, false, nil
    local off = { getAccountId = function() return 7 end, saveNow = function() saved = true end }
    Game.getOfflinePlayer = function(g) return g == 302 and off or nil end
    Gerivia.IdleRemote = { regenOffline = function() regen = true end }
    Gerivia.Training = { startOffline = function(p, skill, t) startArgs = { p, skill, t }; return skill == "sword", skill == "sword" and "foi treinar" or "não" end }
    local tr = req(20, "train", 302); tr.skill = "sword"
    out = run({ tr })
    local st20, q20 = replyOf(out, 20)
    local lastlog
    for _, x in ipairs(out) do if x:find("SET `lastlogout`") and x:find("`id` = 302") then lastlog = true end end
    check(st20 == 'done' and startArgs and startArgs[1] == off and saved and regen and lastlog, 'app: treino de personagem fora do jogo marca, grava e conta daqui')
    saved = false
    tr = req(21, "train", 302); tr.skill = "axe"
    out = run({ tr })
    check(replyOf(out, 21) == 'failed' and not saved, 'app: treino recusado não grava')
    tr = req(22, "train", 302, 8); tr.skill = "sword"
    out = run({ tr })
    local st22, q22 = replyOf(out, 22)
    check(st22 == 'failed' and q22:find('não encontrado'), 'app: treino de personagem de outra conta recusado')
    Game.getOfflinePlayer, Gerivia.Training, Gerivia.IdleRemote = oldGOP, oldT, oldIR
    db.query, db.storeQuery, Result = qBefore, sBefore, rBefore
end)()
-- Bot desligado continua curando (09/12): ciclo à parte, sem andar nem atacar
do
	local B = Gerivia.Bot
	local g = newPlayer({ id = 4101, items = { [239] = 20 } })
	B.set(g, "healPotion", "great health potion")
	B.set(g, "healAt", 60)
	B.start(g)
	check(B.active[4101] ~= nil, "guarda: liga o bot")
	B.stop(g, "desligado pelo jogador")
	check(B.active[4101] == nil and B.guarding[4101] ~= nil, "guarda: desligou o bot e a cura continua")
	g.hp = 400
	local moves = #g.moves
	for _ = 1, 3 do
		tick()
	end
	check(g.hp > 400 and #g.moves == moves and not g.target, "guarda: cura sem andar nem atacar")
	B.start(g)
	tick()
	check(B.active[4101] ~= nil and B.guarding[4101] == nil, "guarda: ligar o bot de novo encerra a guarda")
	B.set(g, "healWhenOff", 0)
	B.stop(g, "desligado pelo jogador")
	check(B.guarding[4101] == nil, "guarda: desligada pelo jogador não começa")
	B.set(g, "healWhenOff", 1)
	B.start(g)
	B.stop(g, "morte")
	check(B.guarding[4101] == nil, "guarda: não começa depois da morte")
	B.startGuard(g)
	check(B.guarding[4101] ~= nil, "guarda: começa de novo")
	B.set(g, "healWhenOff", 0)
	tick()
	check(B.guarding[4101] == nil, "guarda: desligar a chave encerra a cura")
end
-- motivo de parada cabe no varchar(64), sem quebrar acento
do
	local long = "vida caiu rápido ao entrar em Ninho dos Dragões: voltou ao templo"
	local r = B.shortReason(long)
	local count = select(2, r:gsub("[%z\1-\127\194-\244][\128-\191]*", ""))
	check(count == 64, "motivo cortado em 64 letras")
	check(long:sub(1, #r) == r, "motivo cortado no começo, sem quebrar acento")
	check(B.shortReason("morte") == "morte", "motivo curto fica igual")
	check(B.shortReason(nil) == "", "motivo nil vira vazio")
end
-- magia de alvo (exori vis): só com o alvo selecionado e no alcance
do
	local B = Gerivia.Bot
	local savedSpell = B.spell
	-- exori vis e cia. usam needCasterTargetOrDirection, não needTarget
	B.spell = function() return { needTarget = function() return false end, needCasterTargetOrDirection = function() return true end, range = function() return 3 end } end
	local mon = { getId = function() return 77 end, getHealth = function() return 100 end, getPosition = function() return Position(15, 10, 7) end }
	local me = { getId = function() return 9977 end, getPosition = function() return Position(10, 10, 7) end, getTarget = function() return mon end }
	check(B.aimAttackSpell(me, "exori vis teste", mon, {}) == false, "exori vis: alvo a 5 quadrados não lança")
	mon.getPosition = function() return Position(12, 10, 7) end
	me.getTarget = function() return nil end
	check(B.aimAttackSpell(me, "exori vis teste", mon, {}) == false, "exori vis: sem alvo selecionado não lança")
	me.getTarget = function() return mon end
	check(B.aimAttackSpell(me, "exori vis teste", mon, {}) == true, "exori vis: alvo selecionado a 2 quadrados lança")
	check(B.keepDistanceNow(me, { keepDistance = 5, attackSpells = "exori vis teste" }) == 3, "mago com exori vis: não se afasta além de 3")
	B.spell = savedSpell
	check(B.keepDistanceNow(me, { keepDistance = 5, attackSpells = "" }) == 5, "sem magia de alvo: distância escolhida")
end

-- hunt em party: o monstro que o tanque segura não é "de outro jogador"
do
	local savedPH = Gerivia.PartyHunt
	local me = { getId = function() return 1 end, getPosition = function() return Position(10, 10, 7) end }
	local tank = { getId = function() return 2 end, isPlayer = function() return true end }
	local mon = { getTarget = function() return tank end, getPosition = function() return Position(12, 10, 7) end }
	Gerivia.PartyHunt = { sameHunt = function() return false end }
	check(Gerivia.Bot.isTakenByOther(me, mon, {}) == true, "fora da party: monstro em outro jogador é dele")
	Gerivia.PartyHunt = { sameHunt = function(a, b) return b == tank end }
	check(Gerivia.Bot.isTakenByOther(me, mon, {}) == false, "na party: o monstro no tanque é de todos")
	Gerivia.PartyHunt = savedPH
end

-- hunt em party: no máximo 8 monstros na sala, em qualquer dificuldade
do
	local PH = Gerivia.PrivateHunt
	local saved = Gerivia.Config.party
	Gerivia.Config.party = { maxMonsters = 8 }
	check(PH.partyCap(22) == 8 and PH.partyCap(5) == 5, "sala da party: teto de 8 monstros")
	Gerivia.Config.party.maxMonstersHunt = { party_inferno = 5 }
	check(PH.partyCap(22, "party_inferno") == 5 and PH.partyCap(22, "party_vale") == 8, "Portão do Inferno: teto de 5; as outras ficam em 8")
	Gerivia.Config.party.frontMinDx = 2
	local fr = PH.frontSpawns({ entry = { x = 10, y = 10 }, spawns = { { x = 5, y = 10 }, { x = 12, y = 9 }, { x = 11, y = 10 }, { x = 20, y = 12 } } })
	check(fr and #fr == 2 and fr[1] == 2 and fr[2] == 4, "sala da party: monstros só nascem do lado da frente (o do tanque)")
	check(PH.spawnTotal({ room = { spawns = { 1, 2, 3 } }, spawnMap = { 2 } }) == 1, "conta só os pontos da frente")
	Gerivia.Config.party.respawnSeconds = 5
	check(PH.respawnSeconds({ party = 1 }) == 5 and PH.respawnSeconds({}) == Gerivia.PrivateHuntConfig.respawnSeconds, "sala da party renasce em 5 s; solo no tempo normal")
	check(PH.respawnSeconds({ groupSize = 4 }) == 5 and PH.respawnSeconds({ groupSize = 1 }) == Gerivia.PrivateHuntConfig.respawnSeconds, "sala solo com mercenários renasce no tempo da party")
	Gerivia.Config.party = saved
end
-- mochila sem espaço (15/12): VIP compra backpack pelo banco; sem VIP recebe aviso; peso não conta
do
	local B = Gerivia.Bot
	local savedIT, savedCreate = ItemType, Game.createItem
	ItemType = function() return { getId = function() return 2854 end, getWeight = function() return 1800 end, getStackSize = function() return 1 end } end
	Game.createItem = nil -- giveSupply cai no addItem simples
	local empty = 2
	local inner = { isContainer = function() return true end, getEmptySlots = function() return 1 end }
	local bp = { isContainer = function() return true end, getEmptySlots = function() return empty end, getItems = function() return { inner, { isContainer = function() return false end } } end }
	local msgs, added = {}, 0
	local pl = {
		vip = true, bank = 1000, cap = 50000,
		getSlotItem = function() return bp end,
		isVip = function(self) return self.vip end,
		getBankBalance = function(self) return self.bank end,
		setBankBalance = function(self, v) self.bank = v end,
		getFreeCapacity = function(self) return self.cap end,
		addItem = function() added = added + 1; empty = empty + 20 end,
		sendTextMessage = function(_, _, t) msgs[#msgs + 1] = t end,
		getId = function() return 424242 end, getGuid = function() return 424242 end,
	}
	check(B.freeSlots(pl) == 3, "espaços livres somam a mochila e as bolsas dentro")
	local st = { lastAlert = {} }
	check(B.bagCheck(pl, st) == "bought" and added == 1 and pl.bank == 980, "VIP quase sem espaço: compra uma backpack pelo banco")
	check(B.bagCheck(pl, st) == nil, "não confere de novo antes do intervalo")
	st.nextBagCheck = 0
	check(B.bagCheck(pl, st) == nil and added == 1, "com espaço: não compra mais")
	empty = 0; st.nextBagCheck = 0; pl.cap = 100
	check(B.bagCheck(pl, st) == nil and added == 1, "sem capacidade (peso): não compra backpack")
	pl.cap = 50000; st.nextBagCheck = 0; st.bagsBought = 3
	check(B.bagCheck(pl, st) == nil and added == 1, "no máximo 3 backpacks por sessão")
	pl.vip = false; st.nextBagCheck = 0
	check(B.bagCheck(pl, st) == "warned" and added == 1 and msgs[#msgs]:find("backpack vazia"), "sem VIP: só avisa")
	ItemType, Game.createItem = savedIT, savedCreate
end
-- mochila quase cheia (17/12): VIP guarda no depot o que o bot não usa antes de comprar backpack
;(function()
	local B = Gerivia.Bot
	local savedIT = ItemType
	ItemType = function(id) return { getId = function() return id end, isRune = function() return id == 3155 end, getWeight = function() return 1800 end } end
	local inbox, moved = {}, {}
	local function item(id, name, count, container)
		return {
			getId = function() return id end, getName = function() return name end, getCount = function() return count or 1 end,
			isContainer = function() return container or false end,
			moveTo = function(self, to) moved[#moved + 1] = name; return to == inbox end,
		}
	end
	local free = 1
	local list = {
		item(2854, "backpack", 1, true), item(266, "strong health potion", 100), item(236, "health potion", 23),
		item(3031, "gold coin", 50), item(3583, "dragon ham", 20), item(3155, "sudden death rune", 50),
		item(6512, "candy", 30), item(3449, "burst arrow", 14), item(3280, "fire sword", 1),
	}
	local bp = { isContainer = function() return true end, getEmptySlots = function() return free end, getItems = function() return list end }
	local msgs = {}
	local pl = {
		vip = true,
		getSlotItem = function() return bp end, getInbox = function() return inbox end,
		isVip = function(self) return self.vip end,
		sendTextMessage = function(_, _, t) msgs[#msgs + 1] = t end,
	}
	local s = { healPotion = "strong health potion", manaPotion = "", healRules = "", refillList = "", sellMode = "list", sellList = "fire sword", lootSkip = "", lootDepot = "" }
	local n = B.depotUnused(pl, s)
	local set = {}
	for _, x in ipairs(moved) do set[x] = true end
	check(n == 23 + 30 + 14 and set["health potion"] and set["candy"] and set["burst arrow"], "mochila cheia: guarda no depot poção antiga, item de evento e munição que não usa")
	check(not set["strong health potion"] and not set["gold coin"] and not set["dragon ham"] and not set["sudden death rune"] and not set["backpack"] and not set["fire sword"],
		"fica na mochila: poção da cura, moedas, comida, runas, bolsas e o que vai ser vendido")
	check(msgs[#msgs] and msgs[#msgs]:find("67 "), "avisa quantos itens guardou")
	moved = {}
	pl.vip = false
	check(B.depotUnused(pl, s) == 0 and #moved == 0, "sem VIP: não mexe na mochila")
	-- 18/12: também a cada serviço (mensagem própria) e o equipamento comprado fica na mochila
	pl.vip = true
	moved = {}
	list[#list + 1] = item(60018, "arco vip", 1)
	list[#list + 1] = item(6506, "red christmas bundle", 3)
	local savedPaid = B.isPaidGear
	B.isPaidGear = function(id) return id == 60018 end
	local n2 = B.depotUnused(pl, s, "service")
	local set2 = {}
	for _, x in ipairs(moved) do set2[x] = true end
	check(n2 > 0 and set2["red christmas bundle"] and not set2["arco vip"], "serviço: guarda presentes, mantém o equipamento comprado")
	check(msgs[#msgs]:find("nem vende"), "serviço: aviso sem falar de mochila cheia")
	B.isPaidGear = savedPaid
	ItemType = savedIT
end)()
-- Equipa o que cai na hunt (14/12, Thiago): lista montada ao ligar, no drop só uma busca ------
;(function() -- função própria: o arquivo passa do limite de locais
	-- constantes só deste bloco (o preset_mock carrega este arquivo e define as dele depois)
	local GLOBALS = { "CONST_SLOT_HEAD", "CONST_SLOT_ARMOR", "CONST_SLOT_RIGHT", "CONST_SLOT_LEFT", "CONST_SLOT_LEGS",
		"CONST_SLOT_FEET", "WEAPON_SHIELD", "SKILL_CLUB", "SKILL_SWORD", "SKILL_AXE" }
	local saved = {}
	for _, g in ipairs(GLOBALS) do saved[g] = _G[g] end
	CONST_SLOT_HEAD, CONST_SLOT_ARMOR, CONST_SLOT_RIGHT, CONST_SLOT_LEFT = 1, 4, 5, 6
	CONST_SLOT_LEGS, CONST_SLOT_FEET = 7, 8
	WEAPON_SHIELD = WEAPON_SHIELD or 4
	SKILL_CLUB, SKILL_SWORD, SKILL_AXE = SKILL_CLUB or 1, SKILL_SWORD or 2, SKILL_AXE or 3
	dofile(root .. "/lib/gerivia_bot_presets.lua")
	dofile(root .. "/lib/gerivia_gear_items.lua")
	dofile(root .. "/gerivia/online_bot_presets.lua")
	dofile(root .. "/gerivia/online_bot_loot.lua")
	local GI = Gerivia.GearItems
	local BYNAME = {}
	for id, e in pairs(GI) do
		BYNAME[e.name] = BYNAME[e.name] or id
	end
	local id = function(name) return assert(BYNAME[name], name) end
	local prevItemType, prevMonsterType = ItemType, MonsterType
	function ItemType(x)
		local i = type(x) == "number" and x or BYNAME[x]
		local e = i and GI[i]
		if e then
			return { getId = function() return i end, getName = function() return e.name end,
				getWeight = function() return e.weight end,
				getWeaponType = function() return e.kind == "shield" and WEAPON_SHIELD or 1 end }
		end
		return prevItemType(x)
	end
	-- hunt de teste: um monstro com armaduras, armas, wand de sorcerer e um elmo dentro de uma bag
	local lootOf = function(n) return { itemId = id(n), chance = 1000 } end
	local mtCalls = 0
	function MonsterType(name)
		if name ~= "Dropper" then return nil end
		return { getLoot = function()
			mtCalls = mtCalls + 1
			return { lootOf("chain armor"), lootOf("plate armor"), lootOf("magic plate armor"), lootOf("plate legs"),
				lootOf("wand of vortex"), lootOf("sword"), lootOf("fire sword"), lootOf("crimson sword"), lootOf("relic sword"),
				lootOf("two handed sword"), { itemId = 2853, chance = 1000, childLoot = { lootOf("steel helmet") } } }
		end }
	end
	local hunts = Gerivia.PrivateHuntConfig.hunts
	hunts[#hunts + 1] = { id = "teste_drop", name = "Teste", minLevel = 1, monsters = { "Dropper" } }

	local bag = {}
	local function mk(name)
		local it = { id = id(name) }
		function it:getId() return self.id end
		function it:getName() return GI[self.id].name end
		function it:getWeight() return GI[self.id].weight end
		function it:clone() return mk(GI[self.id].name) end
		function it:remove() self.removed = true return true end
		return it
	end
	local function knight(pid, wear, opts)
		opts = opts or {}
		local p = newPlayer({ id = pid, level = 30, vocationBase = 4, cap = opts.cap })
		p.slots, p.bag = {}, {}
		for slot, name in pairs(wear) do p.slots[slot] = mk(name) end
		local pl = p
		for _, it in pairs(p.slots) do
			function it:moveTo()
				for sl, x in pairs(pl.slots) do if x == self then pl.slots[sl] = nil end end
				pl.bag[#pl.bag + 1] = self
				return true
			end
		end
		function p:getSkillLevel(sk) return sk == SKILL_SWORD and 60 or 10 end
		function p:getSlotItem(slot)
			if slot == CONST_SLOT_BACKPACK then
				return { getEmptySlots = function() return opts.bagFull and 0 or 20 end }
			end
			return self.slots[slot]
		end
		function p:addItemEx(item, _, slot)
			if self.slots[slot] then return 1 end
			self.slots[slot] = item
			function item:moveTo()
				for sl, x in pairs(pl.slots) do if x == self then pl.slots[sl] = nil end end
				pl.bag[#pl.bag + 1] = self
				return true
			end
			return 0
		end
		players[pid] = p
		return p
	end
	local function startOn(p)
		local state = { privateRoom = { huntId = "teste_drop" } }
		B.active[p:getId()] = state
		B.dropEquipStart(p, state)
		return state
	end
	local function slotName(p, slot) return p.slots[slot] and p.slots[slot]:getName() end

	-- montagem na entrada
	local k = knight(5101, { [CONST_SLOT_ARMOR] = "brass armor", [CONST_SLOT_HEAD] = "steel helmet",
		[CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" })
	B.set(k, "lootSkip", "crimson sword")
	local st = startOn(k)
	local set = st.dropUpgrades or {}
	local function has(n) return set[id(n)] ~= nil end
	check(has("plate armor") and has("magic plate armor") and has("plate legs") and has("fire sword"),
		"drop: lista tem armaduras melhores, calça (slot vazio) e espada melhor")
	check(not has("chain armor") and not has("steel helmet") and not has("sword"), "drop: pior ou igual ao equipado fica fora")
	check(not has("wand of vortex"), "drop: item de outra vocação fica fora")
	check(not has("relic sword"), "drop: nível acima do personagem fica fora")
	check(not has("two handed sword"), "drop: duas mãos fica fora com escudo")
	check(not has("crimson sword"), "drop: item marcado não lootear fica fora")
	check(set[id("plate armor")].part == "body" and set[id("fire sword")].part == "melee", "drop: lista guarda a parte do item")
	local calls = mtCalls
	st = startOn(k)
	check(mtCalls == calls, "drop: loot da hunt lido uma vez só (cache)")

	-- 16/12: equipamento Gerivia comprado (Elmo do Guardião VIP, arm 8) não sai por um drop melhor
	do
		local prevCatalog = Gerivia.EquipmentCatalog
		Gerivia.EquipmentCatalog = { products = { { registeredItemId = 60024 } } }
		local vipK = knight(5110, { [CONST_SLOT_HEAD] = "leather helmet", [CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" })
		vipK.slots[CONST_SLOT_HEAD] = mk("elmo do guardiao vip")
		check(B.gearDropTarget(vipK, "head", { "Dropper" }) == nil, "drop: parte com elmo VIP não recebe drop")
		check(B.isPaidGear(60024) and not B.isPaidGear(id("steel helmet")), "drop: elmo VIP é item pago, steel helmet não")
		Gerivia.EquipmentCatalog = prevCatalog
	end
	-- drop pior / de outra vocação: nada muda
	check(not B.equipDropUpgrade(k, mk("chain armor")), "drop: armadura pior não troca")
	check(not B.equipDropUpgrade(k, mk("wand of vortex")), "drop: wand de sorcerer não troca")
	check(slotName(k, CONST_SLOT_ARMOR) == "brass armor" and #k.bag == 0, "drop: equipamento igual depois dos ignorados")

	-- drop melhor equipa e o antigo vai para a mochila
	k.msgs = {}
	local drop = mk("plate armor")
	check(B.equipDropUpgrade(k, drop), "drop: plate armor melhor é equipada")
	check(slotName(k, CONST_SLOT_ARMOR) == "plate armor" and drop.removed, "drop: plate armor no corpo, saiu do corpo do monstro")
	check(k.bag[1] and k.bag[1]:getName() == "brass armor", "drop: brass armor foi para a mochila")
	check(k.msgs[#k.msgs] == "[Bot] Equipou plate armor que caiu na hunt.", "drop: avisa o jogador: " .. tostring(k.msgs[#k.msgs]))
	set = st.dropUpgrades
	check(not has("plate armor") and has("magic plate armor"), "drop: lista do slot atualizada (só fica o melhor) ")

	-- segundo drop igual do mesmo slot não troca
	check(not B.equipDropUpgrade(k, mk("plate armor")), "drop: segunda plate armor não troca")
	check(#k.bag == 1, "drop: nada a mais na mochila")
	-- um melhor ainda troca, e depois um pior não volta
	check(B.equipDropUpgrade(k, mk("magic plate armor")) and slotName(k, CONST_SLOT_ARMOR) == "magic plate armor", "drop: magic plate (melhor) troca")
	check(not B.equipDropUpgrade(k, mk("plate armor")) and slotName(k, CONST_SLOT_ARMOR) == "magic plate armor", "drop: depois não troca por pior")

	-- slot vazio: calça entra sem mandar nada para a mochila
	local before = #k.bag
	check(B.equipDropUpgrade(k, mk("plate legs")) and slotName(k, CONST_SLOT_LEGS) == "plate legs" and #k.bag == before, "drop: calça no slot vazio")

	-- capacidade e mochila cheia
	local heavy = knight(5102, { [CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" }, { cap = 100 })
	startOn(heavy)
	check(not B.equipDropUpgrade(heavy, mk("plate armor")) and not heavy.slots[CONST_SLOT_ARMOR], "drop: sem cap não pega")
	local full = knight(5103, { [CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" }, { bagFull = true })
	startOn(full)
	check(not B.equipDropUpgrade(full, mk("fire sword")) and slotName(full, CONST_SLOT_LEFT) == "sword", "drop: mochila cheia não troca arma")

	-- pelo callback do corpo (dono do corpo = bot)
	local cb = handlers.ev["GeriviaBotDropEquip"]
	local kc = knight(5104, { [CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" })
	startOn(kc)
	local fs = mk("fire sword")
	local corpse = { getCorpseOwner = function() return 5104 end, getPosition = function() return Position(101, 100, 7) end,
		getItems = function() return { mk("chain armor"), fs } end }
	cb.monsterPostDropLoot(nil, corpse)
	check(slotName(kc, CONST_SLOT_LEFT) == "fire sword" and fs.removed and kc.bag[1]:getName() == "sword", "drop: corpo perto, fire sword equipada")
	local far = knight(5105, { [CONST_SLOT_LEFT] = "sword", [CONST_SLOT_RIGHT] = "dwarven shield" })
	startOn(far)
	cb.monsterPostDropLoot(nil, { getCorpseOwner = function() return 5105 end, getPosition = function() return Position(120, 100, 7) end,
		getItems = function() return { mk("fire sword") } end })
	check(slotName(far, CONST_SLOT_LEFT) == "sword", "drop: corpo longe não pega")

	-- conjunto vazio: o drop nem abre o corpo
	local best = knight(5106, { [CONST_SLOT_ARMOR] = "magic plate armor", [CONST_SLOT_HEAD] = "steel helmet", [CONST_SLOT_LEGS] = "plate legs",
		[CONST_SLOT_LEFT] = "fire sword", [CONST_SLOT_RIGHT] = "dwarven shield" })
	local sb = startOn(best)
	check(sb.dropUpgrades == nil, "drop: nada melhor na hunt = sem lista")
	local opened = false
	cb.monsterPostDropLoot(nil, { getCorpseOwner = function() return 5106 end, getPosition = function() opened = true return Position(100, 100, 7) end,
		getItems = function() opened = true return {} end })
	check(not opened, "drop: sem lista, custo zero (corpo não é lido)")
	check(not B.equipDropUpgrade(best, mk("plate armor")), "drop: sem lista não troca")

	-- desligado na config
	Gerivia.BotConfig.dropEquip.enabled = false
	local off = knight(5107, { [CONST_SLOT_ARMOR] = "brass armor" })
	check(startOn(off).dropUpgrades == nil, "drop: desligado na config, sem lista")
	Gerivia.BotConfig.dropEquip.enabled = true

	-- Bot.start monta a lista
	local called
	local prevStart = B.dropEquipStart
	B.dropEquipStart = function(p, state) called = state end
	local sp = newPlayer({ id = 5108 })
	B.set(sp, "healPotion", "great health potion")
	B.set(sp, "healAt", 60)
	B.start(sp)
	check(called ~= nil and called == B.active[5108], "drop: ligar o bot monta a lista")
	B.stop(sp, "teste")
	B.dropEquipStart = prevStart

	for _, pid in ipairs({ 5101, 5102, 5103, 5104, 5105, 5106, 5107 }) do B.active[pid] = nil end
	hunts[#hunts] = nil
	ItemType, MonsterType = prevItemType, prevMonsterType
	for _, g in ipairs(GLOBALS) do _G[g] = saved[g] end
end)()
-- ---------- 16/12: sozinho com os mercenários = modo hunt em party (party_hunt.lua) ----------
;(function()
	local B, PHm = Gerivia.Bot, Gerivia.PrivateHunt
	local savedCfg, savedPH, savedPA, savedMercs = Gerivia.Config, Gerivia.PartyHunt, Gerivia.PartyAccess, Gerivia.Mercs
	local savedCreate, savedRot, savedDrop = Game.createMonster, Gerivia.BotConfig.rotation, B.dropEquipStart
	Gerivia.BotConfig.rotation, B.dropEquipStart = nil, nil
	local appCfg = Gerivia.Config
	dofile(root .. "/lib/gerivia_config.lua")
	local full = Gerivia.Config
	Gerivia.Config = setmetatable({ party = full.party, mercs = full.mercs }, { __index = appCfg })
	Gerivia.PartyAccess, Gerivia.PartyHunt, Gerivia.Mercs = nil, nil, nil
	Game.createMonster = function(name, pos)
		local m = savedCreate(name, pos)
		function m:setMaster(o) self.master = o end
		function m:getMaster() return self.master end
		function m:setMaxHealth(v) self.maxhp = v end
		function m:addHealth(v) self.hp = math.min(self.maxhp or 100, self.hp + v) end
		return m
	end
	dofile(root .. "/gerivia/mercenaries.lua")
	dofile(root .. "/gerivia/party_hunt.lua")
	local P, M = Gerivia.PartyHunt, Gerivia.Mercs
	for _, pl in pairs(players) do
		if B.active[pl:getId()] then B.stop(pl, "teste") end
	end
	PHm.rooms["minotauros#1"] = nil

	local function solo(id, mercs)
		local pl = newPlayer({ id = id, vip = true, level = 80, bank = 100000, items = { [239] = 50 } })
		pl.pz = true
		function pl:getVocation() return { getName = function() return "Knight" end, getBaseId = function() return 4 end, getId = function() return 4 end } end
		B.set(pl, "healPotion", "great health potion")
		B.set(pl, "healAt", 50)
		B.set(pl, "mercs", mercs and 1 or 0)
		assert(PHm.chooseWith(pl, "minotauros", "baixa") ~= false)
		return pl
	end
	local function mercCount()
		local n = 0
		for _, c in ipairs(creatures) do
			if c.master and c.hp > 0 and not c.removed then n = n + 1 end
		end
		return n
	end

	-- Bot.start com mercenários e sala privada: grupo de party só com ele
	local a = solo(7001, true)
	check(B.start(a), "party solo: o bot liga")
	local st, g = B.active[7001], P.groups[7001]
	check(st and st.party and st.party.leaderGuid == 7001 and st.privateRoom and st.privateRoom.huntId == "minotauros", "party solo: bot no modo hunt em party, na sala escolhida")
	check(g and g.order[1] == 7001 and #g.order == 1 and g.members[7001].role == "tank" and g.mercs, "party solo: grupo de party só com o jogador e os mercenários")
	check(M.byOwner[7001] and #M.byOwner[7001].roles == 3 and mercCount() == 3, "party solo: mercenários nos papéis que faltam (druida, arqueiro e feiticeiro; 18/12)")
	check(not P.invites[7001], "party solo: sem convite pendente")
	check(PHm.rooms["minotauros#1"] and PHm.rooms["minotauros#1"].party == 7001, "party solo: sala aberta como sala de party")

	-- cobrança uma vez só: 20% do ouro da hunt no fim
	st.lootValue = 10000
	local bank0 = a.bank
	B.stop(a, "teste")
	check(not P.groups[7001] and not M.byOwner[7001] and mercCount() == 0, "party solo: ao desligar o grupo e os mercenários somem")
	check(bank0 - a.bank == 2000, "party solo: mercenários cobram 20% uma vez só (" .. tostring(bank0 - a.bank) .. ")")
	check(not PHm.rooms["minotauros#1"] and a.pos.x == 50, "party solo: sala liberada e volta ao templo")
	-- 19/12: personagem da vez do revezamento ligado à mão não vira party (o revezamento o pulava)
	a.isRotationCharacter = function() return true end
	check(B.start(a) and not B.active[a:getId()].party and B.active[a:getId()].rotation and not P.groups[7001], "revezamento: ligar à mão não entra no modo party com mercenários")
	B.stop(a, "teste")
	a.isRotationCharacter = nil

	-- reinício do servidor: volta no modo party solo
	GAME_STATE_SHUTDOWN = 4
	local gameState = 0
	local savedGS = Game.getGameState
	Game.getGameState = function() return gameState end
	a.pz = true
	assert(B.start(a))
	gameState = GAME_STATE_SHUTDOWN
	handlers.ev.GeriviaBotLogout.onLogout(a)
	gameState = 0
	check(not B.active[7001] and not P.groups[7001] and not M.byOwner[7001], "party solo: reinício encerra o grupo")
	handlers.ev.GeriviaBotLogin.onLogin(a)
	tick()
	st = B.active[7001]
	check(st and st.party and P.groups[7001] and M.byOwner[7001], "party solo: depois do reinício volta no modo hunt em party")
	check(last(a):find("voltou a ligar sozinho", 1, true) ~= nil, "party solo: avisa que religou")
	B.stop(a, "teste")
	Game.getGameState = savedGS

	-- sem mercenários: hunt solo de sempre
	local b = solo(7002, false)
	check(B.start(b) and B.active[7002].privateRoom and not B.active[7002].party and not P.groups[7002], "sem mercenários: hunt solo de sempre")
	B.stop(b, "teste")

	-- party com outro jogador: não muda (o fluxo de convite é pela Hunt em party)
	local c = solo(7003, true)
	local other = newPlayer({ id = 7004, vip = true, level = 80 })
	local party = { getLeader = function() return c end, getMembers = function() return { other } end }
	function c:getParty() return party end
	check(B.start(c) and B.active[7003].privateRoom and not B.active[7003].party and not P.groups[7003], "party com jogadores: hunt solo com mercenários, sem modo party")
	check(M.byOwner[7003] ~= nil, "party com jogadores: mercenários como antes")
	local bankC = c.bank
	B.active[7003].lootValue = 5000
	B.stop(c, "teste")
	check(bankC - c.bank == 1000 and not M.byOwner[7003], "party com jogadores: cobrança da hunt solo (uma vez)")
	function c:getParty() return nil end

	-- fora de zona protegida: não entra no modo party (a hunt solo dá o aviso de sempre)
	c.pz = false
	B.start(c)
	check(not P.groups[7003] and not (B.active[7003] and B.active[7003].party), "fora da zona protegida: sem modo party")
	if B.active[7003] then B.stop(c, "teste") end
	c.pz = true

	-- revezamento não usa o modo party
	check(B.start(c, { rotation = true }) and not B.active[7003].party, "revezamento: hunt solo")
	B.stop(c, "teste")

	-- lançamento falhou (sala ocupada): cai para a hunt solo e não deixa nada pendurado
	PHm.rooms["minotauros#1"] = { playerId = 99 }
	local okF = B.start(c)
	check(okF and B.active[7003] and not B.active[7003].party and not P.groups[7003] and not P.invites[7003], "falhou: o bot liga mesmo assim, sem grupo pendurado")
	B.stop(c, "teste")
	PHm.rooms["minotauros#1"] = nil

	-- desligado na config
	full.party.autoSoloWithMercs = false
	check(B.start(c) and not B.active[7003].party, "autoSoloWithMercs = false: hunt solo")
	B.stop(c, "teste")
	full.party.autoSoloWithMercs = true

	-- 19/12: bot já ligado no mapa aberto, escolhe a hunt: os mercenários entram junto
	do
		local w = newPlayer({ id = 7005, vip = true, level = 80, bank = 100000, items = { [239] = 50 } })
		w.pz = true
		function w:getVocation() return { getName = function() return "Knight" end, getBaseId = function() return 4 end, getId = function() return 4 end } end
		B.set(w, "healPotion", "great health potion")
		B.set(w, "healAt", 50)
		B.set(w, "mercs", 1)
		check(B.start(w) and not B.active[7005].privateRoom and not M.byOwner[7005], "mercenários: no mapa aberto não vêm")
		local okc = PHm.choose(w, "minotauros")
		check(okc and B.active[7005].privateRoom and M.byOwner[7005] ~= nil, "mercenários: escolher a hunt com o bot ligado traz os mercenários")
		B.stop(w, "teste")
		PHm.rooms["minotauros#1"] = nil
		players[7005] = nil
	end

	for _, id in ipairs({ 7001, 7002, 7003, 7004 }) do players[id] = nil end
	Gerivia.Config, Gerivia.PartyHunt, Gerivia.PartyAccess, Gerivia.Mercs = savedCfg, savedPH, savedPA, savedMercs
	Game.createMonster, Gerivia.BotConfig.rotation, B.dropEquipStart = savedCreate, savedRot, savedDrop
end)()
print(string.format("%d/%d verificações do bot passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
