-- Gerivia: gravação espalhada dos jogadores.
--
-- Antes, o save_interval.lua chamava saveServer() de hora em hora: o Canary gravava TODOS os
-- jogadores de uma vez na thread do jogo (o Canary tem uma conexão só com o banco), e o jogo
-- parava 1,4 s com 100 jogadores e 10,4 s com 500 (teste de carga D, 28/11/2026).
--
-- Agora, a cada `tickMs`, grava só os poucos jogadores que estão há mais tempo sem gravar,
-- de forma que todo jogador online é gravado pelo menos uma vez a cada `cycleMinutes`.
-- Cada parada fica do tamanho de 1 a 4 jogadores (~20 ms cada), que ninguém sente.
-- Guildas, casas e KV continuam juntas, a cada `worldEveryMinutes`, por saveServerWorld()
-- (C++, sem os jogadores). Logout, morte e a parada diária das 06:00 gravam como antes.
--
-- Desligar: enabled = false (volta o save_interval.lua original).

Gerivia = Gerivia or {}
Gerivia.RollingSave = Gerivia.RollingSave or { last = {}, worldAt = 0 }
local R = Gerivia.RollingSave

local function envNumber(name)
	local v = tonumber(os.getenv(name) or "")
	if v and v > 0 then
		return v
	end
	return nil
end

R.Config = {
	enabled = true,
	tickMs = 2000, -- de quanto em quanto tempo grava a próxima leva
	cycleMinutes = envNumber("GERIVIA_ROLLING_SAVE_MINUTES") or 30, -- todo jogador é gravado ao menos 1x neste tempo
	maxPerTick = 4, -- teto de jogadores por leva (limita a parada no pior caso)
	minAgeSeconds = 60, -- não grava de novo quem foi gravado há menos que isso
	worldEveryMinutes = envNumber("GERIVIA_WORLD_SAVE_MINUTES") or 60, -- guildas, casas e KV
	slowTickMs = 250, -- leva mais lenta que isso vai para o log
}

-- saveServerWorld só existe no Canary do Gerivia com a gravação espalhada (C++).
function R.available()
	return R.Config.enabled and type(saveServerWorld) == "function"
end

-- Quantos jogadores gravar nesta leva para cobrir `online` jogadores dentro do ciclo.
function R.perTick(online)
	if online <= 0 then
		return 0
	end
	local c = R.Config
	local n = math.ceil(online * c.tickMs / (c.cycleMinutes * 60 * 1000))
	return math.max(1, math.min(c.maxPerTick, n))
end

function R.onLogin(player)
	-- acabou de carregar do banco: não precisa gravar agora
	R.last[player:getGuid()] = os.time()
end

function R.onLogout(player)
	R.last[player:getGuid()] = nil
end

-- Escolhe os `count` jogadores gravados há mais tempo (e há pelo menos minAgeSeconds).
function R.pick(players, count, now)
	local chosen = {}
	local minAge = R.Config.minAgeSeconds
	for _, player in ipairs(players) do
		local guid = player:getGuid()
		local last = R.last[guid]
		if not last then
			-- online desde antes do script carregar (/reload): entra na fila como se tivesse acabado de gravar
			-- metade do ciclo atrás, para não gravar todo mundo junto
			last = now - math.floor(R.Config.cycleMinutes * 30)
			R.last[guid] = last
		end
		if now - last >= minAge then
			if #chosen < count then
				chosen[#chosen + 1] = { player = player, last = last }
			else
				-- troca o mais novo da lista se este for mais velho
				local newest = 1
				for i = 2, #chosen do
					if chosen[i].last > chosen[newest].last then
						newest = i
					end
				end
				if last < chosen[newest].last then
					chosen[newest] = { player = player, last = last }
				end
			end
		end
	end
	return chosen
end

function R.tick()
	local players = Game.getPlayers()
	local count = R.perTick(#players)
	if count == 0 then
		return 0
	end
	local now = os.time()
	local saved = 0
	local started = os.clock()
	for _, entry in ipairs(R.pick(players, count, now)) do
		local player = entry.player
		-- morto ou saindo: o próprio Canary grava no logout/morte
		if player:getHealth() > 0 and not player:isRemoved() then
			player:save()
			saved = saved + 1
		end
		R.last[player:getGuid()] = now
	end
	local tookMs = math.floor((os.clock() - started) * 1000)
	if tookMs >= R.Config.slowTickMs then
		logger.warn("[Gerivia] Gravação espalhada lenta: {} jogadores em {} ms (CPU)", saved, tookMs)
	end
	return saved
end

function R.saveWorld()
	R.worldAt = os.time()
	saveServerWorld()
end
