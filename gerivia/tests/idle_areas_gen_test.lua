-- Testes das áreas idle geradas das hunts do bot (09/12) e relatório de balanceamento.
-- Uso: luajit gerivia/tests/idle_areas_gen_test.lua data/scripts [data-otservbr-global/monster]
-- Sem a pasta de monstros roda só com monstros imitados.
local dir = arg[1] or "data/scripts"
local monsterDir = arg[2]
dofile(dir .. "/lib/gerivia_config.lua")
dofile(dir .. "/lib/gerivia_idle_calc.lua")
dofile(dir .. "/lib/gerivia_idle_areas.lua")
dofile(dir .. "/lib/gerivia_private_hunt_config.lua")
dofile(dir .. "/lib/gerivia_bot_sell_prices.lua")

local failures, checks = 0, 0
local function check(cond, msg)
	checks = checks + 1
	if not cond then
		failures = failures + 1
		print("FALHOU: " .. msg)
	end
end

local G, Gen = Gerivia, Gerivia.IdleAreaGen
local handIds = {}
for _, a in ipairs(G.IdleAreas) do
	handIds[a.id] = true
end
local handCount = #G.IdleAreas

-- sem MonsterType (fora do servidor) não monta nada e tenta de novo depois
check(G.ensureIdleAreas() == false, "sem monstros carregados não monta")
check(#G.IdleAreas == handCount, "continua só com as áreas feitas à mão")

-- Gen.build com monstros imitados
local area = Gen.build({ id = "teste", name = "Teste", minLevel = 100, monsters = { "A", "B", "Sumido" } }, function(name)
	if name == "A" then
		return { xp = 1000, hp = 2000, loot = { { id = 3031, chance = 1, min = 0, max = 100 }, { id = 1, chance = 0.5 }, { id = 2, chance = 0.001 } } }
	elseif name == "B" then
		return { xp = 3000, hp = 2000, loot = { { id = 3035, chance = 0.5, max = 2 }, { id = 1, chance = 0.1 }, { id = 99, chance = 1 } } }
	end
end, function(id)
	return ({ [1] = { "um", 100 }, [2] = { "dois", 5000 } })[id]
end)
check(area and area.id == "teste" and #area.creatures == 2, "monta com os monstros que existem")
check(area.xpPerKill == 2000, "xp média por abate")
check(area.minLevel == 100 and area.recLevel == 120, "nível mínimo da hunt do bot e recomendado 20% acima")
-- ouro médio: A = 1 * 50,5 * 1 ; B = 0,5 * 1,5 * 100 = 75 -> média 62,75 -> goldMax 126
check(area.goldMin == 0 and area.goldMax == 126, "ouro das moedas (" .. tostring(area.goldMax) .. ")")
check(#area.loot == 2, "só itens com preço de venda")
check(area.loot[1].id == 1 and math.abs(area.loot[1].chance - 0.3) < 1e-9, "chance média entre os monstros")
check(area.loot[2].rare == true and area.loot[1].rare == nil, "raro abaixo de 0,2%")
check(area.killsPerHour == Gen.killsPerHour(2000), "abates por hora pela vida")
check(Gen.build({ id = "x", monsters = { "Sumido" } }, function() end, function() end) == nil, "sem monstro nenhum não vira área")
check(Gen.killsPerHour(55) >= 270 and Gen.killsPerHour(55) <= 290, "55 de vida ~ 280 abates/h")
check(Gen.killsPerHour(1e7) == 80 and Gen.killsPerHour(1) == 350, "limites de abates/h")

-- Monstros do datapack (quando a pasta vem): lê os arquivos .lua dos monstros
local prices = {}
for id, p in pairs(G.BotSellPrices) do
	if not prices[p[1]] or id < prices[p[1]] then
		prices[p[1]] = id
	end
end
local coinIds = { ["gold coin"] = 3031, ["platinum coin"] = 3035, ["crystal coin"] = 3043 }

local monsters = {}
local function info(name)
	return monsters[name:lower()]
end
if monsterDir then
	local list = io.popen('grep -rl "createMonsterType(" ' .. monsterDir)
	for path in list:lines() do
		local f = io.open(path)
		local src = f:read("*a")
		f:close()
		local name = src:match('createMonsterType%("([^"]+)"')
		if name then
			local m = { xp = tonumber(src:match("monster%.experience%s*=%s*(%d+)")) or 0, hp = tonumber(src:match("monster%.maxHealth%s*=%s*(%d+)")) or 0, loot = {} }
			local block = (src:match("monster%.loot%s*=%s*(%b{})") or "{}"):sub(2, -2)
			for entry in block:gmatch("%b{}") do
				local inner = entry:sub(2, -2)
				local chance = tonumber(inner:match("chance%s*=%s*(%d+)"))
				local id = tonumber(inner:match("^%s*id%s*=%s*(%d+)"))
				local iname = inner:match('name%s*=%s*"([^"]+)"')
				if chance and (id or iname) then
					id = id or coinIds[iname] or prices[iname]
					if id then
						m.loot[#m.loot + 1] = { id = id, chance = chance / 100000, min = tonumber(inner:match("minCount%s*=%s*(%d+)")), max = tonumber(inner:match("maxCount%s*=%s*(%d+)")) }
					end
				end
			end
			monsters[name:lower()] = m
		end
	end
	list:close()
	check(next(monsters) ~= nil, "leu os monstros do datapack")
else
	-- todos os monstros existem, com números simples
	setmetatable(monsters, { __index = function()
		return { xp = 100, hp = 500, loot = { { id = 3031, chance = 0.5, max = 20 } } }
	end })
end

check(G.ensureIdleAreas(info) == true, "monta as áreas das hunts do bot")
check(G.ensureIdleAreas(info) == false, "só monta uma vez")

-- toda hunt do bot tem área idle (a própria ou a feita à mão)
local hunts = G.PrivateHuntConfig.hunts
for _, h in ipairs(hunts) do
	local a = G.getIdleArea(h.id)
	check(a ~= nil, "hunt do bot sem área idle: " .. h.id)
	if a and not G.IdleAreaOfHunt[h.id] then
		check(a.minLevel == h.minLevel, "nível igual ao do bot: " .. h.id)
	end
end
check(#G.IdleAreas == handCount + #hunts - 6, "áreas = 6 feitas à mão + as outras hunts do bot (" .. #G.IdleAreas .. ")")
for id in pairs(handIds) do
	check(G.getIdleArea(id) and not G.getIdleArea(id).generated, "área feita à mão continua: " .. id)
end
check(G.getIdleArea("rotworms") == G.getIdleArea("trigal"), "id da hunt do bot acha a área feita à mão")

-- ordem por nível, campos que a calculadora usa e uma simulação por área
local cfg = G.Config
for i, a in ipairs(G.IdleAreas) do
	if i > 1 then
		check(G.IdleAreas[i - 1].minLevel <= a.minLevel, "ordem por nível em " .. a.id)
	end
	check(type(a.name) == "string" and #a.id <= 32, "id cabe no banco: " .. a.id)
	check(a.killsPerHour > 0 and a.xpPerKill >= 0 and a.goldMax >= a.goldMin and a.suppliesPerHour > 0 and a.recGear > 0, "campos da calculadora: " .. a.id)
	local r = G.IdleCalc.simulate({ area = a, snapshot = { level = a.recLevel, gear = a.recGear, stamina = 2520 }, elapsed = 8 * 3600, maxSeconds = 8 * 3600, seed = 11, config = cfg })
	check(r.kills > 0 and r.xp >= 0, "simula: " .. a.id)
	for _, it in ipairs(r.items) do
		if a.generated then
			check(type(it.id) == "number" and it.id > 0, "item com id na entrega: " .. a.id .. " " .. it.name)
		end
	end
end

-- relatório (nível recomendado, gear recomendado, 1 h, sem bônus)
if monsterDir then
	print(string.format("%-22s %4s %4s %6s %5s %10s %10s %10s %8s", "área", "min", "rec", "xp/ab", "ab/h", "XP/h", "gold/h", "itens/h", "supl/h"))
	for _, a in ipairs(G.IdleAreas) do
		local e = G.IdleCalc.estimate(a, { level = a.recLevel, gear = a.recGear }, 1, cfg, 1)
		print(string.format("%-22s %4d %4d %6d %5d %10d %10d %10d %8d%s", a.id, a.minLevel, a.recLevel, a.xpPerKill, a.killsPerHour, e.xp, e.gold, e.itemsValue, a.suppliesPerHour, a.generated and "" or "  (à mão)"))
	end
end

print(string.format("idle_areas_gen: %d checks, %d falhas", checks, failures))
os.exit(failures == 0 and 0 or 1)
