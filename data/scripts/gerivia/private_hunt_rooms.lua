-- Dedicated arenas grow on demand. Occupied rooms are never shared and all
-- candidate geometry is checked before creating tiles in the reserved region.
Gerivia = Gerivia or {}
Gerivia.PrivateHuntRooms = Gerivia.PrivateHuntRooms or {}
local Rooms = Gerivia.PrivateHuntRooms
Rooms.nextSlot = Rooms.nextSlot or {}

local function fits(x, y, a)
	if x < 1 or y < 1 or x + a.width > 65534 or y + a.height > 65534 then return false end
	for dx = -1, a.width do
		for dy = -1, a.height do
			if Tile(Position(x + dx, y + dy, a.z)) then return false end
		end
	end
	return true
end

-- Tema da sala (14/12): chão e decoração da borda pela hunt. Item inválido cai no padrão.
local function validItem(id)
	local it = id and ItemType(id)
	return it and it:getId() ~= 0 and id or nil
end

-- Chão do tema só se for chão de verdade e der para andar (o "swamp" 4701, por exemplo, bloqueia).
local function validGround(id)
	local it = validItem(id) and ItemType(id)
	return it and it:isGroundTile() and not it:isBlocking() and id or nil
end

-- Detalhe de dentro da sala não pode bloquear a passagem.
local function validDetail(id)
	local it = validItem(id) and ItemType(id)
	return it and not it:isGroundTile() and not it:isBlocking() and id or nil
end

function Rooms.theme(hunt)
	local cfg = Gerivia.PrivateHuntConfig
	local themes = cfg.themes or {}
	local name = hunt.theme or (cfg.huntThemes or {})[hunt.id] or "padrao"
	return themes[name] or themes.padrao or {}
end

-- Geometria da sala: as de party (hunt.partyOnly) usam partyRooms (maiores).
function Rooms.geometry(hunt)
	local cfg = Gerivia.PrivateHuntConfig
	local a = cfg.autoRooms
	if hunt and hunt.partyOnly and cfg.partyRooms then
		local g = {}
		for k, v in pairs(a) do g[k] = v end
		for k, v in pairs(cfg.partyRooms) do g[k] = v end
		return g
	end
	return a
end

-- 15/12 (Thiago: "um pouco de gelo, aquela que parece água congelada, no chão"): manchas do chão
-- patchGround do tema, com formas irregulares em 4 pontos, longe da entrada (centro) e das bordas.
-- Devolve { [dx * 1000 + dy] = true }.
local PATCH_SHAPES = {
	{ ".##..", "####.", "#####", ".###.", "..#.." },
	{ ".###", "####", "##..", "#..." },
	{ "..##.", ".####", "####.", ".##.." },
	{ "##..", "###.", ".###", "..##" },
}
function Rooms.patchTiles(w, h)
	local out = {}
	for i, c in ipairs({ { 0.2, 0.25 }, { 0.76, 0.22 }, { 0.22, 0.72 }, { 0.74, 0.7 } }) do
		local cx, cy = math.floor(w * c[1]), math.floor(h * c[2])
		local shape = PATCH_SHAPES[i]
		for dy, row in ipairs(shape) do
			for dx = 1, #row do
				local tx = cx + (dx - 1) - math.floor(#row / 2)
				local ty = cy + (dy - 1) - math.floor(#shape / 2)
				if row:sub(dx, dx) == "#" and tx >= 2 and ty >= 2 and tx <= w - 3 and ty <= h - 3 then
					out[tx * 1000 + ty] = true
				end
			end
		end
	end
	return out
end

-- Época ativa hoje (natal etc.), ou nil. now = os.time() (os testes passam outro).
function Rooms.season(now)
	return Gerivia.privateHuntSeason(now)
end

local function makeRoom(plan, a)
	local x, y = plan.x, plan.y
	local theme = Rooms.theme(plan.hunt)
	local ground = validGround(theme.ground) or a.groundId
	local patch = validGround(theme.patchGround)
	local inPatch = patch and Rooms.patchTiles(a.width, a.height) or {}
	for dx = 0, a.width - 1 do
		for dy = 0, a.height - 1 do
			local pos = Position(x + dx, y + dy, a.z)
			local g = inPatch[dx * 1000 + dy] and patch or ground
			if not Game.createTile(pos, true) or not Game.createItem(g, 1, pos) then
				logger.error('[Gerivia] Private arena creation failed; incomplete room is unavailable.')
				return nil
			end
		end
	end
	local function p(dx, dy) return Position(x + dx, y + dy, a.z) end
	-- borda: decoração do tema a cada 2 quadrados (fora de onde nascem monstros e passa a rota)
	local border = {}
	for _, id in ipairs(theme.border or {}) do
		if validItem(id) then border[#border + 1] = id end
	end
	local season = Rooms.season(Rooms.now)
	local festive = {}
	for _, id in ipairs(season and season.border or {}) do
		if validItem(id) then festive[#festive + 1] = id end
	end
	if #border > 0 or #festive > 0 then
		local k, f = 0, 0
		local every = season and season.borderEvery or 0
		local function put(dx, dy, i)
			if #festive > 0 and every > 0 and i % every == every / 2 then
				f = f + 1
				Game.createItem(festive[(f - 1) % #festive + 1], 1, p(dx, dy))
			elseif #border > 0 then
				k = k + 1
				Game.createItem(border[(k - 1) % #border + 1], 1, p(dx, dy))
			end
		end
		for dx = 0, a.width - 1, 2 do put(dx, 0, dx / 2); put(dx, a.height - 1, dx / 2) end
		for dy = 2, a.height - 3, 2 do put(0, dy, dy / 2); put(a.width - 1, dy, dy / 2) end
	end
	-- detalhes no chão (cantos de dentro), sem bloquear
	local details = {}
	for _, id in ipairs(season and season.details or theme.details or {}) do
		if validDetail(id) then details[#details + 1] = id end
	end
	local light = validItem(theme.light) or 2110
	local w, h = a.width - 1, a.height - 1
	for i, c in ipairs({ {1,1}, {w-1,1}, {1,h-1}, {w-1,h-1}, {1,math.floor(h/2)}, {w-1,math.floor(h/2)} }) do
		Game.createItem(light, 1, p(c[1], c[2]))
		if #details > 0 then
			Game.createItem(details[(i - 1) % #details + 1], 1, p(c[1] + (c[1] < w / 2 and 1 or -1), c[2] + (c[2] < h / 2 and 1 or -1)))
		end
	end
	-- 18 pontos em ordem, TODOS dentro da tela de quem está na entrada (centro):
	-- a tela vai de x 5..19 e y 4..14 numa sala 25x19. Assim baixa, média e alta mudam o que o
	-- jogador vê (antes os pontos da média ficavam fora da tela e pareciam iguais).
	-- Salas maiores (party) centralizam o mesmo desenho e ganham pontos na volta.
	local ox, oy = math.floor((a.width - 25) / 2), math.floor((a.height - 19) / 2)
	local function q(dx, dy) return p(dx + ox, dy + oy) end
	local room = {
		entry = q(12, 9),
		area = { from = p(0, 0), to = p(a.width - 1, a.height - 1) },
		route = { q(6, 5), q(12, 4), q(18, 5), q(20, 9), q(18, 13), q(12, 14), q(6, 13), q(4, 9) },
		spawns = {
			q(7, 6), q(17, 6), q(7, 12), q(17, 12), q(12, 5), q(12, 13),
			q(5, 9), q(19, 9), q(9, 5), q(15, 5), q(9, 13), q(15, 13),
			q(9, 9), q(15, 9), q(12, 7), q(12, 11), q(10, 11), q(14, 7),
		},
	}
	if ox >= 2 and oy >= 2 then
		for _, c in ipairs({ {2, 2}, {22, 2}, {2, 16}, {22, 16}, {12, 1}, {12, 17} }) do
			room.spawns[#room.spawns + 1] = q(c[1], c[2])
		end
	end
	plan.hunt.rooms[#plan.hunt.rooms + 1] = room
	plan.hunt.autoGenerated = true
	return room
end

function Rooms.build()
	local cfg = Gerivia.PrivateHuntConfig
	local a = cfg and cfg.autoRooms
	if not cfg or not cfg.enabled or not a or not a.enabled or Rooms.built then return true end
	if a.width < 25 or a.width > 31 or a.height < 19 or a.height > 31 or a.perHunt < 1 or a.perHunt > 8
		or a.gap < 8 or a.x < 1 or a.y < 1 or a.z < 0 or a.z > 15
		or a.x + a.perHunt * (a.width + a.gap) > 65534 or a.y + #cfg.hunts * (a.height + a.gap) > 65534 then
		logger.error('[Gerivia] Invalid reserved private hunt region; no rooms created.')
		return false
	end
	local ground = ItemType(a.groundId)
	if not ground or ground:getId() == 0 then return false end
	local pr = cfg.partyRooms
	if pr and (pr.width < 25 or pr.width > 41 or pr.height < 19 or pr.height > 41 or pr.y < a.y + #cfg.hunts * (a.height + a.gap)
		or pr.y + #cfg.hunts * (pr.height + a.gap) > 65534) then
		logger.error('[Gerivia] Invalid party room region; no rooms created.')
		return false
	end
	local plans = {}
	local base = a
	for hi, hunt in ipairs(cfg.hunts) do
		local a = Rooms.geometry(hunt)
		if #hunt.rooms == 0 then
			for ri = 1, a.perHunt do
				local x, y = a.x + (ri - 1) * (a.width + a.gap), a.y + (hi - 1) * (a.height + a.gap)
				if not fits(x, y, a) then
					logger.error('[Gerivia] Reserved private hunt region overlaps existing tiles; no rooms created.')
					return false
				end
				plans[#plans + 1] = { hunt = hunt, x = x, y = y, a = a }
			end
		end
	end
	for _, plan in ipairs(plans) do
		if not makeRoom(plan, plan.a) then return false end
		Rooms.nextSlot[plan.hunt.id] = plan.a.perHunt + 1
	end
	a = base
	Rooms.built = true
	logger.info('[Gerivia] Dedicated private hunt arenas ready: {} warm rooms; additional rooms on demand.', #plans)
	return true
end

function Rooms.isDynamic(hunt)
	local cfg = Gerivia.PrivateHuntConfig
	local a = cfg and cfg.autoRooms
	return cfg and cfg.enabled and a and a.enabled and a.dynamic == true and hunt.autoGenerated == true or false
end

function Rooms.allocate(hunt)
	if not Rooms.isDynamic(hunt) then return nil end
	local cfg, hi = Gerivia.PrivateHuntConfig
	for i, h in ipairs(cfg.hunts) do if h == hunt then hi = i; break end end
	if not hi then return nil end
	local a = Rooms.geometry(hunt)
	local columns = math.floor((65534 - a.x - a.width) / (a.width + a.gap)) + 1
	-- Bound collision work per request; never scan an entire map on the game thread.
	for _ = 1, 32 do
		local slot = Rooms.nextSlot[hunt.id] or a.perHunt + 1
		Rooms.nextSlot[hunt.id] = slot + 1
		local x = a.x + ((slot - 1) % columns) * (a.width + a.gap)
		local y = a.y + (hi - 1 + math.floor((slot - 1) / columns) * #cfg.hunts) * (a.height + a.gap)
		if y + a.height > 65534 then return nil end
		if fits(x, y, a) then return makeRoom({ hunt = hunt, x = x, y = y }, a) end
	end
	return nil
end

-- Restart recovery must also recognize rooms allocated after startup. No player
-- may remain stranded at an old private-room coordinate after a crash/restart.
function Rooms.ownsPosition(pos)
	local cfg = Gerivia.PrivateHuntConfig
	local a = cfg and cfg.autoRooms
	if not a or not a.enabled or pos.z ~= a.z or pos.x < a.x or pos.y < a.y then return false end
	-- Toda a região reservada conta (não só as salas atuais): se o tamanho das salas
	-- mudar entre reinícios, quem ficou numa sala do formato antigo também volta.
	return pos.x <= 65534 and pos.y <= 65534
end

local startup = GlobalEvent('GeriviaPrivateHuntRooms')
function startup.onStartup()
	Rooms.build()
	return true
end
startup:register()
