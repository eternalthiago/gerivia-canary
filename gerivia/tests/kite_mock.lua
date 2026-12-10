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
walls = {}

-- 10/12: mago correndo do dragão andava e parava e o dragão chegava a 1-2 sqm.
-- Diagonal demora 3x no Canary: com a mesma distância ganha, prefere o passo reto.
local diagMon = mon(102, 102, 50) -- a 2 sqm na diagonal (sudeste)
d = Bot.retreatDirection(p, diagMon, { diagMon }, {}, 3)
check(d == 0 or d == 3, "monstro na diagonal: recua reto (norte ou oeste), não na diagonal: " .. tostring(d))
-- só a diagonal ganha distância (reto bloqueado): ainda usa a diagonal
walls = { ["100,99"] = true, ["99,100"] = true }
d = Bot.retreatDirection(p, diagMon, { diagMon }, {}, 3)
check(d ~= nil and d >= 4 and d ~= 5, "com o reto bloqueado, usa a diagonal que se afasta: " .. tostring(d))
walls = {}

-- combatMove com um personagem e um monstro de mentira
local function walker(x, y)
	local w = { pos = Position(x, y, 7), queue = nil, readyAt = 0, steps = 0, diagSteps = 0, now = 0, stepMs = 400 }
	function w:getPosition() return Position(self.pos.x, self.pos.y, 7) end
	function w:getId() return 900 end
	function w:getGuid() return 900 end
	function w:getAutoWalkSize() return self.queue and 1 or 0 end
	function w:autoWalk(dirs) self.queue = dirs[1]; self:walk() end
	function w:setChaseMode() end
	function w:hasChaseMode() return false end
	function w:setFollowCreature() end
	function w:getTarget() return self.target end
	function w:getPathTo() return nil end
	-- o passo sai assim que o anterior termina (ImmediateWhenReady do Canary)
	function w:walk()
		if self.queue and self.now >= self.readyAt then
			local o = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } })[self.queue]
			local diag = self.queue >= 4
			self.pos = Position(self.pos.x + o[1], self.pos.y + o[2], 7)
			self.readyAt = self.now + self.stepMs * (diag and 3 or 1)
			self.steps = self.steps + 1
			self.diagSteps = self.diagSteps + (diag and 1 or 0)
			self.queue = nil
		end
	end
	return w
end
local function monster(x, y)
	local m = { pos = Position(x, y, 7) }
	function m:getPosition() return self.pos end
	function m:getId() return 77 end
	function m:isMonster() return true end
	function m:getMaster() return nil end
	function m:getHealth() return 100 end
	function m:getName() return "Dragon" end
	return m
end
local settings = { walkEnabled = 1, chaseMode = "distance", keepDistance = 3, lineMode = "off", chaseLowHp = 0 }
local realSpect, realAdd, realPlayer, realSettings = Game.getSpectators, addEvent, Player, Bot.getSettings
local events, world = {}, {}
Game.getSpectators = function() return world end
addEvent = function(fn, delay, ...) events[#events + 1] = { at = world.now + delay, fn = fn, args = { ... } } end
Bot.getSettings = function() return settings end

-- histerese: depois de começar a recuar, continua enquanto o monstro segue na distância escolhida
local w = walker(100, 100)
local drag = monster(102, 100) -- a 2 sqm: recua
world = { drag }
world.now = 0
local st = { session = 1 }
Bot.combatMove(w, st, settings, drag)
check(w.steps == 1 and st.phase == "retreating", "monstro a 2 sqm (distância 3): recua")
check(st.kiteTarget == 77, "marca que está recuando deste alvo")
check(#events == 1, "agenda a conferência entre os ticks")
drag.pos = Position(w.pos.x + 3, 100, 7) -- monstro seguiu: está a 3 sqm de novo (= distância escolhida)
w.now = 1000
Bot.combatMove(w, st, settings, drag)
check(w.steps == 2, "monstro seguindo a 3 sqm: continua recuando em vez de parar")
w.now = 2000
local before = w.steps
Bot.combatMove(w, st, settings, drag) -- agora a 4 sqm
check(w.steps == before and st.kiteTarget == 77 and st.kiteAlert == 77, "monstro a 4 sqm: segura o lugar, ainda atento")
w.pos = Position(w.pos.x - 1, 100, 7)
Bot.combatMove(w, st, settings, drag) -- a 5 sqm
check(w.steps == before and st.kiteTarget == nil and st.kiteAlert == nil, "monstro a 5 sqm: sai do recuo")
-- monstro chegando a 4 sqm sem recuo em andamento: não anda (não sai correndo à toa)
local w2 = walker(100, 100)
local st2 = { session = 1 }
local d3 = monster(104, 100)
world = { d3 }
world.now = 0
Bot.combatMove(w2, st2, settings, d3)
check(w2.steps == 0 and st2.kiteTarget == nil and st2.kiteAlert == 77, "monstro a 4 sqm sem recuo em andamento: fica, mas atento")
d3.pos = Position(103, 100, 7)
Bot.combatMove(w2, st2, settings, d3)
check(w2.steps == 0 and st2.kiteTarget == nil, "monstro parado a 3 sqm sem recuo em andamento: fica (strike alcança 3)")
-- sem cliente: enquanto recua, o tick leve (1x por segundo) não pula o movimento
local c = Gerivia.BotConfig
st.kiteAlert = 77
check(Bot.lightTick(w, st, settings, { tickMs = 500, noClientFullMs = 1000 }) == false, "monstro perto: sem tick leve")
st.kiteAlert = nil

-- Simulação: um monstro persegue o personagem (qualquer vocação com manter distância, qualquer
-- monstro e mapa). o = { want, monStepMs, me = {x,y}, mon = {x,y}, walls = { ["x,y"] = true }, secs }.
-- O personagem anda 1 sqm a cada 400 ms (diagonal 3x); o monstro anda reto em direção a ele
-- (desvia pelo outro eixo se a parede bloquear) até encostar.
local function simulate(o)
	walls = o.walls or {}
	settings.keepDistance = o.want or 3
	local mage = walker(o.me and o.me[1] or 100, o.me and o.me[2] or 100)
	local dragon = monster(o.mon and o.mon[1] or 104, o.mon and o.mon[2] or 100)
	local realWalk = mage.walk
	local r = { minD = 99, maxStill = 0, intoWall = 0, closer = 0 }
	function mage:walk()
		if self.queue and self.now >= self.readyAt then
			local off = ({ [0] = { 0, -1 }, { 1, 0 }, { 0, 1 }, { -1, 0 }, { -1, 1 }, { 1, 1 }, { -1, -1 }, { 1, -1 } })[self.queue]
			local nx, ny = self.pos.x + off[1], self.pos.y + off[2]
			if walls[nx .. "," .. ny] or (nx == dragon.pos.x and ny == dragon.pos.y) then
				r.intoWall = r.intoWall + 1
				self.queue = nil
				return
			end
			local before = self.pos:getDistance(dragon.pos)
			realWalk(self)
			if self.pos:getDistance(dragon.pos) < before then
				r.closer = r.closer + 1 -- andou em direção ao monstro
			end
		end
	end
	mage.target = dragon
	world = { dragon }
	world.now = 0
	events = {}
	local state = { session = 7 }
	Bot.active[900] = state
	Player = function() return mage end
	local monReady, stillTicks = 0, 0
	local want = settings.keepDistance
	for t = 0, (o.secs or 30) * 1000, 50 do
		world.now, mage.now = t, t
		mage:walk()
		local pending = events
		events = {}
		for _, e in ipairs(pending) do
			if e.at <= t then
				e.fn((unpack or table.unpack)(e.args))
			else
				events[#events + 1] = e
			end
		end
		if t % 500 == 0 then
			local before2 = mage.steps
			Bot.combatMove(mage, state, settings, dragon)
			if t > 2000 and mage:getPosition():getDistance(dragon.pos) <= want and mage.steps == before2 and not mage.queue and t >= mage.readyAt then
				stillTicks = stillTicks + 1 -- perto e parado
				r.maxStill = math.max(r.maxStill, stillTicks)
			else
				stillTicks = 0
			end
		end
		if t >= monReady then
			local dx, dy = mage.pos.x - dragon.pos.x, mage.pos.y - dragon.pos.y
			if math.max(math.abs(dx), math.abs(dy)) > 1 then
				local sx = dx ~= 0 and dx / math.abs(dx) or 0
				local sy = dy ~= 0 and dy / math.abs(dy) or 0
				local first, second = { sx, 0 }, { 0, sy }
				if math.abs(dy) > math.abs(dx) then first, second = second, first end
				for _, st in ipairs({ first, second }) do
					local nx, ny = dragon.pos.x + st[1], dragon.pos.y + st[2]
					if (st[1] ~= 0 or st[2] ~= 0) and not walls[nx .. "," .. ny] and not (nx == mage.pos.x and ny == mage.pos.y) then
						dragon.pos = Position(nx, ny, 7)
						monReady = t + o.monStepMs
						break
					end
				end
			end
		end
		if t > 2000 then
			local dd = mage:getPosition():getDistance(dragon.pos)
			r.minD = math.min(r.minD, dd)
			r.samples = (r.samples or 0) + 1
			r.near = (r.near or 0) + (dd <= 1 and 1 or 0)
		end
	end
	Bot.active[900] = nil
	walls = {}
	r.steps, r.diagSteps, r.pos = mage.steps, mage.diagSteps, mage:getPosition()
	return r
end

-- mago (3 sqm) x dragão um pouco mais lento (500 ms por sqm)
local r = simulate({ want = 3, monStepMs = 500 })
check(r.minD >= 3, "mago x dragão: fica a 3 sqm ou mais (mínimo " .. r.minD .. ")")
check(r.steps >= 40, "mago x dragão: anda de forma contínua (" .. r.steps .. " passos em 30 s)")
check(r.diagSteps == 0, "mago x dragão: sem diagonal em campo aberto (" .. r.diagSteps .. ")")
check(r.maxStill == 0, "mago x dragão: nunca fica parado com o monstro perto (" .. r.maxStill .. " ticks)")
-- mesma velocidade: não dá para abrir distância, mas nunca encosta
r = simulate({ want = 3, monStepMs = 400 })
check(r.minD >= 2 and r.maxStill == 0, "mago x monstro na mesma velocidade: mínimo " .. r.minD .. " sqm, sem parar")
-- paladino (4 sqm) x dragão e x monstro lento (900 ms, tipo rotworm), vindo na diagonal
r = simulate({ want = 4, monStepMs = 500, mon = { 105, 104 } })
check(r.minD >= 4 and r.maxStill == 0, "paladino x dragão: fica a 4 sqm ou mais (mínimo " .. r.minD .. ")")
r = simulate({ want = 4, monStepMs = 900, mon = { 96, 95 } })
check(r.minD >= 4 and r.closer == 0, "paladino x monstro lento: mínimo " .. r.minD .. " sqm, nunca anda para ele")
-- monstro mais rápido que o personagem (300 ms, tipo wolf): não escapa, mas nunca anda para ele
r = simulate({ want = 3, monStepMs = 300 })
check(r.closer == 0 and r.intoWall == 0, "monstro mais rápido: nunca anda em direção a ele nem para a parede")

-- encurralado: sala fechada 9x9 (paredes em x/y 95 e 105), começa perto da parede oeste
local room = {}
for i = 95, 105 do
	room["95," .. i], room["105," .. i], room[i .. ",95"], room[i .. ",105"] = true, true, true, true
end
r = simulate({ want = 3, monStepMs = 500, me = { 97, 100 }, mon = { 101, 100 }, walls = room })
check(r.intoWall == 0, "sala fechada: nunca tenta andar para a parede (" .. r.intoWall .. ")")
check(r.closer == 0, "sala fechada: nunca anda em direção ao monstro (" .. r.closer .. ")")
check(r.maxStill == 0, "sala fechada: nunca fica parado com o monstro perto")
check(r.near / r.samples < 0.7, string.format("sala 9x9: colado no monstro em menos de 70%% do tempo (%.0f%%; antes 89%%)", 100 * r.near / r.samples))
-- sala 15x15 começando a 2 sqm da parede: anda ao longo da parede em vez de esperar o monstro
local big = {}
for i = 92, 108 do
	big["92," .. i], big["108," .. i], big[i .. ",92"], big[i .. ",108"] = true, true, true, true
end
r = simulate({ want = 3, monStepMs = 500, me = { 94, 100 }, mon = { 98, 100 }, walls = big })
check(r.intoWall == 0 and r.closer == 0 and r.maxStill == 0, "sala 15x15: sem parede, sem andar para o monstro, sem parar")
check(r.near / r.samples < 0.1, string.format("sala 15x15: colado no monstro em menos de 10%% do tempo (%.0f%%; antes 87%%)", 100 * r.near / r.samples))
-- beco sem saída: corredor de 1 sqm para oeste (y = 100), fechado em x = 94
local alley = {}
for x = 94, 100 do
	alley[x .. ",99"], alley[x .. ",101"] = true, true
end
alley["94,100"] = true
r = simulate({ want = 3, monStepMs = 500, me = { 98, 100 }, mon = { 101, 100 }, walls = alley, secs = 10 })
check(r.pos.x == 95 and r.pos.y == 100, "beco: recua até o fim do corredor (" .. r.pos.x .. "," .. r.pos.y .. ")")
check(r.intoWall == 0 and r.closer == 0, "beco: sem passo para a parede nem para o monstro")
-- no fim do beco com o monstro colado: fica e ataca, sem tentar se aproximar
walls = alley
local wb = walker(95, 100)
local mb = monster(96, 100)
world = { mb }
world.now = 0
local stb = { session = 1 }
check(Bot.kiteStep(wb, stb, settings, mb, 3, {}) == true and wb.steps == 0, "beco: encurralado fica parado (não anda nem se aproxima)")
walls = {}
settings.keepDistance = 3

-- bicho passivo (rabbit) colado não faz recuar; o mesmo bicho hostil faz
local wr = walker(100, 100)
local tgt = monster(104, 100)
local rabbit = monster(99, 100)
rabbit.getId = function() return 78 end
rabbit.getType = function() return { isHostile = function() return false end } end
world = { tgt, rabbit }
world.now = 0
check(Bot.kiteStep(wr, { session = 1 }, settings, tgt, 3, {}) == false and wr.steps == 0, "rabbit colado (não hostil): não recua dele")
rabbit.getType = function() return { isHostile = function() return true end } end
check(Bot.kiteStep(wr, { session = 1 }, settings, tgt, 3, {}) == true and wr.steps == 1, "monstro hostil colado (não é o alvo): recua")

Game.getSpectators, addEvent, Player, Bot.getSettings = realSpect, realAdd, realPlayer, realSettings
print(string.format("%d/%d verificações do recuo passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
