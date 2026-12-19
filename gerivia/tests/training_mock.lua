-- Teste do treino offline pelo painel (lib/gerivia_training.lua + panel_hud.lua) com uma imitação
-- mínima do Canary. Uso: luajit gerivia/tests/training_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now = 1800000000
os.time = function()
	return now
end
logger = { info = function() end, error = function(...) print("logger.error", ...) end }
MESSAGE_EVENT_ADVANCE = 1
TILESTATE_PROTECTIONZONE = 1
ACCOUNT_TYPE_GAMEMASTER = 4
CONDITION_INFIGHT, CONDITIONID_DEFAULT = 1, 0
SKILL_FIST, SKILL_CLUB, SKILL_SWORD, SKILL_AXE, SKILL_DISTANCE, SKILL_SHIELD, SKILL_MAGLEVEL, SKILL_NONE = 0, 1, 2, 3, 4, 5, 7, -1
WEAPON_NONE, WEAPON_SWORD, WEAPON_CLUB, WEAPON_AXE, WEAPON_SHIELD, WEAPON_DISTANCE, WEAPON_WAND, WEAPON_FIST = 0, 1, 2, 3, 4, 5, 6, 9
CONST_SLOT_LEFT, CONST_SLOT_RIGHT = 6, 5

local fails = 0
local function check(cond, what)
	if cond then
		print("ok   " .. what)
	else
		fails = fails + 1
		print("FALHOU " .. what)
	end
end

local handlers = {}
local function reg()
	return function(n)
		local e = { n = n }
		function e:register()
			handlers[self.n] = self
		end
		function e:interval() end
		return e
	end
end
CreatureEvent = reg()
GlobalEvent = reg()

local weaponOf = { [3264] = WEAPON_SWORD, [3274] = WEAPON_AXE, [3349] = WEAPON_DISTANCE, [3425] = WEAPON_SHIELD }
function ItemType(id)
	return {
		getWeaponType = function()
			return weaponOf[id] or WEAPON_NONE
		end,
		isStackable = function()
			return false
		end,
	}
end

local events = {}
function addEvent(fn, ms)
	events[#events + 1] = fn
end
local players = {}
function Player(id)
	return players[id]
end

dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_training.lua")
local T = Gerivia.Training

-- recomendação (regra pura) ---------------------------------------------------------------
check(T.recommend({ base = "mage" }) == "magic", "mago: nível mágico")
check(T.recommend({ base = "paladin", weapon = "sword" }) == "distance", "paladino: distância mesmo com espada")
check(T.recommend({ base = "monk" }) == "fist", "monge: punhos")
check(T.recommend({ base = "knight", weapon = "axe", skills = { sword = 80, axe = 20 } }) == "axe", "knight: arma na mão vence a skill maior")
check(T.recommend({ base = "knight", skills = { sword = 30, axe = 20, club = 50 } }) == "club", "knight sem arma: melhor skill de corpo a corpo")
check(T.recommend({ base = "knight", weapon = "distance", skills = { sword = 12, axe = 12, club = 12 } }) == "sword", "knight com arco e skills iguais: espada")
check(T.recommend({ base = "none", weapon = "distance" }) == "distance", "sem vocação com arco: distância")
check(T.recommend({}) == "sword", "sem dados: espada")

-- jogador imitado ---------------------------------------------------------------------------
local sent, removed = {}, {}
Gerivia.BotHud = {
	send = function(p, msg)
		sent[#sent + 1] = msg
	end,
}
local function newPlayer(o)
	local p = {
		id = o.id or 1,
		vip = o.vip ~= false,
		base = o.base or 4,
		hands = o.hands or {},
		skills = o.skills or {},
		ml = o.ml or 0,
		bank = o.bank or 43200000,
		fight = o.fight or false,
		pz = o.pz or false,
		trainSkill = SKILL_NONE,
		msgs = {},
		op = {},
	}
	function p:getId()
		return self.id
	end
	function p:getGuid()
		return self.id
	end
	function p:getName()
		return "Teste"
	end
	function p:getLevel()
		return 50
	end
	function p:isVip()
		return self.vip
	end
	function p:getPremiumDays()
		return 0
	end
	function p:getBankBalance()
		return 0
	end
	function p:getMoney()
		return 0
	end
	function p:getStamina()
		return 2520
	end
	function p:getAccountId()
		return 1
	end
	function p:getAccountType()
		return 1
	end
	function p:getGroup()
		return { getId = function()
			return 1
		end }
	end
	function p:getVocation()
		local b = self.base
		return { getBaseId = function()
			return b
		end }
	end
	function p:getSlotItem(slot)
		local id = self.hands[slot]
		return id and { getId = function()
			return id
		end } or nil
	end
	function p:getSkillLevel(s)
		for _, d in ipairs(T.SKILLS) do
			if _G[d.const] == s then
				return self.skills[d.key] or 10
			end
		end
		return 10
	end
	function p:getBaseMagicLevel()
		return self.ml
	end
	function p:getMagicLevel()
		return self.ml
	end
	p.lastLogout = o.lastLogout or 0
	function p:getLastLogout()
		return self.lastLogout
	end
	function p:addOfflineTrainingTime(ms)
		self.bank = math.min(43200000, self.bank + ms)
	end
	function p:getOfflineTrainingTime()
		return self.bank
	end
	function p:setOfflineTrainingSkill(s)
		self.trainSkill = s
	end
	function p:getOfflineTrainingSkill()
		return self.trainSkill
	end
	function p:isPzLocked()
		return self.pz
	end
	function p:getCondition(c)
		return (c == CONDITION_INFIGHT and self.fight) and {} or nil
	end
	function p:sendTextMessage(_, text)
		self.msgs[#self.msgs + 1] = text
	end
	function p:sendCancelMessage(text)
		self.msgs[#self.msgs + 1] = text
	end
	function p:registerEvent() end
	function p:sendExtendedOpcode(op, buf)
		self.op[#self.op + 1] = Gerivia.fromJson(buf)
	end
	function p:remove()
		removed[#removed + 1] = self.id
	end
	players[p.id] = p
	return p
end

-- tela ----------------------------------------------------------------------------------------
local knight = newPlayer({ id = 1, base = 4, hands = { [CONST_SLOT_LEFT] = 3274, [CONST_SLOT_RIGHT] = 3425 }, skills = { sword = 60, axe = 40 } })
local v = T.view(knight)
check(v.recommended == "axe" and v.canStart, "knight com machado na mão: recomenda machado e pode treinar")
local recCount = 0
for _, s in ipairs(v.skills) do
	if s.recommended then
		recCount = recCount + 1
	end
end
check(#v.skills == 6 and recCount == 1, "6 skills, uma recomendada")
check(v.bankSeconds == 43200 and v.appUrl == "https://gerivia.com/app", "tempo guardado e endereço do app")

local mage = newPlayer({ id = 2, base = 2, ml = 30 })
check(T.view(mage).recommended == "magic", "druida: nível mágico")

-- validação ---------------------------------------------------------------------------------
local free = newPlayer({ id = 3, vip = false })
local ok, why = T.start(free, "sword")
check(not ok and why:find("VIP"), "sem VIP: recusa")
check(free.trainSkill == SKILL_NONE, "sem VIP: nada marcado")

local fighting = newPlayer({ id = 4, fight = true })
ok, why = T.start(fighting, "sword")
check(not ok and why:find("combate"), "em combate: recusa")

local empty = newPlayer({ id = 5, bank = 300000 })
ok, why = T.start(empty, "sword")
check(not ok and why:find("guardado"), "menos de 10 min guardados: recusa")

ok, why = T.start(knight, "bogus")
check(not ok, "skill desconhecida: recusa")

-- início --------------------------------------------------------------------------------------
sent = {}
ok = T.start(knight, "axe")
check(ok and knight.trainSkill == SKILL_AXE, "marca a skill")
check(sent[1] and sent[1].t == "noreconnect" and sent[1].kind == "training" and sent[1].go == "https://gerivia.com/app", "avisa o cliente: não reconectar e ir para o app")
check(#removed == 0, "não tira na hora (o aviso precisa chegar)")
for _, fn in ipairs(events) do
	fn()
end
events = {}
check(removed[1] == knight.id, "tira o personagem depois")

-- aviso de saída ----------------------------------------------------------------------------
check(T.leaveNotice("idle").go ~= nil, "hunt idle pedida: vai para o app")
check(T.leaveNotice("idle_auto").go == nil, "idle automática do celular: não vai para o app")
check(T.leaveNotice("market").go == nil, "mercado: não vai para o app")
Gerivia.Config.app.redirectOnLeave = false
check(T.leaveNotice("training").go == nil and T.leaveNotice("training").t == "noreconnect", "redirectOnLeave desligado: só não reconecta")
Gerivia.Config.app.redirectOnLeave = true

-- painel (opcode 203) -------------------------------------------------------------------------
Gerivia.Idle = { activeHunt = function()
	return nil
end }
dofile(root .. "/gerivia/panel_hud.lua")
local P = Gerivia.Panel
local pk = newPlayer({ id = 6, base = 3 })
P.handle(pk, Gerivia.toJson({ a = "open", s = "training" }))
local last = pk.op[#pk.op]
check(last and last.t == "screen" and last.s == "training" and last.d.recommended == "distance", "painel: tela de treino do paladino")
local n0 = #pk.op
P.handle(pk, Gerivia.toJson({ a = "do", s = "training", op = "start", skill = 7 }))
last = pk.op[n0 + 1]
check(last.t == "result" and last.ok == false and pk.trainSkill == SKILL_NONE, "painel: skill que não é texto é recusada")
check(pk.op[n0 + 2] and pk.op[n0 + 2].t == "screen", "painel: depois da recusa a tela volta")
local before = #pk.op
P.handle(pk, Gerivia.toJson({ a = "do", s = "training", op = "start", skill = "distance" }))
check(pk.op[before + 1].t == "result" and pk.op[before + 1].ok == true and #pk.op == before + 1, "painel: inicia sem mandar tela nova")
check(pk.trainSkill == SKILL_DISTANCE, "painel: distância marcada")

-- 19/12: revezamento marca o treino de quem sai da vez
local rpal = newPlayer({ id = 30, base = 3 })
local rs = T.markForRotation(rpal)
check(rs and rs.key == "distance" and rpal.trainSkill == SKILL_DISTANCE, "revezamento: paladino treina distância")
check(T.markForRotation(rpal) == nil and rpal.trainSkill == SKILL_DISTANCE, "revezamento: já treinando não troca")
local rshort = newPlayer({ id = 31, base = 1, bank = 100000 })
check(T.markForRotation(rshort) == nil and rshort.trainSkill == SKILL_NONE, "revezamento: sem 10 min guardados não marca")
local rfree = newPlayer({ id = 32, vip = false })
check(T.markForRotation(rfree) == nil and rfree.trainSkill == SKILL_NONE, "revezamento: sem VIP não marca")

-- 13/12: treino pelo app com o personagem já fora do jogo
local off = newPlayer({ id = 20, bank = 0, lastLogout = now - 7200 })
ok, why = T.startOffline(off, "sword", now)
check(ok and off.trainSkill == SKILL_SWORD and off.bank == 7200000, "fora do jogo: soma as 2 h fora ao tempo guardado e marca a skill")
check(type(why) == "string" and why:find("até 2 h"), "fora do jogo: mensagem com as horas")
ok, why = T.startOffline(off, "axe", now)
check(not ok and why:find("já está treinando") and off.trainSkill == SKILL_SWORD, "fora do jogo: já treinando não troca")
local offFree = newPlayer({ id = 21, vip = false, lastLogout = now - 7200 })
ok = T.startOffline(offFree, "sword", now)
check(not ok and offFree.trainSkill == SKILL_NONE, "fora do jogo: sem VIP recusado")
local offShort = newPlayer({ id = 22, bank = 0, lastLogout = now - 300 })
ok, why = T.startOffline(offShort, "sword", now)
check(not ok and why:find("Sem tempo") and offShort.trainSkill == SKILL_NONE, "fora do jogo: menos de 10 min guardados recusado")
local offFull = newPlayer({ id = 23, bank = 43000000, lastLogout = now - 86400 * 3 })
ok = T.startOffline(offFull, "magic", now)
check(ok and offFull.bank == 43200000 and offFull.trainSkill == SKILL_MAGLEVEL, "fora do jogo: tempo guardado não passa de 12 h")
ok = T.startOffline(newPlayer({ id = 24 }), "bogus", now)
check(not ok, "fora do jogo: skill desconhecida")
Gerivia.Idle = { activeHunt = function(g) return g == 25 and {} or nil end }
local offIdle = newPlayer({ id = 25, lastLogout = now - 7200 })
ok, why = T.startOffline(offIdle, "sword", now)
check(not ok and why:find("hunt idle") and offIdle.trainSkill == SKILL_NONE, "fora do jogo: em hunt idle recusado")
Gerivia.Idle = { activeHunt = function() return nil end }

local home = P.Screens.home(newPlayer({ id = 7, vip = false }), { quiet = true })
local found
for _, s in ipairs(home.systems) do
	if s.id == "training" then
		found = s
	end
end
check(found and found.hint == "Só VIP", "início: botão Treino offline (sem VIP diz só VIP)")

print(fails == 0 and "TUDO OK" or (fails .. " falhas"))
os.exit(fails == 0 and 0 or 1)
