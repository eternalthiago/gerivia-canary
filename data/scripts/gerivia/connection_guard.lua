-- Gerivia: conexão segura. Celular em segundo plano (ou internet oscilando) deixa o cliente sem
-- responder ao ping; o personagem continua no mundo, com o bot caçando ou o modo defesa curando
-- e revidando, até o cliente voltar ou acabar o prazo. Regras: lib/gerivia_connection_rules.lua.
-- Precisa do C++ (Player:setConnectionHold / Player:getConnectionState); sem ele, não faz nada.

Gerivia = Gerivia or {}
Gerivia.ConnectionGuard = Gerivia.ConnectionGuard or { players = {} }
local Guard = Gerivia.ConnectionGuard
local R = Gerivia.ConnectionRules

local function cfg()
	return Gerivia.BotConfig and Gerivia.BotConfig.connection or {}
end

local function inFight(player)
	if player:getTile() and player:getTile():hasFlag(TILESTATE_PROTECTIONZONE) then
		return false
	end
	return player:getCondition(CONDITION_INFIGHT) ~= nil
end

local function welcomeBack(player, g)
	local lostFor = os.time() - g.lostAt
	if lostFor < 3 then
		return
	end
	local what
	if g.defended then
		what = "O modo defesa curou e revidou por você enquanto isso."
	elseif g.bot then
		what = g.botStopped and "O bot caçou até o limite sem conexão e parou." or "O bot continuou caçando."
	else
		what = "Seu personagem ficou esperando no mesmo lugar."
	end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Conexão] Sua conexão caiu por %s. %s", R.duration(lostFor), what))
end

function Guard.check(player)
	local c = cfg()
	local pid = player:getId()
	if player.isRotationCharacter and player:isRotationCharacter() then
		Guard.players[pid] = nil
		return -- o revezamento já fica no mundo sem cliente (C++)
	end
	local lostMs, hasClient, held = player:getConnectionState()
	if lostMs == nil then
		return
	end
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active[pid]
	local g = Guard.players[pid]
	local d = R.decide(c, {
		lostMs = lostMs,
		hasClient = hasClient,
		inFight = inFight(player),
		botActive = state ~= nil,
		defenseActive = state and state.defense or false,
		lostAt = g and g.lostAt,
		calmSince = g and g.calmSince,
	}, os.time())

	if not d.lost then
		if d.stopDefense and Bot then
			Bot.stop(player, "a conexão voltou")
		end
		if g then
			welcomeBack(player, g)
			Guard.players[pid] = nil
		end
	else
		if not g then
			g = { lostAt = d.lostAt, bot = state ~= nil and not state.defense }
			Guard.players[pid] = g
			logger.info("[Gerivia] conexão caída: {} (bot: {}, combate: {})", player:getName(), tostring(g.bot), tostring(inFight(player)))
		end
		g.calmSince = d.calmSince
		if d.stopBot and Bot then
			g.botStopped = true
			Bot.stop(player, "sem conexão há " .. R.duration(os.time() - g.lostAt))
		end
		if d.startDefense and Bot then
			local ok = Bot.start(player, { defense = true })
			if ok then
				g.defended = true
				logger.info("[Gerivia] modo defesa ligado: {}", player:getName())
			end
		elseif d.stopDefense and Bot then
			Bot.stop(player, "fora de combate")
		end
	end
	if d.keep ~= held then
		player:setConnectionHold(d.keep)
		if not d.keep then
			logger.info("[Gerivia] conexão caída há {}: {} sai do jogo quando puder", R.duration(os.time() - (g and g.lostAt or os.time())), player:getName())
		end
	end
end

if GlobalEvent and Player and Player.setConnectionHold then
	local tick = GlobalEvent("GeriviaConnectionGuard")
	function tick.onThink(interval)
		if not cfg().enabled then
			return true
		end
		for _, player in ipairs(Game.getPlayers()) do
			local ok, err = pcall(Guard.check, player)
			if not ok then
				logger.error("[Gerivia] conexão segura: {}", tostring(err))
			end
		end
		return true
	end
	tick:interval(cfg().checkEveryMs or 1000)
	tick:register()

	local logout = CreatureEvent("GeriviaConnectionGuardLogout")
	function logout.onLogout(player)
		Guard.players[player:getId()] = nil
		return true
	end
	logout:register()
end
