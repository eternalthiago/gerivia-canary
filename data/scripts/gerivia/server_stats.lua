-- Gerivia: desempenho do jogo para o MCP do site (ferramenta "desempenho").
-- A cada stats.seconds grava em gerivia_server_stats: jogadores online, bots ligados, monstros e o atraso
-- do jogo (um evento marcado para daqui a 250 ms: quanto demorou a mais; média e máximo do período).
-- É a mesma medida do teste de carga (07/12: até ~200 jogadores com bot o atraso médio fica abaixo de 50 ms;
-- acima de 300 ms o jogo fica lento). Guarda stats.keepDays dias.

local function cfg()
	return Gerivia.Config and Gerivia.Config.stats or {}
end

local Stats = { n = 0, sum = 0, max = 0 }

local function probe(expected)
	local delay = math.max(0, systemTime() - expected)
	Stats.n, Stats.sum, Stats.max = Stats.n + 1, Stats.sum + delay, math.max(Stats.max, delay)
	addEvent(probe, 250, systemTime() + 250)
end

function Stats.write(t)
	local bots = 0
	for _ in pairs(Gerivia.Bot and Gerivia.Bot.active or {}) do
		bots = bots + 1
	end
	local avg = Stats.n > 0 and math.floor(Stats.sum / Stats.n) or 0
	db.query(string.format("INSERT IGNORE INTO `gerivia_server_stats` (`t`, `online`, `bots`, `monsters`, `lag_avg_ms`, `lag_max_ms`) VALUES (%d, %d, %d, %d, %d, %d)", t, Game.getPlayerCount(), bots, Game.getMonsterCount(), avg, Stats.max))
	Stats.n, Stats.sum, Stats.max = 0, 0, 0
	if t % 3600 < (cfg().seconds or 60) then
		db.query(string.format("DELETE FROM `gerivia_server_stats` WHERE `t` < %d", t - (cfg().keepDays or 30) * 86400))
	end
end

local ev = GlobalEvent("GeriviaServerStats")
function ev.onThink(interval)
	if cfg().enabled then
		Stats.write(os.time())
	end
	return true
end
ev:interval(math.max(10, cfg().seconds or 60) * 1000)
ev:register()

local startup = GlobalEvent("GeriviaServerStatsStartup")
function startup.onStartup()
	addEvent(probe, 250, systemTime() + 250)
	return true
end
startup:register()

Gerivia.ServerStats = Stats
