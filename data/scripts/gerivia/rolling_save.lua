-- Gerivia: gravação espalhada (ver lib/gerivia_rolling_save.lua).
local R = Gerivia.RollingSave

local login = CreatureEvent("GeriviaRollingSaveLogin")
function login.onLogin(player)
	R.onLogin(player)
	return true
end
login:register()

local logout = CreatureEvent("GeriviaRollingSaveLogout")
function logout.onLogout(player)
	R.onLogout(player)
	return true
end
logout:register()

local startup = GlobalEvent("GeriviaRollingSaveStartup")
function startup.onStartup()
	if R.Config.enabled and not R.available() then
		logger.error("[Gerivia] Gravação espalhada ligada, mas este Canary não tem saveServerWorld(): voltando à gravação geral de hora em hora")
	elseif R.available() then
		R.worldAt = os.time()
		logger.info("[Gerivia] Gravação espalhada: cada jogador a cada {} min, guildas/casas/KV a cada {} min", R.Config.cycleMinutes, R.Config.worldEveryMinutes)
	end
	return true
end
startup:register()

local tick = GlobalEvent("GeriviaRollingSaveTick")
function tick.onThink(interval)
	if not R.available() then
		return true
	end
	R.tick()
	if os.time() - R.worldAt >= R.Config.worldEveryMinutes * 60 then
		R.saveWorld()
	end
	return true
end
tick:interval(R.Config.tickMs)
tick:register()
