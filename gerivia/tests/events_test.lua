-- Teste dos eventos de hunt e do bônus de hunt em grupo, sem servidor.
--   luajit gerivia/tests/events_test.lua data/scripts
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
dofile(root .. "/lib/gerivia_events.lua")
dofile(root .. "/lib/gerivia_idle_calc.lua")
dofile(root .. "/lib/gerivia_idle_areas.lua")
local E = Gerivia.Events

local test = {
	{ id = "qua", name = "Quarta", day = 3, start = "20:00", hours = 2, xpPercent = 100, lootPercent = 100 },
	{ id = "sab", name = "Sábado", day = 6, start = "19:00", hours = 4, xpPercent = 100, lootPercent = 0 },
	{ id = "madrugada", name = "Virada", day = 6, start = "23:00", hours = 2, xpPercent = 50, lootPercent = 0 },
}

-- 1800000000 = sexta 15/01/2027 08:00 UTC = 05:00 em Brasília
local T = 1800000000
local w = E.weeklyWindows(T, T + 7 * 86400, test)
check(#w == 3, "uma ocorrência de cada na semana (veio " .. #w .. ")")
for _, x in ipairs(w) do
	check(x.startsAt >= T - 4 * 3600 and x.endsAt > T, "janela dentro do intervalo: " .. x.key)
end
local qua
for _, x in ipairs(w) do
	if x.key == "qua" then
		qua = x
	end
end
check(qua and os.date("!%w %H:%M", qua.startsAt - 3 * 3600) == "3 20:00", "quarta 20:00 em Brasília")
check(qua and qua.endsAt - qua.startsAt == 7200, "duração de 2 h")
check(qua and os.date("!%H:%M", qua.startsAt) == "23:00", "20:00 em Brasília = 23:00 UTC")
check(E.localTime(qua.startsAt) == "20:00", "hora local formatada")
check(E.localTime(qua.startsAt, true):sub(1, 3) == "qua", "dia da semana formatado")

-- 14 dias = 2 de cada
check(#E.weeklyWindows(T, T + 14 * 86400, test) == 6, "duas semanas")
-- intervalo começando no meio de um evento inclui o evento
local mid = qua.startsAt + 1800
local w2 = E.weeklyWindows(mid, mid + 60, test)
check(#w2 == 1 and w2[1].key == "qua", "evento em andamento entra na lista")

-- bônus ativo: não soma, vale o maior
local sab, vir
for _, x in ipairs(w) do
	if x.key == "sab" then
		sab = x
	elseif x.key == "madrugada" then
		vir = x
	end
end
local xp, loot, active = E.activeBonus(w, vir.startsAt + 60)
check(xp == 50 and loot == 0 and #active == 1, "só a virada (sábado já acabou às 23h)")
local overlap = { { startsAt = 0, endsAt = 100, xpPercent = 100, lootPercent = 0 }, { startsAt = 50, endsAt = 150, xpPercent = 50, lootPercent = 100 } }
xp, loot = E.activeBonus(overlap, 60)
check(xp == 100 and loot == 100, "eventos juntos: maior XP e maior loot")
xp, loot = E.activeBonus(overlap, 150)
check(xp == 0 and loot == 0, "fim do evento é exclusivo")

-- média no tempo
local ax, al, cov = E.overlapBonus(overlap, 0, 200)
-- 0-50: 100/0; 50-100: 100/100; 100-150: 50/100; 150-200: 0/0
check(math.abs(ax - (100 * 100 + 50 * 50) / 200) < 1e-9, "média de XP ponderada pelo tempo")
check(math.abs(al - (100 * 100) / 200) < 1e-9, "média de loot ponderada pelo tempo")
check(cov == 150, "segundos com evento")
check(select(1, E.overlapBonus({}, 0, 100)) == 0, "sem eventos, sem bônus")
check(select(1, E.overlapBonus(overlap, 100, 100)) == 0, "intervalo vazio")
local capped = { { startsAt = 0, endsAt = 10, xpPercent = 5000, lootPercent = 0 } }
check(E.activeBonus(capped, 1) == E.Config.maxBonusPercent, "teto de segurança do bônus")

-- rolagens extras de loot
check(E.extraLootRolls(100, function()
	return 0.99
end) == 1, "100% = 1 rolagem extra")
check(E.extraLootRolls(150, function()
	return 0.2
end) == 2, "150% com sorte = 2")
check(E.extraLootRolls(150, function()
	return 0.7
end) == 1, "150% sem sorte = 1")
check(E.extraLootRolls(0) == 0, "sem bônus, sem rolagem")

check(E.bonusText(100, 100) == "XP e loot em dobro", "texto: tudo em dobro")
check(E.bonusText(100, 0) == "XP em dobro", "texto: XP")
check(E.bonusText(0, 50) == "+50% de loot", "texto: loot")
check(E.bonusText(50, 100) == "+50% de XP e loot em dobro", "texto: misto")

-- agenda padrão
local ids = {}
for _, ev in ipairs(E.Weekly) do
	check(not ids[ev.id] and #ev.id <= 32, "id único e cabe na coluna: " .. ev.id)
	ids[ev.id] = true
	check(ev.day >= 0 and ev.day <= 6 and ev.hours > 0, "dia e duração válidos: " .. ev.id)
	check(#ev.name <= 80, "nome cabe na coluna: " .. ev.id)
end

-- calculadora idle com evento e grupo
local C, cfg = Gerivia.IdleCalc, Gerivia.Config
local area = Gerivia.getIdleArea("bosque")
local snap = { level = 40, gear = 60, stamina = 2520 }
local base = { area = area, snapshot = snap, elapsed = 4 * 3600, maxSeconds = 4 * 3600, seed = 7, config = cfg, startedAt = 1000 }
local r0 = C.simulate(base)
local p = {}
for k, v in pairs(base) do
	p[k] = v
end
p.eventWindows = { { startsAt = 1000, endsAt = 1000 + 2 * 3600, xpPercent = 100, lootPercent = 100 } }
local r1 = C.simulate(p)
check(r1.kills == r0.kills, "evento não muda abates")
check(r1.xp == math.floor(r0.kills * area.xpPerKill * 1.5), "metade da hunt em dobro = +50% de XP")
check(r1.eventXpPercent == 50 and r1.eventLootPercent == 50 and r1.eventSeconds == 7200, "relatório traz o bônus do evento")
check(r1.itemsValue >= r0.itemsValue, "loot do evento não diminui o valor")
p.eventWindows = { { startsAt = 1000 + 4 * 3600, endsAt = 1000 + 6 * 3600, xpPercent = 100, lootPercent = 100 } }
check(C.simulate(p).xp == r0.xp, "evento depois do fim da hunt não conta")

local g = {}
for k, v in pairs(base) do
	g[k] = v
end
g.snapshot = { level = 40, gear = 60, stamina = 2520, groupXp = 30, groupLoot = 15 }
local rg = C.simulate(g)
check(rg.xp == math.floor(r0.kills * area.xpPerKill * 1.3), "grupo de 4: +30% de XP")
check(rg.groupXpPercent == 30 and rg.groupLootPercent == 15, "relatório traz o bônus do grupo")
local est0 = C.estimate(area, snap, 1, cfg)
local estg = C.estimate(area, g.snapshot, 1, cfg)
check(estg.xp == math.floor(est0.kills * area.xpPerKill * 1.3), "estimativa com grupo")

-- bônus de grupo (mesma regra do group_hunt.lua)
local function bonus(n, sameGuild)
	return C.groupBonus(cfg, n, sameGuild)
end
check(select(1, bonus(1)) == 0, "sozinho, sem bônus")
check(select(1, bonus(4)) == 30 and select(2, bonus(4)) == 15, "4 membros")
check(select(1, bonus(6)) == 30, "teto de membros")
check(select(1, bonus(2, true)) == 15, "mesma guilda soma")

print(string.format("eventos e grupo: %d ok, %d falhas", passed, failed))
os.exit(failed == 0 and 0 or 1)
