-- Gerivia: torneio semanal de guildas.
-- Regras puras (testáveis sem servidor). O que grava pontos, fecha a semana e paga fica em
-- data/scripts/gerivia/guild_tournament.lua.
--
-- Toda semana (segunda 00:00 a domingo 23:59, horário de Brasília, igual às missões semanais) as
-- guildas somam os pontos que os membros fazem ENQUANTO estão na guilda:
--   1 ponto a cada 6 minutos de hunt (idle + bot)    = 10 pontos por hora
--   5 pontos por task de caça resgatada
--   2 pontos por missão diária resgatada
-- Entrar numa guilda no domingo não leva os pontos que o personagem fez antes.
-- Na virada da semana as 3 primeiras ganham prêmio: cada membro que fez pelo menos
-- `minPointsForPrize` pontos para a guilda recebe o boost da colocação (1 por conta).

Gerivia = Gerivia or {}
Gerivia.Tournament = Gerivia.Tournament or {}
local G = Gerivia.Tournament

G.Config = {
	enabled = true,
	secondsPerPoint = 360, -- hunt idle + bot
	pointsPerTask = 5,
	pointsPerMission = 2,
	minPointsForPrize = 30, -- ~3 h de hunt na semana pela guilda
	minMembersToRank = 1,
	refreshMinutes = 10,
	maxPublicGroupId = 1,
}

G.Prizes = {
	-- gold = gp no banco de CADA personagem da guilda que pontuou (economia de 05/12/2026)
	{ place = 1, boost = "combo_90", gold = 300000, title = "Campeã" },
	{ place = 2, boost = "xp_90", gold = 150000, title = "Vice" },
	{ place = 3, boost = "loot_90", gold = 75000, title = "Terceira" },
}

-- Pontos totais do personagem na semana a partir das estatísticas.
-- s = { idleSeconds, botSeconds, tasksClaimed, missionsClaimed }
function G.points(s)
	local c = G.Config
	local hunt = math.floor(((s.idleSeconds or 0) + (s.botSeconds or 0)) / c.secondsPerPoint)
	return hunt + (s.tasksClaimed or 0) * c.pointsPerTask + (s.missionsClaimed or 0) * c.pointsPerMission
end

-- Quanto somar para a guilda: só o que o personagem fez desde a última leitura.
function G.delta(total, last)
	return math.max(0, (total or 0) - (last or 0))
end

-- Ordena { { guildId, name, points, members } } e devolve com rank (empate: mais membros, depois menor id).
function G.rank(rows)
	table.sort(rows, function(a, b)
		if a.points ~= b.points then
			return a.points > b.points
		end
		if (a.members or 0) ~= (b.members or 0) then
			return (a.members or 0) > (b.members or 0)
		end
		return a.guildId < b.guildId
	end)
	local out = {}
	for _, r in ipairs(rows) do
		if r.points > 0 and (r.members or 0) >= G.Config.minMembersToRank then
			r.rank = #out + 1
			out[#out + 1] = r
		end
	end
	return out
end

function G.prize(place)
	for _, p in ipairs(G.Prizes) do
		if p.place == place then
			return p
		end
	end
	return nil
end
