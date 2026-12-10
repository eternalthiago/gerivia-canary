-- Gerivia: corrida ao nível 100 (regras em data/scripts/lib/gerivia_lvl100_race.lua).
local R = Gerivia.Lvl100Race

local startup = GlobalEvent("GeriviaLvl100Startup")
function startup.onStartup()
	R.markPreLaunchAll(os.time())
	-- depois de equipment_shop.lua criar a fila de entregas
	addEvent(function()
		R.startup(os.time())
	end, 5000)
	return true
end
startup:register()

local login = CreatureEvent("GeriviaLvl100Login")
function login.onLogin(player)
	if not Gerivia.Config.lvl100Race.enabled then
		return true
	end
	player:registerEvent("GeriviaLvl100Advance")
	local now = os.time()
	if not R.running(now) then
		R.markPreLaunch(player, now)
		return true
	end
	if R.full then
		return true
	end
	-- nível ganho sem onAdvance (XP da hunt idle entregue no login)
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			R.claim(p, os.time())
		end
	end, 3000)
	return true
end
login:register()

local advance = CreatureEvent("GeriviaLvl100Advance")
function advance.onAdvance(player, skill, oldLevel, newLevel)
	if skill ~= SKILL_LEVEL or newLevel < Gerivia.Config.lvl100Race.level then
		return true
	end
	local now = os.time()
	if not R.running(now) then
		R.markPreLaunch(player, now)
	elseif not R.full then
		R.claim(player, now)
	end
	return true
end
advance:register()
