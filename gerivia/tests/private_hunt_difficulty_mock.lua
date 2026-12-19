-- Dificuldade do respawn privado (baixa, média, alta): quantos monstros nascem,
-- troca com o bot ligado e texto dos menus. Uso: lua gerivia/tests/private_hunt_difficulty_mock.lua data/scripts
local root = arg[1] or 'data/scripts'
local tiles, monsters, nextId = {}, {}, 1000
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
function Position(x, y, z) return { x = x, y = y, z = z, sendMagicEffect = function() end } end
function Tile(p) return tiles[key(p)] end
function ItemType(id) return { getId = function() return id end, isGroundTile = function() return true end, isBlocking = function() return false end } end
Game = {}
function Game.createTile(p) tiles[key(p)] = {}; return tiles[key(p)] end
function Game.createItem(id, count, p) return tiles[key(p)] end
function Game.createMonster(name, pos)
	nextId = nextId + 1
	local m = { id = nextId, name = name, pos = pos }
	function m:getId() return self.id end
	function m:remove() monsters[self.id] = nil end
	function m:isMonster() return true end
	function m:getMaster() return nil end
	function m:getPosition() return self.pos end
	monsters[nextId] = m
	return m
end
function Game.getSpectators(c, _, _, rx1, rx2, ry1, ry2)
	local out = {}
	for _, m in pairs(monsters) do
		if m.pos.z == c.z and math.abs(m.pos.x - c.x) <= rx1 and math.abs(m.pos.y - c.y) <= ry1 then out[#out + 1] = m end
	end
	return out
end
function Creature(id) return monsters[id] end
local function alive() local n = 0 for _ in pairs(monsters) do n = n + 1 end return n end
logger = { info = function() end, error = function() end }
function GlobalEvent() return { register = function() end } end
function CreatureEvent() return { register = function() end } end
function addEvent() end
local clock = 1000000
function systemTime() return clock end
-- deixa a fila da entrada terminar (14/12: monstros nascem aos poucos)
local function drain()
	for _ = 1, 40 do
		clock = clock + 3000
		for k, e in pairs(Gerivia.PrivateHunt.rooms) do Gerivia.PrivateHunt.check(k, e.session) end
	end
end
MESSAGE_EVENT_ADVANCE = 1
CONST_ME_TELEPORT = 1
Gerivia = { Bot = { active = {} } }
dofile(root .. '/lib/gerivia_private_hunt_config.lua')
dofile(root .. '/gerivia/private_hunt_rooms.lua')
dofile(root .. '/gerivia/private_hunt.lua')
assert(Gerivia.PrivateHuntRooms.build())
local PH = Gerivia.PrivateHunt

local store, msgs = {}, {}
local player = { pos = nil, vip = true }
function player:kv() return { scoped = function() return { get = function(_, k) return store[k] end, set = function(_, k, v) store[k] = v end } end } end
function player:isVip() return self.vip end
function player:getLevel() return 100 end
function player:getId() return 7 end
function player:getGuid() return 70 end
function player:isPzLocked() return false end
player.pz = true
function player:getTile() local pl = self return { hasFlag = function() return pl.pz end } end
function player:teleportTo(p) self.pos = p return true end
function player:getPosition() return self.pos end
function player:sendTextMessage(_, t) msgs[#msgs + 1] = t end
function player:getTown() return { getTemplePosition = function() return Position(1, 1, 7) end } end

function Player(id) if id == 7 then return player end end
local checks = 0
local function check(v, m) checks = checks + 1; assert(v, m) end

check(PH.difficulty(player).id == 'baixa', 'padrão é baixa')
store.privateHunt = 'rotworms'
player.pz = false
local blocked, blockErr = PH.enter(player)
check(not blocked and blockErr:find('zona protegida', 1, true), 'fora de zona protegida não entra')
check(PH.enter(player, nil, true) ~= nil and alive() > 0, 'revezamento (trusted) entra de qualquer lugar')
for k, e in pairs(PH.rooms) do PH.leave(player, { key = k }, false) end
player.pz = true
local room = PH.enter(player)
check(room and alive() == 2, 'baixa: nascem 2 na entrada: ' .. alive())
-- os 2 primeiros são os mais longe da entrada
do
	local e = PH.rooms[room.key].room.entry
	for _, m in pairs(monsters) do
		check(math.max(math.abs(m.pos.x - e.x), math.abs(m.pos.y - e.y)) >= 4, 'primeiros longe da entrada')
	end
end
clock = clock + 1000
PH.check(room.key, PH.rooms[room.key].session)
check(alive() == 2, 'antes de 3 s não nasce outro')
clock = clock + 2500
PH.check(room.key, PH.rooms[room.key].session)
check(alive() == 3, 'depois de 3 s nasce mais um: ' .. alive())
drain()
check(alive() == 6, 'baixa: 6 monstros depois da fila: ' .. alive())
check(msgs[#msgs]:find('Baixa: 6 monstros', 1, true), 'mensagem de entrada diz a dificuldade')
-- 19/12: monstro que a sala não conhece (órfão) sai na varredura; os da sala ficam
do
	local e = PH.rooms[room.key]
	local a = e.room.area
	local orphan = Game.createMonster('Rotworm', Position(a.from.x + 1, a.from.y + 1, a.from.z))
	local outside = Game.createMonster('Rotworm', Position(a.to.x + 3, a.to.y, a.to.z))
	e.nextSweep = 0
	local n = PH.sweepOrphans(e)
	check(n == 1 and not monsters[orphan.id] and monsters[outside.id] and alive() == 7, 'varredura: tira só o órfão de dentro da sala (' .. tostring(n) .. ')')
	outside:remove()
	check(PH.sweepOrphans(e) == 0, 'varredura: espera orphanSweepMs')
end
Gerivia.Bot.active[7] = { guid = 70, privateRoom = room }
check(PH.setDifficulty(player, 'alta') and alive() == 18, 'alta com o bot ligado: 18 na hora')
check(PH.setDifficulty(player, 'media') and alive() == 12, 'média: sobram 12')
check(PH.chosenLabel(player) == 'Caverna dos Rotworms (Média, 12 monstros)', 'rótulo do HUD')
check(not PH.setDifficulty(player, 'impossivel'), 'dificuldade inválida recusada')
check(alive() == 12 and store.privateDifficulty == 'media', 'inválida não muda nada')
-- 18/12: mercenários contam como membros: a sala ganha os monstros de uma party do mesmo tamanho,
-- e trocar a dificuldade mantém (base x (1 + extraPerMember x (tamanho - 1)), até o limite)
do
	local entry = PH.rooms[room.key]
	local savedConfig = Gerivia.Config
	Gerivia.Config = { party = { extraPerMember = 0.6, maxMonsters = 8 } } -- como em gerivia_config.lua
	local cp = Gerivia.Config.party
	local function want(base, size)
		local n = math.ceil(base * (1 + (cp.extraPerMember or 0) * (size - 1)))
		local max = (cp.maxMonstersHunt or {})['rotworms'] or cp.maxMonsters or n
		return math.min(PH.spawnTotal(entry), math.max(base, math.min(n, max)))
	end
	PH.setGroupSize(entry, 4)
	check(entry.groupSize == 4 and alive() == want(12, 4) and alive() == 12, 'sala solo: o teto da party não tira monstros da média: ' .. alive())
	PH.setDifficulty(player, 'baixa')
	PH.setGroupSize(entry, 2)
	check(alive() == 8, 'baixa (6) com 2 no grupo: 10 limitado a 8: ' .. alive())
	entry.party = 1
	PH.setDifficulty(player, 'alta')
	check(alive() == 8, 'sala de party: alta fica no teto de 8: ' .. alive())
	entry.party = nil
	PH.setGroupSize(entry, 4)
	check(PH.setDifficulty(player, 'baixa') and alive() == want(6, 4), 'trocar a dificuldade mantém o tamanho do grupo: ' .. alive())
	PH.setGroupSize(entry, 1)
	check(alive() == 6, 'sem mercenários: volta aos 6 da baixa: ' .. alive())
	PH.setDifficulty(player, 'media')
	check(alive() == 12, 'média de novo: 12')
	Gerivia.Config = savedConfig
end
PH.leave(player, room, true)
check(alive() == 0, 'sair limpa a sala')
local list = PH.availableFor(player)
check(#list >= 50 and list[1].countsText and list[1].counts[5].count >= list[1].counts[1].count, 'menu traz as quantidades')
for _, r in ipairs(list) do
	if r.id == 'swamp_trolls' then check(r.countsText == 'Baixa 3 · Normal 4 · Média 6 · Forte 7 · Alta 9', 'swamp trolls 3/4/6/7/9') end
end
-- Escolher hunt + dificuldade juntas: a sala já nasce com a quantidade certa.
Gerivia.Bot.active[7] = nil
store.privateHunt = ''
check(PH.chooseWith(player, 'rotworms', 'alta') and store.privateDifficulty == 'alta' and store.privateHunt == 'rotworms', 'chooseWith grava dificuldade e hunt')
local r2 = PH.enter(player)
drain()
check(r2 and alive() == 18, 'entra já na alta: 18 monstros')
PH.leave(player, r2, true)
check(not PH.chooseWith(player, 'rotworms', 'x') and store.privateDifficulty == 'alta', 'dificuldade inválida não troca nada')
check(not PH.chooseWith(player, 'naoexiste', 'baixa') and store.privateDifficulty == 'alta', 'hunt inválida não grava dificuldade')
player.vip = false
check(not PH.setDifficulty(player, 'alta'), 'sem VIP não escolhe dificuldade')

-- 11/12: fuga (vida caiu rápido) x morte. Fuga bloqueia 5 min com aviso próprio; baixar a dificuldade libera.
player.vip = true
Gerivia.BotConfig = { stop = { privateDeathBlockMinutes = 30, privateEscapeBlockMinutes = 5 } }
store.privateHunt = 'rotworms'
store.privateDifficulty = 'alta'
PH.noteDanger(player, 'rotworms', 'escape')
local secs, kind = PH.blockedSeconds(player, 'rotworms')
check(kind == 'escape' and secs > 240 and secs <= 300, 'fuga bloqueia 5 min')
local r3, err3, why3 = PH.enter(player)
check(not r3 and why3 == 'blocked' and err3:find('vida caiu rápido', 1, true) and not err3:find('morreu', 1, true), 'fuga não fala em morte')
check(PH.blockedSeconds(player, 'swamp_trolls') == 0, 'outra hunt não fica bloqueada')
store.privateDifficulty = 'forte'
check(PH.blockedSeconds(player, 'rotworms') == 0, 'baixar a dificuldade libera na hora')
local r4 = PH.enter(player)
check(r4 ~= nil, 'entra de novo com dificuldade menor')
PH.leave(player, r4, true)
store.privateDifficulty = 'forte'
PH.noteDanger(player, 'rotworms', 'death')
secs, kind = PH.blockedSeconds(player, 'rotworms')
check(kind == 'death' and secs > 1700, 'morte bloqueia 30 min')
local _, err5 = PH.enter(player)
check(err5:find('morreu há pouco', 1, true), 'morte continua com o aviso de morte')
store.privateDifficulty = 'alta'
check(PH.blockedSeconds(player, 'rotworms') > 0, 'subir a dificuldade não libera')
store.dangerHunt = 'rotworms:' .. os.time()
check(PH.blockedSeconds(player, 'rotworms') > 1700, 'formato antigo (sem motivo) vale como morte')
print(checks .. ' verificações da dificuldade passaram')
