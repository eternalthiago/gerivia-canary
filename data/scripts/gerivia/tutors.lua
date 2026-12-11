-- Gerivia: tutores da equipe (regras em data/scripts/lib/gerivia_tutors.lua).
local T = Gerivia.Tutors

local login = CreatureEvent("GeriviaTutorsLogin")
function login.onLogin(player)
	local c = Gerivia.Config.tutors or {}
	if c.enabled ~= false and not T.isTutor(player) then
		addEvent(T.welcome, c.welcomeDelayMs or 2500, player:getId())
	end
	return true
end
login:register()

local ticker = GlobalEvent("GeriviaTutorsTick")
function ticker.onThink(interval)
	local ok, err = pcall(T.tick)
	if not ok then
		logger.error("[Gerivia] tutores: {}", tostring(err))
	end
	return true
end
ticker:interval(((Gerivia.Config.tutors or {}).pollSeconds or 5) * 1000)
ticker:register()
