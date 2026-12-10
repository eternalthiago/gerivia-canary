-- Gerivia: corridas de nível 100 e 200 (regras em data/scripts/lib/gerivia_level_race.lua).
local R = Gerivia.LevelRace

local startup = GlobalEvent("GeriviaLevelRaceStartup")
function startup.onStartup()
	R.markPreLaunchAll(os.time())
	-- depois de equipment_shop.lua criar a fila de entregas
	addEvent(function()
		R.startup(os.time())
	end, 5000)
	return true
end
startup:register()

local login = CreatureEvent("GeriviaLevelRaceLogin")
function login.onLogin(player)
	if not Gerivia.Config.levelRace.enabled then
		return true
	end
	player:registerEvent("GeriviaLevelRaceAdvance")
	local now = os.time()
	if not R.running(now) then
		R.markPreLaunch(player, now)
		return true
	end
	if R.allFull() or player:getLevel() < R.minLevel() then
		return true
	end
	-- nível ganho sem onAdvance (XP da hunt idle entregue no login)
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			R.claimAll(p, os.time())
		end
	end, 3000)
	return true
end
login:register()

local advance = CreatureEvent("GeriviaLevelRaceAdvance")
function advance.onAdvance(player, skill, oldLevel, newLevel)
	if skill ~= SKILL_LEVEL or newLevel < R.minLevel() then
		return true
	end
	local now = os.time()
	if not R.running(now) then
		R.markPreLaunch(player, now)
	elseif not R.allFull() then
		R.claimAll(player, now)
	end
	return true
end
advance:register()
