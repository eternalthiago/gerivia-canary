-- Nível das hunts trocado pela equipe sem publicar (gerivia_hunt_levels).
-- Uso: luajit gerivia/tests/hunt_levels_mock.lua data/scripts
local root = arg[1] or 'data/scripts'
logger = { info = function() end, error = function() end, warn = function() end }
Gerivia = { Config = { huntLevels = { pollSeconds = 60, min = 1, max = 2000 }, idle = { minLevel = 8 } } }
dofile(root .. '/lib/gerivia_private_hunt_config.lua')
dofile(root .. '/lib/gerivia_idle_areas.lua')
dofile(root .. '/lib/gerivia_hunt_levels.lua')
local L = Gerivia.HuntLevels
local checks = 0
local function check(v, m) checks = checks + 1; assert(v, m) end
local function hunt(id) for _, h in ipairs(Gerivia.PrivateHuntConfig.hunts) do if h.id == id then return h end end end

-- área idle gerada da hunt "hydras" (o mock não roda o Gen.build: cria uma igual)
local dr = hunt('hydras')
check(dr and dr.minLevel == 100, 'hydras começa no 100')
check(not Gerivia.IdleAreaOfHunt.hydras, 'hydras não é área feita à mão')
Gerivia.IdleAreas[#Gerivia.IdleAreas + 1] = { id = 'hydras', name = 'Hydras', minLevel = 100, recLevel = 120 }
local rw = hunt('rotworms')
local trigal = Gerivia.getIdleArea('trigal')
local trigalMin = trigal and trigal.minLevel

local changed = L.apply({ hydras = 130, rotworms = 30, naoexiste = 5 })
check(#changed == 2, 'só as hunts que existem mudam')
check(dr.minLevel == 130 and rw.minLevel == 30, 'nível novo vale')
local area = Gerivia.getIdleArea('hydras')
check(area.minLevel == 130 and area.recLevel == 156, 'hunt idle gerada acompanha (recomendado x1,2)')
check(not trigal or trigal.minLevel == trigalMin, 'área feita à mão não muda')
local last = 0
for _, a in ipairs(Gerivia.IdleAreas) do check(a.minLevel >= last, 'áreas continuam em ordem de nível'); last = a.minLevel end
local menu = Gerivia.privateHuntsForMenu()
for i = 2, #menu do check(menu[i - 1].minLevel <= menu[i].minLevel, 'menu do bot em ordem') end

check(#L.apply({ hydras = 130, rotworms = 30 }) == 0, 'sem mudança não refaz nada')
check(#L.apply({ hydras = 0, rotworms = 99999 }) == 2 and dr.minLevel == 100 and rw.minLevel == 20, 'fora da faixa volta ao original')
L.apply({ hydras = 115 })
check(dr.minLevel == 115, 'troca de novo')
L.apply({})
check(dr.minLevel == 100 and area.minLevel == 100 and area.recLevel == 120, 'apagar a linha volta ao original')
check(rw.minLevel == 20, 'rotworms volta ao 20')

-- load/publish com banco falso: só as linhas com min_level valem; publica a lista uma vez e a cada troca.
local queries, rows = {}, { { hunt_id = 'hydras', min_level = 140 } }
db = { escapeString = function(v) return "'" .. tostring(v):gsub("'", "''") .. "'" end,
	query = function(q) queries[#queries + 1] = q return true end,
	storeQuery = function(q) check(q:find('min_level` IS NOT NULL', 1, true), 'lê só as trocas'); return #rows > 0 and 1 or false end }
local i = 1
Result = { getString = function(_, k) return rows[i][k] end, getNumber = function(_, k) return rows[i][k] end,
	next = function() i = i + 1 return rows[i] ~= nil end, free = function() i = 1 end }
local published = 0
Gerivia.publishIdleAreas = function() published = published + 1 end
check(#L.load() == 1 and dr.minLevel == 140, 'load aplica a troca')
check(#queries == 1 and queries[1]:find("('hydras', 'Ninho das Hydras', 100, 140)", 1, true), 'publica nome, original e atual')
check(published == 1, 'hunt idle republicada para o site')
check(#L.load() == 0 and #queries == 1, 'sem troca não regrava')
rows = {}
check(#L.load() == 1 and dr.minLevel == 100 and #queries == 2 and published == 2, 'min_level vazio volta ao original e republica')
print(checks .. ' verificações do nível das hunts passaram')
