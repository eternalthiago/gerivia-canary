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
	function p:isVip() return self.vip end
	function p:isPlayer() return true end
	function p:isMonster() return false end
	function p:getVocation() return { getBaseId = function() return p.voc end } end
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
function Gerivia.privateHuntsForMenu() return { hunt } end
local entryPos = { x = 500, y = 500, z = 7, sendMagicEffect = function() end }
Gerivia.PrivateHunt = { rooms = {} }
function Gerivia.PrivateHunt.enter(leader, huntId)
	local room = { key = "r1", huntId = huntId, entry = entryPos }
	Gerivia.PrivateHunt.rooms.r1 = { count = 4, room = { spawns = hunt.rooms[1].spawns } }
	leader:teleportTo(entryPos)
	return room
end

local invites = {}
Gerivia.Menu = { partyInvite = function(p, leaderName, leaderGuid, h, role) invites[#invites + 1] = { p = p, leaderGuid = leaderGuid, role = role } end }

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
local party = newParty(knight)
party.members = { druid, sorc }
knight.party, druid.party, sorc.party = party, party, party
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
check(Gerivia.PrivateHunt.rooms.r1.count == 7, "sala com mais monstros: 4 x 1,6 = 7")
local g = P.groups[1]
check(g and g.members[2].role == "healer", "grupo guarda o papel")
check(started[2].opts.party.leaderName == "Kina", "bot do membro sabe quem é o líder")

-- overlay
local s = { healFriendAt = 0, healFriendSpell = "", healFriendRune = "", warEnabled = 0, enemyMode = "all", attackEnabled = 1 }
local stDruid = Bot.active[druid:getId()]
local o = P.overlay(druid, stDruid, s)
check(o.warEnabled == 1 and o.enemyMode == "off" and o.followLeader == 1 and o.combo == 1, "membro segue e ataca o alvo do líder, sem PvP")
check(o.leader == "Kina" and o.healFriendAt == 75 and o.healFriendSpell == "exura sio", "druid cura a party com exura sio")
check(o.attackEnabled == 1 and s.warEnabled == 0, "não muda a configuração salva do jogador")
local oL = P.overlay(knight, Bot.active[knight:getId()], s)
check(oL.followLeader == 0 and oL.combo == 0 and oL.leader == "", "líder anda a rota")

-- tanque puxa de volta o monstro que virou para o druid
local dragon = { isMonster = function() return true end, getMaster = function() return nil end, getTarget = function() return druid end }
spectators = { dragon }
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
-- monstro no knight: ninguém faz nada
dragon.getTarget = function() return knight end
local before = #knight.casts
now = now + 3
P.tick(knight, Bot.active[knight:getId()], s)
check(#knight.casts == before, "monstro no tanque não precisa de exeta res")

-- divisão: knight lucrou 9000, druid gastou 1000 -> 4000 para cada
knight.bank, druid.bank = 19000, 4000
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

print(checks .. " verificações da hunt em party passaram")
