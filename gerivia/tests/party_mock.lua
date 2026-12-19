-- Teste da hunt em party (party_hunt.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/party_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now = 1800000000
os.time = function() return now end
systemTime = function() return now * 1000 end
MESSAGE_EVENT_ADVANCE = 19
TILESTATE_PROTECTIONZONE = 1
CONST_ME_TELEPORT = 11
CONDITION_MANASHIELD = 99

local events = {}
function addEvent(f, ms, ...) events[#events + 1] = { f = f, args = { ... } } end
local handlers = {}
function CreatureEvent(n)
	local e = { n = n }
	function e:register() handlers[self.n] = self end
	return e
end

dofile(root .. "/lib/gerivia_config.lua")

local byGuid, byId, spectators = {}, {}, {}
function Player(x) return byGuid[x] or byId[x] end
Game = { getSpectators = function() return spectators end }
-- KV global imitado (kv.scoped("player"):scoped(guid):scoped(...))
local kvData = {}
local function kvScope(path)
	return {
		scoped = function(_, name) return kvScope(path .. "/" .. name) end,
		get = function(_, k) return kvData[path .. ":" .. k] end,
		set = function(_, k, v) kvData[path .. ":" .. k] = v end,
		remove = function(_, k) kvData[path .. ":" .. k] = nil end,
	}
end
kv = { scoped = function(name) return kvScope(name) end }

local function newParty(leader)
	local party = { leader = leader, members = {}, shared = false }
	function party:getLeader() return self.leader end
	function party:getMembers() return self.members end
	function party:setSharedExperience(v) self.shared = v end
	return party
end

local function newPlayer(guid, name, voc, opts)
	opts = opts or {}
	local p = { guid = guid, id = guid + 1000, name = name, voc = voc, level = opts.level or 60, bank = opts.bank or 1000,
		vip = opts.vip ~= false, pz = opts.pz ~= false, msgs = {}, casts = {}, hp = 100, maxHp = 100, pos = { x = 100, y = 100, z = 7 } }
	function p:getGuid() return self.guid end
	function p:getId() return self.id end
	function p:getName() return self.name end
	function p:getLevel() return self.level end
	function p:getExperience() return self.exp or 0 end
	function p:isVip() return self.vip end
	function p:isPlayer() return true end
	function p:isMonster() return false end
	function p:getVocation() return { getBaseId = function() return p.voc end, getId = function() return p.vocId or p.voc end } end
	function p:getParty() return self.party end
	function p:getTile() return { hasFlag = function() return p.pz end } end
	function p:isPzLocked() return false end
	function p:getBankBalance() return self.bank end
	function p:setBankBalance(v) self.bank = v end
	function p:sendTextMessage(_, t) self.msgs[#self.msgs + 1] = t end
	function p:teleportTo(pos) self.pos = pos; return true end
	function p:getPosition() return self.pos end
	function p:getTown() return { getTemplePosition = function() return { x = 1, y = 1, z = 7, sendMagicEffect = function() end } end } end
	function p:getHealth() return self.hp end
	function p:getMaxHealth() return self.maxHp end
	function p:getCondition() return nil end
	function p:getTarget() return self.target end
	function p:setTarget(t) self.target = t; return true end
	function p:getItemCount() return 0 end
	byGuid[guid], byId[p.id] = p, p
	return p
end

local function lastMsg(p) return p.msgs[#p.msgs] or "" end

-- bot e respawn privado imitados
local started, stopped = {}, {}
Gerivia.Bot = { active = {} }
local Bot = Gerivia.Bot
function Bot.start(p, opts)
	Bot.active[p:getId()] = { party = opts.party, privateRoom = opts.party.room }
	started[#started + 1] = { p = p, opts = opts }
	return true
end
function Bot.stop(p, reason)
	local st = Bot.active[p:getId()]
	Bot.active[p:getId()] = nil
	stopped[#stopped + 1] = { p = p, reason = reason }
	if st and st.party then Gerivia.PartyHunt.onBotStop(p, st, reason) end
end
function Bot.cast(p, words) p.casts[#p.casts + 1] = words; return true end

local hunt = { id = "dragoes", name = "Ninho dos Dragões", minLevel = 42, rooms = { { spawns = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 } } } }
function Gerivia.privateHuntsForMenu(party) if party then return {} end return { hunt } end
Gerivia.PrivateHuntConfig = { hunts = { hunt } }
local entryPos = { x = 500, y = 500, z = 7, sendMagicEffect = function() end, getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end }
Gerivia.PrivateHunt = { rooms = {} }
function Gerivia.PrivateHunt.enter(leader, huntId)
	-- igual ao real: o retorno não traz a entrada; ela fica em rooms[key].room.entry
	local room = { key = "r1", huntId = huntId, route = {}, name = hunt.name }
	Gerivia.PrivateHunt.rooms.r1 = { count = 4, room = { spawns = hunt.rooms[1].spawns, entry = entryPos } }
	leader:teleportTo(entryPos)
	return room
end

-- chão: fields por "x,y" e quadrados bloqueados (Tile e queryAdd imitados)
FIELDS, BLOCKED = {}, {}
function Position(x, y, z)
	local q = { x = x, y = y, z = z }
	q.getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
	return q
end
RETURNVALUE_NOERROR = 0
DIRECTION_NORTH, DIRECTION_EAST, DIRECTION_SOUTH, DIRECTION_WEST = 0, 1, 2, 3
DIRECTION_SOUTHWEST, DIRECTION_SOUTHEAST, DIRECTION_NORTHWEST, DIRECTION_NORTHEAST = 4, 5, 6, 7
function Tile(pos)
	return { getFieldItem = function() return FIELDS[pos.x .. "," .. pos.y] end,
		queryAdd = function() return BLOCKED[pos.x .. "," .. pos.y] and 1 or 0 end }
end
local invites = {}
Gerivia.Menu = { partyInvite = function(p, leaderName, leaderGuid, h, role) invites[#invites + 1] = { p = p, leaderGuid = leaderGuid, role = role } end }

-- mercenários imitados: monstros criados com Game.createMonster
local creatures, nextCid, combats = {}, 5000, {}
function Creature(id) return creatures[id] end
function Game.createMonster(name, pos)
	nextCid = nextCid + 1
	local m = { cid = nextCid, name = name, hp = 500, maxHp = 500, pos = { x = pos.x, y = pos.y, z = pos.z } }
	function m:getId() return self.cid end
	function m:isPlayer() return false end
	function m:setMaster(o) self.master = o end
	function m:getMaster() return self.master end
	function m:setMaxHealth(v) self.maxHp = v end
	function m:addHealth(v) self.hp = math.min(self.maxHp, self.hp + v) end
	function m:getHealth() return self.hp end
	function m:getMaxHealth() return self.maxHp end
	function m:getPosition() local q = self.pos; q.getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end; q.sendMagicEffect = function() end; return q end
	function m:remove() creatures[self.cid] = nil end
	creatures[m.cid] = m
	return m
end
-- como o Canary (combat.cpp): cura de summon em quem não é jogador é descartada
function doTargetCombatHealth(src, target, kind, lo, hi)
	if kind == COMBAT_HEALING and src.getMaster and src:getMaster() and src ~= target and not target:isPlayer() then
		return
	end
	combats[#combats + 1] = { src = src, target = target, kind = kind, lo = lo, hi = hi }
end
COMBAT_PHYSICALDAMAGE, COMBAT_HEALING, CONST_ME_DRAWBLOOD, CONST_ME_HITAREA, CONST_ME_MAGIC_BLUE = 1, 2, 3, 4, 5
local settings = {}
function Bot.getSettings(p) return { mercs = settings[p:getGuid()] or 0 } end
dofile(root .. "/gerivia/mercenaries.lua")
local M = Gerivia.Mercs

RETURNVALUE_YOUMAYNOTATTACKTHISPLAYER = 7
local callbacks = {}
function EventCallback(name)
	local cb = { name = name }
	function cb:register() callbacks[self.name] = self end
	return cb
end
dofile(root .. "/gerivia/party_hunt.lua")
local P = Gerivia.PartyHunt

local checks = 0
local function check(cond, what)
	checks = checks + 1
	if not cond then error("falhou: " .. what, 2) end
end

-- papéis
local knight = newPlayer(1, "Kina", 4, { bank = 10000 })
local druid = newPlayer(2, "Drui", 2, { bank = 5000 })
local sorc = newPlayer(3, "Sorc", 1, { bank = 2000 })
check(P.role(knight) == "tank" and P.role(druid) == "healer" and P.role(sorc) == "damage", "papel por vocação")
check(P.role(newPlayer(9, "Monk", 9)) == "melee", "monk ataca colado")

-- chamar sem party / sem ser líder / sem VIP
check(not P.call(knight, "dragoes"), "sem party não chama")
-- 15/12: sem party, com os mercenários ligados (VIP): entra sozinho, sem precisar de druida
settings[knight:getGuid()] = 1
do
	local okS, errS, hS, memS, solo = P.canCall(knight, "dragoes")
	check(okS and solo and #memS == 1 and memS[1] == knight, "sozinho com mercenários: pode chamar a hunt em party " .. tostring(errS))
	knight.vip = false
	check(not P.canCall(knight, "dragoes"), "sozinho sem VIP: não chama")
	knight.vip = true
end
settings[knight:getGuid()] = 0
local party = newParty(knight)
party.members = { druid, sorc }
knight.party, druid.party, sorc.party = party, party, party
party.members = { sorc }
local okD, errD = P.call(knight, "dragoes")
check(not okD and errD:find("druida"), "party sem druida não chama")
party.members = { druid, sorc }
local ok, err = P.call(druid, "dragoes")
check(not ok and err:find("líder"), "só o líder chama")
knight.vip = false
ok, err = P.call(knight, "dragoes")
check(not ok and err:find("VIP"), "líder precisa de VIP")
knight.vip = true
sorc.level = 30
ok, err = P.call(knight, "dragoes")
check(not ok and err:find("Sorc"), "membro abaixo do nível bloqueia e diz quem")
sorc.level = 60
local hunts = P.huntsFor(knight)
check(#hunts == 1, "lista as hunts que cabem no menor nível")

-- cliente com o assistente: o convite abre o assistente da hunt; sem ele, a janela antiga
do
	local wiz = {}
	Gerivia.BotHud = { partyWizard = function(m, info) if m == druid then wiz[#wiz + 1] = info; return true end return false end }
	check(P.call(knight, "dragoes"), "líder chama (assistente)")
	check(#wiz == 1 and wiz[1].mode == "invite" and wiz[1].hunt == "dragoes" and wiz[1].leader == knight:getGuid(), "druida recebe o assistente da hunt")
	check(#invites == 1 and invites[1].p == sorc, "quem não tem o assistente recebe a janela de convite")
	P.invites[knight:getGuid()] = nil
	for i = #invites, 1, -1 do invites[i] = nil end
	Gerivia.BotHud = nil
end

-- convite e início
check(P.call(knight, "dragoes"), "líder chama")
check(#invites == 2 and invites[1].role == "healer", "convite para os 2 membros, com o papel")
check(not P.call(knight, "dragoes"), "não chama duas vezes")
P.answer(druid, 1, true)
check(#started == 0, "espera todos responderem")
sorc.pz = false
P.answer(sorc, 1, true)
check(#started == 2, "começa com quem está em zona protegida (líder + druid)")
check(lastMsg(sorc):find("zona protegida"), "avisa quem ficou de fora")
check(party.shared, "liga a XP compartilhada")
check(druid.pos == entryPos and knight.pos == entryPos, "membros vão para a sala da party")
check(Gerivia.PrivateHunt.rooms.r1.count == math.min(8, math.ceil(4 * (1 + Gerivia.Config.party.extraPerMember))), "sala com mais monstros, até 8")
check(Gerivia.Config.party.maxMonsters == 8, "teto de 8 monstros na sala da party (config)")
local g = P.groups[1]
check(g and g.members[2].role == "healer", "grupo guarda o papel")
check(started[2].opts.party.leaderName == "Kina", "bot do membro sabe quem é o líder")
check(lastMsg(knight):find("exeta res"), "tanque sem promoção é avisado que o bot não usa exeta res")
-- área sem fogo amigo dentro da hunt em party
local ff = callbacks.GeriviaPartyHuntNoFriendlyFire
check(ff and ff.creatureOnTargetCombat(knight, druid) == false, "área do tanque não pega o druid da mesma hunt")
check(ff.creatureOnTargetCombat(druid, sorc) == true, "quem ficou de fora pode levar (fora da hunt)")
local summon = { isPlayer = function() return false end, getMaster = function() return knight end }
check(ff.creatureOnTargetCombat(summon, druid) == false, "summon do membro também não pega")
check(ff.creatureOnTargetCombat(knight, knight) == true, "a si mesmo: sem mudança")
check(P.sameHunt(knight, druid) and not P.sameHunt(knight, sorc), "sameHunt só com a mesma hunt")
-- líder fora da tela: o membro anda até ele
local walked
local function Pos(x, y, z) return { x = x, y = y, z = z, getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end } end
Bot.walkTowards = function(pl, st, to) walked = { pl = pl, to = to }; return true end
knight.pos = Pos(520, 500, 7); druid.pos = Pos(500, 500, 7)
check(P.regroup(druid, Bot.active[druid:getId()]) and walked.pl == druid and walked.to.x == 520, "membro longe anda até o líder")
walked = nil
druid.pos = Pos(519, 500, 7)
check(not P.regroup(druid, Bot.active[druid:getId()]) and not walked, "perto do líder: não anda")
check(not P.regroup(knight, Bot.active[knight:getId()]), "o líder não se reagrupa")
check(P.overlay(druid, Bot.active[druid:getId()], {}).partyRegroup == 1, "membro sem aviso de líder perdido (anda até ele)")
-- a party anda junta (sem barreira)
local savedBarrier = P.groups[1].barrier
P.groups[1].barrier = nil
knight.pos = Pos(520, 500, 7); druid.pos = Pos(510, 500, 7)
check(P.overlay(knight, Bot.active[knight:getId()], { walkEnabled = 1 }).walkEnabled == 0, "líder espera o membro que ficou longe")
check(P.overlay(druid, Bot.active[druid:getId()], {}).chaseMode == "stand", "membro longe não persegue monstro: volta para o líder")
walked = nil
P.tick(druid, Bot.active[druid:getId()], {})
check(walked and walked.to.x == 520, "membro longe anda até o líder mesmo lutando")
druid.pos = Pos(519, 500, 7)
check(P.overlay(knight, Bot.active[knight:getId()], { walkEnabled = 1 }).walkEnabled == 1, "todos perto: o líder segue a rota")
check(P.overlay(druid, Bot.active[druid:getId()], { chaseMode = "auto" }).chaseMode == "auto", "membro perto: caça do jeito da vocação")
Bot.active[knight:getId()].partyPulling = true
check(P.overlay(knight, Bot.active[knight:getId()], { walkEnabled = 1 }).walkEnabled == 0, "tanque puxando: anda sozinho até o monstro")
Bot.active[knight:getId()].partyPulling = nil
-- em cima de fogo: um passo para o lado, sem sair de perto do líder
local moved
druid.move = function(self, dir) moved = dir; return true end
knight.pos = Pos(520, 500, 7); druid.pos = Pos(519, 500, 7)
FIELDS["519,500"] = { id = 2118 }
BLOCKED["519,499"] = true
P.tick(druid, Bot.active[druid:getId()], {})
check(moved == DIRECTION_EAST or moved == DIRECTION_SOUTH, "sai do fogo para um quadrado livre perto do líder (não para o bloqueado)")
moved = nil
P.tick(druid, Bot.active[druid:getId()], {})
check(moved == nil, "espera antes de outro passo")
FIELDS["519,500"], BLOCKED["519,499"] = nil, nil
P.groups[1].barrier = savedBarrier
knight.pos, druid.pos = entryPos, entryPos

-- overlay
local s = { healFriendAt = 0, healFriendSpell = "", healFriendRune = "", warEnabled = 0, enemyMode = "all", attackEnabled = 1 }
local stDruid = Bot.active[druid:getId()]
local o = P.overlay(druid, stDruid, s)
check(o.warEnabled == 1 and o.enemyMode == "off" and o.followLeader == 1 and o.combo == 0 and o.targetMode == "lowest", "membro segue o líder, sem PvP, alvo de menor vida")
check(o.leader == "Kina" and o.healFriendAt == 80 and o.healFriendSpell == "exura sio", "druid cura a party com exura sio")
check(o.healSpellAt == s.healSpellAt and o.manaAt == 85, "cura própria igual à da hunt individual; druida com mana acima de 85% na party")
check(P.overlay(knight, Bot.active[knight:getId()], s).manaAt == 70, "cavaleiro: mana acima de 70% na party")
check(o.healFriendAtFor(knight) == 80 and o.healFriendAtFor(druid) == 70, "druid foca o tanque (80%); os outros abaixo de 70%")
-- 15/12: druida e feiticeiro levam UH; com pouca mana curam com ela (nele e nos outros)
do
	local savedIT, savedParse = ItemType, Bot.parseHealRules
	ItemType = function(n) return { getId = function() return n == "ultimate healing rune" and 3160 or 0 end } end
	Bot.parseHealRules = function(enc)
		local out = {}
		for kind, name, pct, en in (enc or ""):gmatch("([%a]+)=([^=;:]+):(%d+):([01])") do
			out[#out + 1] = { kind = kind, name = name, pct = tonumber(pct), enabled = en == "1" }
		end
		return out
	end
	local oR = P.overlay(druid, stDruid, s)
	check((oR.refillList or ""):find("ultimate healing rune=30", 1, true), "druida na party: UH na reposição")
	check(not oR.runeHealing, "druida com mana cheia: cura com magia")
	local savedCount = druid.getItemCount
	druid.getItemCount = function(_, id) return id == 3160 and 20 or 0 end
	druid.getMana = function() return 300 end
	druid.getMaxMana = function() return 1000 end
	local sR = setmetatable({ healRules = "spell=exura vita:70:1;mana=ultimate mana potion:85:1" }, { __index = s })
	oR = P.overlay(druid, stDruid, sR)
	check(oR.runeHealing and oR.healFriendRune == "ultimate healing rune" and oR.healFriendSpell == "exura sio",
		"druida com 30% de mana: UH no cavaleiro primeiro (exura sio se faltar runa)")
	check(oR.healRules == "rune=ultimate healing rune:70:1;mana=ultimate mana potion:85:1", "druida com pouca mana: UH nele antes da magia")
	check(P.overlay(knight, Bot.active[knight:getId()], s).refillList == s.refillList, "cavaleiro não leva UH")
	druid.getItemCount, druid.getMana, druid.getMaxMana = savedCount, nil, nil
	ItemType, Bot.parseHealRules = savedIT, savedParse
end
-- 15/12: com druida, o monge cura o druida com exura tio sio abaixo de 50%
do
	local g = P.groups[stDruid.party.leaderGuid]
	local mk = newPlayer(9901, "Monge T", 9, { level = 200 })
	mk.pos = knight.pos
	g.members[9901] = { name = "Monge T", role = "melee" }
	local savedCan = Bot.canUseSpell
	Bot.canUseSpell = function() return true end
	local om = P.overlay(mk, { party = { role = "melee", leaderGuid = stDruid.party.leaderGuid, leaderName = "Kina" } }, s)
	check(om.healFriendSpell == "exura tio sio" and om.healFriendAtFor(druid) == 50 and om.healFriendAtFor(knight) == 35, "monge cura o druida abaixo de 50% (os outros só em emergência)")
	Bot.canUseSpell = savedCan
	g.members[9901] = nil
end
-- 17/12: mercenário na lista de cura (monstro, sem getGuid) não derruba o bot (Maly Wizak parada na hunt)
do
	local g = P.groups[stDruid.party.leaderGuid]
	local tankMerc = Game.createMonster(M.NAMES.tank, knight.pos)
	local healerMerc = Game.createMonster(M.NAMES.healer, knight.pos)
	function tankMerc:getName() return M.NAMES.tank end
	function healerMerc:getName() return M.NAMES.healer end
	local mk = newPlayer(9901, "Monge T", 9, { level = 200 })
	mk.pos = knight.pos
	g.members[9901] = { name = "Monge T", role = "melee" }
	local savedCan = Bot.canUseSpell
	Bot.canUseSpell = function() return true end
	local om = P.overlay(mk, { party = { role = "melee", leaderGuid = stDruid.party.leaderGuid, leaderName = "Kina" } }, s)
	check(om.healFriendAtFor(healerMerc) == 50 and om.healFriendAtFor(tankMerc) == 35, "monge: mercenária druida como o druida, sem erro")
	-- party sem druida: o paladino ajuda o mercenário tanque antes da emergência
	local saved = {}
	for guid, m in pairs(g.members) do
		saved[guid] = m.role
		if m.role == "healer" then m.role = "damage" end
	end
	local pa = newPlayer(9902, "Pala T", 3, { level = 190 })
	pa.pos = knight.pos
	g.members[9902] = { name = "Pala T", role = "damage" }
	local op = P.overlay(pa, { party = { role = "damage", leaderGuid = stDruid.party.leaderGuid, leaderName = "Kina" } }, s)
	local okT, atT = pcall(op.healFriendAtFor, tankMerc)
	check(okT and atT == 50, "sem druida: paladino cura o mercenário tanque abaixo de 50% " .. tostring(atT))
	check(op.healFriendAtFor(knight) == 50 and op.healFriendAtFor(healerMerc) == 35, "sem druida: tanque jogador 50%, os outros em emergência")
	for guid, r in pairs(saved) do g.members[guid].role = r end
	g.members[9901], g.members[9902] = nil, nil
	Bot.canUseSpell = savedCan
	tankMerc:remove(); healerMerc:remove()
end
do
	local g = P.groups[stDruid.party.leaderGuid]
	local m = g.members[druid:getGuid()]
	local old = m.role
	m.role = "melee"
	check(o.healFriendAtFor(druid) == 80, "quem luta colado também recebe a cura forte")
	m.role = old
end
check(o.attackEnabled == 1 and s.warEnabled == 0, "não muda a configuração salva do jogador")
local oL = P.overlay(knight, Bot.active[knight:getId()], s)
check(oL.followLeader == 0 and oL.combo == 0 and oL.leader == "", "líder anda a rota")

-- tanque puxa de volta o monstro que virou para o druid
local dragonPos
local dragon = { isMonster = function() return true end, getMaster = function() return nil end, getTarget = function() return druid end,
	getPosition = function() return dragonPos end }
spectators = { dragon }
-- longe do tanque: o exeta res não pega; o tanque anda até o monstro
local kp = knight:getPosition()
dragonPos = Pos(kp.x + 2, kp.y, kp.z)
walked = nil
P.tick(knight, Bot.active[knight:getId()], s)
check(#knight.casts == 0 and walked and walked.to.x == kp.x + 2, "monstro no druid longe do tanque: o tanque vai até ele, sem gastar exeta res")
check(Bot.active[knight:getId()].partyPulling == true, "tanque marcado como puxando")
-- do lado do tanque: exeta res
dragonPos = Pos(kp.x + 1, kp.y, kp.z)
P.tick(knight, Bot.active[knight:getId()], s)
check(knight.casts[1] == "exeta res", "knight usa exeta res quando o monstro vira para o druid")
P.tick(knight, Bot.active[knight:getId()], s)
check(#knight.casts == 1, "exeta res respeita o intervalo")
now = now + 3
P.tick(knight, Bot.active[knight:getId()], s)
check(#knight.casts == 2, "de novo depois do intervalo")
-- druid apanhando com vida baixa liga utamo vita
druid.hp = 50
P.tick(druid, stDruid, s)
check(druid.casts[1] == "utamo vita", "druid apanhando com vida baixa liga utamo vita")
druid.hp = 100
-- 15/12: monstro mirando o druid com a vida cheia: já liga o utamo vita
do
	stDruid.nextShield = 0
	local tgt = dragon.getTarget
	dragon.getTarget = function() return druid end
	local n0 = #druid.casts
	P.tick(druid, stDruid, s)
	local on = 0
	for i = n0 + 1, #druid.casts do on = on + (druid.casts[i] == "utamo vita" and 1 or 0) end
	check(on == 1, "monstro virou para o druid (vida cheia): liga o utamo vita na hora")
	dragon.getTarget = tgt
end
-- 15/12: hunt pesada (shieldHunts): utamo vita sem apanhar só no primeiro minuto
do
	local g = P.groups[1]
	local hunt0, start0 = g.huntId, g.startedAt
	g.huntId = "party_cripta"
	spectators = {}
	g.startedAt = now - 120
	now = now + 20
	local n0 = #druid.casts
	P.tick(druid, stDruid, s)
	local late = 0
	for i = n0 + 1, #druid.casts do late = late + (druid.casts[i] == "utamo vita" and 1 or 0) end
	check(late == 0, "hunt pesada: depois do primeiro minuto, sem apanhar não liga utamo vita")
	g.startedAt = now - 10
	now = now + 20
	g.startedAt = now - 10
	n0 = #druid.casts
	P.tick(druid, stDruid, s)
	local early = 0
	for i = n0 + 1, #druid.casts do early = early + (druid.casts[i] == "utamo vita" and 1 or 0) end
	check(early == 1, "hunt pesada: na entrada o utamo vita fica ligado")
	-- magia falhou (cooldown): tenta de novo no ciclo seguinte, sem esperar 10 s
	stDruid.nextShield = 0
	local realCast = Bot.cast
	Bot.cast = function(p, w) if w == "utamo vita" then return false end return realCast(p, w) end
	P.tick(druid, stDruid, s)
	Bot.cast = realCast
	n0 = #druid.casts
	P.tick(druid, stDruid, s)
	local retry = 0
	for i = n0 + 1, #druid.casts do retry = retry + (druid.casts[i] == "utamo vita" and 1 or 0) end
	check(retry == 1, "utamo vita que falhou é tentado de novo no ciclo seguinte")
	g.huntId, g.startedAt = hunt0, start0
	spectators = { dragon }
end
-- monstro no knight: ninguém faz nada
dragon.getTarget = function() return knight end
local before = #knight.casts
now = now + 3
P.tick(knight, Bot.active[knight:getId()], s)
check(#knight.casts == before, "monstro no tanque não precisa de exeta res")

-- divisão: knight lucrou 9000, druid gastou 1000 -> 4000 para cada
knight.bank, druid.bank = 19000, 4000
Bot.active[knight:getId()].partyGold = 9000 -- o knight recolheu 9000 de ouro
stDruid.suppliesSpent = 1000 -- o druid gastou 1000 na reposição
knight.target, druid.target = dragon, dragon
P.tick(knight, Bot.active[knight:getId()], s)
P.tick(druid, stDruid, s)
Bot.stop(knight, "desligado pelo jogador")
check(knight.bank == 14000 and druid.bank == 9000, "loot e gastos divididos igual (cada um +4000)")
check(knight.bank + druid.bank == 23000, "a divisão não cria nem some ouro")
check(not P.groups[1] and not P.byMember[2], "grupo fechado")
check(not Bot.active[druid:getId()], "bot do membro desliga junto")
check(lastMsg(druid):find("4.000"), "resumo com a parte de cada um")

-- membro sai antes: fica com o próprio resultado, a party continua
sorc.pz = true
P.call(knight, "dragoes")
P.answer(druid, 1, true)
P.answer(sorc, 1, true)
check(P.groups[1] and P.groups[1].members[3], "3 na party")
sorc.bank = sorc.bank + 500
Bot.stop(sorc, "desligado pelo jogador")
check(not P.groups[1].members[3] and P.groups[1].members[2], "sorc saiu, druid continua")
check(sorc.pos.x == 1, "quem sai volta ao templo")
Bot.stop(druid, "desligado pelo jogador")
check(not Bot.active[knight:getId()], "líder sozinho: a party acaba")

-- alguém morre: todos saem (os vivos voltam ao templo)
P.call(knight, "dragoes")
P.answer(druid, 1, true)
P.answer(sorc, 1, true)
sorc.pos = { x = 600, y = 600, z = 7 }
Gerivia.Config.party.replaceWithMerc = false
Bot.stop(druid, "morte")
Gerivia.Config.party.replaceWithMerc = true
check(not P.groups[1] and not Bot.active[knight:getId()] and not Bot.active[sorc:getId()], "sem substituto: um morreu, a party inteira sai")
check(sorc.pos.x == 1, "quem está vivo volta ao templo")

-- caiu ou morreu: um mercenário do mesmo papel entra no lugar e a party segue (15/12)
P.call(knight, "dragoes")
P.answer(druid, 1, true)
P.answer(sorc, 1, true)
druid.exp = 1000
P.groups[1].members[2].startExp = 400
Bot.stop(druid, "morte")
check(P.groups[1] and Bot.active[knight:getId()] and Bot.active[sorc:getId()], "morreu com substituto: a party continua")
local me = M.byOwner[knight:getId()]
check(me and me.free and me.ids.healer and Creature(me.ids.healer), "curandeira entrou no lugar do druida")
check(math.abs(M.xpFactor(knight) - M.shareMult(3, 3) / 3) < 1e-9, "18/12: substituto conta como jogador na divisão da XP (" .. M.xpFactor(knight) .. ")")
check(lastMsg(sorc):find("Um mercenário"), "a party é avisada do substituto")
local resumo = P.takeSummary(druid:getGuid())
check(resumo and resumo:find("morreu") and resumo:find("600") and resumo:find("continuou"), "resumo guardado para o próximo login")
check(P.takeSummary(druid:getGuid()) == nil, "o resumo abre uma vez só")
Bot.stop(sorc, "desligado pelo jogador")
check(not P.takeSummary(sorc:getGuid()), "quem desliga por vontade própria não ganha resumo")
check(P.droppedOut(sorc, "desligado pelo jogador") == false and P.droppedOut(sorc, "logout") and P.droppedOut(sorc, "morte"), "caiu/morreu pelo motivo, não pelo cliente aberto")
Bot.stop(knight, "fim")
check(not M.byOwner[knight:getId()] and not Creature(me.ids.healer), "fim da hunt: o substituto sai junto")

-- quem ficou parado não entra na divisão
P.call(knight, "dragoes")
P.answer(druid, 1, true)
P.answer(sorc, 1, true)
for _, pl in ipairs({ knight, druid, sorc }) do pl.target = dragon; P.tick(pl, Bot.active[pl:getId()], s) end
now = now + 600
knight.target = dragon
P.tick(knight, Bot.active[knight:getId()], s)
druid.target = dragon
P.tick(druid, Bot.active[druid:getId()], s)
sorc.target = nil
local sorcBank = sorc.bank
knight.bank = knight.bank + 2000
Bot.stop(knight, "desligado pelo jogador")
check(sorc.bank == sorcBank, "parado há mais de 5 min não divide")


-- Mercenários -----------------------------------------------------------------------------
local function posWithDistance(p) p.pos.getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end end
for _, pl in ipairs({ knight, druid, sorc }) do posWithDistance(pl) end
local mc = M.missingRoles({ mage = true })
check(#mc == 3 and mc[1] == "tank" and mc[2] == "healer" and mc[3] == "damage", "sorcerer sozinho: faltam tanque, druida e arqueiro (18/12: 4 vocações)")
check(#M.missingRoles({ tank = true, healer = true, melee = true, mage = true }) == 0, "party completa (monk no lugar do paladin): sem mercenários")
local mk = M.missingRoles({ tank = true, healer = true, melee = true })
check(#mk == 1 and mk[1] == "mage", "sem sorcerer: entra o feiticeiro")
check(M.VOC_ROLE[1] == "mage" and M.VOC_ROLE[2] == "healer" and M.VOC_ROLE[3] == "damage" and M.VOC_ROLE[4] == "tank" and M.VOC_ROLE[9] == "melee", "papel pela vocação")
check(math.abs(M.shareMult(1, 1) - 1.2) < 1e-9 and math.abs(M.shareMult(2, 2) - 1.3) < 1e-9 and math.abs(M.shareMult(3, 3) - 1.6) < 1e-9 and math.abs(M.shareMult(4, 4) - 2.0) < 1e-9, "bônus das vocações igual ao do Canary")
check(not M.wants(sorc), "opção desligada: sem mercenários")
settings[3] = 1
check(M.wants(sorc) and M.levelAllowance(sorc) == 15, "VIP com a opção ligada: 15 níveis abaixo")
sorc.vip = false
check(not M.wants(sorc) and M.levelAllowance(sorc) == 0, "sem VIP: sem mercenários")
sorc.vip = true
-- hunt solo do sorcerer nível 60, banco 5000
sorc.bank, sorc.pos = 5000, { x = 500, y = 500, z = 7 }
posWithDistance(sorc)
local e = M.summon(sorc, { mage = true })
check(e and #e.roles == 3 and creatures[e.ids.tank] and creatures[e.ids.healer] and creatures[e.ids.damage], "chama tanque, druida e arqueiro")
check(creatures[e.ids.tank].master == sorc and creatures[e.ids.tank].maxHp == 1000 + 38 * 60, "tanque é summon do dono, vida pelo nível (com itens Gerivia)")
check(M.summon(sorc, { mage = true }) == e, "não chama duas vezes")
check(math.abs(M.xpFactor(sorc) - 0.5) < 1e-9 and M.xpFactor(druid) == 1, "XP como party de 4 vocações: 200% / 4 = 50% com mercenários, 100% sem (18/12)")
-- tanque puxa o monstro que ataca o dono
local selected
local orc = { isMonster = function() return true end, getMaster = function() return nil end, getTarget = function() return sorc end,
	selectTarget = function(_, c) selected = c end, getHealth = function() return 100 end, getPosition = function() return { x = 501, y = 500, z = 7 } end }
spectators = { orc }
sorc.target = orc
creatures[e.ids.tank].pos = { x = 501, y = 501, z = 7 }
local mc = Gerivia.Config.mercs
mc.tauntChance = 100
M.tick(sorc, {})
check(selected == creatures[e.ids.tank], "tanque puxa o monstro que atacava o dono")
do -- 19/12: como exeta res, só perto do tanque e com chance (não 100% no knight)
	local realSpecs = Game.getSpectators
	local asked = {}
	mc.tauntRange = 2
	Game.getSpectators = function(pos, a, b, r1, ...) asked[r1 or 0] = true; return realSpecs(pos, a, b, r1, ...) end
	selected, now = nil, now + 3
	mc.tauntChance = 0
	M.tick(sorc, {})
	check(selected == nil and asked[2], "provocação com 0% não puxa; procura só até tauntRange sqm")
	Game.getSpectators = realSpecs
	mc.tauntChance = 100
end
check(#combats >= 1 and combats[1].target == orc and combats[1].kind == COMBAT_PHYSICALDAMAGE, "tanque bate no alvo do dono")
do -- 16/12: sem alvo do dono, o tanque bate no monstro colado nele
	sorc.target = nil
	now = now + 3
	local b0 = #combats
	M.tick(sorc, {})
	local hit = false
	for i = b0 + 1, #combats do if combats[i].target == orc and combats[i].kind == COMBAT_PHYSICALDAMAGE then hit = true end end
	check(hit, "tanque ataca o monstro perto mesmo sem alvo do dono")
	sorc.target = orc
end
-- curandeira cura o dono com vida baixa
sorc.hp = 50
now = now + 3
local before = #combats
M.tick(sorc, {})
local healed = false
for i = before + 1, #combats do if combats[i].kind == COMBAT_HEALING and combats[i].target == sorc then healed = true end end
check(healed, "curandeira cura o dono abaixo de 70%")
sorc.hp = 100
-- 16/12: curandeira cura também o mercenário ferido; todos regeneram (botas Gerivia)
do
	local tk = creatures[e.ids.tank]
	tk.hp = math.floor(tk.maxHp * 0.3)
	now = now + 3
	local b2, hp0 = #combats, tk.hp
	M.tick(sorc, {})
	-- a vida tem que subir mais que a regeneração (o Canary descarta doTargetCombatHealth de summon)
	local regen = math.floor(tk.maxHp * Gerivia.Config.mercs.regenPct / 100)
	check(tk.hp - hp0 > regen + 100, "curandeira cura o tanque ferido de verdade: " .. hp0 .. " -> " .. tk.hp)
	tk.hp = tk.maxHp
end
do -- 16/12: a curandeira se cura e quem morre volta depois de respawnSeconds
	local hl = creatures[e.ids.healer]
	hl.hp = math.floor(hl.maxHp * 0.3)
	now = now + 3
	local h0 = hl.hp
	M.tick(sorc, {})
	check(hl.hp - h0 > math.floor(hl.maxHp * 0.02) + 100, "curandeira cura a si mesma: " .. h0 .. " -> " .. hl.hp)
	local oldId = e.ids.healer
	creatures[oldId] = nil -- morreu
	M.tick(sorc, {})
	check(e.ids.healer == oldId, "não volta na hora")
	now = now + 21
	M.tick(sorc, {})
	check(e.ids.healer ~= oldId and creatures[e.ids.healer], "curandeira volta depois de 20 s")
	-- druida dá sio no tanque já abaixo de 90% e cura em área com 2+ abaixo de 60%
	local tk = creatures[e.ids.tank]
	tk.hp = math.floor(tk.maxHp * 0.85)
	now = now + 3
	local t0 = tk.hp
	M.tick(sorc, {})
	check(tk.hp - t0 > math.floor(tk.maxHp * 0.02) + 100, "druida dá sio no tanque abaixo de 90%: " .. t0 .. " -> " .. tk.hp)
	tk.hp = math.floor(tk.maxHp * 0.4)
	sorc.hp = 40
	now = now + 3
	local b5, t1 = #combats, tk.hp
	M.tick(sorc, {})
	local healedOwner = false
	for i = b5 + 1, #combats do if combats[i].kind == COMBAT_HEALING and combats[i].target == sorc then healedOwner = true end end
	check(healedOwner and tk.hp > t1 + math.floor(tk.maxHp * 0.02), "druida: cura em área no dono e no tanque")
	tk.hp, sorc.hp = tk.maxHp, 100
end
do -- 16/12: druida ataca sem ninguém ferido; a Maly defende primeiro a druida, depois o tanque
	local hl, tk = creatures[e.ids.healer], creatures[e.ids.tank]
	hl.hp, tk.hp, sorc.hp = hl.maxHp, tk.maxHp, 100
	hl.pos = { x = 501, y = 500, z = 7 } -- colado no orc
	now = now + 3
	local b6 = #combats
	M.tick(sorc, {})
	local struck = false
	for i = b6 + 1, #combats do if combats[i].src == hl and combats[i].target == orc and combats[i].lo < 0 then struck = true end end
	check(struck, "druida solta strike quando ninguém precisa de cura")
	-- 16/12: ataca também com o tanque ferido (recarga própria, não disputa com a cura)
	tk.hp = math.floor(tk.maxHp * 0.5)
	now = now + 3
	local b7, t7 = #combats, tk.hp
	M.tick(sorc, {})
	local struck2 = false
	for i = b7 + 1, #combats do if combats[i].src == hl and combats[i].target == orc and combats[i].lo < 0 then struck2 = true end end
	check(struck2 and tk.hp > t7 + math.floor(tk.maxHp * 0.02), "druida cura o tanque e ataca no mesmo segundo")
	tk.hp = tk.maxHp
	local function mon(id, target, x, hp)
		return { isMonster = function() return true end, getMaster = function() return nil end, getId = function() return id end,
			getTarget = function() return target end, getHealth = function() return hp end, getMaxHealth = function() return 100 end,
			getPosition = function() return { x = x, y = 520, z = 7 } end }
	end
	tk.pos, hl.pos = { x = 510, y = 520, z = 7 }, { x = 530, y = 520, z = 7 }
	local onTank, onDruid = mon(9001, tk, 511, 20), mon(9002, hl, 531, 90)
	spectators = { onTank, onDruid }
	sorc.target = nil
	check(M.protectTarget(sorc) == onDruid, "Maly ataca primeiro quem bate na druida")
	sorc.target = onDruid
	check(M.protectTarget(sorc, function(m) return m ~= onDruid end) == onTank, "sem alcance na druida: defende o tanque")
	spectators = { orc }
	sorc.target = orc
end
do -- 18/12: strike de gelo em dragão (resiste 80% a terra) e runa de área com 2+ monstros juntos
	local hl, tk = creatures[e.ids.healer], creatures[e.ids.tank]
	hl.hp, tk.hp, sorc.hp = hl.maxHp, tk.maxHp, 100
	hl.pos = { x = 501, y = 500, z = 7 }
	local savedEarth, savedIce = COMBAT_EARTHDAMAGE, COMBAT_ICEDAMAGE
	COMBAT_EARTHDAMAGE, COMBAT_ICEDAMAGE = 901, 902
	local dragonType = { getElementList = function() return { [901] = 80, [902] = -10 } end }
	orc.getType = function() return dragonType end
	check(M.bestElement(orc) == 902, "dragão: druida usa gelo")
	check(M.bestElement({ getType = function() return { getElementList = function() return { [901] = -10, [902] = 100 } end } end }) == 901, "frost dragon: druida usa terra")
	check(M.bestElement({}) == 901, "monstro sem tipo: terra")
	now = now + 5
	local b8 = #combats
	M.tick(sorc, {})
	local ice = 0
	for i = b8 + 1, #combats do if combats[i].src == hl and combats[i].kind == 902 and combats[i].lo < 0 then ice = ice + 1 end end
	check(ice == 1, "um monstro só: strike de gelo e sem runa (" .. ice .. ")")
	local other = { isMonster = function() return true end, getMaster = function() return nil end, getId = function() return 9010 end,
		getTarget = function() return nil end, getHealth = function() return 100 end, getMaxHealth = function() return 100 end,
		getType = function() return dragonType end, getPosition = function() return { x = 502, y = 500, z = 7 } end }
	spectators = { orc, other }
	now = now + 5
	local b9 = #combats
	M.tick(sorc, {})
	local hitOther, hits = false, 0
	for i = b9 + 1, #combats do
		if combats[i].src == hl and combats[i].kind == 902 and combats[i].lo < 0 then
			hits = hits + 1
			hitOther = hitOther or combats[i].target == other
		end
	end
	check(hitOther and hits >= 3, "dois monstros juntos: strike e runa nos dois (" .. hits .. ")")
	now = now + 1
	local b10 = #combats
	M.tick(sorc, {})
	local again = false
	for i = b10 + 1, #combats do if combats[i].src == hl and combats[i].target == other then again = true end end
	check(not again, "runa tem recarga própria")
	orc.getType, spectators = nil, { orc }
	COMBAT_EARTHDAMAGE, COMBAT_ICEDAMAGE = savedEarth, savedIce
end
do -- 18/12: tanque com exori (2+ colados) e exori gran (3+, recarga maior)
	local tk = creatures[e.ids.tank]
	tk.pos = { x = 501, y = 501, z = 7 }
	local function m(id)
		return { isMonster = function() return true end, getMaster = function() return nil end, getId = function() return id end,
			getTarget = function() return nil end, getHealth = function() return 100 end, getMaxHealth = function() return 100 end,
			getPosition = function() return { x = 502, y = 501, z = 7 } end }
	end
	local a, b = m(9101), m(9102)
	local function tankHits(from)
		local set = {}
		for i = from + 1, #combats do if combats[i].src == tk and combats[i].target ~= orc then set[combats[i].target] = (set[combats[i].target] or 0) + 1 end end
		return set
	end
	spectators = { orc, a, b }
	now = now + 10
	local b0 = #combats
	M.tick(sorc, {})
	local h = tankHits(b0)
	check(h[a] and h[b] and e.nextExoriGran, "3 colados: exori gran em todos")
	now = now + 1
	local b1 = #combats
	M.tick(sorc, {})
	check(not next(tankHits(b1)), "exori tem recarga")
	now = now + 4
	local gran0 = e.nextExoriGran
	local b2 = #combats
	M.tick(sorc, {})
	h = tankHits(b2)
	check(h[a] and h[b] and e.nextExoriGran == gran0, "exori gran em recarga: exori normal")
	spectators = { orc }
	now = now + 10
	local b3 = #combats
	M.tick(sorc, {})
	check(not next(tankHits(b3)), "1 monstro colado: sem exori (só o golpe)")
end
do -- 18/12: feiticeiro mercenário escolhe fogo, energia ou morte
	local saved = { COMBAT_FIREDAMAGE, COMBAT_ENERGYDAMAGE, COMBAT_DEATHDAMAGE }
	COMBAT_FIREDAMAGE, COMBAT_ENERGYDAMAGE, COMBAT_DEATHDAMAGE = 911, 912, 913
	local dragon = { getType = function() return { getElementList = function() return { [911] = 100, [912] = -10, [913] = 0 } end } end }
	check(M.bestElement(dragon, "mage") == 912, "feiticeiro: energia no dragão")
	local caster = { getPosition = function() return { x = 500, y = 500, z = 7, getDistance = function(p, q) return math.max(math.abs(p.x - q.x), math.abs(p.y - q.y)) end } end }
	local target = { isMonster = function() return true end, getMaster = function() return nil end, getHealth = function() return 100 end,
		getType = dragon.getType, getPosition = function() return { x = 502, y = 500, z = 7 } end }
	spectators = { target }
	local ent, b0 = {}, #combats
	M.casterAttack(ent, "mage", caster, now, target, 100)
	local hit = false
	for i = b0 + 1, #combats do if combats[i].src == caster and combats[i].kind == 912 and combats[i].lo < 0 then hit = true end end
	check(hit and ent.cd.mage.strike, "feiticeiro solta strike de energia")
	-- 19/12: beam com 2+ na reta, só se o alvo não resiste
	local t2 = { isMonster = function() return true end, getMaster = function() return nil end, getHealth = function() return 100 end,
		getType = dragon.getType, getPosition = function() return { x = 504, y = 500, z = 7 } end }
	spectators = { target, t2 }
	local ent2, b1 = {}, #combats
	M.casterAttack(ent2, "mage", caster, now, target, 100)
	local beamed = {}
	for i = b1 + 1, #combats do if combats[i].src == caster and combats[i].kind == 912 then beamed[combats[i].target] = (beamed[combats[i].target] or 0) + 1 end end
	check(ent2.cd.mage.beam and beamed[t2] == 1 and beamed[target] == 2, "feiticeiro: beam nos 2 da reta (energia)")
	local immune = { getType = function() return { getElementList = function() return { [911] = 100, [912] = 100, [913] = 100 } end } end }
	local tImm = { isMonster = target.isMonster, getMaster = target.getMaster, getHealth = target.getHealth, getType = immune.getType, getPosition = target.getPosition }
	local t2Imm = { isMonster = target.isMonster, getMaster = target.getMaster, getHealth = target.getHealth, getType = immune.getType, getPosition = t2.getPosition }
	spectators = { tImm, t2Imm }
	local ent3 = {}
	M.casterAttack(ent3, "mage", caster, now, tImm, 100)
	check(ent3.cd.mage.beam == nil, "feiticeiro: sem beam em monstro que resiste ao elemento")
	local t3 = { isMonster = target.isMonster, getMaster = target.getMaster, getHealth = target.getHealth, getType = dragon.getType, getPosition = function() return { x = 503, y = 502, z = 7 } end }
	spectators = { target, t3 }
	local ent4 = {}
	M.casterAttack(ent4, "mage", caster, now, target, 100)
	check(ent4.cd.mage.beam == nil, "feiticeiro: 1 só na reta, sem beam")
	spectators = { orc }
	COMBAT_FIREDAMAGE, COMBAT_ENERGYDAMAGE, COMBAT_DEATHDAMAGE = saved[1], saved[2], saved[3]
end
do -- 18/12: na party com XP compartilhada o Canary já dividiu entre os jogadores; o fator só corrige
	local savedParty = sorc.party
	local savedMembers = e.members
	e.members = { sorc:getGuid(), druid:getGuid() }
	sorc.party = { isSharedExperienceActive = function() return true end, isSharedExperienceEnabled = function() return true end }
	-- sorcerer + druid + tanque, druida e arqueiro mercenários: 4 vocações, 5 "jogadores"
	local want = M.shareMult(4, 5) / 5
	local have = M.shareMult(2, 2) / 2
	check(math.abs(M.xpFactor(sorc) - want / have) < 1e-9, "XP compartilhada: corrige do que o Canary dividiu (" .. M.xpFactor(sorc) .. ")")
	sorc.party, e.members = savedParty, savedMembers
end
do -- 18/12 ("a hunt tem que valer a pena pela quantidade de monstros mortos"): sala do tamanho do grupo
	local PH = Gerivia.PrivateHunt
	if PH.groupCount then
		local entry = { room = { spawns = {} }, hunt = { id = "x" } }
		for i = 1, 40 do entry.room.spawns[i] = {} end
		entry.groupSize = 4
		local cp = Gerivia.Config.party
		local want = math.min(40, math.ceil(10 * (1 + cp.extraPerMember * 3)), cp.maxMonsters or 40)
		check(PH.groupCount(entry, 10) == want, "4 no grupo: monstros como party de 4 (" .. PH.groupCount(entry, 10) .. ")")
		entry.groupSize = 1
		check(PH.groupCount(entry, 10) == 10, "sozinho: monstros da dificuldade")
	end
end
-- fim da hunt solo: cobra 20% do ouro ganho e some com eles
sorc.bank = 15000
local fee = M.dismiss(sorc, true)
check(fee == 2000 and sorc.bank == 13000, "fica com 20% do ouro ganho (10.000 -> 2.000)")
check(not creatures[e.ids.tank] and not M.byOwner[sorc:getId()], "mercenários somem")
check(M.xpFactor(sorc) == 1, "XP volta a 100%")
-- perdeu ouro: não cobra
M.summon(sorc, { damage = true })
sorc.bank = 12000
check(M.dismiss(sorc, true) == 0 and sorc.bank == 12000, "sem ganho, sem cobrança")
-- 15/12: com o estado do bot, cobra só do ouro da hunt (mercado fora)
M.summon(sorc, { damage = true })
sorc.bank = 1000000 -- venda de 1 kk no mercado durante a hunt
check(M.dismiss(sorc, true, { partyGold = 5000, lootValue = 5000, suppliesSpent = 0 }) == 2000 and sorc.bank == 998000, "cobra 20% só do ouro da hunt, não da venda no mercado")

-- party de 2 (sorcerer líder + druid): mercenário tanque completa, ouro dividido já sem a parte deles
local party2 = newParty(sorc)
party2.members = { druid }
sorc.party, druid.party, knight.party = party2, party2, nil
sorc.pz, druid.pz = true, true
started = {}
check(P.call(sorc, "dragoes"), "líder sorcerer chama a party de 2")
P.answer(druid, 3, true)
local g2 = P.groups[3]
check(g2 and g2.mercs, "party com mercenários do líder")
local ent = M.byOwner[sorc:getId()]
check(ent and #ent.roles == 2 and ent.ids.tank and ent.ids.damage and not ent.ids.healer and not ent.ids.mage, "faltam o tanque e o arqueiro (druid cura, sorcerer é o mago; 18/12)")
do -- 18/12: party de 2 + 2 mercenários = 4 vocações, 4 "jogadores": 200% / 4 = 50% de cada monstro
	local shared = party2.isSharedExperienceActive and party2:isSharedExperienceActive() and party2.isSharedExperienceEnabled and party2:isSharedExperienceEnabled()
	local expected = shared and 0.5 / (M.shareMult(2, 2) / 2) or 0.5
	check(math.abs(M.xpFactor(druid) - expected) < 1e-9, "membro da party divide a XP com os mercenários como jogadores (" .. M.xpFactor(druid) .. ")")
end
sorc.target, druid.target = orc, orc
P.tick(sorc, Bot.active[sorc:getId()], {})
P.tick(druid, Bot.active[druid:getId()], {})
sorc.bank, druid.bank = sorc.bank + 8000, druid.bank + 2000
Bot.active[sorc:getId()].partyGold = (Bot.active[sorc:getId()].partyGold or 0) + 8000
Bot.active[druid:getId()].partyGold = (Bot.active[druid:getId()].partyGold or 0) + 2000
local total0 = sorc.bank + druid.bank
Bot.stop(sorc, "desligado pelo jogador")
check(sorc.bank + druid.bank == total0 - 2000, "mercenários levam 20% dos 10.000 do grupo")
check(not M.byOwner[sorc:getId()], "mercenários somem no fim da party")
-- sorcerer nível 30 entra em hunt de nível 42 com mercenários
sorc.level, druid.level = 30, 30
settings[3] = 1
local hs = P.huntsFor(sorc)
check(#hs == 1, "com mercenários a party de nível 30 vê a hunt de nível 42")
settings[3] = 0
check(#P.huntsFor(sorc) == 0, "sem mercenários não vê")


-- Barreira de field -------------------------------------------------------------------------
local mtypes = {
	["Dragon"] = { fire = true, energy = false, poison = false },
	["Dragon Hatchling"] = { fire = true, energy = false, poison = false },
	["Orc"] = { fire = false, energy = false, poison = false },
}
function MonsterType(name)
	local t = mtypes[name]
	if not t then return nil end
	return { canWalkOnFire = function() return t.fire end, canWalkOnEnergy = function() return t.energy end, canWalkOnPoison = function() return t.poison end }
end
P.barrierCache = {}
hunt.monsters = { "Dragon", "Dragon Hatchling" }
local r = P.barrierRune("dragoes")
check(r and r.field == "energy" and r.id == 3149, "dragões atravessam fogo: usa energy bomb")
hunt.monsters = { "Orc" }
P.barrierCache = {}
check(P.barrierRune("dragoes").field == "fire", "orcs não atravessam fogo: fire bomb")
hunt.monsters = { "Dragon", "Desconhecido" }
P.barrierCache = {}
check(P.barrierRune("dragoes") == nil, "monstro sem tipo conhecido: sem barreira")
hunt.monsters = { "Orc" }
P.barrierCache = {}

function Position(x, y, z)
	local q = { x = x, y = y, z = z }
	q.getDistance = function(a, b) return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y)) end
	return q
end
local c0 = Position(100, 100, 7)
local sp = P.bombSpot(c0, { x = 106, y = 100 }, 4)
check(sp.x == 104 and sp.y == 100, "bomba a 4 quadrados, na direção do monstro (leste)")
sp = P.bombSpot(c0, { x = 94, y = 94 }, 4)
check(sp.x == 96 and sp.y == 96, "diagonal noroeste")
sp = P.bombSpot(c0, { x = 106, y = 103 }, 4)
check(sp.x == 104 and sp.y == 102, "direção intermediária arredonda")

-- party de 3 em hunt de orcs: barreira ligada, líder parado, mago joga a bomba
local fields, thrown = FIELDS, {}
knight.party, druid.party, sorc.party = party, party, party
party.leader, party.members = knight, { druid, sorc }
knight.level, druid.level, sorc.level = 60, 60, 60
knight.pos, druid.pos, sorc.pos = Position(500, 500, 7), Position(500, 500, 7), Position(500, 500, 7)
for _, pl in ipairs({ knight, druid, sorc }) do pl.pz = true; pl.target = nil end
settings[1] = 0
function sorc:getItemCount(id) return id == 3192 and 10 or 0 end
P.call(knight, "dragoes")
P.answer(druid, 1, true)
P.answer(sorc, 1, true)
local gb = P.groups[1]
check(gb and gb.barrier and gb.barrier.field == "fire", "hunt de orcs: party com barreira de fogo")
check(lastMsg(sorc):find("fire bomb rune") and lastMsg(druid):find("Leve fire bomb rune"), "explica a barreira e pede a runa a quem não tem")
local stS = Bot.active[sorc:getId()]
local ob = P.overlay(knight, Bot.active[knight:getId()], { walkEnabled = 1, chaseMode = "auto" })
check(ob.walkEnabled == 0 and ob.chaseMode == "stand", "barreira: líder parado no meio")
check(P.overlay(sorc, stS, { chaseMode = "distance" }).chaseMode == "stand", "barreira: magos parados, atacam de dentro")
knight.pos = Position(500, 500, 7)
local orc2 = { isMonster = function() return true end, getMaster = function() return nil end, getTarget = function() return nil end,
	getHealth = function() return 100 end, getPosition = function() return Position(506, 500, 7) end }
spectators = { orc2 }
function sorc:getItemCount(id) return id == 3192 and 10 or 0 end
function sorc:useRuneOnPosition(id, pos) thrown[#thrown + 1] = { id = id, pos = pos }; fields[pos.x .. "," .. pos.y] = true; return true end
function druid:getItemCount() return 0 end
P.tick(sorc, stS, {})
check(#thrown == 1 and thrown[1].id == 3192 and thrown[1].pos.x == 504 and thrown[1].pos.y == 500, "sorcerer joga fire bomb a 4 do líder, no caminho do orc")
now = now + 3
P.tick(sorc, stS, {})
check(#thrown == 1, "já tem field ali: não joga de novo")
orc2.getPosition = function() return Position(500, 494, 7) end
P.tick(sorc, stS, {})
check(#thrown == 2 and thrown[2].pos.y == 496, "monstro vindo do norte: bomba ao norte")
P.tick(druid, Bot.active[druid:getId()], {})
check(#thrown == 2, "sem runa na mochila: não joga")
check(gb.bombs == 2, "conta as bombas")
Bot.stop(knight, "desligado pelo jogador")

-- mago passa por dentro do tanque quando um monstro vira para ele
do
	local tk = newPlayer(9001, "Tanque", 4, { level = 100 })
	local mg = newPlayer(9002, "Mago", 1, { level = 100 })
	tk.pos = Position(600, 600, 7); mg.pos = Position(602, 600, 7)
	local walkedPath
	mg.getPathTo = function(_, to) walkedPath = to; return { 1 } end
	mg.autoWalk = function() end
	local grp = { leaderGuid = 9001, members = { [9001] = { role = "tank" }, [9002] = { role = "damage" } } }
	local st = { party = { role = "damage", leaderGuid = 9001 } }
	local mon = { getPosition = function() return Position(604, 600, 7) end }
	check(P.dodgeToTank(mg, st, grp, { mon }) == true and walkedPath and walkedPath.x == 599, "mago passa para o outro lado do tanque, longe do monstro")
	check(P.overlay(mg, st, {}).chaseMode == "stand", "passando pelo tanque: não recua no caminho")
	st.nextDodge = 0
	mg.hp = 30
	check(P.dodgeToTank(mg, st, grp, { mon }) == false, "vida baixa: risco de combo, não passa")
	mg.hp = 100
	check(P.dodgeToTank(mg, st, grp, { mon, mon, mon }) == false, "muitos monstros nele: não passa")
	local near = { getPosition = function() return Position(601, 600, 7) end }
	check(P.dodgeToTank(mg, st, grp, { near }) == false, "monstro já colado no tanque: o exeta res resolve")
	local mk2 = newPlayer(9003, "Monge D", 9, { level = 100 })
	grp.members[9003] = { role = "melee" }
	grp.formation = true
	st.nextDodge = 0
	check(P.dodgeToTank(mg, st, grp, { mon }) == false, "com monge na party o mago fica no lugar (o monge vem)")
	grp.members[9003], grp.formation = nil, nil
	for _, d in ipairs({ { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }) do
		BLOCKED[(600 + d[1]) .. "," .. (600 + d[2])] = true
	end
	check(P.dodgeToTank(mg, st, grp, { mon }) == false, "tanque cercado: não passa")
	BLOCKED = {}
end

-- formação: tanque na frente, paladino no meio, magos atrás
do
	local tk = newPlayer(9101, "Tanque F", 4, { level = 100 })
	local pa = newPlayer(9102, "Paladino F", 3, { level = 100 })
	local sr = newPlayer(9103, "Mago F", 1, { level = 100 })
	tk.pos = Position(700, 700, 7)
	local grp = { leaderGuid = 9101, formation = true, members = { [9101] = { role = "tank" }, [9102] = { role = "damage" }, [9103] = { role = "damage" } } }
	local sp = P.formationSlot(pa, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	local ss = P.formationSlot(sr, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	check(sp.x == 698 and sp.y == 698, "paladino na diagonal perto do tanque, do lado oposto aos magos (2 atrás, 2 acima)")
	check(ss.x == 696 and ss.y == 702, "mago na mesma linha, mais à esquerda (4 atrás, 2 abaixo)")
	local mo = newPlayer(9104, "Monge F", 9, { level = 100 })
	grp.members[9104] = { role = "melee" }
	local sm = P.formationSlot(mo, { party = { role = "melee", leaderGuid = 9101 } }, grp)
	check(sm.x == 700 and sm.y == 699, "monge colado no tanque, do lado oposto aos magos, nunca à frente dele")
	grp.members[9104] = nil
	-- party na metade de cima da sala: magos acima da linha do tanque, paladino e monge abaixo
	grp.room = { area = { from = Position(680, 690, 7), to = Position(716, 718, 7) } }
	local su = P.formationSlot(sr, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	local pu = P.formationSlot(pa, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	check(su.y == 698 and pu.y == 702, "metade de cima: magos acima do tanque, paladino abaixo")
	grp.room = { area = { from = Position(680, 682, 7), to = Position(716, 710, 7) } }
	su = P.formationSlot(sr, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	check(su.y == 702, "metade de baixo: magos abaixo do tanque")
	grp.room = nil
	grp.anchor = Position(700, 700, 7)
	grp.route = { Position(710, 700, 7), Position(710, 690, 7) }
	P.advance(grp)
	check(grp.anchor.x == 706 and grp.anchor.y == 700 and grp.face[1] == 1, "sala calma: a party anda junta até 6 quadrados pela rota")
	P.advance(grp)
	check(grp.anchor.x == 710 and grp.anchor.y == 700, "chega no ponto da rota")
	P.advance(grp)
	check(grp.face[1] == 0 and grp.face[2] == -1, "vira para o próximo ponto")
	local up = P.formationSlot(sr, { party = { role = "damage", leaderGuid = 9101 } }, grp)
	check(up.x == grp.anchor.x - 4 and up.y == grp.anchor.y + 2, "formação fixa: mago sempre à esquerda do tanque")
	check(P.formationOffset(tk, "tank", 1) == 3 and P.formationOffset(sr, "damage", 3) == 1, "na entrada: tanque à frente, mago atrás")
end

-- socorro ao mago: só monstro perto do lugar do monge na formação (15/12)
do
	local tk = newPlayer(9151, "Tanque S", 4, { level = 100 })
	local mg = newPlayer(9152, "Mago S", 1, { level = 100 })
	local mo = newPlayer(9153, "Monge S", 9, { level = 100 })
	tk.pos = Position(900, 900, 7); mg.pos = Position(896, 902, 7); mo.pos = Position(900, 899, 7)
	local grp = { leaderGuid = 9151, formation = true, members = { [9151] = { role = "tank" }, [9152] = { role = "damage" }, [9153] = { role = "melee" } } }
	P.groups[9151] = grp
	local st = { party = { role = "melee", leaderGuid = 9151 } }
	local function mon(x, y, target)
		return { isMonster = function() return true end, isPlayer = function() return false end, getMaster = function() return nil end,
			getHealth = function() return 100 end, getTarget = function() return target end, getPosition = function() return Position(x, y, 7) end }
	end
	local near = mon(897, 903, mg)
	local saved = spectators
	spectators = { near }
	check(P.mageRescueTarget(mo, st) == near, "monstro no mago perto do lugar do monge: ele vai socorrer")
	mo.pos = Position(900, 915, 7)
	check(P.mageRescueTarget(mo, st) == nil, "monge longe do lugar dele: volta antes de socorrer outro")
	mo.pos = Position(900, 904, 7)
	spectators = { mon(900, 912, mg) }
	check(P.mageRescueTarget(mo, st) == nil, "monstro perto do monge mas longe do lugar dele: não vai atrás")
	spectators = saved
	P.groups[9151] = nil
end

-- monstro fugindo: todos vão atrás
do
	local tk = newPlayer(9201, "Tanque R", 4, { level = 100 })
	local sr = newPlayer(9202, "Mago R", 1, { level = 100 })
	tk.pos = Position(800, 800, 7); sr.pos = Position(797, 800, 7)
	local grp = { leaderGuid = 9201, formation = true, anchor = Position(800, 800, 7), members = { [9201] = { role = "tank" }, [9202] = { role = "damage" } } }
	P.groups[9201] = grp
	local hp = 200
	local drag = { isMonster = function() return true end, getHealth = function() return hp end,
		getType = function() return { runHealth = function() return 300 end } end, getPosition = function() return Position(804, 800, 7) end }
	sr.target = drag
	local st = { party = { role = "damage", leaderGuid = 9201 } }
	check(P.overlay(sr, st, { chaseMode = "distance" }).chaseMode == "distance" and not st.partyChasing, "dragão fugindo: o mago não persegue, luta do jeito dele")
	local pa = newPlayer(9203, "Paladino R", 3, { level = 100 })
	pa.pos = Position(798, 800, 7); pa.target = drag
	grp.members[9203] = { role = "damage" }
	local stp = { party = { role = "damage", leaderGuid = 9201 } }
	check(P.overlay(pa, stp, { chaseMode = "distance" }).chaseMode == "chase" and stp.partyChasing, "dragão fugindo: o paladino vai atrás")
	-- fugindo sem ser o alvo dele: o paladino troca o alvo e vai atrás
	pa.target = nil
	local oldSpec = spectators
	spectators = { drag }
	P.overlay(pa, stp, { chaseMode = "distance" })
	check(stp.partyChasing and pa:getTarget() == drag, "monstro com vida baixa fugindo: o paladino troca o alvo e persegue")
	spectators = oldSpec
	hp = 900
	check(P.overlay(sr, st, { chaseMode = "distance" }).chaseMode == "distance" and not st.partyChasing, "formação: o mago anda mantendo distância (não fica travado)")
	-- monstro com pouca vida: todos focam nele
	local weak = { isMonster = function() return true end, getMaster = function() return nil end, getHealth = function() return 30 end,
		getMaxHealth = function() return 100 end, getPosition = function() return Position(803, 800, 7) end }
	local strong = { isMonster = function() return true end, getMaster = function() return nil end, getHealth = function() return 90 end,
		getMaxHealth = function() return 100 end, getPosition = function() return Position(802, 800, 7) end }
	spectators = { strong, weak }
	check(P.focusTarget(sr, st) == weak, "monstro com pouca vida: todos focam nele")
	-- monstro perto do mago (a 1) vem antes do que está longe dele
	strong.getPosition = function() return Position(798, 800, 7) end
	spectators = { strong, weak }
	check(P.threatTarget(sr, st) == strong, "monstro mais perto do mago vem primeiro")
	strong.getPosition = function() return Position(802, 800, 7) end
	spectators = { strong }
	check(P.focusTarget(sr, st) == nil, "nenhum com pouca vida: cada um no seu alvo")
	spectators = {}
	local savedIT = ItemType
	ItemType = function(n) return { getId = function() return (n == "great fireball rune" and 3191) or (n == "avalanche rune" and 3161) or 0 end } end
	sr.getItemCount = function(_, id) return (id == 3191 or id == 3161) and 50 or 0 end
	local om = P.overlay(sr, st, { attackRune = "sudden death rune" })
	check(om.attackRune == "avalanche rune" and om.keepDistance == 3 and om.hasteSpell == "utani hur", "mago na party: runa de área e perto o bastante para a magia")
	grp.huntId = "party_cripta"
	check(P.overlay(sr, st, {}).attackRune == "great fireball rune", "cripta (mortos-vivos): great fireball")
	grp.huntId = "party_dragoes"
	check(P.overlay(sr, st, {}).attackRune == "avalanche rune", "dragões: nunca great fireball")
	grp.huntId = nil
	ItemType = savedIT
	stp.partyChasing = true
	drag.getHealth = function() return 0 end
	P.overlay(pa, stp, { chaseMode = "distance" })
	check(stp.backToSlot == true, "matou o monstro que fugia: volta para o lugar na formação")
	drag.getHealth = function() return hp end
	hp = 900
	st.partyHitAt = 1e15 -- monstro em mim agora
	check(P.overlay(sr, st, { chaseMode = "distance" }).chaseMode == "stand", "com monstro em mim: não recua para longe da party")
	st.partyHitAt = nil
	check(P.overlay(pa, stp, { chaseMode = "distance" }).chaseMode == "stand", "formação: paladino fica no lugar, não recua do alvo")
	-- tanque longe do ponto por muito tempo: o ponto vai até ele
	tk.pos = Position(808, 800, 7)
	local stk = { party = { role = "tank", leaderGuid = 9201 }, lure = "hold", awaySince = -1e12 }
	spectators = {}
	P.lure(tk, stk, grp, {}, false, nil, 99)
	check(grp.anchor.x == 808 and stk.regroups == 1, "tanque não voltou: a party acompanha (ponto vai até ele)")
	grp.maxAnchorX = 804
	P.setAnchor(grp, Position(810, 801, 7))
	check(grp.anchor.x == 804 and grp.anchor.y == 801, "ponto da party não passa para o lado dos spawns")
	grp.maxAnchorX = nil
	grp.anchor = Position(800, 800, 7); tk.pos = Position(806, 800, 7)
	local stb = { party = { role = "tank", leaderGuid = 9201 }, lure = "back", backSince = -1e12 }
	P.lure(tk, stb, grp, {}, false, nil, 99)
	check(grp.anchor.x == 806, "tanque preso voltando: o ponto da party vem até ele")
	-- 15/12: monstro preso no mago: depois de 2,5 s o tanque vai buscar, mesmo segurando outros
	do
		grp.anchor = Position(800, 800, 7); tk.pos = Position(800, 800, 7)
		local dt = { getPosition = function() return Position(796, 802, 7) end }
		local held = { {}, {}, {} }
		local str = { party = { role = "tank", leaderGuid = 9201 }, lure = "hold" }
		walked = nil
		P.lure(tk, str, grp, held, true, dt, 4)
		check(not (walked and walked.to.x == 796), "monstro no mago: o tanque ainda segura nos primeiros segundos")
		str.looseSince = str.looseSince - 3000
		P.lure(tk, str, grp, held, true, dt, 4)
		check(walked and walked.to.x == 796 and str.tankRescues == 1, "monstro preso no mago há 3 s: o tanque vai buscar")
		local weak = tk.hp
		tk.hp = 30
		walked = nil
		str.looseSince = -1e12
		P.lure(tk, str, grp, held, true, dt, 4)
		check(not (walked and walked.to.x == 796), "tanque com pouca vida não sai para buscar")
		tk.hp = weak
	end
	grp.anchor = Position(800, 800, 7); tk.pos = Position(800, 800, 7)
	check(P.overlay(sr, st, {}).followLeader == 0, "formação: não segue o líder, vai para o seu lugar")
	grp.members[9202].diag = 2
	local s2 = P.formationSlot(sr, st, grp)
	check(s2.x == 794 and s2.y == 802, "segundo mago: mesma linha do primeiro, 2 mais à esquerda")
	grp.members[9202].diag = nil
	check(P.overlay(sr, st, {}).potionWithSpell == 1, "party: poção de vida junto com a magia de cura")
	check(P.overlay(sr, st, { manaAt = 30 }).manaAt == 85 and P.overlay(sr, st, { manaAt = 90 }).manaAt == 90, "party: feiticeiro com mana acima de 85%")
	P.groups[9201] = nil
end

-- loot da party: o corpo do monstro do tanque vai direto para o monge; moedas para o banco
do
	CONST_SLOT_BACKPACK = CONST_SLOT_BACKPACK or 3
	local tk = newPlayer(9301, "Tanque L", 4, { level = 100 })
	local mk = newPlayer(9302, "Monge L", 5, { level = 100 })
	tk.pos, mk.pos = Position(900, 900, 7), Position(899, 901, 7)
	local bag = {}
	mk.getSlotItem = function() return { addItem = function() end } end
	local function item(id, count, ok)
		return { getId = function() return id end, getCount = function() return count end, remove = function() return true end,
			moveTo = function() if ok then bag[#bag + 1] = id end return ok end }
	end
	local corpse = { getPosition = function() return Position(901, 900, 7) end,
		getItems = function() return { item(3031, 50, true), item(3035, 2, true), item(3381, 1, true), item(3382, 1, false) } end }
	local grp = { formation = true, members = { [9301] = { role = "tank" }, [9302] = { role = "melee" } } }
	mk.bank = 0
	local moved, gold = P.collectCorpse(grp, corpse)
	check(moved == 1 and gold == 250 and mk.bank == 250 and bag[1] == 3381, "loot do tanque vai para o monge na hora; moedas no banco; mochila cheia fica no corpo")
	check(P.looter(grp) == mk, "quem recolhe é o monge")
	-- "não pegar" do loot fica no corpo
	local oldBot = Gerivia.Bot
	Gerivia.Bot = setmetatable({ lootSkipIds = function() return { [3381] = true } end, active = {} }, { __index = oldBot })
	bag = {}
	moved = P.collectCorpse(grp, corpse)
	check(moved == 0 and #bag == 0, "item marcado para não pegar fica no corpo")
	Gerivia.Bot = oldBot
end

-- caixa da party: quem fica sem ouro recebe do ganho de outro; o resultado de cada um não muda
do
	local a = newPlayer(9401, "Druida C", 2, { level = 100 })
	local b = newPlayer(9402, "Monge C", 5, { level = 100 })
	a.bank, b.bank = 2000, 150000
	local grp = { members = { [9401] = { s0 = { gold = 0, sold = 0, spent = 0 } }, [9402] = { s0 = { gold = 0, sold = 0, spent = 0 } } } }
	local savedA, savedB = Bot.active[a:getId()], Bot.active[b:getId()]
	Bot.active[a:getId()] = { suppliesSpent = 10000 }
	Bot.active[b:getId()] = { partyGold = 100000 }
	local netA = P.huntNet(grp.members[9401], Bot.active[a:getId()])
	local netB = P.huntNet(grp.members[9402], Bot.active[b:getId()])
	local moved = P.fundTopUp(grp, a, grp.members[9401])
	check(moved == 28000 and a.bank == 30000 and b.bank == 122000, "caixa: druida recebe até 30 mil do ganho do monge")
	check(P.huntNet(grp.members[9401], Bot.active[a:getId()]) + P.huntNet(grp.members[9402], Bot.active[b:getId()]) == netA + netB, "caixa: a soma dos resultados (o que a divisão iguala) não muda")
	-- ouro que não é da hunt (mercado, equipe) não conta como ganho
	b.bank = 500000
	Bot.active[b:getId()] = { partyGold = 1000 }
	grp.members[9402].fund = 0
	a.bank = 0
	check(P.fundTopUp(grp, a, grp.members[9401]) == 1000, "caixa: só tira do ganho da hunt, nunca do banco de antes nem do mercado")
	Bot.active[a:getId()], Bot.active[b:getId()] = savedA, savedB
end

-- divisão pelo ouro da hunt (15/12, code review): mercado não entra; a soma não muda
do
	local a = newPlayer(9411, "Cav D", 4, { level = 100 })
	local b = newPlayer(9412, "Dru D", 2, { level = 100 })
	local grp = { members = { [9411] = { name = "Cav D", lastActive = os.time() }, [9412] = { name = "Dru D", lastActive = os.time() } } }
	a.bank, b.bank = 100000, 1000000
	grp.members[9411].net, grp.members[9412].net = 6000, 2000 -- b deu um lance de 1 kk no mercado: não conta
	local list, total, share = P.split(grp, { a, b })
	check(total == 8000 and share == 4000 and a.bank == 98000 and b.bank == 1002000, "divisão: só o ouro da hunt, o mercado fica fora")
	a.bank, b.bank = 1000, 50000
	grp.members[9411].net, grp.members[9412].net = 10000, -20000 -- a já gastou: só tem 1000 para pagar 15000
	local t0 = a.bank + b.bank
	P.split(grp, { a, b })
	check(a.bank == 0 and a.bank + b.bank == t0, "divisão: quem não tem como pagar tudo paga o que tem, sem criar ouro")
end

-- beams: quem fica atrás sai da linha/coluna do serpent spawn
do
	local mage = newPlayer(9501, "Druida B", 2, { level = 100 })
	mage.pos = Position(700, 700, 7)
	local ss = { isMonster = function() return true end, getMaster = function() return nil end,
		getName = function() return "Serpent Spawn" end, getPosition = function() return Position(705, 700, 7) end }
	spectators = { ss }
	local grp = { members = {} }
	check(P.inBeam(Position(700, 700, 7), grp, { ss }), "mesma linha do serpent spawn = na reta do beam")
	check(not P.inBeam(Position(700, 701, 7), grp, { ss }), "uma linha abaixo, fora do beam")
	local safe = P.beamSafeSlot(mage, grp, Position(700, 700, 7))
	check(safe.y ~= 700 and safe.x <= 700 and math.abs(safe.y - 700) == 1, "lugar seguro: 1 quadrado fora da linha, sem ir para a direita")
	spectators = {}
	check(P.beamSafeSlot(mage, grp, Position(700, 700, 7)).y == 700, "sem monstro de beam, fica no lugar")
end

-- volta para o lugar pelo fogo quando não há caminho limpo (15/12)
do
	local tk = newPlayer(9601, "Tanque V", 4, { level = 100 })
	local mo = newPlayer(9602, "Monge V", 9, { level = 100 })
	tk.pos = Position(1000, 1000, 7); mo.pos = Position(996, 1009, 7)
	local grp = { leaderGuid = 9601, formation = true, members = { [9601] = { role = "tank" }, [9602] = { role = "melee" } } }
	local st = { party = { role = "melee", leaderGuid = 9601 } }
	local savedWalk, savedField = Gerivia.Bot.walkTowards, Gerivia.Bot.fieldPath
	local walkedDirs
	Gerivia.Bot.walkTowards = function() return false end
	Gerivia.Bot.fieldPath = function() return { DIRECTION_NORTH, DIRECTION_NORTH, DIRECTION_NORTH, DIRECTION_NORTH } end
	mo.autoWalk = function(_, dirs) walkedDirs = dirs end
	check(P.toSlot(mo, st, grp) == true and walkedDirs and #walkedDirs == 3, "sem caminho limpo: volta pelo fogo, 3 passos por vez")
	walkedDirs = nil
	mo.hp = 30
	check(P.toSlot(mo, st, grp) == false and not walkedDirs, "vida baixa: não atravessa o fogo")
	mo.hp = 100
	Gerivia.Bot.walkTowards, Gerivia.Bot.fieldPath = savedWalk, savedField
end

-- druida sem poção de mana: a party inteira sai (15/12)
do
	local tk = newPlayer(9701, "Tanque P", 4, { level = 100 })
	local dr = newPlayer(9702, "Druida P", 2, { level = 100 })
	local grp = { leaderGuid = 9701, members = { [9701] = { role = "tank" }, [9702] = { role = "healer" } } }
	local savedBC, savedIT, savedStop, savedProblem = Gerivia.BotConfig, ItemType, Bot.stop, Bot.potionProblem
	Gerivia.BotConfig = { manaPotions = { ["mana potion"] = { 75, 125 } }, healthPotions = { ["health potion"] = { 125, 175 } } }
	ItemType = function(name) return { getId = function() return name == "mana potion" and 268 or 266 end } end
	Bot.potionProblem = function() return nil end
	local stopped
	Bot.stop = function(pl, why) stopped = { pl = pl, why = why } end
	local savedActive = Bot.active[tk:getId()]
	Bot.active[tk:getId()] = Bot.active[tk:getId()] or {}
	local counts = { [268] = 5, [266] = 20 }
	dr.getItemCount = function(_, id) return counts[id] or 0 end
	check(P.checkSupplies(dr, {}, grp, grp.members[9702]) == false and not stopped, "druida com poção de mana: segue")
	counts[268] = 0
	check(P.checkSupplies(dr, {}, grp, grp.members[9702]) == true and stopped and stopped.pl == tk and stopped.why:find("sem poção de mana"), "druida sem poção de mana: a party sai")
	stopped = nil
	tk.getItemCount = function(_, id) return id == 266 and 3 or 0 end
	check(P.checkSupplies(tk, {}, grp, grp.members[9701]) == false and not stopped, "tanque sem mana mas com poção de vida: segue")
	tk.getItemCount = function() return 0 end
	check(P.checkSupplies(tk, {}, grp, grp.members[9701]) == true and stopped.why:find("sem poções"), "sem nenhuma poção: a party sai")
	Gerivia.BotConfig, ItemType, Bot.stop, Bot.potionProblem = savedBC, savedIT, savedStop, savedProblem
	Bot.active[tk:getId()] = savedActive
end

-- fase de teste: só equipe, contas de teste e convidados (15/12)
do
	local invitedIds, testIds = { [77] = true }, { [55] = true }
	local savedDb, savedResult, savedIsTest = db, Result, Gerivia.isTestAccount
	db = { storeQuery = function(q) local id = tonumber(q:match("= (%d+)")); return invitedIds[id] and 1 or false end }
	Result = { free = function() end }
	Gerivia.isTestAccount = function(id) return testIds[id] == true end
	dofile(root .. "/lib/gerivia_party_access.lua")
	local A = Gerivia.PartyAccess
	local function acc(id, group)
		return { getAccountId = function() return id end, getGroup = function() return { getId = function() return group or 1 end } end }
	end
	Gerivia.Config.party.access = "convidados" -- fase de teste (a config real libera para todos desde 18/12)
	check(A.allowed(acc(77)), "conta convidada entra")
	check(A.allowed(acc(55)), "conta de teste entra")
	check(A.allowed(acc(99, 3)), "equipe entra")
	check(not A.allowed(acc(99)), "conta comum não entra na fase de teste")
	Gerivia.Config.party.access = "todos"
	check(A.allowed(acc(99)), "liberado para todos: conta comum entra")
	Gerivia.Config.party.access = "desligado"
	check(not A.allowed(acc(77)) and A.allowed(acc(99, 3)), "desligado: só a equipe")
	Gerivia.Config.party.access = "convidados"
	-- chamar a party: todos os membros precisam estar liberados
	local lk = newPlayer(9501, "Lider A", 4, { level = 100 })
	local dr = newPlayer(9502, "Druida A", 2, { level = 100 })
	lk.getAccountId = function() return 77 end; dr.getAccountId = function() return 99 end
	lk.getGroup = acc(77).getGroup; dr.getGroup = acc(99).getGroup
	local pt = newParty(lk); pt.members = { dr }
	lk.party, dr.party = pt, pt
	lk.getParty = function() return pt end; dr.getParty = function() return pt end
	local okA, errA = P.canCall(lk, "dragoes")
	check(not okA and errA and errA:find("Druida A"), "membro sem acesso: não chama e diz quem")
	Gerivia.PartyAccess = nil
	db, Result, Gerivia.isTestAccount = savedDb, savedResult, savedIsTest
end

-- todos precisam ser VIP (15/12)
do
	local lk = newPlayer(9601, "Lider V", 4, { level = 100 })
	local dr = newPlayer(9602, "Druida V", 2, { level = 100, vip = false })
	local pt = newParty(lk); pt.members = { dr }
	lk.party, dr.party = pt, pt
	lk.getParty = function() return pt end; dr.getParty = function() return pt end
	local ok, err = P.canCall(lk, "dragoes")
	check(not ok and err and err:find("Druida V") and err:find("VIP"), "membro sem VIP: não chama e diz quem")
	P.invites[9601] = { answers = {}, members = { 9602 } }
	P.answer(dr, 9601, true)
	check(P.invites[9601] == nil or P.invites[9601].answers[9602] == false, "sem VIP: o aceite vira recusa")
	P.invites[9601] = nil
end

-- sala de espera estilo LoL (16/12): amigos da VIP, membros prontos, convite
do
	local savedDb, savedResult, savedHud, savedMW, savedParty = db, Result, Gerivia.BotHud, ModalWindow, Party
	local ld = newPlayer(9701, "Lider L", 4, { level = 150 })
	local fr = newPlayer(9702, "Amiga L", 2, { level = 120 })
	local st = newPlayer(9703, "Estranho L", 1, { level = 90 })
	for _, p in ipairs({ ld, fr, st }) do
		p.getAccountId = function() return p.guid end
		p.getOutfit = function() return { lookType = 128, lookHead = 1 } end
	end
	local rows
	db = { storeQuery = function(q)
		local acc, pid = q:match("`account_id` = (%d+) AND `player_id` = (%d+)")
		if acc then return (tonumber(acc) == 9701 and tonumber(pid) == 9702) and 1 or false end
		rows = { 9702 }; return 1
	end }
	local idx = 1
	Result = { free = function() idx = 1 end, getNumber = function() return rows[idx] end, next = function() idx = idx + 1; return rows[idx] ~= nil end }
	local sent = {}
	Gerivia.BotHud = { send = function(p, m) sent[#sent + 1] = { p = p, m = m }; return true end }
	local modal
	ModalWindow = function(o)
		local w = { o = o, buttons = {} }
		function w:addButton(t, fn) self.buttons[#self.buttons + 1] = fn end
		function w:setDefaultEnterButton() end
		function w:setDefaultEscapeButton() end
		function w:sendToPlayer(p) modal = { w = self, p = p } end
		return w
	end
	Party = function(leader)
		local pt = newParty(leader)
		function pt:addInvite() end
		function pt:addMember(m) self.members[#self.members + 1] = m; m.party = self end
		leader.party = pt
		return pt
	end
	dofile(root .. "/gerivia/party_lobby.lua")
	local L = Gerivia.PartyLobby
	local msg = L.message(ld)
	check(msg.isLeader and #msg.members == 1 and #msg.friends == 1 and msg.friends[1].name == "Amiga L" and msg.friends[1].look.t == 128, "sala: líder sozinho vê a amiga da VIP com o visual")
	local okI, errI = L.invite(ld, 9703)
	check(not okI and errI, "sala: não convida quem não está na VIP")
	check(L.invite(ld, 9702) and modal and modal.p == fr and ld.party, "sala: convite cria a party e abre a janela na amiga")
	sent = {}
	modal.w.buttons[1](fr)
	check(fr.party == ld.party and #sent >= 2, "sala: amiga entra e todos recebem a sala nova")
	local m2 = L.message(ld)
	check(#m2.members == 2 and #m2.friends == 0, "sala: amiga sai dos amigos e vira membro")
	P.invites[9701] = { answers = { [9702] = true }, session = 1 }
	local m3 = L.message(fr)
	check(not m3.isLeader and m3.calling and m3.members[2].ready and m3.members[1].ready, "sala: mostra quem já deu pronto (o líder chamou: pronto)")
	P.invites[9701] = nil
	db, Result, Gerivia.BotHud, ModalWindow, Party = savedDb, savedResult, savedHud, savedMW, savedParty
end

-- 16/12: Bot.start sozinho com mercenários escolhe o modo party só na hunt dedicada certa
do
	local PHs = Gerivia.PrivateHunt
	local savedChosen, savedPA = PHs.chosen, Gerivia.PartyAccess
	Gerivia.PartyAccess = nil
	local lone = newPlayer(9801, "Sozinho", 4, { level = 80 })
	settings[9801] = 1
	local chosen = hunt
	PHs.chosen = function() return chosen end
	check(P.soloHuntFor(lone) == hunt, "modo party solo: hunt dedicada da lista, VIP, mercenários e zona protegida")
	chosen = { id = "ninho_party", name = "Ninho dos Dragões (party)", minLevel = 40, partyOnly = true, rooms = { {} } }
	check(P.soloHuntFor(lone) == nil, "modo party solo: hunt partyOnly continua como está")
	chosen = { id = "outra", name = "Fora da lista", minLevel = 10, rooms = { {} } }
	check(P.soloHuntFor(lone) == nil, "modo party solo: só hunts de P.huntsFor")
	chosen = hunt
	settings[9801] = 0
	check(P.soloHuntFor(lone) == nil, "modo party solo: sem mercenários, nada muda")
	settings[9801] = 1
	lone.pz = false
	check(P.soloHuntFor(lone) == nil, "modo party solo: fora da zona protegida, nada muda")
	lone.pz = true
	local mate = newPlayer(9802, "Amigo", 2, { level = 80 })
	lone.party = newParty(lone)
	lone.party.members = { mate }
	check(P.soloHuntFor(lone) == nil, "modo party solo: em party com outro jogador, nada muda")
	lone.party = nil
	PHs.blockedSeconds = function() return 60 end
	check(P.soloHuntFor(lone) == nil, "modo party solo: hunt bloqueada (morte/fuga), nada muda")
	PHs.blockedSeconds = nil
	Gerivia.Config.party.autoSoloWithMercs = false
	check(P.soloHuntFor(lone) == nil, "modo party solo: desligado na config")
	Gerivia.Config.party.autoSoloWithMercs = true
	-- lançamento que falha (sala não abre): nada fica pendurado
	local savedEnter = PHs.enter
	PHs.enter = function() return nil, "Todas as salas estão ocupadas." end
	check(not P.startSoloWithMercs(lone) and not P.invites[9801] and not P.groups[9801] and not P.byMember[9801], "modo party solo: falhou, sem convite nem grupo")
	PHs.enter = savedEnter
	PHs.chosen, Gerivia.PartyAccess = savedChosen, savedPA
	settings[9801] = 0
end

-- 19/12 (Thiago: "na hunt em party, os outros 3 andam e o meu fica parado"): sozinho com
-- mercenários não há tanque jogador; a formação deixava o líder parado sem lugar nenhum
do
	local solo = { formation = true, anchor = Position(1, 1, 7), homeAnchor = Position(1, 1, 7), members = { [9901] = { role = "damage" } } }
	check(P.formationNeedsTank(solo) and solo.formation == nil and solo.anchor == nil, "sem tanque jogador: sem formação (o líder caça pela rota)")
	local real = { formation = true, anchor = Position(1, 1, 7), members = { [9902] = { role = "tank" }, [9903] = { role = "damage" } } }
	check(not P.formationNeedsTank(real) and real.formation and real.anchor, "com tanque jogador: a formação continua")
end

do -- 19/12: paladino entre o Mercenário Tanque e os magos mercenários
	local savedM, savedC = Gerivia.Mercs, Creature
	local cs = {
		[1] = { getHealth = function() return 100 end, getPosition = function() return Position(100, 100, 7) end },
		[2] = { getHealth = function() return 100 end, getPosition = function() return Position(94, 100, 7) end },
		[3] = { getHealth = function() return 100 end, getPosition = function() return Position(94, 100, 7) end },
	}
	Creature = function(id) return cs[id] end
	Gerivia.Mercs = { activeFor = function() return { ids = { tank = 1, healer = 2, mage = 3 } } end }
	local g = { members = { [1] = { role = "damage" } } }
	local mt = P.mercTank({}, g)
	local spot, leash = P.mercGuardSpot({}, mt)
	check(mt == cs[1] and spot.x == 98 and spot.y == 100 and leash == 1, "lugar do paladino: 2 sqm do tanque na direção dos magos")
	-- sozinho com mercenários: lutando vai para o lugar; sem alvo segue a rota (nil)
	local walked
	local savedBot = Gerivia.Bot
	Gerivia.Bot = setmetatable({ walkTowards = function(_, _, to) walked = to; return true end }, { __index = savedBot })
	Gerivia.Mercs.byOwner = { [77] = { ids = { tank = 1, healer = 2, mage = 3 } } }
	local near = { getPosition = function() return Position(101, 100, 7) end }
	local pal = { getId = function() return 77 end, getTarget = function() return near end, getPosition = function() return Position(101, 100, 7) end,
		getVocation = function() return { getBaseId = function() return 3 end } end }
	pal.getPosition = function() return Position(104, 100, 7) end
	check(P.soloMercGuard(pal, {}) == "walking" and walked.x == 98, "sozinho com mercenários: longe do lugar (tanque andou), vai até ele")
	pal.getPosition = function() return Position(100, 101, 7) end
	walked = nil
	check(P.soloMercGuard(pal, {}) == "walking" and walked.x == 98, "sozinho com mercenários: fora do lugar no grupo, vai para ele")
	pal.getPosition = function() return Position(98, 101, 7) end
	check(P.soloMercGuard(pal, {}) == "hold", "sozinho com mercenários: no lugar, atira de lá")
	near.getPosition = function() return Position(90, 100, 7) end
	check(P.soloMercGuard(pal, {}) == nil, "sozinho com mercenários: alvo fora do alcance do lugar, vai até ele")
	near.getPosition = function() return Position(101, 100, 7) end
	pal.getTarget = function() return nil end
	check(P.soloMercGuard(pal, {}) == nil, "sozinho com mercenários: sem alvo segue a rota")
	Gerivia.Bot = savedBot
	g.members[2] = { role = "tank" }
	check(P.mercTank({}, g) == nil, "com tanque jogador: não segue o mercenário")
	Gerivia.Mercs, Creature = savedM, savedC
end

print(checks .. " verificações da hunt em party passaram")
