-- Gerivia: nível mínimo das hunts trocado sem publicar (tabela gerivia_hunt_levels, gravada pelo site/MCP).
-- O nível original fica guardado: apagar a linha volta ao valor do gerivia_private_hunt_config.lua.
-- A hunt idle gerada da hunt (gerivia_idle_areas.lua) acompanha: mínimo igual e recomendado = mínimo x 1,2.
Gerivia = Gerivia or {}
local L = Gerivia.HuntLevels or {}
Gerivia.HuntLevels = L
L.original = L.original or {}

local function cfg()
	return (Gerivia.Config and Gerivia.Config.huntLevels) or { min = 1, max = 2000 }
end

local function hunts()
	return ((Gerivia.PrivateHuntConfig or {}).hunts) or {}
end

local function round(x)
	return math.floor(x + 0.5)
end

-- overrides: { [huntId] = nível }. Devolve a lista do que mudou: { {id, from, to}, ... }.
function L.apply(overrides)
	overrides = overrides or {}
	local c, changed = cfg(), {}
	for _, h in ipairs(hunts()) do
		if type(h.id) == "string" then
			if L.original[h.id] == nil then
				L.original[h.id] = h.minLevel
			end
			local want = tonumber(overrides[h.id])
			if want then
				want = math.floor(want)
				if want < (c.min or 1) or want > (c.max or 2000) then
					want = nil
				end
			end
			want = want or L.original[h.id]
			if want and want ~= h.minLevel then
				changed[#changed + 1] = { id = h.id, from = h.minLevel, to = want }
				h.minLevel = want
				-- hunt idle gerada desta hunt (as 6 áreas feitas à mão têm níveis próprios)
				if not (Gerivia.IdleAreaOfHunt or {})[h.id] and Gerivia.getIdleArea then
					local area = Gerivia.getIdleArea(h.id)
					if area and area.id == h.id then
						area.minLevel = want
						area.recLevel = round(want * 1.2)
					end
				end
			end
		end
	end
	if #changed > 0 and Gerivia.sortIdleAreas then
		Gerivia.sortIdleAreas()
	end
	return changed
end

-- Lista das hunts para o site/MCP: nome, nível original e o que vale agora. min_level (a troca) é do site.
function L.publish()
	local values = {}
	for _, h in ipairs(hunts()) do
		if type(h.id) == "string" then
			values[#values + 1] = string.format("(%s, %s, %d, %d)", db.escapeString(h.id), db.escapeString(h.name or h.id),
				L.original[h.id] or h.minLevel or 1, h.minLevel or 1)
		end
	end
	if #values > 0 then
		return db.query("INSERT INTO `gerivia_hunt_levels` (`hunt_id`, `name`, `base_level`, `current_level`) VALUES " .. table.concat(values, ", ")
			.. " ON DUPLICATE KEY UPDATE `name` = VALUES(`name`), `base_level` = VALUES(`base_level`), `current_level` = VALUES(`current_level`)")
	end
end

-- Lê as trocas (min_level preenchido) e aplica. Sem tabela (ainda não criada), não mexe em nada.
function L.load()
	local rows = {}
	local res = db.storeQuery("SELECT `hunt_id`, `min_level` FROM `gerivia_hunt_levels` WHERE `min_level` IS NOT NULL")
	if res then
		repeat
			rows[Result.getString(res, "hunt_id")] = Result.getNumber(res, "min_level")
		until not Result.next(res)
		Result.free(res)
	end
	local changed = L.apply(rows)
	for _, ch in ipairs(changed) do
		logger.info("[Gerivia] nível da hunt {}: {} -> {}", ch.id, ch.from, ch.to)
	end
	if #changed > 0 or not L.published then
		-- só marca como publicado se gravou (a tabela pode ainda não existir no primeiro boot)
		L.published = L.publish() and true or false
	end
	if #changed > 0 and Gerivia.publishIdleAreas then
		Gerivia.publishIdleAreas()
	end
	return changed
end
