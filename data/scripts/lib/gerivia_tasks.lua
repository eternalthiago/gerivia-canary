-- Gerivia: tasks de caça diárias.
-- Regras puras (testáveis sem servidor). O que lê o banco, conta os abates, paga e mostra o menu
-- fica em data/scripts/gerivia/tasks.lua.
--
-- Diferente das missões (metas gerais como "entre no jogo" ou "use o bot 1 hora"), cada task
-- pede para derrotar uma quantidade de UMA criatura específica, escolhida pelo nível do personagem
-- entre as áreas de hunt (data/scripts/lib/gerivia_idle_areas.lua):
--   Fácil  ~30 min de hunt ativa numa área um pouco abaixo do nível
--   Média  ~1 h numa das duas áreas mais altas que o nível libera
--   Difícil ~2 h na área mais alta que o nível libera
-- Abates online (com ou sem bot) contam inteiros; abates da hunt idle na mesma área contam pela metade.
-- Ao resgatar as 3 tasks do dia o personagem abre o Baú do caçador, que melhora com os dias seguidos.
-- O dia vira à meia-noite de Brasília, igual às missões (Gerivia.Missions.dayIndex).

Gerivia = Gerivia or {}
Gerivia.Tasks = Gerivia.Tasks or {}
local T = Gerivia.Tasks

T.Config = {
	enabled = true,
	idleWeight = 0.5, -- cada abate da hunt idle vale meio abate na task
	rerollsPerDay = 1, -- trocas de task por dia (task ainda não cumprida)
	rerollsPerDayVip = 2,
	refreshMinutes = 5, -- com o personagem online, grava o progresso (e o site) a cada N minutos
	maxPublicGroupId = 1, -- GMs e tutores não recebem tasks
	dayUtcOffsetMinutes = -180, -- usado só se as missões estiverem desligadas
}

T.Tiers = {
	-- hours = tempo de hunt ativa que a meta representa; goldPerKill = quantas vezes o prêmio paga
	-- o valor que os abates da meta rendem (gold + itens, já com os multiplicadores da economia);
	-- minGold = prêmio mínimo; xpPercent = % da XP do nível atual. Economia nova de 05/12/2026.
	{ id = "easy", name = "Fácil", hours = 0.5, goldPerKill = 1, minGold = 5000, xpPercent = 2 },
	{ id = "medium", name = "Média", hours = 1, goldPerKill = 1, minGold = 10000, xpPercent = 4 },
	{ id = "hard", name = "Difícil", hours = 2, goldPerKill = 1.5, minGold = 20000, xpPercent = 8 },
}

-- Baú do caçador: prêmio por dia seguido com as 3 tasks resgatadas (ciclo de 7 dias).
-- boost = id de Gerivia.Boosts.Products; só 1 boost do baú por conta por dia (o resto vira gold).
T.Streak = {
	{ gold = 12000 },
	{ gold = 20000 },
	{ gold = 8000, boost = "loot_30" },
	{ gold = 32000 },
	{ gold = 12000, boost = "xp_30" },
	{ gold = 40000 },
	{ gold = 20000, boost = "combo_90" },
}
T.StreakBoostFallbackGold = 20000

local DAY = 86400

function T.dayIndex(t)
	if Gerivia.Missions and Gerivia.Missions.dayIndex then
		return Gerivia.Missions.dayIndex(t)
	end
	return math.floor((t + T.Config.dayUtcOffsetMinutes * 60) / DAY)
end

-- Início e fim (exclusivo) do dia em horário Unix.
function T.dayBounds(t)
	local d = T.dayIndex(t)
	local off = T.Config.dayUtcOffsetMinutes * 60
	if Gerivia.Missions and Gerivia.Missions.period then
		local _, from, to = Gerivia.Missions.period("daily", t)
		return d, from, to
	end
	return d, d * DAY - off, (d + 1) * DAY - off
end

function T.tier(id)
	for _, tier in ipairs(T.Tiers) do
		if tier.id == id then
			return tier
		end
	end
	return nil
end

-- Áreas que o nível libera, da mais alta para a mais baixa. Abaixo da primeira área, vale a primeira.
function T.candidates(level, areas)
	areas = areas or Gerivia.IdleAreas or {}
	local out = {}
	for _, a in ipairs(areas) do
		if (a.minLevel or 0) <= level then
			out[#out + 1] = a
		end
	end
	if #out == 0 and areas[1] then
		local lowest = areas[1]
		for _, a in ipairs(areas) do
			if (a.minLevel or 0) < (lowest.minLevel or 0) then
				lowest = a
			end
		end
		out[1] = lowest
	end
	table.sort(out, function(a, b)
		if (a.recLevel or 0) ~= (b.recLevel or 0) then
			return (a.recLevel or 0) > (b.recLevel or 0)
		end
		return a.id < b.id
	end)
	return out
end

-- Gerador determinístico (LCG de 31 bits), igual em qualquer Lua.
local function rng(seed)
	local state = seed % 2147483647
	if state <= 0 then
		state = state + 2147483646
	end
	return function(n)
		state = (state * 48271) % 2147483647
		return (state % n) + 1
	end
end

local function round(v, step)
	return math.floor(v / step + 0.5) * step
end

local function key(areaId, creature)
	return areaId .. "|" .. creature
end
T.key = key

-- Monta a task de um nível de dificuldade. salt muda o sorteio (troca de task).
-- taken = { ["area|criatura"] = true } a evitar (as outras tasks do dia e, na troca, a atual).
-- Quanto um abate da área rende, em gp: gold médio e itens (chance x valor), com os
-- multiplicadores de Gerivia.Config.economy (iguais aos da hunt online).
function T.valuePerKill(area)
	local eco = Gerivia.Config and Gerivia.Config.economy or {}
	local goldMult = tonumber(eco.goldMultiplier) or 1
	local itemMult = tonumber(eco.idleItemMultiplier) or 1
	local value = ((area.goldMin or 0) + (area.goldMax or 0)) / 2 * goldMult
	for _, e in ipairs(area.loot or {}) do
		local chance = math.min(1, (e.chance or 0) * itemMult)
		value = value + chance * ((e.min or 1) + (e.max or 1)) / 2 * (e.value or 0)
	end
	return value
end

function T.build(tierId, guid, dayKey, level, salt, taken, areas)
	local tier = T.tier(tierId)
	local list = T.candidates(level, areas)
	if not tier or #list == 0 then
		return nil
	end
	taken = taken or {}
	-- Fácil: uma área abaixo da mais alta (se houver). Média: uma das duas mais altas. Difícil: a mais alta
	-- (na troca, também a segunda).
	local pool
	if tierId == "hard" then
		pool = (salt or 0) == 0 and { list[1] } or { list[1], list[2] }
	elseif tierId == "medium" then
		pool = { list[1], list[2] }
	else
		pool = { list[2] or list[1], list[3] }
	end
	-- todas as combinações área + criatura possíveis, sem as já usadas
	local options, fallback = {}, {}
	for _, a in ipairs(pool) do
		if a then
			for _, c in ipairs(a.creatures or {}) do
				local o = { area = a, creature = c }
				fallback[#fallback + 1] = o
				if not taken[key(a.id, c)] then
					options[#options + 1] = o
				end
			end
		end
	end
	if #options == 0 then
		-- tudo usado nesta faixa: tenta qualquer área liberada antes de repetir
		for _, a in ipairs(list) do
			for _, c in ipairs(a.creatures or {}) do
				if not taken[key(a.id, c)] then
					options[#options + 1] = { area = a, creature = c }
				end
			end
		end
	end
	if #options == 0 then
		options = fallback
	end
	if #options == 0 then
		return nil
	end
	local nextInt = rng(guid * 7919 + dayKey * 104729 + (salt or 0) * 15485863 + #tierId * 31)
	local pick = options[nextInt(#options)]
	local area = pick.area
	local share = 1 / math.max(1, #(area.creatures or {}))
	local goal = math.max(20, round(area.killsPerHour * tier.hours * share, 10))
	local gold = math.max(tier.minGold or 0, round(goal * T.valuePerKill(area) * tier.goldPerKill, 100))
	return {
		tier = tierId,
		tierName = tier.name,
		areaId = area.id,
		areaName = area.name,
		creature = pick.creature,
		creatures = #(area.creatures or {}),
		goal = goal,
		rewardGold = gold,
		xpPercent = tier.xpPercent,
	}
end

-- As 3 tasks do dia (sem trocas), sem repetir criatura.
function T.daily(guid, dayKey, level, areas)
	local out, taken = {}, {}
	-- monta da mais difícil para a mais fácil (a difícil fica sempre na área mais alta)
	for slot = #T.Tiers, 1, -1 do
		local task = T.build(T.Tiers[slot].id, guid, dayKey, level, 0, taken, areas)
		if task then
			task.slot = slot
			taken[key(task.areaId, task.creature)] = true
			out[slot] = task
		end
	end
	local list = {}
	for slot = 1, #T.Tiers do
		if out[slot] then
			list[#list + 1] = out[slot]
		end
	end
	return list
end

-- Progresso: abates online + metade dos abates idle na área (idle dividido pelas criaturas da área).
function T.progress(goal, onlineKills, idleAreaKills, creaturesInArea)
	local idle = math.floor((idleAreaKills or 0) / math.max(1, creaturesInArea or 1) * T.Config.idleWeight)
	local value = (onlineKills or 0) + idle
	return math.min(goal, value), idle, value >= goal
end

-- Sequência de dias com as 3 tasks resgatadas. lastDay = último dia completo; devolve a nova sequência.
function T.nextStreak(streak, lastDay, today)
	if lastDay == today then
		return streak
	end
	if lastDay == today - 1 then
		return (streak or 0) + 1
	end
	return 1
end

function T.streakReward(streak)
	local i = ((math.max(1, streak) - 1) % #T.Streak) + 1
	return T.Streak[i], i
end

function T.rerollLimit(isVip)
	return isVip and T.Config.rerollsPerDayVip or T.Config.rerollsPerDay
end

function T.description(task)
	return string.format("Derrote %d %s (%s).", task.goal, task.creature, task.areaName)
end
