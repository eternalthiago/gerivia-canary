-- Small dedicated arenas created only in an empty, explicitly reserved region.
-- No public respawn is reused and no existing map tile is replaced.
Gerivia = Gerivia or {}
Gerivia.PrivateHuntRooms = Gerivia.PrivateHuntRooms or {}
local Rooms = Gerivia.PrivateHuntRooms

function Rooms.build()
	local cfg = Gerivia.PrivateHuntConfig
	local a = cfg and cfg.autoRooms
	if not cfg or not cfg.enabled or not a or not a.enabled or Rooms.built then return true end
	if a.width < 19 or a.width > 31 or a.height < 15 or a.height > 31 or a.perHunt < 1 or a.perHunt > 8
		or a.gap < 8 or a.x < 1 or a.y < 1 or a.z < 0 or a.z > 15
		or a.x + a.perHunt * (a.width + a.gap) > 65535 or a.y + #cfg.hunts * (a.height + a.gap) > 65535 then
		logger.error('[Gerivia] Invalid reserved private hunt region; no rooms created.')
		return false
	end
	local plans = {}
	for hi, hunt in ipairs(cfg.hunts) do
		if #hunt.rooms == 0 then
			for ri = 1, a.perHunt do
				local x, y = a.x + (ri - 1) * (a.width + a.gap), a.y + (hi - 1) * (a.height + a.gap)
				for dx = -1, a.width do
					for dy = -1, a.height do
						if Tile(Position(x + dx, y + dy, a.z)) then
							logger.error('[Gerivia] Reserved private hunt region overlaps existing tiles; no rooms created.')
							return false
						end
					end
				end
				plans[#plans + 1] = { hunt = hunt, x = x, y = y }
			end
		end
	end
	local ground = ItemType(a.groundId)
	if not ground or ground:getId() == 0 then return false end
	for _, plan in ipairs(plans) do
		local x, y = plan.x, plan.y
		for dx = 0, a.width - 1 do
			for dy = 0, a.height - 1 do
				local pos = Position(x + dx, y + dy, a.z)
				if not Game.createTile(pos, true) or not Game.createItem(a.groundId, 1, pos) then
					logger.error('[Gerivia] Private arena creation failed; incomplete room is unavailable.')
					return false
				end
			end
		end
		local function p(dx, dy) return Position(x + dx, y + dy, a.z) end
		-- Permanent, immovable braziers keep the hunt usable at night.
		for _, light in ipairs({ {1,1}, {17,1}, {1,13}, {17,13}, {5,7}, {13,7} }) do
			Game.createItem(2110, 1, p(light[1], light[2]))
		end
		local room = {
			entry = p(9, 7),
			area = { from = p(0, 0), to = p(a.width - 1, a.height - 1) },
			route = { p(3, 3), p(9, 3), p(15, 3), p(15, 7), p(15, 11), p(9, 11), p(3, 11), p(3, 7) },
			spawns = { p(4, 4), p(14, 4), p(4, 10), p(14, 10), p(9, 2), p(9, 12) },
		}
		plan.hunt.rooms[#plan.hunt.rooms + 1] = room
	end
	Rooms.built = true
	logger.info('[Gerivia] Dedicated private hunt arenas ready: {} rooms.', #plans)
	return true
end

local startup = GlobalEvent('GeriviaPrivateHuntRooms')
function startup.onStartup()
	Rooms.build()
	return true
end
startup:register()
