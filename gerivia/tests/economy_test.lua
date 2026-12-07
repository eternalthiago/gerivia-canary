-- Teste da economia de 05/12/2026 (gold x3, itens x2, prêmios maiores), sem banco.
-- Uso: luajit gerivia/tests/economy_test.lua data/scripts
local root = arg[1] or "data/scripts"
local passed, failed = 0, 0
local function check(cond, label)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		print("FALHOU: " .. label)
	end
end

Gerivia = {}
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_spread.lua")
dofile(root .. "/lib/gerivia_idle_areas.lua")
dofile(root .. "/lib/gerivia_missions.lua")
dofile(root .. "/lib/gerivia_boosts.lua")
dofile(root .. "/lib/gerivia_tasks.lua")
dofile(root .. "/lib/gerivia_tutorial.lua")
dofile(root .. "/lib/gerivia_achievements.lua")
dofile(root .. "/lib/gerivia_tournament.lua")

local eco = Gerivia.Config.economy
check(eco.goldMultiplier == 3 and eco.idleItemMultiplier == 2, "gold x3 e itens x2")
check(eco.startingGold == 20000 and eco.startingGoldPerAccount == 3, "20.000 gp iniciais, 3 por conta")

-- missões: base x4 e escala (1 + nível/50), arredondado em 100
local M = Gerivia.Missions
local login = M.byId("d_login")
check(login.rewardGold == 2000, "Presença base 2.000")
check(M.rewardGold(login, 20) == 2800, "Presença no nível 20 = 2.800: " .. M.rewardGold(login, 20))
check(M.rewardGold(login, 100) == 6000, "Presença no nível 100 = 6.000")
check(M.rewardGold(M.byId("d_kills400"), 100) == 60000, "Caçada pesada no nível 100 = 60.000")
check(M.rewardGold({ rewardGold = 0 }, 100) == 0, "missão sem gold continua sem gold")

-- tasks: prêmio = valor dos abates, com mínimos novos
local T = Gerivia.Tasks
check(T.Tiers[1].minGold == 5000 and T.Tiers[2].minGold == 10000 and T.Tiers[3].minGold == 20000, "mínimos 5k/10k/20k")
local spiders = Gerivia.getIdleArea("ruinas")
local v = T.valuePerKill(spiders)
check(v > (spiders.goldMin + spiders.goldMax) / 2 * 3, "valor por abate inclui itens: " .. math.floor(v))
local day = T.dayIndex(1800000000)
for _, task in ipairs(T.daily(10, day, 120)) do
	local tier = T.tier(task.tier)
	local area = Gerivia.getIdleArea(task.areaId)
	local expected = task.goal * T.valuePerKill(area) * tier.goldPerKill
	check(task.rewardGold >= tier.minGold and task.rewardGold >= math.floor(expected / 100) * 100 - 100, "task " .. task.tier .. " paga o valor dos abates")
end
check(T.Streak[7].gold == 20000 and T.StreakBoostFallbackGold == 20000, "baú do caçador x4")

-- tutorial: 33.000 no total
local Tu = Gerivia.Tutorial
local total = Tu.Config and Tu.Config.finalGold or 0
for _, step in ipairs(Tu.Steps) do
	total = total + (step.gold or 0)
end
check(total == 33000, "tutorial soma 33.000: " .. total)

-- conquistas: gold pela pontuação
local byPoints = { [5] = 10000, [10] = 25000, [15] = 50000, [20] = 75000, [25] = 100000, [30] = 200000, [40] = 400000, [50] = 1000000 }
for _, a in ipairs(Gerivia.Achievements.List or {}) do
	-- marcos de nível (07/12) pagam baú e boost no lugar de gold
	if a.category ~= "marco" then
	check(a.rewardGold == byPoints[a.points], "conquista " .. a.id .. " paga pela pontuação")
	end
end

-- torneio: gold do pódio
local G = Gerivia.Tournament
check(G.prize(1).gold == 300000 and G.prize(2).gold == 150000 and G.prize(3).gold == 75000, "pódio 300k/150k/75k")

print(string.format("%d verificações passaram, %d falharam", passed, failed))
if failed > 0 then
	os.exit(1)
end
