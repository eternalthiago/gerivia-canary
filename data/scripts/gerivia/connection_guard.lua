-- Gerivia: conexão segura. Celular em segundo plano (ou internet oscilando) deixa o cliente sem
-- responder ao ping; o personagem continua no mundo, com o bot caçando ou o modo defesa curando
-- e revidando, até o cliente voltar ou acabar o prazo. Regras: lib/gerivia_connection_rules.lua.
-- Precisa do C++ (Player:setConnectionHold / Player:getConnectionState); sem ele, não faz nada.

Gerivia = Gerivia or {}
Gerivia.ConnectionGuard = Gerivia.ConnectionGuard or { players = {} }
-- janela só de leitura (lib/gerivia_text.lua manda em Latin-1 para o cliente não abrir "Editar texto")
local function showReadOnlyText(p, text)
	if Gerivia.Text and Gerivia.Text.show then
		return Gerivia.Text.show(p, 2160, text)
	end
	return p:showTextDialog(2160, text)
end
local Guard = Gerivia.ConnectionGuard
local R = Gerivia.ConnectionRules

local function cfg()
	return Gerivia.BotConfig and Gerivia.BotConfig.connection or {}
end

local function inFight(player)
	if player:getTile() and player:getTile():hasFlag(TILESTATE_PROTECTIONZONE) then
		return false
	end
	return player:getCondition(CONDITION_INFIGHT, CONDITIONID_DEFAULT) ~= nil
end

local function welcomeBack(player, g)
	local lostFor = os.time() - g.lostAt
	if lostFor < 3 then
		return
	end
	local what
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active and Bot.active[player:getId()]
	local kills = math.max(0, (g.killsEnd or (state and state.kills) or 0) - (g.kills0 or 0))
	local xp = math.max(0, player:getExperience() - (g.xp0 or player:getExperience()))
	local loot = math.max(0, (g.lootEnd or (state and state.lootValue) or 0) - (g.loot0 or 0))
	if g.defended then
		what = "O modo defesa curou e revidou por você enquanto isso."
	elseif g.bot then
		what = g.botStopped and "O bot caçou até o limite sem conexão e parou." or "O bot continuou caçando."
	else
		what = "Seu personagem ficou esperando no mesmo lugar."
	end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Conexão] Sua conexão caiu por %s. %s", R.duration(lostFor), what))
	logger.info("[Gerivia] conexão voltou: {} após {} s (bot: {}, mortes: {}, xp: {}, fase: {}, modo: {}, pausado: {})", player:getName(), lostFor, tostring(g.bot), kills, xp, tostring(state and state.phase), tostring(state and state.mode), tostring(state and state.paused))
	if (g.bot or g.defended) and lostFor >= 60 then
		local lines = {
			"Resumo enquanto você esteve fora",
			"",
			"Tempo fora: " .. R.duration(lostFor),
			"Criaturas mortas" .. (g.bot and " pelo bot" or "") .. ": " .. kills,
			"Experiência: +" .. xp,
		}
		if loot > 0 then
			lines[#lines + 1] = "Loot: " .. loot .. " gp"
		end
		lines[#lines + 1] = ""
		lines[#lines + 1] = what
		local text = table.concat(lines, "\n")
		if Gerivia.Summary then
			Gerivia.Summary.show(player, {
				kind = g.bot and "bot" or "away",
				title = "Resumo enquanto você esteve fora",
				seconds = lostFor,
				minutes = math.floor(lostFor / 60),
				xp = xp,
				creatures = kills,
				gold = loot > 0 and loot or nil,
				xpHour = math.floor(xp * 3600 / lostFor),
				reason = what,
			}, text)
		else
			local pid = player:getId()
			addEvent(function()
				local p = Player(pid)
				if p then
					showReadOnlyText(p, text)
				end
			end, 1500)
		end
	end
end

-- Área do idle igual à hunt que o jogador escolheu para o bot (mesmo id ou mesmo nome), se o
-- nível permitir. 10/12: a Eternal Lyst caçava no Ninho dos Dragões e o idle automático a levou
-- para warlocks, que ela nunca escolheu.
function Guard.chosenIdleArea(player)
	local PH = Gerivia.PrivateHunt
	local h = PH and PH.chosen and PH.chosen(player)
	if not h then
		return nil
	end
	local area = Gerivia.getIdleArea and Gerivia.getIdleArea(h.id)
	if not area then
		for _, a in ipairs(Gerivia.IdleAreas or {}) do
			if a.name == h.name then
				area = a
				break
			end
		end
	end
	local minLevel = math.max(Gerivia.Config.idle.minLevel or 1, area and area.minLevel or 1)
	if area and player:getLevel() >= minLevel then
		return area
	end
	return nil
end

-- Hunt idle automática: a hunt escolhida para o bot; sem ela, a área que mais rende XP entre as
-- que o personagem aguenta de verdade (nível e equipamento, IdleCalc.comfortable); sem nenhuma
-- assim, a de menor nível recomendado. Horas: o que a stamina e o ouro permitem.
-- Devolve true, ou false e o motivo.
function Guard.autoIdle(player)
	local I, IC = Gerivia.Idle, Gerivia.IdleCalc
	if not (I and I.start and IC and Gerivia.IdleAreas) then
		return false, "hunt idle indisponível"
	end
	local c = Gerivia.Config.idle
	local snap = I.snapshot(player)
	local rate = I.xpRate(player)
	local best, bestXp, easiest = nil, -1, nil
	for _, area in ipairs(Gerivia.IdleAreas) do
		if player:getLevel() >= math.max(c.minLevel, area.minLevel) then
			if IC.comfortable(snap, area, Gerivia.Config) then
				local e = IC.estimate(area, snap, 1, Gerivia.Config, rate)
				if e.xp > bestXp then
					best, bestXp = area, e.xp
				end
			end
			if not easiest or area.recLevel < easiest.recLevel then
				easiest = area
			end
		end
	end
	best = Guard.chosenIdleArea(player) or best or easiest
	if not best then
		return false, "nível baixo para a hunt idle (mínimo " .. c.minLevel .. ")"
	end
	local maxHours = player:isVip() and c.vipMaxSessionHours or c.maxSessionHours
	local money = player:getMoney() + player:getBankBalance()
	local hours = math.min(maxHours, math.floor(player:getStamina() / 60))
	if (best.suppliesPerHour or 0) > 0 then
		hours = math.min(hours, math.floor(money / best.suppliesPerHour))
	end
	if player:getStamina() < 60 then
		return false, "sem stamina para a hunt idle"
	end
	if hours < 1 then
		return false, "sem ouro para os supplies da hunt idle"
	end
	if Gerivia.Bot and Gerivia.Bot.active[player:getId()] then
		Gerivia.Bot.stop(player, "hunt idle")
	end
	return I.start(player, best.id, hours, nil, { auto = true })
end

local function failKv(player)
	return player:kv():scoped("gerivia-conexao")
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
		idleFailed = g and g.idleFailed,
		hadBot = g and g.bot,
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
			g = { lostAt = d.lostAt, bot = state ~= nil and not state.defense, kills0 = state and state.kills or 0, loot0 = state and state.lootValue or 0, xp0 = player:getExperience() }
			Guard.players[pid] = g
			logger.info("[Gerivia] conexão caída: {} (bot: {}, combate: {})", player:getName(), tostring(g.bot), tostring(inFight(player)))
		end
		g.calmSince = d.calmSince
		if d.stopBot and Bot then
			g.botStopped = true
			g.killsEnd = state and state.kills
			g.lootEnd = state and state.lootValue
			Bot.stop(player, "sem conexão há " .. R.duration(os.time() - g.lostAt))
		end
		if d.startDefense and Bot then
			local ok = Bot.start(player, { defense = true })
			if ok then
				g.defended = true
				logger.info("[Gerivia] modo defesa ligado: {}", player:getName())
			end
		elseif d.stopDefense and Bot then
			Bot.stop(player, d.giveUp and ("sem conexão há " .. R.duration(os.time() - g.lostAt)) or "fora de combate")
		end
		if d.goIdle and not g.idleStarted then
			local ok, why = Guard.autoIdle(player)
			if ok then
				g.idleStarted = true
				logger.info("[Gerivia] conexão caída: {} foi para a hunt idle", player:getName())
				return -- o idle_hunt tira o personagem do jogo em 1,5 s
			end
			if R.idleRetryLater(why) then
				-- só a luta impediu: segue segurado (o modo defesa cura e revida) e tenta de novo
				-- quando acalmar. Antes desistia aqui e o Canary tirava o personagem no meio da hunt.
				if not g.idleRetryLogged then
					g.idleRetryLogged = true
					logger.info("[Gerivia] conexão caída: {} vai para a hunt idle quando a luta acabar", player:getName())
				end
				d.keep = true
			else
				g.idleFailed = tostring(why or "?")
				logger.info("[Gerivia] conexão caída: {} não pôde ir para a hunt idle ({})", player:getName(), g.idleFailed)
				pcall(function() failKv(player):set("idleFalhou", g.idleFailed) end)
				d.keep = (Bot and Bot.active[pid]) and true or (os.time() - g.lostAt < (c.graceSeconds or 300))
			end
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

	-- a hunt idle automática não pôde começar: conta o motivo na volta
	local login = CreatureEvent("GeriviaConnectionGuardLogin")
	function login.onLogin(player)
		local ok, why = pcall(function() return failKv(player):get("idleFalhou") end)
		if ok and why and why ~= "" then
			pcall(function() failKv(player):set("idleFalhou", "") end)
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Conexão] O celular saiu do jogo e o personagem não pôde ir para a hunt idle: " .. tostring(why) .. ". Ele saiu do jogo quando ficou seguro.")
		end
		return true
	end
	login:register()
end
