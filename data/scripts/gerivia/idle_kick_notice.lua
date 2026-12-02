-- Gerivia: o Canary tira o jogador parado (kickIdlePlayerAfterMinutes + 1 min de aviso). O cliente web
-- reconecta sozinho em qualquer fim de sessão, então quem ficava ausente sem o bot entrava de novo
-- 20-40 s depois e era tirado outra vez 16 min mais tarde, num ciclo sem fim (visto em 29-30/11:
-- entra, 16:01 depois sai, entra de novo...). Alguns segundos antes do kick, manda o mesmo aviso da
-- hunt idle e da estátua de treino ({"t":"noreconnect"}, opcode 201): o cliente volta para a lista
-- de personagens em vez de reconectar. Quem está com o bot ligado não chega aqui (o bot zera o tempo parado).

local CHECK_MS = 2000
local AHEAD_MS = 8000 -- avisa até 8 s antes do kick (o kick é em idleTime > (minutos + 1) * 60000)

local warned = {} -- playerId -> true (avisado neste período parado)

local notice = GlobalEvent("GeriviaIdleKickNotice")

function notice.onThink(interval)
	if not (Gerivia and Gerivia.BotHud and Gerivia.BotHud.send) then
		return true
	end
	local minutes = configManager and configKeys and configManager.getNumber(configKeys.KICK_AFTER_MINUTES) or 15
	if not minutes or minutes <= 0 then
		return true
	end
	local kickAt = (minutes + 1) * 60000
	local seen = {}
	for _, player in ipairs(Game.getPlayers()) do
		local id = player:getId()
		seen[id] = true
		local idle = player.getIdleTime and player:getIdleTime() or 0
		if idle >= kickAt - AHEAD_MS then
			if not warned[id] and not player:getGroup():getAccess() then
				warned[id] = true
				pcall(Gerivia.BotHud.send, player, { t = "noreconnect" })
			end
		elseif warned[id] then
			warned[id] = nil -- voltou a se mexer: um próximo período parado avisa de novo
		end
	end
	for id in pairs(warned) do
		if not seen[id] then
			warned[id] = nil
		end
	end
	return true
end

notice:interval(CHECK_MS)
notice:register()
