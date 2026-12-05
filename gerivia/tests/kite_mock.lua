-- Teste do recuo inteligente (Bot.retreatDirection): considera todos os monstros por perto.
-- Uso: luajit gerivia/tests/kite_mock.lua [data/scripts]
local root = arg[1] or "data/scripts"
local realExit, realPrint = os.exit, print
os.exit = function() end
print = function() end
dofile(root:gsub("data/scripts$", "") .. "gerivia/tests/bot_mock.lua")
os.exit, print = realExit, realPrint
local Bot = Gerivia.Bot
local checks, fails = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end
local walls = {}
Bot.canStepOn = function(_, pos)
	return not walls[pos.x .. "," .. pos.y]
end
local function mon(x, y, id)
	local pos = Position(x, y, 7)
	return { id = id, getId = function() return id end, getPosition = function() return pos end }
end
local function me(x, y)
	return { getPosition = function() return Position(x, y, 7) end }
end
-- direções: 0 N, 1 L, 2 S, 3 O, 4 SO, 5 SE, 6 NO, 7 NE
local p = me(100, 100)
local target = mon(101, 100, 1)
-- só o alvo: recua para oeste
check(Bot.retreatDirection(p, target, { target }, {}, 3) == 3, "só o alvo colado a leste: recua para oeste")
-- outro monstro a oeste: não corre na direção dele
local west = mon(98, 100, 2)
local d = Bot.retreatDirection(p, target, { target, west }, {}, 3)
check(d ~= 3 and d ~= 4 and d ~= 6, "não foge de um indo de encontro a outro (oeste): " .. tostring(d))
check(d == 0 or d == 2, "vai para o lado livre (norte ou sul): " .. tostring(d))
-- monstros a norte e oeste: vai para o sul
local north = mon(100, 98, 3)
d = Bot.retreatDirection(p, target, { target, west, north }, {}, 3)
check(d == 2 or d == 4 or d == 5, "foge para o lado sem monstro (sul): " .. tostring(d))
-- beco: parede ao norte e ao sul do oeste, prefere sair pelo aberto
walls = { ["99,100"] = false }
for y = 97, 103 do
	walls["98," .. y] = true -- parede a 2 sqm a oeste
end
d = Bot.retreatDirection(p, target, { target }, {}, 3)
check(d ~= nil, "com parede atrás ainda acha saída: " .. tostring(d))
walls = {}
-- outro monstro perto (não o alvo) também faz recuar no combatMove: confere a nota
local stayScore = Bot.retreatScore(p, target, { target, west }, {}, Position(100, 100, 7), 3)
local northScore = Bot.retreatScore(p, target, { target, west }, {}, Position(100, 99, 7), 3)
check(northScore >= stayScore, "sair do meio de dois monstros vale mais que ficar")
-- cercado sem saída melhor: fica
local ring = { target }
for i, o in ipairs({ { -1, -1 }, { 0, -1 }, { 1, -1 }, { -1, 0 }, { -1, 1 }, { 0, 1 }, { 1, 1 } }) do
	ring[#ring + 1] = mon(100 + o[1], 100 + o[2], 10 + i)
	walls[(100 + o[1]) .. "," .. (100 + o[2])] = true
end
check(Bot.retreatDirection(p, target, ring, {}, 3) == nil, "cercado: não anda")
print(string.format("%d/%d verificações do recuo passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
