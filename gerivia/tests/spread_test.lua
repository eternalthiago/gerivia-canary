-- Teste do Gerivia.Spread: cada jogador é atualizado uma vez por ciclo, em fatias.
-- Uso: luajit gerivia/tests/spread_test.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
local players = {}
for guid = 1, 503 do
	players[#players + 1] = { getGuid = function() return guid end }
end
Game = { getPlayers = function() return players end }
dofile(root .. "/lib/gerivia_spread.lua")
local S = Gerivia.Spread
local ok, fail = 0, 0
local function check(cond, name)
	if cond then ok = ok + 1 else fail = fail + 1; print("FALHOU: " .. name) end
end

check(S.tickMs(10 * 60 * 1000) == 20000, "10 min em 30 fatias = 20 s")
check(S.tickMs(5 * 60 * 1000) == 10000, "5 min em 30 fatias = 10 s")
check(S.tickMs(10000, 30) == 1000, "mínimo de 1 s")

for cycle = 1, 2 do
	local seen, maxPerTick, firsts = {}, 0, 0
	for _ = 1, S.DEFAULT_SLICES do
		local n = 0
		local first = S.run("t", function(p)
			seen[p:getGuid()] = (seen[p:getGuid()] or 0) + 1
			n = n + 1
		end)
		if first then firsts = firsts + 1 end
		maxPerTick = math.max(maxPerTick, n)
	end
	local all = true
	for guid = 1, #players do
		if seen[guid] ~= 1 then all = false end
	end
	check(all, "ciclo " .. cycle .. ": todos uma vez")
	check(maxPerTick <= 17, "ciclo " .. cycle .. ": no máximo 17 por rodada (503/30)")
	check(firsts == 1, "ciclo " .. cycle .. ": uma primeira fatia")
end
print(string.format("spread: %d ok, %d falhas", ok, fail))
os.exit(fail == 0 and 0 or 1)
