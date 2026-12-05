-- Official bot HUD. Client requests carry only whitelisted intent; all game
-- state, inventory, VIP checks and route positions are resolved on the server.
Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot
Bot.Hud = Bot.Hud or { sessions = {}, generation = 0 }
local Hud = Bot.Hud
Hud.opcode = 79
local moduleKeys = { walkEnabled = true, attackEnabled = true, healEnabled = true, manaEnabled = true, eatEnabled = true }

function Hud.close(id)
	Hud.sessions[id] = nil
end

local function positionText(p)
	return string.format("%d,%d,%d", p.x, p.y, p.z)
end

local function saveRecording(player, entry)
	local recording = entry.recording
	if not recording then return end
	if #recording.points > 0 then
		local last = positionText(player:getPosition())
		if #recording.points < Gerivia.BotConfig.maxWaypoints and recording.points[#recording.points] ~= last and player:getPosition().z == recording.floor then
			recording.points[#recording.points + 1] = last
		end
		Bot.set(player, "route", table.concat(recording.points, ";"))
	end
	entry.recording = nil
end

local function recordPosition(player, entry)
	local r = entry.recording
	if not r then return end
	local pos = player:getPosition()
	if pos.z ~= r.floor then
		entry.message = "Gravacao encerrada: rotas devem permanecer no mesmo andar."
		-- Do not add the new-floor position to the saved route.
		saveRecording(player, entry)
		return
	end
	local dx, dy = pos.x - r.last.x, pos.y - r.last.y
	if math.max(math.abs(dx), math.abs(dy)) >= 3 then
		if #r.points >= Gerivia.BotConfig.maxWaypoints then
			entry.message = "Limite de pontos atingido. Rota salva."
			saveRecording(player, entry)
			return
		end
		r.points[#r.points + 1] = positionText(pos)
		r.last = { x = pos.x, y = pos.y }
	end
	if os.time() - r.started >= 600 then
		entry.message = "Gravacao encerrada apos 10 minutos. Rota salva."
		saveRecording(player, entry)
	end
end

function Hud.snapshot(player, entry)
	local state, s = Bot.active[player:getId()], Bot.getSettings(player)
	local now = os.time()
	if entry.chosenName == nil then
		entry.chosenName = Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosenName(player) or ""
	end
	if entry.chosenLabel == nil then
		-- nome da hunt + dificuldade, ex.: "Caverna dos Rotworms (Média, 12 monstros)"
		entry.chosenLabel = Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosenLabel and Gerivia.PrivateHunt.chosenLabel(player) or entry.chosenName
		entry.difficulty = Gerivia.PrivateHunt and Gerivia.PrivateHunt.difficulty and Gerivia.PrivateHunt.difficulty(player).id or ""
	end
	if not entry.budgetAt or now - entry.budgetAt >= 60 then
		entry.budgetAt = now
		entry.budget = math.max(0, math.floor(Bot.minutesLeftToday(player) * 60))
		if state then entry.budget = math.max(0, entry.budget - (now - state.lastUsage)) end
	end
	local route = state and state.privateRoom and state.privateRoom.route or Bot.parseRoute(s.route)
	local target = state and player:getTarget()
	return {
		version = 1,
		unlimited = Bot.isUnlimited(),
		enabled = Gerivia.BotConfig.enabled,
		active = state ~= nil,
		dedicated = state and state.privateRoom ~= nil or false,
		paused = state and state.paused == true or false,
		phase = state and state.phase or "off",
		vip = player:isVip(),
		level = player:getLevel(),
		remaining = math.max(0, entry.budget - (state and now - entry.budgetAt or 0)),
		modules = { walkEnabled = s.walkEnabled ~= 0, attackEnabled = s.attackEnabled ~= 0, healEnabled = s.healEnabled ~= 0, manaEnabled = s.manaEnabled ~= 0, eatEnabled = s.eatEnabled ~= 0 },
		heal = s.healPotion ~= "" and (s.healPotion .. " / " .. s.healAt .. "%") or (s.healSpell ~= "" and (s.healSpell .. " / " .. s.healSpellAt .. "%") or "Configure a cura"),
		mana = s.manaPotion ~= "" and (s.manaPotion .. " / " .. s.manaAt .. "%") or "Configure a mana",
		routeCount = #route,
		waypoint = state and state.waypoint or 0,
		privateHunt = entry.chosenLabel ~= "" and entry.chosenLabel or (state and state.privateRoom and state.privateRoom.name) or "",
		difficulty = entry.difficulty or "",
		target = target and target:isMonster() and target:getHealth() > 0 and target:getName() or "",
		kills = state and state.kills or 0,
		xp = state and math.max(0, player:getExperience() - state.startXp) or 0,
		recording = entry.recording ~= nil,
		recorded = entry.recording and #entry.recording.points or 0,
		message = entry.message or "",
	}
end

function Hud.send(player, entry)
	if not player.sendExtendedOpcode then return end
	local snapshot = Hud.snapshot(player, entry)
	if entry.huntsOpen and Gerivia.PrivateHunt then
		snapshot.hunts = {}
		local selected = Gerivia.PrivateHunt.chosen(player)
		for _, h in ipairs(Gerivia.privateHuntsForMenu()) do
			local free = 0
			for i = 1, #h.rooms do
				if not Gerivia.PrivateHunt.rooms[h.id .. "#" .. i] then free = free + 1 end
			end
			-- A quantidade de monstros por dificuldade vem na frente do texto, que o HUD já mostra.
			local countsText = Gerivia.PrivateHunt.countsText and Gerivia.PrivateHunt.countsText(h)
			snapshot.hunts[#snapshot.hunts + 1] = { id = h.id, name = h.name, minLevel = h.minLevel,
				monsters = (countsText and ("Monstros: " .. countsText .. " | ") or "") .. table.concat(h.monsters, ", "),
				counts = Gerivia.PrivateHunt.counts and Gerivia.PrivateHunt.counts(h) or nil, free = free, total = #h.rooms, dynamic = Gerivia.PrivateHuntRooms and Gerivia.PrivateHuntRooms.isDynamic(h) or false, selected = selected and selected.id == h.id or false }
		end
	end
	player:sendExtendedOpcode(Hud.opcode, Gerivia.toJson(snapshot))
end

function Hud.tick(id, guid, generation)
	local entry = Hud.sessions[id]
	if not entry or entry.generation ~= generation or entry.guid ~= guid then return end
	local player = Player(id)
	if not player or player:getGuid() ~= guid then Hud.close(id); return end
	recordPosition(player, entry)
	Hud.send(player, entry)
	addEvent(Hud.tick, 1000, id, guid, generation)
end

function Hud.request(player, buffer)
	if type(buffer) ~= "string" or #buffer > 128 then return false end
	local action, rest = buffer:match("^v1|([a-z]+)|?(.*)$")
	if not action then return false end
	local id, guid = player:getId(), player:getGuid()
	local entry = Hud.sessions[id]
	if not entry or entry.guid ~= guid then
		if action ~= "status" then return false end
		Hud.generation = Hud.generation + 1
		entry = { guid = guid, generation = Hud.generation }
		Hud.sessions[id] = entry
		addEvent(Hud.tick, 1000, id, guid, entry.generation)
	end
	local now = systemTime()
	if entry.lastRequest and now - entry.lastRequest < 150 then return false end
	entry.lastRequest, entry.message = now, nil
	if action ~= "status" and action ~= "stop" and not Gerivia.BotConfig.enabled then return false end
	if action == "status" then
		-- Subscribe only: never start automation on opening the HUD.
	elseif action == "start" and rest == "" then
		if entry.recording then entry.message = "Pare e salve a gravacao primeiro."
		elseif Bot.active[id] then -- idempotent start
		else
			local ok, err = Bot.start(player, { strictPrivate = true })
			if not ok then entry.message = err end
		end
		entry.budgetAt = nil
	elseif action == "stop" and rest == "" then
		Bot.stop(player, "desligado pelo jogador")
		entry.budgetAt = nil
	elseif action == "pause" and (rest == "1" or rest == "0") then
		Bot.pause(player, rest == "1")
	elseif action == "support" and rest == "" then
		Bot.support(player)
	elseif action == "module" then
		local key, value = rest:match("^([%a]+)|([01])$")
		if not moduleKeys[key] then return false end
		Bot.set(player, key, tonumber(value))
		if key == "walkEnabled" and value == "0" then Bot.stopWalking(player) end
		if key == "attackEnabled" and value == "0" then player:setTarget(nil); player:setFollowCreature(nil) end
	elseif action == "record" and rest == "start" then
		if Bot.active[id] and Bot.active[id].privateRoom then
			entry.message = "A hunt dedicada ja possui um circuito pronto."
		elseif not entry.recording then
			Bot.pause(player, true)
			local pos = player:getPosition()
			entry.recording = { floor = pos.z, last = { x = pos.x, y = pos.y }, points = { positionText(pos) }, started = os.time() }
		end
	elseif action == "record" and rest == "stop" then
		saveRecording(player, entry)
		entry.message = "Rota salva. Ligue ou retome a hunt."
	elseif action == "clear" and rest == "" then
		if Bot.active[id] or entry.recording then entry.message = "Desligue o bot e pare a gravacao antes de limpar."
		else Bot.set(player, "route", "") end
	elseif action == "hunts" and (rest == "1" or rest == "0") then
		entry.huntsOpen = rest == "1"
	elseif action == "hunt" and Gerivia.PrivateHunt then
		local hunt, diff = rest:match("^([%w_]+)|(%a+)$")
		if rest ~= "public" and not hunt and player:isVip() and Gerivia.Menu and Gerivia.Menu.botDifficulty then
			-- Antes de entrar: janela de dificuldade (baixa, média, alta) com os monstros de cada uma.
			Gerivia.Menu.botDifficulty(player, function() end, rest)
			entry.message = "Escolha a dificuldade para entrar na hunt."
		else
			local ok, err
			if hunt then ok, err = Gerivia.PrivateHunt.chooseWith(player, hunt, diff)
			else ok, err = Gerivia.PrivateHunt.choose(player, rest) end
			if not ok then entry.message = err or "Nao foi possivel trocar de hunt."
			else entry.message = Bot.active[id] and "Hunt alterada. O bot continua ligado." or "Hunt escolhida." end
		end
	elseif action == "difficulty" and Gerivia.PrivateHunt and Gerivia.PrivateHunt.setDifficulty then
		local ok, err = Gerivia.PrivateHunt.setDifficulty(player, rest)
		entry.message = ok and "Dificuldade alterada." or (err or "Nao foi possivel trocar a dificuldade.")
	elseif action == "config" and Gerivia.Menu then
		local menus = { general = Gerivia.Menu.bot, heal = function(p) Gerivia.Menu.botPotion(p, false) end, mana = function(p) Gerivia.Menu.botPotion(p, true) end, attack = Gerivia.Menu.botAttackSpells, targets = Gerivia.Menu.botTargets }
		if not menus[rest] then return false end
		menus[rest](player)
	else return false end
	Hud.send(player, entry)
	return true
end

local opcode = CreatureEvent("GeriviaBotHudLateral")
function opcode.onExtendedOpcode(player, code, buffer)
	if code == Hud.opcode then Hud.request(player, buffer) end
end
opcode:register()
