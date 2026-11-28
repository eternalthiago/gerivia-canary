-- Bot aim uses the actual registered spell masks (north orientation).
-- Directional spell variants are anchored one tile ahead, as in InstantSpell.
Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot
local profiles = {
	["exevo dis flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo frigo hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo gran flam hur"] = { area = "AREA_WAVE7", directional = true },
	["exevo gran frigo hur"] = { area = "AREA_SHORTWAVE3", directional = true },
	["exevo gran vis lux"] = { area = "AREA_BEAM8", directional = true },
	["exevo infir flam hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo infir frigo hur"] = { area = "AREA_WAVE4", directional = true },
	["exevo max mort"] = { area = "AREA_BEAM6", directional = true },
	["exevo tera hur"] = { area = "AREA_SQUAREWAVE5", directional = true },
	["exevo vis hur"] = { area = "AREA_SQUAREWAVE5", directional = true },
	["exevo vis lux"] = { area = "AREA_BEAM5", directional = true },
	["exori"] = { area = "AREA_SQUARE1X1", directional = false },
	["exori gran"] = { area = "AREA_SQUARE1X1", directional = false },
	["exori gran mas pug"] = { area = "AREA_GREATER_FLURRY_OF_BLOWS", directional = true },
	["exori infir min"] = { area = "AREA_WAVE6", directional = true },
	["exori mas"] = { area = "AREA_CIRCLE3X3", directional = false },
	["exori mas nia"] = { area = "AREA_SWEEPING_CENTER", directional = true },
	["exori mas pug"] = { area = "AREA_FLURRY_OF_BLOWS", directional = true },
	["exori min"] = { area = "AREA_WAVE6", directional = true },
}
local masks = {}
local function maskFor(words)
	if masks[words] then return masks[words] end
	local profile = profiles[words]
	local area = profile and _G[profile.area]
	if type(area) ~= "table" then return nil end
	local cx, cy
	for y, row in ipairs(area) do
		for x, value in ipairs(row) do if value == 2 or value == 3 then cx, cy = x, y end end
	end
	if not cx then return nil end
	local mask = { radius = 1, directional = profile.directional, turns = {} }
	for direction = 0, 3 do
		local offsets = {}
		for y, row in ipairs(area) do
			for x, value in ipairs(row) do
				if value == 1 or value == 3 then
					local dx, dy = x - cx, y - cy - (profile.directional and 1 or 0)
					if direction == 1 then dx, dy = -dy, dx
					elseif direction == 2 then dx, dy = -dx, -dy
					elseif direction == 3 then dx, dy = dy, -dx end
					if dx == 0 then dx = 0 end
					if dy == 0 then dy = 0 end
					offsets[dx .. "," .. dy] = true
					mask.radius = math.max(mask.radius, math.abs(dx), math.abs(dy))
				end
			end
		end
		mask.turns[direction] = offsets
	end
	masks[words] = mask
	return mask
end

-- Returns hit count only when the primary target is in the actual footprint.
-- No cast or turn happens for a distant/blocked target or an unknown directional shape.
function Bot.aimAttackSpell(player, words, target, others, minimum)
	local mask = maskFor(words)
	if not mask then
		local spell = Spell(words)
		if spell and spell.needDirection and spell:needDirection() then return false, 0 end
		return true, nil -- Targeted spells retain native range/target checks.
	end
	if not target or target:getHealth() <= 0 then return false, 0 end
	local pos, tp = player:getPosition(), target:getPosition()
	if pos.z ~= tp.z or not pos:isSightClear(tp) then return false, 0 end
	local candidates = {}
	local settings = Bot.getSettings(player)
	local wanted = {}
	for name in (settings.targets or ""):gmatch("[^;]+") do wanted[name:match("^%s*(.-)%s*$"):lower()] = true end
	local function desired(m)
		return next(wanted) == nil or wanted[m:getName():lower()]
	end
	for _, m in ipairs(Game.getSpectators(pos, false, false, mask.radius, mask.radius, mask.radius, mask.radius)) do
		local mp = m:getPosition()
		if m:isMonster() and not m:getMaster() and m:getHealth() > 0 and mp.z == pos.z
			and desired(m) and not Bot.isTakenByOther(player, m, others or {}) and pos:isSightClear(mp) then
			candidates[#candidates + 1] = mp
		end
	end
	if target:isPlayer() then candidates[#candidates + 1] = tp end
	local current = player:getDirection()
	if current < 0 or current > 3 then current = 0 end
	-- Match the native auto-aim direction too, so a player's aim preference cannot
	-- redirect the spell away from the footprint checked here. Vertical wins ties.
	local dx, dy = tp.x-pos.x, tp.y-pos.y
	local best = 0
	if mask.directional then
		if math.abs(dx) > math.abs(dy) then best = dx > 0 and 1 or 3
		else best = dy > 0 and 2 or 0 end
	end
	local offsets = mask.turns[best]
	if not offsets[dx .. "," .. dy] then return false, 0 end
	local bestCount = 0
	for _, mp in ipairs(candidates) do
		if offsets[(mp.x-pos.x) .. "," .. (mp.y-pos.y)] then bestCount = bestCount + 1 end
	end
	if bestCount < (minimum or 1) then return false, bestCount end
	if mask.directional and current ~= best then player:setDirection(best) end
	return true, bestCount
end
