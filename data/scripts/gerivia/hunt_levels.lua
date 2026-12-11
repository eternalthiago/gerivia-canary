-- Gerivia: aplica o nível das hunts trocado pela equipe (gerivia_hunt_levels). Ver lib/gerivia_hunt_levels.lua.
local startup = GlobalEvent("GeriviaHuntLevelsStartup")
function startup.onStartup()
	-- espera o db_setup criar a tabela e a hunt idle montar as áreas
	addEvent(function()
		pcall(Gerivia.HuntLevels.load)
	end, 3000)
	return true
end
startup:register()

local tick = GlobalEvent("GeriviaHuntLevelsTick")
function tick.onThink(interval)
	pcall(Gerivia.HuntLevels.load)
	return true
end
tick:interval(math.max(10, (Gerivia.Config.huntLevels and Gerivia.Config.huntLevels.pollSeconds) or 60) * 1000)
tick:register()
