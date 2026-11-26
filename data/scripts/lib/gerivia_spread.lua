-- Gerivia: espalha trabalho periódico por jogador ao longo do intervalo.
-- Antes, missões, tasks e torneio atualizavam todos os online no mesmo segundo (várias consultas
-- síncronas ao banco por jogador), o que dava um pico a cada 5 ou 10 minutos com muitos online.
-- Agora o GlobalEvent roda `slices` vezes por intervalo e cada rodada cuida só de uma fatia
-- (guid % slices). Cada jogador continua sendo atualizado uma vez por intervalo.

Gerivia = Gerivia or {}
Gerivia.Spread = Gerivia.Spread or { counters = {} }
local S = Gerivia.Spread

S.DEFAULT_SLICES = 30

-- Intervalo do GlobalEvent para um ciclo de `intervalMs` dividido em `slices` fatias.
function S.tickMs(intervalMs, slices)
	return math.max(1000, math.floor(intervalMs / (slices or S.DEFAULT_SLICES)))
end

-- Avança a fatia do ciclo `name` e devolve (fatia atual, é a primeira fatia do ciclo).
function S.nextSlice(name, slices)
	slices = slices or S.DEFAULT_SLICES
	local c = (S.counters[name] or -1) + 1
	if c >= slices then
		c = 0
	end
	S.counters[name] = c
	return c, c == 0
end

function S.inSlice(guid, slice, slices)
	return (guid % (slices or S.DEFAULT_SLICES)) == slice
end

-- Chama fn(player) para os online desta fatia. Devolve se esta é a primeira fatia do ciclo.
function S.run(name, fn, slices)
	slices = slices or S.DEFAULT_SLICES
	local slice, first = S.nextSlice(name, slices)
	for _, p in ipairs(Game.getPlayers()) do
		if S.inSlice(p:getGuid(), slice, slices) then
			fn(p)
		end
	end
	return first
end
