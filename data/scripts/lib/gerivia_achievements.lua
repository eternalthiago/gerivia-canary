-- Gerivia: conquistas da hunt idle e do bot online.
-- Lista de conquistas e a regra de desbloqueio (lógica pura, testável sem servidor).
-- O que lê o banco e entrega prêmios fica em data/scripts/gerivia/achievements.lua.
--
-- As estatísticas vêm das tabelas idle_hunts (hunts terminadas) e gerivia_bot_sessions,
-- então o histórico de antes desta função também conta.
--
-- Campos de cada conquista:
--   id        identificador fixo (fica no banco; não renomear depois de publicar)
--   category  "idle", "bot" ou "geral"
--   name, description
--   stat      chave de Gerivia.Achievements.emptyStats()
--   goal      valor a atingir
--   points    pontos de conquista (ranking)
--   rewardGold ouro no banco ao desbloquear (0 = sem prêmio)

Gerivia = Gerivia or {}
Gerivia.Achievements = Gerivia.Achievements or {}
local A = Gerivia.Achievements

A.Config = {
	enabled = true,
	rewardsEnabled = true, -- desligue para conquistas só de prestígio
	maxPublicGroupId = 1, -- GMs e tutores (group_id maior) ficam fora do ranking
	botCheckMinutes = 10, -- com o bot ligado, confere conquistas a cada N minutos
}

A.List = {
	-- Hunt idle
	{ id = "idle_first", category = "idle", name = "Primeira expedição", description = "Termine 1 hunt idle.", stat = "idleHunts", goal = 1, points = 5, rewardGold = 1000 },
	{ id = "idle_25", category = "idle", name = "Expedicionário", description = "Termine 25 hunts idle.", stat = "idleHunts", goal = 25, points = 10, rewardGold = 5000 },
	{ id = "idle_100", category = "idle", name = "Veterano das expedições", description = "Termine 100 hunts idle.", stat = "idleHunts", goal = 100, points = 25, rewardGold = 20000 },
	{ id = "idle_long", category = "idle", name = "Turno completo", description = "Fique 12 horas seguidas numa hunt idle.", stat = "idleLongestHours", goal = 12, points = 10, rewardGold = 5000 },
	{ id = "idle_h50", category = "idle", name = "Cinquenta horas fora", description = "Some 50 horas de hunt idle.", stat = "idleHours", goal = 50, points = 10, rewardGold = 5000 },
	{ id = "idle_h500", category = "idle", name = "Mestre da paciência", description = "Some 500 horas de hunt idle.", stat = "idleHours", goal = 500, points = 30, rewardGold = 50000 },
	{ id = "idle_areas", category = "idle", name = "Explorador", description = "Termine hunts idle em 5 áreas diferentes.", stat = "idleAreas", goal = 5, points = 15, rewardGold = 10000 },
	{ id = "idle_k10k", category = "idle", name = "Caçador incansável", description = "Derrote 10.000 criaturas na hunt idle.", stat = "idleKills", goal = 10000, points = 20, rewardGold = 20000 },

	-- Bot online
	{ id = "bot_first", category = "bot", name = "Piloto automático", description = "Use o bot de hunt pela primeira vez.", stat = "botSessions", goal = 1, points = 5, rewardGold = 1000 },
	{ id = "bot_h10", category = "bot", name = "Mãos livres", description = "Some 10 horas de bot.", stat = "botHours", goal = 10, points = 10, rewardGold = 5000 },
	{ id = "bot_h100", category = "bot", name = "Rotina de ferro", description = "Some 100 horas de bot.", stat = "botHours", goal = 100, points = 25, rewardGold = 25000 },
	{ id = "bot_k1000", category = "bot", name = "Mil abates", description = "Derrote 1.000 criaturas com o bot.", stat = "botKills", goal = 1000, points = 10, rewardGold = 5000 },
	{ id = "bot_k20k", category = "bot", name = "Exterminador", description = "Derrote 20.000 criaturas com o bot.", stat = "botKills", goal = 20000, points = 30, rewardGold = 40000 },
	{ id = "bot_trader", category = "bot", name = "Comerciante", description = "Venda 1.000.000 gp em loot pelo bot (VIP).", stat = "botLoot", goal = 1000000, points = 15, rewardGold = 10000 },

	-- Geral (idle + bot)
	{ id = "xp_1m", category = "geral", name = "Um milhão", description = "Ganhe 1.000.000 de XP somando idle e bot.", stat = "totalXp", goal = 1000000, points = 10, rewardGold = 5000 },
	{ id = "xp_50m", category = "geral", name = "Cinquenta milhões", description = "Ganhe 50.000.000 de XP somando idle e bot.", stat = "totalXp", goal = 50000000, points = 30, rewardGold = 50000 },
	{ id = "kills_50k", category = "geral", name = "Lenda das hunts", description = "Derrote 50.000 criaturas somando idle e bot.", stat = "totalKills", goal = 50000, points = 40, rewardGold = 100000 },
	{ id = "hours_1000", category = "geral", name = "Mil horas de caçada", description = "Some 1.000 horas de hunt entre idle e bot.", stat = "totalHours", goal = 1000, points = 50, rewardGold = 100000 },
}

A.CategoryNames = { idle = "Hunt idle", bot = "Bot", geral = "Geral" }

function A.byId(id)
	for _, a in ipairs(A.List) do
		if a.id == id then
			return a
		end
	end
	return nil
end

function A.emptyStats()
	return {
		idleHunts = 0,
		idleSeconds = 0,
		idleLongestSeconds = 0,
		idleKills = 0,
		idleXp = 0,
		idleGold = 0,
		idleAreas = 0,
		botSessions = 0,
		botSeconds = 0,
		botKills = 0,
		botXp = 0,
		botLoot = 0,
	}
end

-- Completa os campos derivados (horas e totais) a partir dos valores brutos.
function A.derive(s)
	s.idleHours = math.floor((s.idleSeconds or 0) / 3600)
	s.idleLongestHours = math.floor((s.idleLongestSeconds or 0) / 3600)
	s.botHours = math.floor((s.botSeconds or 0) / 3600)
	s.totalXp = (s.idleXp or 0) + (s.botXp or 0)
	s.totalKills = (s.idleKills or 0) + (s.botKills or 0)
	s.totalHours = math.floor(((s.idleSeconds or 0) + (s.botSeconds or 0)) / 3600)
	return s
end

-- Progresso de uma conquista: atual (limitado à meta), meta, concluída?
function A.progress(stats, a)
	local value = stats[a.stat] or 0
	return math.min(value, a.goal), a.goal, value >= a.goal
end

-- Conquistas que as estatísticas cumprem e que ainda não estão em `unlocked` (conjunto id -> true).
function A.newlyUnlocked(stats, unlocked)
	local out = {}
	for _, a in ipairs(A.List) do
		if not unlocked[a.id] and (stats[a.stat] or 0) >= a.goal then
			out[#out + 1] = a
		end
	end
	return out
end

function A.totalPoints(unlocked)
	local total = 0
	for _, a in ipairs(A.List) do
		if unlocked[a.id] then
			total = total + a.points
		end
	end
	return total
end

function A.maxPoints()
	local total = 0
	for _, a in ipairs(A.List) do
		total = total + a.points
	end
	return total
end
