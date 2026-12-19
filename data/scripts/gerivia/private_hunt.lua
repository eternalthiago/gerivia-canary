-- Gerivia: respawn privado do bot para VIP.
-- Ao ligar o bot com uma hunt privada escolhida, o VIP vai para uma sala livre
-- só dele; as criaturas nascem e renascem ali. Ao desligar, sair ou morrer,
-- a sala é liberada e as criaturas somem. Salas em gerivia_private_hunt_config.lua.

Gerivia = Gerivia or {}
Gerivia.PrivateHunt = Gerivia.PrivateHunt or { rooms = {} }
local PH = Gerivia.PrivateHunt

-- PH.rooms[key] = { playerId, hunt, room, monsters = { [spawnIndex] = { id, diedAt } }, session }

local function cfg()
	return Gerivia.PrivateHuntConfig
end

local function kv(player)
	return player:kv():scoped("gerivia-bot")
end

local function huntById(id)
	for _, h in ipairs(cfg().hunts) do
		if h.id == id then
			return h
		end
	end
end

-- Com mercenários (mercenaries.lua) a hunt aceita alguns níveis abaixo do mínimo.
function PH.levelAllowance(player)
	return Gerivia.Mercs and Gerivia.Mercs.levelAllowance(player) or 0
end

local function roomKey(huntId, index)
	return huntId .. "#" .. index
end

function PH.chosen(player)
	local id = kv(player):get("privateHunt")
	return id and id ~= "" and huntById(id) or nil
end

-- Últimas hunts dedicadas do personagem, da mais recente: a escolhida, a lembrada e as das últimas
-- sessões do bot em sala privada (sem repetir). 19/12 (Thiago: "deveria caçar onde caçou pela
-- última vez"): o revezamento tenta na ordem até uma que dê para escolher (a última pode ter sido
-- a hunt em party com mercenários, que não se escolhe sozinha).
function PH.lastHunts(player)
	local out, seen = {}, {}
	local function add(h)
		if h and not seen[h.id] then
			seen[h.id] = true
			out[#out + 1] = h
		end
	end
	add(PH.chosen(player))
	add(huntById(kv(player):get("lastPrivateHunt") or ""))
	local byName = {}
	for _, x in ipairs(cfg().hunts) do
		byName[x.name] = x
	end
	local id = db.storeQuery(string.format("SELECT `settings` FROM `gerivia_bot_sessions` WHERE `player_id` = %d AND `private_room` = 1 ORDER BY `id` DESC LIMIT 20", player:getGuid()))
	if id then
		repeat
			local name = (Result.getString(id, "settings") or ""):match('"privateHunt":"([^"]+)"')
			if name then
				add(byName[name] or byName[(name:gsub("%s*%(party%)$", ""))])
			end
		until not Result.next(id)
		Result.free(id)
	end
	return out
end

function PH.lastHunt(player)
	return PH.lastHunts(player)[1]
end

function PH.chosenName(player)
	local h = PH.chosen(player)
	return h and h.name or nil
end

-- Dificuldade (baixa, normal, média, forte, alta): quantos monstros a sala mantém vivos.
function PH.difficulty(player)
	local id = kv(player):get("privateDifficulty")
	local d = Gerivia.privateHuntDifficulty(id) or Gerivia.privateHuntDifficulty(cfg().defaultDifficulty)
	return d
end

local function roomPoints(room)
	return room and room.spawns and #room.spawns or nil
end

-- Quantos monstros esta hunt tem em cada dificuldade: { {id, name, count}, ... }
function PH.counts(h)
	local out = {}
	local points = roomPoints(h.rooms[1])
	for _, d in ipairs(cfg().difficulties) do
		out[#out + 1] = { id = d.id, name = d.name, count = Gerivia.privateHuntMonsterCount(h, d.id, points) }
	end
	return out
end

function PH.countsText(h)
	return Gerivia.privateHuntCountsText(h, roomPoints(h.rooms[1]))
end

-- "Caverna dos Rotworms (Média, 12 monstros)"
function PH.chosenLabel(player)
	local h = PH.chosen(player)
	if not h then return nil end
	local d = PH.difficulty(player)
	return string.format("%s (%s, %d monstros)", h.name, d.name, Gerivia.privateHuntMonsterCount(h, d.id, roomPoints(h.rooms[1])))
end

function PH.choose(player, huntId)
	if not cfg().enabled or not player:isVip() then return false, "Hunt dedicada exige VIP ativo." end
	local public = huntId == "public"
	local h = not public and huntById(huntId) or nil
	if not public and (not h or h.partyOnly or not Gerivia.privateHuntAvailable(h)) then return false, "Hunt desconhecida." end
	if h and player:getLevel() < h.minLevel - PH.levelAllowance(player) then
		return false, "Voce precisa de nivel " .. h.minLevel .. " para esta hunt."
	end
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active[player:getId()]
	if state and state.guid ~= player:getGuid() then return false, "Sessao de bot invalida." end
	if state and state.privateRoom and state.privateRoom.huntId == huntId then
		if Bot.presetAutoApply then pcall(Bot.presetAutoApply, player, huntId) end -- 19/12 (erro na sugestão não impede a hunt)
		return true
	end
	if state then
		if player:isPzLocked() then return false, "Saia de combate PvP antes de trocar de hunt." end
		local oldRoom, room = state.privateRoom, nil
		if public then
			if oldRoom then
				local town = player:getTown()
				if not town or not player:teleportTo(town:getTemplePosition()) then
					return false, "Nao foi possivel voltar ao templo. Sua hunt foi mantida."
				end
			end
		else
			local err
			room, err = PH.enter(player, huntId, oldRoom ~= nil)
			if not room then return false, err end
		end
		-- Reserve/teleport first. A failed switch must keep the previous room and settings.
		Bot.stopWalking(player)
		player:setTarget(nil)
		player:setFollowCreature(nil)
		state.followId, state.exploreGoal, state.lastWalkPos = nil, nil, nil
		state.waypoint, state.routeBlocked, state.stuckTicks, state.nextTargetReview = nil, nil, 0, nil
		state.privateRoom, state.home = room, player:getPosition()
		state.phase = state.paused and "paused" or "waiting"
		if oldRoom then PH.leave(player, oldRoom, false) end
		-- 19/12 (Thiago: "a primeira vez que a maly entrou na hunt com mercenários, eles não
		-- entraram"): trocar de hunt com o bot ligado não chamava os mercenários (só o Bot.start)
		local Mercs = Gerivia.Mercs
		if room and not state.party and Mercs and Mercs.wants(player) and not (Mercs.byOwner and Mercs.byOwner[player:getId()]) then
			local e = Mercs.summon(player, { [Mercs.vocRole(player)] = true })
			if e and PH.setGroupSize and PH.rooms[room.key] then
				PH.setGroupSize(PH.rooms[room.key], 1 + Mercs.count(e))
			end
		end
	end
	kv(player):set("privateHunt", h and h.id or "")
	if h then
		kv(player):set("lastPrivateHunt", h.id) -- o revezamento volta para cá ("última hunt")
	end
	if Bot and Bot.forgetSettings then Bot.forgetSettings(player) end
	-- 19/12: hunt nova = cura, ataque e reposição da sugestão dela (Bot.presetAutoApply)
	if h and Bot and Bot.presetAutoApply then pcall(Bot.presetAutoApply, player, h.id) end
	local subscriber = Bot and Bot.Hud and Bot.Hud.sessions[player:getId()]
	if subscriber then subscriber.chosenName = h and h.name or ""; subscriber.chosenLabel = nil end
	if state and Bot.dbUpdate then Bot.dbUpdate(player, state) end
	if Bot and Bot.onChange then Bot.onChange(player) end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] " .. (state and "Hunt alterada: " or "Hunt escolhida: ") .. (h and PH.chosenLabel(player) or "mapa aberto") .. (state and "." or ". Ligue o bot para iniciar."))
	return true
end

-- Lista para o menu: hunts com salas configuradas e quantas estão livres.
function PH.availableFor(player)
	local out = {}
	if not cfg().enabled then
		return out
	end
	for _, h in ipairs(Gerivia.privateHuntsForMenu()) do
		if #h.rooms > 0 then
			local free = 0
			for i = 1, #h.rooms do
				if not PH.rooms[roomKey(h.id, i)] then
					free = free + 1
				end
			end
			out[#out + 1] = { id = h.id, name = h.name, minLevel = h.minLevel, free = free, total = #h.rooms, dynamic = Gerivia.PrivateHuntRooms and Gerivia.PrivateHuntRooms.isDynamic(h) or false,
				counts = PH.counts(h), countsText = PH.countsText(h) }
		end
	end
	return out
end

-- Hunt em party: no máximo party.maxMonsters na sala (14/12, Thiago: com mais o tanque não segura
-- e os monstros vão nos magos).
local function partyCap(count, huntId)
	local c = Gerivia.Config.party
	local max = c and ((c.maxMonstersHunt or {})[huntId or ""] or c.maxMonsters) or count
	return math.min(count, max)
end
PH.partyCap = partyCap

-- Sala de party: os monstros nascem só no lado da frente (o do tanque); o outro lado fica livre
-- para os magos (14/12, Thiago). spawnMap lista os pontos permitidos.
local function spawnPos(entry, index)
	local map = entry.spawnMap
	return entry.room.spawns[map and map[index] or index]
end

local function spawnTotal(entry)
	return entry.spawnMap and #entry.spawnMap or #entry.room.spawns
end
PH.spawnTotal = spawnTotal

-- Pontos do lado da frente da sala (x à direita da entrada).
function PH.frontSpawns(room)
	local c = Gerivia.Config.party
	local minDx = c and c.frontMinDx or 2
	local out = {}
	for i, sp in ipairs(room.spawns) do
		if sp.x >= room.entry.x + minDx then
			out[#out + 1] = i
		end
	end
	return #out > 0 and out or nil
end

local function entryCount(entry)
	local total = spawnTotal(entry)
	return math.min(entry.count or total, total)
end

local function spawnAt(entry, index)
	local h = entry.hunt
	local name = h.monsters[(index - 1) % #h.monsters + 1]
	local monster = Game.createMonster(name, spawnPos(entry, index), false, true)
	entry.monsters[index] = { id = monster and monster:getId() or 0, diedAt = monster and 0 or os.time() }
end

local function nowMs()
	return systemTime and systemTime() or os.time() * 1000
end

-- 14/12 (Thiago): na entrada os monstros nascem aos poucos. Antes nasciam todos juntos, alguns a
-- 2 quadrados da entrada, e a vida despencava nos primeiros segundos (morte do Carlos nos Mutantes
-- em 8 s; no teste local, 24 de 58 salas de sorcerer terminavam em fuga na entrada).
-- Ordem: os pontos mais longe da entrada primeiro; os colados nela por último.
local function queueEntrySpawns(entry)
	local order = {}
	for index = 1, entryCount(entry) do
		order[#order + 1] = index
	end
	local e = entry.room.entry
	local function dist(i)
		local p = spawnPos(entry, i)
		return math.max(math.abs(p.x - e.x), math.abs(p.y - e.y))
	end
	table.sort(order, function(a, b)
		local da, db = dist(a), dist(b)
		if da ~= db then return da > db end
		return a < b
	end)
	entry.queue, entry.queued = {}, {}
	local first = math.max(1, tonumber(cfg().entryFirst) or 2)
	for n, index in ipairs(order) do
		if n <= first then
			spawnAt(entry, index)
		else
			entry.queue[#entry.queue + 1] = index
			entry.queued[index] = true
		end
	end
	entry.nextQueued = nowMs() + (tonumber(cfg().entryEveryMs) or 3000)
end

-- Próximo da fila (no PH.check). true = ainda falta algum.
local function spawnQueued(entry)
	if not entry.queue or #entry.queue == 0 then
		return false
	end
	local now = nowMs()
	if now < (entry.nextQueued or 0) then
		return true
	end
	local index = table.remove(entry.queue, 1)
	entry.queued[index] = nil
	if index <= entryCount(entry) then
		spawnAt(entry, index)
	end
	entry.nextQueued = now + (tonumber(cfg().entryEveryMs) or 3000)
	return #entry.queue > 0
end
PH.spawnQueued = spawnQueued

local function clearMonsters(entry)
	for _, m in pairs(entry.monsters) do
		local creature = m.id ~= 0 and Creature(m.id)
		if creature then
			creature:remove()
		end
	end
	entry.monsters = {}
end

-- Hunt em party: com no máximo 8 na sala, o morto volta logo (party.respawnSeconds) para o
-- tanque não ficar sem monstro nem ter de ir buscar.
function PH.respawnSeconds(entry)
	-- 19/12 (Thiago: "sempre fica 1 ou 2 [monstros] porque mata rápido"): com mercenários a sala
	-- solo volta os monstros no tempo da party, como os monstros a mais (PH.groupCount)
	local party = (entry.party or (entry.groupSize or 1) > 1) and Gerivia.Config.party
	return party and party.respawnSeconds or cfg().respawnSeconds
end

-- Renascimento: criatura morta volta depois de respawnSeconds.
function PH.check(key, session)
	local entry = PH.rooms[key]
	if not entry or entry.session ~= session then
		return
	end
	local owner = Player(entry.playerId)
	if not owner or owner:getGuid() ~= entry.playerGuid then
		clearMonsters(entry)
		PH.rooms[key] = nil
		return
	end
	spawnQueued(entry)
	for index = 1, entryCount(entry) do
		local m = entry.monsters[index]
		local alive = m and m.id ~= 0 and Creature(m.id)
		if not alive and not (entry.queued and entry.queued[index]) then
			if not m or m.diedAt == 0 then
				entry.monsters[index] = { id = 0, diedAt = os.time() }
			elseif os.time() - m.diedAt >= PH.respawnSeconds(entry) then
				spawnAt(entry, index)
			end
		end
	end
	PH.sweepOrphans(entry)
	addEvent(PH.check, cfg().checkEveryMs, key, session)
end

-- 19/12 (Thiago, print da Prisão de Roshamuul com dezenas de monstros e os mercenários no red): a sala
-- é só do dono; monstro sem dono na área da sala que a sala não conhece (órfão) sai a cada
-- orphanSweepMs. Loga quantos saíram para achar a origem.
function PH.sweepOrphans(entry)
	local every = tonumber(cfg().orphanSweepMs) or 10000
	if every <= 0 or nowMs() < (entry.nextSweep or 0) then
		return 0
	end
	entry.nextSweep = nowMs() + every
	-- só a área da sala (private_hunt_rooms.lua: salas separadas por gap >= 8, nunca pega a do vizinho)
	local area = entry.room and entry.room.area
	if not (area and area.from and area.to) then
		return 0
	end
	local minX, maxX = math.min(area.from.x, area.to.x), math.max(area.from.x, area.to.x)
	local minY, maxY = math.min(area.from.y, area.to.y), math.max(area.from.y, area.to.y)
	local z = area.from.z
	local known = {}
	for _, m in pairs(entry.monsters) do
		if m.id ~= 0 then
			known[m.id] = true
		end
	end
	local cx, cy = math.floor((minX + maxX) / 2), math.floor((minY + maxY) / 2)
	local rx, ry = math.ceil((maxX - minX) / 2), math.ceil((maxY - minY) / 2)
	local removed = 0
	for _, c in ipairs(Game.getSpectators(Position(cx, cy, z), false, false, rx, rx, ry, ry)) do
		local cp = c:getPosition()
		if c:isMonster() and not c:getMaster() and not known[c:getId()]
			and cp.x >= minX and cp.x <= maxX and cp.y >= minY and cp.y <= maxY then
			c:remove()
			removed = removed + 1
		end
	end
	if removed > 0 then
		logger.info("[Gerivia] sala {}: {} monstro(s) órfão(s) removido(s) (sala com {})", entry.key or "?", removed, entryCount(entry))
	end
	return removed
end

-- Muda quantos monstros a sala mantém: sobe = nascem os que faltam; desce = somem os que passaram.
function PH.resize(entry, count)
	local old = entryCount(entry)
	entry.count = count
	for index = entry.count + 1, old do
		local m = entry.monsters[index]
		local creature = m and m.id ~= 0 and Creature(m.id)
		if creature then creature:remove() end
		entry.monsters[index] = nil
	end
	for index = old + 1, entryCount(entry) do
		if not (entry.queued and entry.queued[index]) then
			spawnAt(entry, index)
		end
	end
end

-- Monstros para o tamanho do grupo (jogadores + mercenários), como na hunt em party: base da
-- dificuldade x (1 + extraPerMember x (tamanho - 1)), até o limite da party e o total da sala.
function PH.groupCount(entry, base)
	local size = entry.groupSize or 1
	if size <= 1 then
		return base
	end
	local c = Gerivia.Config.party or {}
	local huntId = entry.hunt and entry.hunt.id
	if entry.party then
		base = partyCap(base, huntId) -- sala de party: o teto vale em qualquer dificuldade
	end
	local n = math.ceil(base * (1 + (c.extraPerMember or 0) * (size - 1)))
	-- o teto da party (o tanque segura até isso) nunca deixa a sala com menos que a base
	return math.min(spawnTotal(entry), math.max(base, partyCap(n, huntId)))
end

-- 18/12 (Thiago: "a hunt tem que valer a pena pela quantidade de monstros mortos"): com os
-- mercenários dividindo a XP como jogadores, a sala ganha os monstros de uma party do mesmo tamanho.
function PH.setGroupSize(entry, size)
	if not entry then
		return
	end
	entry.groupSize = size
	local base = Gerivia.privateHuntMonsterCount(entry.hunt, entry.difficulty, #entry.room.spawns)
	PH.resize(entry, PH.groupCount(entry, base))
end

-- Troca a dificuldade. Se o VIP já está na sala, ajusta os monstros na hora:
-- sobe = nascem os que faltam; desce = somem os que passaram do novo número.
function PH.setDifficulty(player, id, quiet)
	if not cfg().enabled or not player:isVip() then return false, "Dificuldade da hunt dedicada exige VIP ativo." end
	local d = Gerivia.privateHuntDifficulty(id)
	if not d then return false, "Dificuldade desconhecida." end
	kv(player):set("privateDifficulty", d.id)
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active[player:getId()]
	local entry = state and state.privateRoom and PH.rooms[state.privateRoom.key]
	if entry and entry.playerGuid == player:getGuid() then
		local count = Gerivia.privateHuntMonsterCount(entry.hunt, d.id, #entry.room.spawns)
		if entry.groupSize then
			count = PH.groupCount(entry, count) -- 18/12: party e mercenários mantêm os monstros a mais
		elseif entry.party then
			count = partyCap(count, entry.hunt and entry.hunt.id)
		end
		entry.difficulty = d.id
		PH.resize(entry, count)
	end
	local h = PH.chosen(player)
	local count = h and Gerivia.privateHuntMonsterCount(h, d.id, roomPoints(h.rooms[1]))
	local subscriber = Bot and Bot.Hud and Bot.Hud.sessions[player:getId()]
	if subscriber then subscriber.chosenLabel = nil end
	if Bot and Bot.forgetSettings then Bot.forgetSettings(player) end
	if Bot and Bot.onChange then Bot.onChange(player) end
	if not quiet then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Dificuldade " .. d.name .. (count and (": " .. count .. " monstros na sala.") or "."))
	end
	return true
end

-- Escolhe hunt e dificuldade juntas: grava a dificuldade ANTES de entrar na sala,
-- para a sala já nascer com a quantidade certa de monstros.
function PH.chooseWith(player, huntId, difficultyId)
	if huntId ~= "public" and difficultyId and difficultyId ~= "" then
		if not player:isVip() then return false, "Hunt dedicada exige VIP ativo." end
		local h = huntById(huntId)
		if not h or h.partyOnly or not Gerivia.privateHuntAvailable(h) then return false, "Hunt desconhecida." end
		if player:getLevel() < h.minLevel - PH.levelAllowance(player) then return false, "Voce precisa de nivel " .. h.minLevel .. " para esta hunt." end
		local ok, err = PH.setDifficulty(player, difficultyId, true)
		if not ok then return false, err end
	end
	return PH.choose(player, huntId)
end

-- 07/12: entrar na sala privada é um teleporte. Fora de zona protegida (templo, depot) o jogador
-- usaria o bot para fugir de PvP, de boss ou de uma cave. Só o revezamento (o servidor loga o
-- personagem) e a troca de uma sala para outra passam com `trusted`.
function PH.safeSpot(player)
	if player:isPzLocked() then return false end
	local tile = player:getTile()
	return tile ~= nil and tile:hasFlag(TILESTATE_PROTECTIONZONE)
end

-- 10/12: morreu (ou o bot fugiu) numa hunt privada = o bot não entra nela de novo por um tempo.
-- Antes ele religava na mesma sala e morria de novo em segundos.
-- 11/12: fuga (vida caiu rápido, sem morrer) bloqueia menos tempo e tem aviso próprio; baixar a
-- dificuldade libera a hunt na hora (é justamente o que o jogador deve fazer).
local function blockMinutes(kind)
	local stop = Gerivia.BotConfig and Gerivia.BotConfig.stop or {}
	if kind == "escape" then
		return tonumber(stop.privateEscapeBlockMinutes) or 5
	end
	return tonumber(stop.privateDeathBlockMinutes) or 30
end

local function multiplierOf(id)
	local d = id and Gerivia.privateHuntDifficulty(id)
	return d and d.multiplier or nil
end

-- kind: "death" (padrão) ou "escape".
function PH.noteDanger(player, huntId, kind)
	if player and huntId then
		kind = kind == "escape" and "escape" or "death"
		local d = PH.difficulty(player)
		kv(player):set("dangerHunt", string.format("%s:%d:%s:%s", huntId, os.time(), kind, d and d.id or ""))
	end
end

-- Segundos que faltam para o bot poder voltar a essa hunt (0 = pode) e o motivo ("death"/"escape").
function PH.blockedSeconds(player, huntId)
	local v = kv(player):get("dangerHunt")
	if type(v) ~= "string" then
		return 0
	end
	local id, at, kind, diff = v:match("^(.-):(%d+):?(%a*):?([%a_]*)$")
	if not id or id ~= huntId then
		return 0
	end
	kind = kind == "escape" and "escape" or "death"
	-- Escolheu uma dificuldade menor do que a da saída: pode tentar de novo.
	local before, now = multiplierOf(diff), PH.difficulty(player)
	if before and now and now.multiplier < before then
		return 0, kind
	end
	return math.max(0, tonumber(at) + blockMinutes(kind) * 60 - os.time()), kind
end

function PH.blockedMessage(h, blocked, kind)
	local mins = math.ceil(blocked / 60)
	if kind == "escape" then
		return string.format("A vida caiu rápido em %s e o bot saiu de lá. Ele volta em %d min, ou agora se você baixar a dificuldade.", h.name, mins)
	end
	return string.format("Seu personagem morreu há pouco em %s. O bot só volta para lá em %d min, ou agora se você baixar a dificuldade.", h.name, mins)
end

-- party = true só pela hunt em party (party_hunt.lua): as hunts partyOnly exigem isso.
function PH.enter(player, huntId, trusted, party)
	if not cfg().enabled or not player:isVip() then return nil, "Hunt dedicada exige VIP ativo." end
	if not trusted and not PH.safeSpot(player) then
		return nil, "Vá ao templo ou ao depot (zona protegida) para entrar na hunt privada."
	end
	local h = huntId and huntById(huntId) or PH.chosen(player)
	if not h then
		return nil, "Nenhum respawn privado escolhido."
	end
	if h.partyOnly and not party then
		return nil, "Essa hunt é só para party: o líder chama pelo menu do bot."
	end
	if not Gerivia.privateHuntAvailable(h) then
		return nil, h.name .. " só abre na época dela."
	end
	if player:getLevel() < h.minLevel - PH.levelAllowance(player) then
		return nil, "Você precisa de nível " .. h.minLevel .. " para " .. h.name .. "."
	end
	local blocked, kind = PH.blockedSeconds(player, h.id)
	if blocked > 0 then
		return nil, PH.blockedMessage(h, blocked, kind), "blocked"
	end
	if player:isPzLocked() then
		return nil, "Saia de combate antes de ir para o respawn privado."
	end
	local hasFree = false
	for i = 1, #h.rooms do if not PH.rooms[roomKey(h.id, i)] then hasFree = true; break end end
	local allocator = Gerivia.PrivateHuntRooms
	if not hasFree and allocator and allocator.isDynamic(h) then
		if not allocator.allocate(h) then return nil, "Nao foi possivel preparar sua sala individual. Tente novamente." end
	end
	for i, room in ipairs(h.rooms) do
		local key = roomKey(h.id, i)
		if not PH.rooms[key] then
			PH.sessionCounter = (PH.sessionCounter or 0) + 1
			local d = PH.difficulty(player)
			local entry = { playerId = player:getId(), playerGuid = player:getGuid(), hunt = h, room = room, monsters = {}, session = PH.sessionCounter, key = key,
				count = Gerivia.privateHuntMonsterCount(h, d.id, #room.spawns), difficulty = d.id }
			if party then
				entry.count = partyCap(entry.count, entry.hunt and entry.hunt.id)
				entry.spawnMap = PH.frontSpawns(room)
			end
			PH.rooms[key] = entry
			if not player:teleportTo(room.entry) then
				PH.rooms[key] = nil
				return nil, "Nao foi possivel entrar na sala. Sua hunt anterior foi mantida."
			end
			queueEntrySpawns(entry)
			room.entry:sendMagicEffect(CONST_ME_TELEPORT)
			addEvent(PH.check, cfg().checkEveryMs, key, entry.session)
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Você entrou no seu respawn privado: %s. Dificuldade %s: %d monstros.", h.name, d.name, entryCount(entry)))
			return { key = key, route = room.route, name = h.name, huntId = h.id, enteredAt = os.time() }
		end
	end
	return nil, "Todas as salas de " .. h.name .. " estão ocupadas."
end

function PH.leave(player, roomRef, teleport)
	local entry = roomRef and PH.rooms[roomRef.key]
	if not entry then
		return
	end
	clearMonsters(entry)
	PH.rooms[roomRef.key] = nil
	if teleport and player then
		local town = player:getTown()
		if town then
			player:teleportTo(town:getTemplePosition())
			town:getTemplePosition():sendMagicEffect(CONST_ME_TELEPORT)
		end
	end
end

-- Quem logar dentro de uma sala (ex.: servidor caiu) volta para o templo.
local login = CreatureEvent("GeriviaPrivateHuntLogin")

function login.onLogin(player)
	local pos = player:getPosition()
	if Gerivia.PrivateHuntRooms and Gerivia.PrivateHuntRooms.ownsPosition(pos) then
		local town = player:getTown()
		if town then player:teleportTo(town:getTemplePosition()) end
		return true
	end
	for _, h in ipairs(cfg().hunts) do
		for _, room in ipairs(h.rooms) do
			if room.area and pos.z == room.area.from.z and pos.x >= room.area.from.x and pos.x <= room.area.to.x and pos.y >= room.area.from.y and pos.y <= room.area.to.y then
				local town = player:getTown()
				if town then
					player:teleportTo(town:getTemplePosition())
				end
				return true
			end
		end
	end
	return true
end

login:register()
