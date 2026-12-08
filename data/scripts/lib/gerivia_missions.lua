-- Gerivia: missões diárias e semanais.
-- Lista de missões, sorteio por período e regras de progresso (lógica pura, testável sem servidor).
-- O que lê o banco, entrega prêmios e mostra o menu fica em data/scripts/gerivia/missions.lua.
--
-- Cada personagem recebe, por dia, as missões fixas (always = true) mais `dailyCount` sorteadas
-- da lista diária; por semana, `weeklyCount` sorteadas da lista semanal. O sorteio depende só do
-- personagem e do período, então é o mesmo no jogo e no site, e não muda se o servidor reiniciar.
--
-- Campos de cada missão:
--   id          identificador fixo (fica no banco; não renomear depois de publicar)
--   name        texto curto
--   description o que fazer
--   stat        chave de Gerivia.Missions.emptyStats()
--   goal        valor a atingir no período
--   rewardGold  ouro base no banco ao resgatar; o prêmio é rewardGold * (1 + nível / 50)
--               (Gerivia.Config.economy.rewardLevelDivisor), fixado no início do período
--   rewardXpPercent  XP extra: % da XP entre o nível atual e o próximo
--   always      (só diárias) entra todo dia, fora do sorteio
--   vipOnly     só é sorteada para contas VIP

Gerivia = Gerivia or {}
Gerivia.Missions = Gerivia.Missions or {}
local M = Gerivia.Missions

M.Config = {
	enabled = true,
	dailyCount = 3, -- missões sorteadas por dia (além das fixas)
	weeklyCount = 3, -- missões sorteadas por semana
	-- Virada do dia: meia-noite no fuso abaixo (Brasília = -180). A semana começa na segunda-feira.
	dayUtcOffsetMinutes = -180,
	refreshMinutes = 10, -- com o personagem online, atualiza o progresso (e o site) a cada N minutos
	maxPublicGroupId = 1, -- GMs e tutores não recebem missões
}

M.Daily = {
	{ id = "d_login", name = "Presença", description = "Entre no jogo hoje.", stat = "logins", goal = 1, rewardGold = 2000, always = true },
	{ id = "d_idle1", name = "Expedição do dia", description = "Termine 1 hunt idle.", stat = "idleHunts", goal = 1, rewardGold = 8000, rewardXpPercent = 2 },
	{ id = "d_idle4h", name = "Meio turno", description = "Some 4 horas de hunt idle.", stat = "idleHours", goal = 4, rewardGold = 12000, rewardXpPercent = 3 },
	{ id = "d_idlek500", name = "Limpeza à distância", description = "Derrote 500 criaturas na hunt idle.", stat = "idleKills", goal = 500, rewardGold = 12000, rewardXpPercent = 3 },
	{ id = "d_bot1h", name = "Hora no automático", description = "Use o bot de hunt por 1 hora.", stat = "botHours", goal = 1, rewardGold = 8000, rewardXpPercent = 2 },
	{ id = "d_kills150", name = "Caçada", description = "Derrote 150 criaturas online (com ou sem bot).", stat = "kills", goal = 150, rewardGold = 10000, rewardXpPercent = 3 },
	{ id = "d_kills400", name = "Caçada pesada", description = "Derrote 400 criaturas online (com ou sem bot).", stat = "kills", goal = 400, rewardGold = 20000, rewardXpPercent = 5 },
	{ id = "d_hunt3h", name = "Rotina de caçador", description = "Some 3 horas de hunt entre idle e bot.", stat = "huntHours", goal = 3, rewardGold = 10000, rewardXpPercent = 2 },
}

M.Weekly = {
	{ id = "w_days5", name = "Frequentador", description = "Entre no jogo em 5 dias diferentes da semana.", stat = "loginDays", goal = 5, rewardGold = 60000, rewardXpPercent = 10 },
	{ id = "w_daily12", name = "Disciplina", description = "Resgate 12 missões diárias na semana.", stat = "dailyClaims", goal = 12, rewardGold = 80000, rewardXpPercent = 15 },
	{ id = "w_idle10", name = "Dez expedições", description = "Termine 10 hunts idle.", stat = "idleHunts", goal = 10, rewardGold = 60000, rewardXpPercent = 10 },
	{ id = "w_idle30h", name = "Trinta horas fora", description = "Some 30 horas de hunt idle.", stat = "idleHours", goal = 30, rewardGold = 80000, rewardXpPercent = 12 },
	{ id = "w_bot10h", name = "Semana no automático", description = "Use o bot de hunt por 10 horas.", stat = "botHours", goal = 10, rewardGold = 80000, rewardXpPercent = 12 },
	{ id = "w_kills2500", name = "Terror do respawn", description = "Derrote 2.500 criaturas online (com ou sem bot).", stat = "kills", goal = 2500, rewardGold = 100000, rewardXpPercent = 15 },
	{ id = "w_idlek5000", name = "Exército de um só", description = "Derrote 5.000 criaturas na hunt idle.", stat = "idleKills", goal = 5000, rewardGold = 80000, rewardXpPercent = 12 },
}

M.ScopeNames = { daily = "Diária", weekly = "Semanal" }

local DAY = 86400

function M.byId(id)
	for _, list in ipairs({ M.Daily, M.Weekly }) do
		for _, m in ipairs(list) do
			if m.id == id then
				return m, list == M.Daily and "daily" or "weekly"
			end
		end
	end
	return nil
end

function M.emptyStats()
	return {
		logins = 0, -- entrou no período (0 ou 1 por dia)
		loginDays = 0, -- dias diferentes com login na semana
		dailyClaims = 0, -- missões diárias resgatadas na semana
		kills = 0, -- criaturas derrotadas online (contador do jogo)
		idleHunts = 0,
		idleSeconds = 0,
		idleKills = 0,
		botSeconds = 0,
	}
end

function M.derive(s)
	s.idleHours = math.floor((s.idleSeconds or 0) / 3600)
	s.botHours = math.floor((s.botSeconds or 0) / 3600)
	s.huntHours = math.floor(((s.idleSeconds or 0) + (s.botSeconds or 0)) / 3600)
	return s
end

-- Períodos -----------------------------------------------------------------------------
-- dayIndex: dias desde 01/01/1970 no fuso configurado. weekIndex: semanas começando na segunda.

local function offset()
	return (M.Config.dayUtcOffsetMinutes or 0) * 60
end

function M.dayIndex(t)
	return math.floor((t + offset()) / DAY)
end

function M.weekIndex(t)
	-- 01/01/1970 foi quinta-feira: +3 faz a semana virar na segunda
	return math.floor((M.dayIndex(t) + 3) / 7)
end

-- Início e fim (exclusivo) do período em horário Unix.
function M.period(scope, t)
	if scope == "daily" then
		local d = M.dayIndex(t)
		return d, d * DAY - offset(), (d + 1) * DAY - offset()
	end
	local w = M.weekIndex(t)
	local firstDay = w * 7 - 3
	return w, firstDay * DAY - offset(), (firstDay + 7) * DAY - offset()
end

-- Sorteio ------------------------------------------------------------------------------

-- Gerador simples e determinístico (LCG de 31 bits), igual em qualquer Lua.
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

-- Missões do personagem no período: lista de definições, na ordem de exibição.
function M.pick(scope, guid, periodKey, isVip)
	local list = scope == "daily" and M.Daily or M.Weekly
	local count = scope == "daily" and M.Config.dailyCount or M.Config.weeklyCount
	local out, pool = {}, {}
	for _, m in ipairs(list) do
		if m.always then
			out[#out + 1] = m
		elseif not m.vipOnly or isVip then
			pool[#pool + 1] = m
		end
	end
	local nextInt = rng(guid * 7919 + periodKey * 104729 + (scope == "daily" and 1 or 2))
	local chosen = {}
	for _ = 1, math.min(count, #pool) do
		local idx = nextInt(#pool)
		chosen[#chosen + 1] = table.remove(pool, idx)
	end
	-- mostra na ordem da lista, não na do sorteio
	table.sort(chosen, function(a, b)
		local ia, ib
		for i, m in ipairs(list) do
			if m == a then
				ia = i
			end
			if m == b then
				ib = i
			end
		end
		return ia < ib
	end)
	for _, m in ipairs(chosen) do
		out[#out + 1] = m
	end
	return out
end

-- Progresso: atual (limitado à meta), meta, cumprida?
function M.progress(stats, m)
	local value = stats[m.stat] or 0
	return math.min(value, m.goal), m.goal, value >= m.goal
end

-- XP do prêmio: % da XP entre o nível atual e o próximo (vale igual para nível baixo e alto).
-- expForLevel(level) devolve a XP total para chegar ao nível.
-- Ouro do prêmio no nível do personagem (economia de 05/12/2026).
function M.rewardGold(m, level)
	local base = m.rewardGold or 0
	local eco = Gerivia.Config and Gerivia.Config.economy or {}
	local div = tonumber(eco.rewardLevelDivisor) or 0
	if base <= 0 or div <= 0 then
		return base
	end
	return math.floor(base * (1 + math.max(1, level or 1) / div) / 100 + 0.5) * 100
end

function M.rewardXp(m, level, expForLevel)
	local pct = m.rewardXpPercent or 0
	if pct <= 0 or not expForLevel then
		return 0
	end
	local step = expForLevel(level + 1) - expForLevel(level)
	return math.max(0, math.floor(step * pct / 100))
end

-- Mesma fórmula do Tibia/Canary.
function M.expForLevel(level)
	local l = level - 1
	return math.floor((50 * l * l * l - 150 * l * l + 400 * l) / 3)
end

-- Prêmio para resgatar = cumprida e ainda não resgatada.
function M.isReady(e)
	return e.done and (e.claimedAt or 0) == 0 and true or false
end

-- Ordem das telas: primeiro as com prêmio para resgatar; depois as em andamento, da mais perto
-- de completar para a mais longe (cur / goal); por fim as já resgatadas. Empate mantém a ordem
-- do sorteio. Ordena a própria lista e a devolve.
local function orderGroup(e)
	if M.isReady(e) then
		return 0
	end
	return e.done and 2 or 1
end

function M.sortReadyFirst(list)
	local keyed = {}
	for i, e in ipairs(list) do
		local goal = math.max(tonumber(e.goal) or 1, 1)
		keyed[i] = { e = e, i = i, group = orderGroup(e), ratio = math.min((tonumber(e.cur) or 0) / goal, 1) }
	end
	table.sort(keyed, function(x, y)
		if x.group ~= y.group then
			return x.group < y.group
		end
		if x.group == 1 and x.ratio ~= y.ratio then
			return x.ratio > y.ratio
		end
		return x.i < y.i
	end)
	for i, k in ipairs(keyed) do
		list[i] = k.e
	end
	return list
end
