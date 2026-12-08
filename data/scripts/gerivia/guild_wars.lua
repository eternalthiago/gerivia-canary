-- Gerivia: guerras que venceram o prazo e convites de guerra/aliança sem resposta
-- (regras em data/scripts/lib/gerivia_guild.lua).
local tick = GlobalEvent("GeriviaGuildWars")

function tick.onThink(interval)
	if Gerivia.Guild and Gerivia.Guild.tick then
		local ok, err = pcall(Gerivia.Guild.tick)
		if not ok then
			logger.error("[GeriviaGuild] tick: {}", tostring(err))
		end
	end
	return true
end

tick:interval(60000)
tick:register()
