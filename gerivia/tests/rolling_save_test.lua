-- Teste da gravação espalhada (Gerivia.RollingSave), fora do servidor.
-- Uso: luajit gerivia/tests/rolling_save_test.lua <pasta data/scripts>
-- Simula 500 jogadores online por 2 ciclos de 30 min com o relógio falso e confere:
-- todo jogador é gravado dentro do ciclo, nenhuma leva passa do teto, ninguém é gravado em dobro.
local root = arg[1] or "data/scripts"
local clock = 1000000
os.time = function() return clock end
os.clock = function() return 0 end
os.getenv = function() return nil end
logger = { warn = function() end, info = function() end }
local worldSaves = 0
saveServerWorld = function() worldSaves = worldSaves + 1 end

local saves = {}
local players = {}
local function newPlayer(guid, hp)
	return {
		getGuid = function() return guid end,
		getHealth = function() return hp or 100 end,
		isRemoved = function() return false end,
		save = function() saves[guid] = saves[guid] or {}; table.insert(saves[guid], clock) end,
	}
end
Game = { getPlayers = function() return players end }
dofile(root .. "/lib/gerivia_rolling_save.lua")
local R = Gerivia.RollingSave
local c = R.Config

local ok, fail = 0, 0
local function check(cond, name)
	if cond then ok = ok + 1 else fail = fail + 1; print("FALHOU: " .. name) end
end

check(R.available(), "disponível com saveServerWorld")
check(R.perTick(0) == 0, "sem jogadores, nada")
check(R.perTick(1) == 1, "pelo menos 1")
check(R.perTick(500) == 1, "500 em 30 min com leva de 2 s = 1 por leva")
check(R.perTick(5000) == 4, "teto de 4 por leva")

for guid = 1, 500 do
	local p = newPlayer(guid)
	players[#players + 1] = p
	R.onLogin(p)
end

local maxPerTick, ticks = 0, 0
local cycle = c.cycleMinutes * 60
local tickS = c.tickMs / 1000
local stopAt = clock + 2 * cycle + 120
while clock < stopAt do
	clock = clock + tickS
	ticks = ticks + 1
	local n = R.tick()
	if n > maxPerTick then maxPerTick = n end
end
check(maxPerTick <= c.maxPerTick, "nenhuma leva passa do teto (" .. maxPerTick .. ")")

local everyone, maxGap, minGap = true, 0, math.huge
for guid = 1, 500 do
	local list = saves[guid]
	if not list or #list < 2 then
		everyone = false
	else
		for i = 2, #list do
			local gap = list[i] - list[i - 1]
			maxGap = math.max(maxGap, gap)
			minGap = math.min(minGap, gap)
		end
	end
end
check(everyone, "todos os 500 gravados pelo menos 2x em 2 ciclos")
check(maxGap <= cycle + 60, "intervalo máximo entre gravações <= ciclo (" .. maxGap .. " s)")
check(minGap >= c.minAgeSeconds, "ninguém regravado antes de minAgeSeconds (" .. minGap .. " s)")

-- morto não é gravado (o Canary grava na morte), e sai da fila
saves = {}
players = { newPlayer(9001, 0) }
R.last[9001] = clock - 10 * cycle
R.tick()
check(saves[9001] == nil, "jogador morto não é gravado")

-- logout tira da fila
R.onLogout(players[1])
check(R.last[9001] == nil, "logout limpa o registro")

-- sem saveServerWorld (Canary antigo): desliga e o save_interval volta a valer
saveServerWorld = nil
check(not R.available(), "sem saveServerWorld fica indisponível")

print(string.format("rolling_save: %d ok, %d falhas", ok, fail))
os.exit(fail == 0 and 0 or 1)
