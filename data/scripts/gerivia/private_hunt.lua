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

local function roomKey(huntId, index)
	return huntId .. "#" .. index
end

function PH.chosen(player)
	local id = kv(player):get("privateHunt")
	return id and id ~= "" and huntById(id) or nil
end

function PH.chosenName(player)
	local h = PH.chosen(player)
	return h and h.name or nil
end

function PH.choose(player, huntId)
	if not cfg().enabled or not player:isVip() then return false, "Hunt dedicada exige VIP ativo." end
	local public = huntId == "public"
	local h = not public and huntById(huntId) or nil
	if not public and not h then return false, "Hunt desconhecida." end
	if h and player:getLevel() < h.minLevel then
		return false, "Voce precisa de nivel " .. h.minLevel .. " para esta hunt."
	end
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active[player:getId()]
	if state and state.guid ~= player:getGuid() then return false, "Sessao de bot invalida." end
	if state and state.privateRoom and state.privateRoom.huntId == huntId then return true end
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
			room, err = PH.enter(player, huntId)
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
	end
	kv(player):set("privateHunt", h and h.id or "")
	if Bot and Bot.forgetSettings then Bot.forgetSettings(player) end
	local subscriber = Bot and Bot.Hud and Bot.Hud.sessions[player:getId()]
	if subscriber then subscriber.chosenName = h and h.name or "" end
	if state and Bot.dbUpdate then Bot.dbUpdate(player, state) end
	if Bot and Bot.onChange then Bot.onChange(player) end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] " .. (state and "Hunt alterada: " or "Hunt escolhida: ") .. (h and h.name or "mapa aberto") .. (state and "." or ". Ligue o bot para iniciar."))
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
			out[#out + 1] = { id = h.id, name = h.name, minLevel = h.minLevel, free = free, total = #h.rooms, dynamic = Gerivia.PrivateHuntRooms and Gerivia.PrivateHuntRooms.isDynamic(h) or false }
		end
	end
	return out
end

local function spawnAt(entry, index)
	local h = entry.hunt
	local name = h.monsters[(index - 1) % #h.monsters + 1]
	local monster = Game.createMonster(name, entry.room.spawns[index], false, true)
	entry.monsters[index] = { id = monster and monster:getId() or 0, diedAt = monster and 0 or os.time() }
end

local function clearMonsters(entry)
	for _, m in pairs(entry.monsters) do
		local creature = m.id ~= 0 and Creature(m.id)
		if creature then
			creature:remove()
		end
	end
	entry.monsters = {}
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
	for index in ipairs(entry.room.spawns) do
		local m = entry.monsters[index]
		local alive = m and m.id ~= 0 and Creature(m.id)
		if not alive then
			if not m or m.diedAt == 0 then
				entry.monsters[index] = { id = 0, diedAt = os.time() }
			elseif os.time() - m.diedAt >= cfg().respawnSeconds then
				spawnAt(entry, index)
			end
		end
	end
	addEvent(PH.check, cfg().checkEveryMs, key, session)
end

function PH.enter(player, huntId)
	if not cfg().enabled or not player:isVip() then return nil, "Hunt dedicada exige VIP ativo." end
	local h = huntId and huntById(huntId) or PH.chosen(player)
	if not h then
		return nil, "Nenhum respawn privado escolhido."
	end
	if player:getLevel() < h.minLevel then
		return nil, "Você precisa de nível " .. h.minLevel .. " para " .. h.name .. "."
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
			local entry = { playerId = player:getId(), playerGuid = player:getGuid(), hunt = h, room = room, monsters = {}, session = PH.sessionCounter, key = key }
			PH.rooms[key] = entry
			if not player:teleportTo(room.entry) then
				PH.rooms[key] = nil
				return nil, "Nao foi possivel entrar na sala. Sua hunt anterior foi mantida."
			end
			for index in ipairs(room.spawns) do
				spawnAt(entry, index)
			end
			room.entry:sendMagicEffect(CONST_ME_TELEPORT)
			addEvent(PH.check, cfg().checkEveryMs, key, entry.session)
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Você entrou no seu respawn privado: " .. h.name .. ".")
			return { key = key, route = room.route, name = h.name, huntId = h.id }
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
