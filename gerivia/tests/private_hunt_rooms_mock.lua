-- Acceptance contract for server-generated dedicated arenas; no live map needed.
local root = arg[1] or 'data/scripts'
local tiles, created = {}, 0
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
function Position(x,y,z) return {x=x,y=y,z=z} end
function Tile(p) return tiles[key(p)] end
-- 4701 (swamp) bloqueia; 3614/3681 (árvore, arbusto) bloqueiam e não são chão
local blocking = { [4701] = true, [3614] = true, [3681] = true, [2986] = true, [7173] = true, [2110] = true }
local grounds = { [416] = true, [106] = true, [372] = true, [231] = true, [799] = true, [4701] = true, [420] = true, [2144] = true }
function ItemType(id) return { getId = function() return id end, isBlocking = function() return blocking[id] == true end, isGroundTile = function() return grounds[id] == true end } end
Game = {}
function Game.createTile(p) tiles[key(p)] = {}; created = created + 1; return tiles[key(p)] end
local items = {}
function Game.createItem(id, count, p) items[key(p)] = items[key(p)] or {}; table.insert(items[key(p)], id); return tiles[key(p)] end
logger = {info=function()end,error=function()end}
function GlobalEvent() return {register=function()end} end
Gerivia = {}
dofile(root .. '/lib/gerivia_private_hunt_config.lua')
dofile(root .. '/gerivia/private_hunt_rooms.lua')
local cfg, Rooms = Gerivia.PrivateHuntConfig, Gerivia.PrivateHuntRooms
cfg.themes.pantano.ground = 4701 -- testa a trava: chão que bloqueia não é usado
-- Época de Natal: 14/12 está dentro, 20/02 e 30/11 não; 03/01 vira o ano
local function at(m, d) return os.time({ year = 2026, month = m, day = d, hour = 12 }) end
assert(Rooms.season(at(12, 14)).id == 'natal', 'christmas in december')
assert(Rooms.season(at(1, 3)).id == 'natal', 'christmas until january 6')
assert(Rooms.season(at(2, 20)) == nil and Rooms.season(at(11, 30)) == nil, 'no season outside')
Rooms.now = at(12, 14)
local a = cfg.autoRooms
local function check(value, message) assert(value,message) end
-- Existing geometry must prevent all allocation (even when overlap is in a later room).
tiles[key(Position(a.x+(a.width+a.gap),a.y,a.z))] = {}
check(not Rooms.build(), 'overlap must reject reserved region')
check(created == 0, 'overlap cannot partially overwrite map')
tiles = {}
check(Rooms.build(), 'valid empty region must build')
local count, expectTiles = 0, 0
for _,hunt in ipairs(cfg.hunts) do
	local g = Rooms.geometry(hunt)
	check(#hunt.rooms==g.perHunt,'each level tier has dedicated slots')
	expectTiles = expectTiles + g.perHunt * g.width * g.height
	for _,room in ipairs(hunt.rooms) do
		count = count + 1
		check(Tile(room.entry),'entry must have a floor')
		for _,list in ipairs({room.spawns,room.route}) do
			for _,p in ipairs(list) do
				check(Tile(p),'route/spawns must remain on actual tiles')
				check(p.x>=room.area.from.x and p.x<=room.area.to.x and p.y>=room.area.from.y and p.y<=room.area.to.y,'all game positions inside room')
			end
		end
	end
end
check(created==expectTiles,'bounded room allocation')
check(#cfg.hunts>=50,'the bot offers many dedicated hunts')
local ids = {}
for i,hunt in ipairs(cfg.hunts) do
	check(type(hunt.id)=='string' and not ids[hunt.id],'hunt ids are unique: '..tostring(hunt.id))
	ids[hunt.id] = true
	check(#hunt.monsters>=1 and hunt.minLevel>=8,'hunt has monsters and a level: '..hunt.id)
	check(#hunt.rooms[1].spawns>=1,'hunt room has spawns: '..hunt.id)
end
local beginner=cfg.hunts[6]
check(beginner.id=='swamp_trolls' and beginner.minLevel==8,'level 8 beginner hunt is available')
check(Gerivia.privateHuntMonsterCount(beginner,'baixa',#beginner.rooms[1].spawns)==3,'beginner room keeps three monsters on low difficulty')
-- Dificuldade: baixa = spawnPoints (6 padrão), depois x1,5, x2, x2,5 e x3, até os 18 pontos da sala.
local rot=cfg.hunts[1]
check(#rot.rooms[1].spawns==18,'generated rooms have 18 spawn points')
local n={}
for _,d in ipairs(cfg.difficulties) do n[d.id]=Gerivia.privateHuntMonsterCount(rot,d.id,#rot.rooms[1].spawns) end
check(n.baixa==6 and n.normal==9 and n.media==12 and n.forte==15 and n.alta==18,'default difficulty counts 6/9/12/15/18')
check(Gerivia.privateHuntMonsterCount(beginner,'alta',18)==9,'beginner high difficulty is 9')
check(Gerivia.privateHuntMonsterCount(rot,'xx',18)==6,'unknown difficulty falls back to low')
check(Gerivia.privateHuntCountsText(rot,18)=='Baixa 6 · Normal 9 · Média 12 · Forte 15 · Alta 18','counts text')
check(Gerivia.privateHuntCountsText(beginner,18)=='Baixa 3 · Normal 4 · Média 6 · Forte 7 · Alta 9','counts text 3 pontos')
for _,hunt in ipairs(cfg.hunts) do
	local seen={}
	for _,sp in ipairs(hunt.rooms[1].spawns) do
		local k=key(sp)
		check(not seen[k] and k~=key(hunt.rooms[1].entry),'spawn points distinct and off the entry: '..hunt.id)
		seen[k]=true
	end
	check(Gerivia.privateHuntMonsterCount(hunt,'alta',#hunt.rooms[1].spawns)<=#hunt.rooms[1].spawns,'high difficulty fits the room: '..hunt.id)
	local e=hunt.rooms[1].entry
	for i,sp in ipairs(hunt.rooms[1].spawns) do
		if i > 18 then break end
		check(math.abs(sp.x-e.x)<=7 and math.abs(sp.y-e.y)<=5,'every spawn point is on screen from the entry: '..hunt.id)
	end
end
-- Sala de formato antigo (19x15) depois de um reinício ainda é reconhecida.
check(Rooms.ownsPosition(Position(a.x+19+8+3,a.y+15+8+3,a.z)),'old-format room positions are recovered')
check(#beginner.monsters==1 and beginner.monsters[1]=='Swamp Troll','beginner hunt contains only the intended weak monster')
check(cfg.hunts[1].id=='rotworms' and cfg.hunts[5].id=='aranhas','existing arena rows retain their IDs and positions')
-- Salas de party (14/12): maiores, numa faixa abaixo das solo, 24 pontos, fora do menu solo
local party = {}
for _,h in ipairs(cfg.hunts) do if h.partyOnly then party[#party+1]=h end end
check(#party>=4,'four party-only hunts')
local pr = Rooms.geometry(party[1])
local r1 = party[1].rooms[1]
check(r1.area.to.x-r1.area.from.x+1==pr.width and pr.width>a.width and pr.height>a.height,'party rooms are bigger')
check(#r1.spawns==24,'party rooms have 24 spawn points')
local maxSoloY=0
for _,h in ipairs(cfg.hunts) do if not h.partyOnly then for _,r in ipairs(h.rooms) do maxSoloY=math.max(maxSoloY,r.area.to.y) end end end
for _,h in ipairs(party) do for _,r in ipairs(h.rooms) do check(r.area.from.y>maxSoloY,'party rooms below the solo rows') end end
for _,h in ipairs(Gerivia.privateHuntsForMenu()) do check(not h.partyOnly,'solo menu hides party hunts') end
check(#Gerivia.privateHuntsForMenu(true)==#party,'party menu lists only party hunts')
-- Tema: chão e borda pela hunt
local function groundAt(room, dx, dy) local l=items[key(Position(room.area.from.x+dx,room.area.from.y+dy,a.z))]; return l and l[1], l and l[2] end
local function huntBy(id) for _,h in ipairs(cfg.hunts) do if h.id==id then return h end end end
local g1 = groundAt(huntBy('orcs').rooms[1], 5, 5)
check(g1==cfg.themes.grama.ground,'orcs room has grass ground')
local _, b1 = groundAt(huntBy('orcs').rooms[1], 0, 0)
check(b1==cfg.themes.grama.border[1],'orcs room border has trees')
check(groundAt(huntBy('escaravelhos').rooms[1], 5, 5)==cfg.themes.deserto.ground,'scarabs on sand')
check(groundAt(huntBy('demonios').rooms[1], 5, 5)==cfg.themes.inferno.ground,'demons themed')
for _,h in ipairs(cfg.hunts) do check(cfg.huntThemes[h.id] and cfg.themes[cfg.huntThemes[h.id]],'every hunt has a theme: '..h.id) end
-- borda nunca cai num ponto de monstro, na rota ou na entrada
for _,h in ipairs(cfg.hunts) do
	local r=h.rooms[1]
	for _,list in ipairs({r.spawns,r.route,{r.entry}}) do
		for _,p in ipairs(list) do
			local l=items[key(p)]
			check(#l==1,'only ground where monsters spawn and the bot walks: '..h.id)
		end
	end
end
-- Natal: árvore de natal na borda e enfeites nos cantos
local natal = cfg.seasons[1]
local seenTree, seenCorner = false, false
local rr = huntBy('orcs').rooms[1]
for dx = 0, a.width - 1 do local _, b = groundAt(rr, dx, 0); if b == natal.border[1] then seenTree = true end end
for _, l in pairs(items) do for _, id in ipairs(l) do if id == natal.details[2] then seenCorner = true end end end
check(seenTree and seenCorner, 'christmas decorations in december')
-- chão que bloqueia (pantano forçado para 4701 no começo) caiu no padrão: todas as salas andáveis
for _,h in ipairs(cfg.hunts) do
	local g = groundAt(h.rooms[1], 5, 5)
	check(not blocking[g], 'room floor is walkable: '..h.id)
end
check(groundAt(huntBy('swamp_trolls').rooms[1], 5, 5) == a.groundId, 'blocking theme ground falls back to stone floor')
local previous = created
check(Rooms.build() and created==previous,'initialization is idempotent')
print(string.format('Private arenas: overlap guard, %d hunts, %d isolated rooms, %d floors, valid routes and idempotence OK', #cfg.hunts, count, created))
-- The fifth player must not hit a fixed four-room limit. Growth also crosses
-- rows without overlapping another hunt's reserved geometry.
local first = cfg.hunts[1]
local blockedX = a.x + a.perHunt * (a.width + a.gap)
local obstacle = {}
tiles[key(Position(blockedX,a.y,a.z))] = obstacle
local extra = Rooms.allocate(first)
check(extra and #first.rooms==5,'a fifth individual room is allocated')
check(tiles[key(Position(blockedX,a.y,a.z))]==obstacle,'existing geometry is preserved')
for _=1,250 do check(Rooms.allocate(first),'on-demand growth must pass the initial row') end
check(#first.rooms==255,'no fixed four-room concurrency ceiling')
for _,hunt in ipairs(cfg.hunts) do
 check(Rooms.isDynamic(hunt),'generated hunts advertise on-demand rooms')
 local room=Rooms.allocate(hunt)
 check(room and Tile(room.entry),'each hunt grows independently')
 check(Rooms.ownsPosition(room.entry),'restart recovery recognizes a dynamic room')
end
check(not Rooms.ownsPosition(Position(a.x-1,a.y,a.z)),'outside region is not private')
local manual={id='manual',rooms={}}
check(not Rooms.isDynamic(manual) and not Rooms.allocate(manual),'manual maps never grow without opt-in')
print('Dynamic arenas: >250 isolated rooms, row rollover, collisions, per-hunt growth and restart recovery OK')

-- Menu sorting must not move physical arena rows.
local ordered=Gerivia.privateHuntsForMenu()
check(ordered[1].id=='swamp_trolls' and ordered[1].minLevel==8,'beginner hunt appears first')
local byId={} for _,h in ipairs(ordered) do byId[h.id]=h end
check(byId.rotworms.minLevel==20,'Carrion Worm tier is level 20')
check(byId.minotauros.minLevel>byId.rotworms.minLevel and byId.dragoes.minLevel>byId.ciclopes.minLevel,'stronger tiers need higher levels')
for i=2,#ordered do check(ordered[i-1].minLevel<=ordered[i].minLevel,'menu levels ascend') end
check(cfg.hunts[1].id=='rotworms' and cfg.hunts[6].id=='swamp_trolls','sorting leaves arena allocation order unchanged')
dofile(root .. '/lib/gerivia_idle_areas.lua')
local rot=Gerivia.getIdleArea('trigal')
check(rot.minLevel==20 and rot.recLevel==20,'offline Rotworms have the same corrected level')
for i=2,#Gerivia.IdleAreas do check(Gerivia.IdleAreas[i-1].minLevel<=Gerivia.IdleAreas[i].minLevel,'offline menu levels ascend') end
print('Hunt catalog: ascending menus, Carrion Worm tier 20 and stable arena positions OK')

-- 15/12: manchas de gelo no chão do tema gelo: dentro da sala, longe da borda e da entrada
local patch = Rooms.patchTiles(25, 19)
local n, nearEntry = 0, false
for k in pairs(patch) do
	local x, y = math.floor(k / 1000), k % 1000
	n = n + 1
	check(x >= 2 and y >= 2 and x <= 22 and y <= 16, 'mancha de gelo longe da borda')
	if math.abs(x - 12) <= 2 and math.abs(y - 9) <= 2 then nearEntry = true end
end
check(n >= 40 and not nearEntry, 'quatro manchas de gelo, nenhuma na entrada')
check(cfg.themes.gelo.patchGround == 800 and cfg.themes.gelo.border[1] == 3609, 'tema gelo: água congelada e árvores com neve')
print('Ice patches OK')
