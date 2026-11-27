-- Acceptance contract for server-generated dedicated arenas; no live map needed.
local root = arg[1] or 'data/scripts'
local tiles, created = {}, 0
local function key(p) return p.x .. ',' .. p.y .. ',' .. p.z end
function Position(x,y,z) return {x=x,y=y,z=z} end
function Tile(p) return tiles[key(p)] end
function ItemType(id) return { getId = function() return id end } end
Game = {}
function Game.createTile(p) tiles[key(p)] = {}; created = created + 1; return tiles[key(p)] end
function Game.createItem(id, count, p) return tiles[key(p)] end
logger = {info=function()end,error=function()end}
function GlobalEvent() return {register=function()end} end
Gerivia = {}
dofile(root .. '/lib/gerivia_private_hunt_config.lua')
dofile(root .. '/gerivia/private_hunt_rooms.lua')
local cfg, Rooms = Gerivia.PrivateHuntConfig, Gerivia.PrivateHuntRooms
local a = cfg.autoRooms
local function check(value, message) assert(value,message) end
-- Existing geometry must prevent all allocation (even when overlap is in a later room).
tiles[key(Position(a.x+(a.width+a.gap),a.y,a.z))] = {}
check(not Rooms.build(), 'overlap must reject reserved region')
check(created == 0, 'overlap cannot partially overwrite map')
tiles = {}
check(Rooms.build(), 'valid empty region must build')
local count = 0
for _,hunt in ipairs(cfg.hunts) do
	check(#hunt.rooms==a.perHunt,'each level tier has dedicated slots')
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
check(count==20 and created==5700,'bounded room allocation')
local previous = created
check(Rooms.build() and created==previous,'initialization is idempotent')
print('Private arenas: overlap guard, 20 isolated rooms, 5700 floors, valid routes and idempotence OK')
