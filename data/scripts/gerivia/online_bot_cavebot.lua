-- Gerivia: cavebot do bot online, como o do ElfBot (pedido do Thiago, 05/12/2026).
-- Hunts salvas no mapa aberto, com o trajeto completo, troca de andar (escada, buraco, corda,
-- escada de mão, pá), lure, rótulos e "ir para", e ações de cidade: conferir supplies e ir repor,
-- vender o loot, comprar supplies e depositar o gold no NPC, e voltar para a hunt.
--
-- Guardado por personagem em kv "gerivia-cavebot": "index" = {"active":nome,"names":[...]} e
-- "s:<nome>" = {"wp":[{t,x,y,z,label,arg}],"leave":{"potions":n,"mana":n,"cap":n}}.
-- Tipos de ponto (t):
--   walk   anda até o ponto (1 sqm de folga), caçando no caminho
--   stand  anda até exatamente o ponto
--   lure   anda até o ponto sem atacar (junta monstros); ataca se a vida cair
--   floor  pisa no quadrado de troca de andar (escada, buraco, teleporte)
--   rope   usa a corda no ponto (sobe)        ladder  usa a escada de mão (sobe; bueiro desce)
--   shovel cava o buraco com a pá e desce
--   label  marca um nome (arg)                goto    vai para o rótulo arg
--   check  se faltar supply (leave), vai para o rótulo arg (ex.: "cidade")
--   sell   vende o loot no NPC   buy  compra os supplies no NPC   deposit  deposita o gold
--   wait   espera arg segundos
-- Vender e comprar seguem as listas da aba VIP (sellList/sellMode e refillList); aqui, com o
-- personagem indo até o NPC, valem para todos (cavebot.tradeForAll). A reposição remota, sem
-- sair da hunt, continua só VIP.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot
local Cave = {}
Bot.Cave = Cave

local function cfg()
	return ((Gerivia.BotConfig or {}).cavebot) or {}
end

local function nowMs()
	return systemTime()
end

local TYPES = {
	walk = true, stand = true, lure = true, floor = true, rope = true, ladder = true, shovel = true,
	label = true, ["goto"] = true, check = true, sell = true, buy = true, deposit = true, wait = true,
}
Cave.TYPES = TYPES
local ROPES = { 3003, 646, 9594, 9596, 9598 } -- rope, elvenhair rope e as de ferramenta multiuso
local SHOVELS = { 3457, 5710, 9594, 9596, 9598 }
local STONE_PILES = { 593, 606, 608, 867, 21341 }
local GRATE = 435

-- Armazenamento --------------------------------------------------------------------------

local function store(player)
	return player:kv():scoped("gerivia-cavebot")
end

local function decode(str)
	if type(str) ~= "string" or str == "" then
		return nil
	end
	local ok, v = pcall(Gerivia.fromJson, str)
	return ok and type(v) == "table" and v or nil
end

function Cave.index(player)
	local idx = decode(store(player):get("index")) or {}
	idx.names = type(idx.names) == "table" and idx.names or {}
	idx.active = type(idx.active) == "string" and idx.active or ""
	return idx
end

local function saveIndex(player, idx)
	store(player):set("index", Gerivia.toJson({ active = idx.active, names = idx.names }))
end

function Cave.load(player, name)
	if not name or name == "" then
		return nil
	end
	local sc = decode(store(player):get("s:" .. name))
	if not sc then
		return nil
	end
	sc.wp = type(sc.wp) == "table" and sc.wp or {}
	sc.leave = type(sc.leave) == "table" and sc.leave or {}
	return sc
end

local function save(player, name, sc)
	store(player):set("s:" .. name, Gerivia.toJson({ wp = sc.wp, leave = sc.leave }))
	local state = Bot.active[player:getId()]
	if state then
		state.caveScript, state.caveIndex, state.caveBlocked = nil, nil, nil
	end
end

local function validName(name)
	if type(name) ~= "string" then
		return nil
	end
	name = name:gsub("^%s+", ""):gsub("%s+$", "")
	if #name < 1 or #name > 30 or name:find('[";\\]') then
		return nil
	end
	return name
end

-- Script ativo (cache no estado do bot)
function Cave.active(player, state)
	if state and state.caveScript then
		return state.caveScript
	end
	local idx = Cave.index(player)
	local sc = Cave.load(player, idx.active)
	if sc and state then
		sc.name = idx.active
		state.caveScript = sc
	end
	return sc
end

-- Mapa ----------------------------------------------------------------------------------

local function contains(list, v)
	for _, x in ipairs(list) do
		if x == v then
			return true
		end
	end
	return false
end

local function tileItems(pos)
	local tile = Tile(pos)
	if not tile then
		return nil, {}
	end
	local out = {}
	local g = tile:getGround()
	if g then
		out[#out + 1] = g
	end
	for _, it in ipairs(tile:getItems() or {}) do
		out[#out + 1] = it
	end
	return tile, out
end

local function ladderIds()
	local ok, ids = pcall(function()
		return Game.getLadderIds()
	end)
	return ok and type(ids) == "table" and ids or {}
end

-- o que há no quadrado: rope, ladder, shovel, floor ou nil
function Cave.detect(pos)
	local tile, items = tileItems(pos)
	if not tile then
		return nil
	end
	if tile.isRopeSpot and tile:isRopeSpot() then
		return "rope"
	end
	local ladders = ladderIds()
	for _, it in ipairs(items) do
		local id = it:getId()
		if id == GRATE or contains(ladders, id) then
			return "ladder"
		end
		if contains(STONE_PILES, id) then
			return "shovel"
		end
	end
	if tile:hasFlag(TILESTATE_FLOORCHANGE) or (TILESTATE_TELEPORT and tile:hasFlag(TILESTATE_TELEPORT)) then
		return "floor"
	end
	return nil
end

local function hasAny(player, ids)
	for _, id in ipairs(ids) do
		if player:getItemCount(id) > 0 then
			return player:getItemById(id, true)
		end
	end
	return nil
end

local function npcNear(player)
	local pos = player:getPosition()
	local r = cfg().npcRange or 4
	for _, c in ipairs(Game.getSpectators(pos, false, false, r, r, r, r) or {}) do
		if c.isNpc and c:isNpc() then
			return c
		end
	end
	return nil
end

local function wpPos(wp)
	return Position(wp.x, wp.y, wp.z)
end

local function dist(a, b)
	return math.max(math.abs(a.x - b.x), math.abs(a.y - b.y))
end

local function dirTo(from, to)
	local dx, dy = to.x - from.x, to.y - from.y
	dx = dx > 0 and 1 or (dx < 0 and -1 or 0)
	dy = dy > 0 and 1 or (dy < 0 and -1 or 0)
	local map = {
		["0,-1"] = DIRECTION_NORTH, ["1,0"] = DIRECTION_EAST, ["0,1"] = DIRECTION_SOUTH, ["-1,0"] = DIRECTION_WEST,
		["-1,1"] = DIRECTION_SOUTHWEST, ["1,1"] = DIRECTION_SOUTHEAST, ["-1,-1"] = DIRECTION_NORTHWEST, ["1,-1"] = DIRECTION_NORTHEAST,
	}
	return map[dx .. "," .. dy]
end

-- Supplies: hora de ir repor? -----------------------------------------------------------

local function mainPotions(s)
	local hp, mp = s.healPotion or "", s.manaPotion or ""
	for _, r in ipairs(Bot.parseHealRules(s.healRules)) do
		if r.kind == "health" and hp == "" then
			hp = r.name
		elseif r.kind == "mana" and mp == "" then
			mp = r.name
		end
	end
	return hp, mp
end

function Cave.needsRefill(player, s, leave)
	leave = leave or {}
	local hp, mp = mainPotions(s)
	local function low(name, min)
		min = tonumber(min) or 0
		return min > 0 and name ~= "" and (Bot.supplyCount(player, name) or 0) < min
	end
	if low(hp, leave.potions) then
		return "poções de vida"
	end
	if low(mp, leave.mana) then
		return "poções de mana"
	end
	local cap = tonumber(leave.cap) or 0
	if cap > 0 and player:getFreeCapacity() / 100 < cap then
		return "capacidade"
	end
	return nil
end

-- Execução -------------------------------------------------------------------------------

local function findLabel(sc, label)
	for i, wp in ipairs(sc.wp) do
		if wp.t == "label" and wp.arg == label then
			return i
		end
	end
	return nil
end

local function nextIndex(sc, i)
	return i % #sc.wp + 1
end

-- ponto mais perto no andar atual, a partir de `from` (andando para a frente)
local function resync(player, sc, from)
	local pos = player:getPosition()
	local n = #sc.wp
	local best, bestD
	for k = 0, n - 1 do
		local i = ((from or 1) - 1 + k) % n + 1
		local wp = sc.wp[i]
		if wp.x and wp.z == pos.z then
			local d = dist(pos, wpPos(wp))
			if d <= 40 and (not bestD or d < bestD) then
				best, bestD = i, d
			end
		end
	end
	return best
end

local function advance(state, sc)
	state.caveIndex = nextIndex(sc, state.caveIndex)
	state.caveStuck, state.caveLastPos, state.caveDug = 0, nil, nil
	state.caveSkips = 0
end

local function block(player, state, sc, text)
	state.caveSkips = (state.caveSkips or 0) + 1
	if state.caveSkips >= (cfg().maxSkips or 3) then
		state.caveBlocked = true
		state.phase = "blocked"
		Bot.alert(player, "route-blocked", "Cavebot parado: " .. text .. " Ajuste o trajeto e religue o bot.", state)
		return
	end
	Bot.alert(player, "route-blocked", "Cavebot: " .. text .. " Pulando para o próximo ponto.", state)
	state.caveIndex = nextIndex(sc, state.caveIndex)
	state.caveStuck, state.caveLastPos = 0, nil
end

-- true enquanto o ponto atual é de "lure" (o bot não escolhe alvo, salvo com vida baixa)
function Bot.caveLuring(player, state, s)
	if s.walkMode ~= "cave" or not state.caveIndex then
		return false
	end
	local sc = Cave.active(player, state)
	local wp = sc and sc.wp[state.caveIndex]
	if not wp or wp.t ~= "lure" then
		return false
	end
	local hp = player:getHealth() * 100 / math.max(1, player:getMaxHealth())
	return hp >= (cfg().lureMinHealth or 50)
end

function Bot.caveActive(s)
	return s.walkMode == "cave"
end

local function moving(player)
	return player.getAutoWalkSize and player:getAutoWalkSize() > 0
end

-- anda até perto de `pos` (mesmo andar); conta tempo parado
local function goTo(player, state, sc, pos, exact)
	local here = player:getPosition()
	local key = here.x .. "," .. here.y .. "," .. here.z
	if state.caveLastPos == key and not moving(player) then
		state.caveStuck = (state.caveStuck or 0) + 1
	else
		state.caveStuck = 0
	end
	state.caveLastPos = key
	if state.caveStuck >= (cfg().stuckTicks or 12) then
		block(player, state, sc, "não conseguiu chegar ao ponto " .. state.caveIndex .. ".")
		return
	end
	if moving(player) then
		return
	end
	if exact and dist(here, pos) == 1 then
		local d = dirTo(here, pos)
		if d and Bot.canStepOn(player, pos) then
			player:move(d)
			return
		end
	end
	if not Bot.walkTowards(player, state, pos) then
		state.caveStuck = (state.caveStuck or 0) + 2
	end
end

function Bot.caveTick(player, state, s)
	local sc = Cave.active(player, state)
	if not sc or #sc.wp == 0 then
		state.phase = "waiting"
		return "stay"
	end
	if state.caveBlocked then
		state.phase = "blocked"
		return "cave"
	end
	local pos = player:getPosition()
	if not state.caveIndex or not sc.wp[state.caveIndex] then
		state.caveIndex = resync(player, sc, 1)
		if not state.caveIndex then
			state.caveBlocked = true
			Bot.alert(player, "route-blocked", "Cavebot: nenhum ponto do trajeto perto deste andar. Vá até o começo da hunt e religue.", state)
			return "cave"
		end
	end
	local wp = sc.wp[state.caveIndex]
	state.phase = "walking"

	-- pontos sem lugar
	if wp.t == "label" then
		advance(state, sc)
		return "cave"
	elseif wp.t == "goto" then
		local i = findLabel(sc, wp.arg)
		if not i then
			block(player, state, sc, "rótulo \"" .. tostring(wp.arg) .. "\" não existe.")
			return "cave"
		end
		state.caveIndex, state.caveStuck, state.caveLastPos = i, 0, nil
		return "cave"
	elseif wp.t == "check" then
		local why = Cave.needsRefill(player, s, sc.leave)
		local i = why and findLabel(sc, wp.arg)
		if why and i then
			Bot.alert(player, "cavebot", "Cavebot: acabando " .. why .. ", indo repor (" .. wp.arg .. ").", state)
			state.caveIndex, state.caveStuck, state.caveLastPos = i, 0, nil
		else
			advance(state, sc)
		end
		return "cave"
	elseif wp.t == "wait" then
		if not state.caveWaitUntil then
			state.caveWaitUntil = nowMs() + math.max(1, math.min(600, tonumber(wp.arg) or 5)) * 1000
		end
		state.phase = "waiting"
		if nowMs() >= state.caveWaitUntil then
			state.caveWaitUntil = nil
			advance(state, sc)
		end
		return "cave"
	end

	local target = wpPos(wp)
	-- andar diferente: depois de trocar de andar o ponto seguinte já está no andar novo;
	-- se não estiver (morte, teleporte), procura o ponto mais perto no andar atual
	if target.z ~= pos.z then
		if (wp.t == "floor" or wp.t == "rope" or wp.t == "ladder" or wp.t == "shovel") and state.caveFromZ and pos.z ~= state.caveFromZ then
			state.caveFromZ = nil
			advance(state, sc)
			return "cave"
		end
		local i = resync(player, sc, state.caveIndex)
		if not i then
			block(player, state, sc, "o ponto " .. state.caveIndex .. " é de outro andar.")
			return "cave"
		end
		state.caveIndex = i
		return "cave"
	end
	local d = dist(pos, target)

	if wp.t == "walk" or wp.t == "lure" then
		if d <= 1 then
			advance(state, sc)
		else
			goTo(player, state, sc, target, false)
		end
	elseif wp.t == "stand" then
		if d == 0 then
			advance(state, sc)
		else
			goTo(player, state, sc, target, true)
		end
	elseif wp.t == "floor" or (wp.t == "shovel" and state.caveDug == state.caveIndex) then
		if d <= 1 then
			state.caveFromZ = pos.z
			local dir = d == 1 and dirTo(pos, target)
			if dir then
				player:move(dir)
			end
			state.caveStuck = (state.caveStuck or 0) + 1
			if state.caveStuck >= (cfg().stuckTicks or 12) then
				block(player, state, sc, "não conseguiu trocar de andar no ponto " .. state.caveIndex .. ".")
			end
		else
			goTo(player, state, sc, target, false)
		end
	elseif wp.t == "rope" or wp.t == "ladder" or wp.t == "shovel" then
		if d > 1 then
			goTo(player, state, sc, target, false)
			return "cave"
		end
		local ok, why = Cave.useSpot(player, wp, target)
		if ok == "dug" then
			state.caveDug = state.caveIndex
		elseif ok then
			state.caveFromZ = pos.z
			advance(state, sc)
		else
			block(player, state, sc, why)
		end
	elseif wp.t == "sell" or wp.t == "buy" or wp.t == "deposit" then
		if d > 1 then
			goTo(player, state, sc, target, false)
			return "cave"
		end
		local ok, why = Cave.trade(player, state, s, wp.t)
		if not ok then
			Bot.alert(player, "cavebot", "Cavebot: " .. why, state)
		end
		advance(state, sc)
	else
		advance(state, sc)
	end
	return "cave"
end

-- corda, escada de mão e pá, como o jogador usando o item
function Cave.useSpot(player, wp, pos)
	local tile, items = tileItems(pos)
	if not tile then
		return false, "o ponto " .. wp.t .. " não existe no mapa."
	end
	if wp.t == "rope" then
		if not (tile.isRopeSpot and tile:isRopeSpot()) then
			return false, "não há lugar de corda no ponto."
		end
		if not hasAny(player, ROPES) then
			return false, "falta uma corda na mochila."
		end
		local up = Position(pos.x, pos.y, pos.z)
		up:moveUpstairs()
		player:teleportTo(up, true)
		return true
	elseif wp.t == "ladder" then
		local ladders = ladderIds()
		for _, it in ipairs(items) do
			local id = it:getId()
			if id == GRATE then
				player:teleportTo(Position(pos.x, pos.y, pos.z + 1), true)
				return true
			elseif contains(ladders, id) then
				local up = Position(pos.x, pos.y, pos.z)
				up:moveUpstairs()
				if player:isPzLocked() and Tile(up) and Tile(up):hasFlag(TILESTATE_PROTECTIONZONE) then
					return false, "você está com PZ e a escada leva para zona protegida."
				end
				player:teleportTo(up, true)
				return true
			end
		end
		return false, "não há escada no ponto."
	elseif wp.t == "shovel" then
		local shovel = hasAny(player, SHOVELS)
		if not shovel then
			return false, "falta uma pá na mochila."
		end
		for _, it in ipairs(items) do
			if contains(STONE_PILES, it:getId()) then
				if onUseShovel then
					local ok = pcall(onUseShovel, player, shovel, shovel:getPosition(), it, pos, false)
					if ok then
						return "dug"
					end
				end
				return false, "não conseguiu cavar."
			end
		end
		-- já aberto (outro jogador cavou): desce direto
		if tile:hasFlag(TILESTATE_FLOORCHANGE) then
			return "dug"
		end
		return false, "não há buraco para cavar no ponto."
	end
	return false, "ponto desconhecido."
end

function Cave.trade(player, state, s, kind)
	if not cfg().tradeForAll and not player:isVip() then
		return false, "vender e comprar no NPC é benefício VIP."
	end
	if not npcNear(player) then
		return false, "nenhum NPC perto do ponto de " .. (kind == "sell" and "venda" or (kind == "buy" and "compra" or "depósito")) .. "."
	end
	if kind == "sell" then
		local earned = Bot.sellLoot(player, s)
		state.lootValue = (state.lootValue or 0) + earned
		return true
	elseif kind == "buy" then
		state.suppliesSpent = (state.suppliesSpent or 0) + Bot.refill(player, s, state)
		return true
	else
		local money = player.getMoney and player:getMoney() or 0
		if money > 0 and player.depositMoney then
			player:depositMoney(money)
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Depositou %d gp no banco.", money))
		end
		return true
	end
end

-- Painel (opcode 201): {"a":"cave_*"} -----------------------------------------------------

function Cave.message(player)
	local idx = Cave.index(player)
	local sc = Cave.load(player, idx.active)
	local state = Bot.active[player:getId()]
	return {
		t = "cavebot",
		names = idx.names,
		active = idx.active,
		wp = sc and sc.wp or {},
		leave = sc and sc.leave or {},
		current = state and state.caveIndex or nil,
		blocked = state and state.caveBlocked or nil,
		maxWaypoints = cfg().maxWaypoints or 150,
		maxScripts = cfg().maxScripts or 10,
	}
end

local DIRS = { here = { 0, 0 }, n = { 0, -1 }, s = { 0, 1 }, e = { 1, 0 }, w = { -1, 0 } }

function Cave.handle(player, msg)
	local a = msg.a
	local idx = Cave.index(player)
	if a == "cave_list" then
		return true
	elseif a == "cave_new" then
		local name = validName(msg.name)
		if not name then
			return false, "Nome inválido (1 a 30 letras)."
		end
		if contains(idx.names, name) then
			return false, "Já existe uma hunt com esse nome."
		end
		if #idx.names >= (cfg().maxScripts or 10) then
			return false, "Máximo de " .. (cfg().maxScripts or 10) .. " hunts salvas."
		end
		idx.names[#idx.names + 1] = name
		idx.active = name
		saveIndex(player, idx)
		save(player, name, { wp = {}, leave = { potions = 0, mana = 0, cap = 0 } })
		return true
	elseif a == "cave_select" then
		if msg.name == "" then
			idx.active = ""
		elseif not contains(idx.names, msg.name) then
			return false, "Hunt desconhecida."
		else
			idx.active = msg.name
		end
		saveIndex(player, idx)
		local state = Bot.active[player:getId()]
		if state then
			state.caveScript, state.caveIndex, state.caveBlocked = nil, nil, nil
		end
		return true
	elseif a == "cave_delete" then
		for i, n in ipairs(idx.names) do
			if n == msg.name then
				table.remove(idx.names, i)
				store(player):remove("s:" .. n)
				if idx.active == n then
					idx.active = ""
				end
				saveIndex(player, idx)
				return true
			end
		end
		return false, "Hunt desconhecida."
	end

	local sc = Cave.load(player, idx.active)
	if not sc then
		return false, "Crie ou escolha uma hunt salva primeiro."
	end
	local max = cfg().maxWaypoints or 150
	if a == "cave_add" then
		local t = msg.kind
		if not TYPES[t] then
			return false, "Tipo de ponto inválido."
		end
		if #sc.wp >= max then
			return false, "Máximo de " .. max .. " pontos."
		end
		local wp = { t = t }
		if t == "label" or t == "goto" or t == "check" then
			local label = validName(msg.arg)
			if not label then
				return false, "Escreva o nome do rótulo."
			end
			wp.arg = label
		elseif t == "wait" then
			wp.arg = math.max(1, math.min(600, math.floor(tonumber(msg.arg) or 5)))
		else
			local off = DIRS[msg.dir or "here"]
			if not off then
				return false, "Direção inválida."
			end
			local p = player:getPosition()
			wp.x, wp.y, wp.z = p.x + off[1], p.y + off[2], p.z
			if t == "floor" then
				-- troca de andar: o servidor descobre se é escada, buraco, corda, escada de mão ou pá
				local found = Cave.detect(Position(wp.x, wp.y, wp.z))
				if not found then
					return false, "Não achei escada, buraco, corda, escada de mão ou pedra para cavar nesse quadrado."
				end
				wp.t = found
			end
		end
		local at = tonumber(msg.at)
		if at and at >= 1 and at <= #sc.wp then
			table.insert(sc.wp, math.floor(at), wp)
		else
			sc.wp[#sc.wp + 1] = wp
		end
	elseif a == "cave_remove" then
		local i = tonumber(msg.index)
		if not i or not sc.wp[i] then
			return false, "Ponto inexistente."
		end
		table.remove(sc.wp, i)
	elseif a == "cave_move" then
		local i, d = tonumber(msg.index), tonumber(msg.delta)
		local j = i and d and i + d
		if not i or not sc.wp[i] or not j or not sc.wp[j] then
			return false, "Ponto inexistente."
		end
		sc.wp[i], sc.wp[j] = sc.wp[j], sc.wp[i]
	elseif a == "cave_clear" then
		sc.wp = {}
	elseif a == "cave_leave" then
		local function n(v, top)
			v = tonumber(v)
			return v and math.max(0, math.min(top, math.floor(v))) or 0
		end
		sc.leave = { potions = n(msg.potions, 2000), mana = n(msg.mana, 2000), cap = n(msg.cap, 100000) }
	elseif a == "cave_start" then
		-- começa a partir de um ponto (ex.: o rótulo "hunt")
		local state = Bot.active[player:getId()]
		local i = tonumber(msg.index)
		if state and i and sc.wp[i] then
			state.caveIndex, state.caveBlocked, state.caveStuck, state.caveSkips = i, nil, 0, 0
		end
		return true
	else
		return false, "Ação desconhecida."
	end
	save(player, idx.active, sc)
	return true
end
