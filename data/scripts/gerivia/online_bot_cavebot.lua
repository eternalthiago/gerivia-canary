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
--   npc    fala com o NPC mais perto as frases de lines (ex.: "hi", "trade"), uma a cada talkMs
--   travel viaja de barco ou carpete: fala "hi", arg (cidade) e "yes" e confere se viajou
--   withdraw saca arg gp do banco para a mochila
-- Assistentes do painel (07/12/2026): buy pode trazer items = {{n=nome,q=manter}} e sell, items =
-- {nomes}; sem lista valem as da aba VIP. Antes de negociar o bot fala "hi" e "trade" com o NPC.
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
	npc = true, travel = true, withdraw = true,
}
-- pontos em que o bot fala com o NPC antes de agir
local TALKS = { npc = true, travel = true, sell = true, buy = true, deposit = true, withdraw = true }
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
	local json = Gerivia.toJson({ wp = sc.wp, leave = sc.leave })
	-- Gerivia.fromJson não lê mais que 8 KB: acima disso a hunt não carregaria
	if #json > (cfg().maxBytes or 8000) then
		return false, "A hunt ficou grande demais. Apague alguns pontos."
	end
	store(player):set("s:" .. name, json)
	local state = Bot.active[player:getId()]
	if state then
		state.caveScript, state.caveIndex, state.caveBlocked = nil, nil, nil
		state.caveTalk = nil
	end
	return true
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

-- fala para o NPC: letras, números, espaço e ' - . , ! ? (ex.: "Ab'Dendriel", "deposit all")
local function validLine(text)
	if type(text) ~= "string" then
		return nil
	end
	text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
	if #text < 1 or #text > (cfg().maxLineLength or 30) or not text:find("^[%w '%-%.,!%?]+$") then
		return nil
	end
	return text
end
Cave.validLine = validLine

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

-- NPC mais perto (até npcRange)
local function npcNear(player)
	local pos = player:getPosition()
	local r = cfg().npcRange or 4
	local best, bestD
	for _, c in ipairs(Game.getSpectators(pos, false, false, r, r, r, r) or {}) do
		if c.isNpc and c:isNpc() then
			local cp = c.getPosition and c:getPosition()
			local d = cp and math.max(math.abs(cp.x - pos.x), math.abs(cp.y - pos.y)) or r
			if not bestD or d < bestD then
				best, bestD = c, d
			end
		end
	end
	return best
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

	-- conversa com o NPC em andamento: segue mesmo depois que a viagem levou o personagem
	local talk = state.caveTalk
	if talk and talk.index == state.caveIndex then
		return Cave.talkTick(player, state, s, sc, wp, talk)
	end
	state.caveTalk = nil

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
	elseif TALKS[wp.t] then
		if d > 1 then
			goTo(player, state, sc, target, false)
			return "cave"
		end
		return Cave.startTalk(player, state, s, sc, wp)
	else
		advance(state, sc)
	end
	return "cave"
end

-- Conversa com o NPC ---------------------------------------------------------------------

local TALK_WHAT = { sell = "venda", buy = "compra", deposit = "depósito", withdraw = "saque", travel = "viagem", npc = "conversa" }

local function talkLines(wp)
	if wp.t == "npc" then
		return type(wp.lines) == "table" and wp.lines or {}
	elseif wp.t == "travel" then
		return { "hi", tostring(wp.arg or ""), "yes" }
	elseif wp.t == "sell" or wp.t == "buy" then
		return { "hi", "trade" }
	end
	return { "hi" }
end

local function stop(player, state, text)
	state.caveBlocked = true
	state.phase = "blocked"
	Bot.alert(player, "route-blocked", "Cavebot parado: " .. text .. " Ajuste o trajeto e religue o bot.", state)
end

function Cave.startTalk(player, state, s, sc, wp)
	local npc = npcNear(player)
	if not npc then
		if wp.t == "travel" then
			stop(player, state, "nenhum NPC perto do ponto de viagem.")
		else
			Bot.alert(player, "cavebot", "Cavebot: nenhum NPC perto do ponto de " .. TALK_WHAT[wp.t] .. ".", state)
			advance(state, sc)
		end
		return "cave"
	end
	local pos = player:getPosition()
	state.caveTalk = { index = state.caveIndex, step = 1, at = 0, npc = npc:getId(), from = { x = pos.x, y = pos.y, z = pos.z } }
	return Cave.talkTick(player, state, s, sc, wp, state.caveTalk)
end

-- uma fala a cada talkMs; depois da última, espera mais talkMs e conclui o ponto
function Cave.talkTick(player, state, s, sc, wp, talk)
	if nowMs() < talk.at then
		return "cave"
	end
	local lines = talkLines(wp)
	if talk.step <= #lines then
		local npc = Creature(talk.npc)
		if npc then
			-- só o NPC ouve, como no canal do NPC
			player:say(lines[talk.step], TALKTYPE_PRIVATE_PN, false, npc)
		end
		talk.step = talk.step + 1
		talk.at = nowMs() + (cfg().talkMs or 1500)
		return "cave"
	end
	state.caveTalk = nil
	if wp.t == "travel" then
		local pos = player:getPosition()
		if pos.z ~= talk.from.z or dist(pos, talk.from) >= 10 then
			Bot.alert(player, "cavebot", "Cavebot: viajou para " .. tostring(wp.arg) .. ".", state)
			state.caveFromZ = nil
			advance(state, sc)
		else
			stop(player, state, "não viajou para " .. tostring(wp.arg) .. ". Confira o nome da cidade, o gold no banco e se está sem PZ.")
		end
	elseif wp.t == "npc" then
		advance(state, sc)
	else
		local ok, why = Cave.trade(player, state, s, wp.t, wp)
		if not ok then
			Bot.alert(player, "cavebot", "Cavebot: " .. why, state)
		end
		-- a compra é feita pelo servidor: fecha a janela de loja que o "trade" abriu
		local npc = (wp.t == "sell" or wp.t == "buy") and Creature(talk.npc)
		if npc and npc.closeShopWindow then
			pcall(npc.closeShopWindow, npc, player)
		end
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

-- lista própria do ponto (assistente) por cima das configurações do bot
local function withList(s, fields)
	return setmetatable(fields, { __index = s })
end

function Cave.trade(player, state, s, kind, wp)
	wp = wp or {}
	if (kind == "sell" or kind == "buy") and not cfg().tradeForAll and not player:isVip() then
		return false, "vender e comprar no NPC é benefício VIP."
	end
	if not npcNear(player) then
		return false, "nenhum NPC perto do ponto de " .. TALK_WHAT[kind] .. "."
	end
	if kind == "sell" then
		if type(wp.items) == "table" and #wp.items > 0 then
			s = withList(s, { sellMode = "list", sellList = table.concat(wp.items, ";") })
		end
		local earned = Bot.sellLoot(player, s)
		state.lootValue = (state.lootValue or 0) + earned
		return true
	elseif kind == "buy" then
		if type(wp.items) == "table" and #wp.items > 0 then
			local targets = {}
			for _, e in ipairs(wp.items) do
				targets[e.n] = e.q
			end
			s = withList(s, { refillList = Bot.encodeRefill(targets) })
		end
		state.suppliesSpent = (state.suppliesSpent or 0) + Bot.refill(player, s, state)
		return true
	elseif kind == "withdraw" then
		local amount = tonumber(wp.arg) or 0
		if amount <= 0 then
			return true
		end
		if player:getBankBalance() < amount then
			return false, string.format("saldo no banco menor que %d gp para sacar.", amount)
		end
		local before = player:getMoney()
		if not player:withdrawMoney(amount) then
			return false, "não conseguiu sacar (mochila cheia?)."
		end
		-- com a mochila cheia o banco entrega só uma parte e devolve o resto ao saldo
		local got = math.max(0, player:getMoney() - before)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Sacou %d gp do banco.", got))
		if got < amount then
			return false, string.format("sacou só %d de %d gp (mochila cheia?).", got, amount)
		end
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
	local buy, sell = Cave.wizardLists(player)
	return {
		t = "cavebot",
		buyItems = buy,
		sellItems = sell,
		maxLines = cfg().maxLines or 6,
		maxBuyItems = cfg().maxBuyItems or 8,
		maxSellItems = cfg().maxSellItems or 20,
		maxWithdraw = cfg().maxWithdraw or 10000000,
		talkMs = cfg().talkMs or 1500,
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

-- Assistentes: falas, cidade, saque e listas de compra/venda, tudo conferido aqui
function Cave.wizardArgs(player, t, msg, wp)
	if t == "npc" then
		local lines = type(msg.lines) == "table" and msg.lines or {}
		local maxLines = cfg().maxLines or 6
		if #lines < 1 or #lines > maxLines then
			return false, "Escreva de 1 a " .. maxLines .. " falas."
		end
		wp.lines = {}
		for i = 1, #lines do
			local line = validLine(lines[i])
			if not line then
				return false, "Fala inválida: use letras e números, até " .. (cfg().maxLineLength or 30) .. "."
			end
			wp.lines[i] = line
		end
	elseif t == "travel" then
		local city = validLine(msg.arg)
		if not city then
			return false, "Escolha a cidade."
		end
		wp.arg = city
	elseif t == "withdraw" then
		local amount = math.floor(tonumber(msg.arg) or 0)
		local top = cfg().maxWithdraw or 10000000
		if amount ~= amount or amount < 1 or amount > top then
			return false, "Valor do saque de 1 a " .. top .. " gp."
		end
		wp.arg = amount
	elseif t == "buy" and msg.items ~= nil then
		local items = type(msg.items) == "table" and msg.items or {}
		local maxItems = cfg().maxBuyItems or 8
		if #items < 1 or #items > maxItems then
			return false, "Escolha de 1 a " .. maxItems .. " itens para comprar."
		end
		local seen = {}
		wp.items = {}
		local top = (Gerivia.BotConfig.vip or {}).maxRefillPerItem or 1000
		for _, e in ipairs(items) do
			local name = type(e) == "table" and type(e.n) == "string" and e.n:lower() or nil
			local q = type(e) == "table" and tonumber(e.q)
			if not name or not Bot.catalogEntry(name) then
				return false, "Item fora da lista de compra."
			end
			if not q or q ~= q or q < 1 or q > top then
				return false, "Quantidade de 1 a " .. top .. "."
			end
			if not seen[name] then
				seen[name] = true
				wp.items[#wp.items + 1] = { n = name, q = math.floor(q) }
			end
		end
	elseif t == "sell" and msg.items ~= nil then
		local items = type(msg.items) == "table" and msg.items or {}
		local maxItems = cfg().maxSellItems or 20
		if #items < 1 or #items > maxItems then
			return false, "Escolha de 1 a " .. maxItems .. " itens para vender."
		end
		local index = Bot.sellIndex()
		local seen = {}
		wp.items = {}
		for _, name in ipairs(items) do
			name = type(name) == "string" and name:lower() or nil
			if not name or not index[name] then
				return false, "Item sem preço de venda."
			end
			if not seen[name] then
				seen[name] = true
				wp.items[#wp.items + 1] = name
			end
		end
	end
	return true
end

-- o que o painel oferece nos assistentes de compra e venda
function Cave.wizardLists(player)
	local buy, sell = {}, {}
	for _, e in ipairs(Bot.usableSupplies(player)) do
		buy[#buy + 1] = e.item
	end
	for _, e in ipairs(Bot.sellableInBackpack(player, cfg().maxSellOptions or 30)) do
		local it = e.item or e[1]
		if type(it) == "string" then
			sell[#sell + 1] = it
		end
	end
	return buy, sell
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
			local ok, err = Cave.wizardArgs(player, t, msg, wp)
			if not ok then
				return false, err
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
	elseif a == "cave_city" then
		-- assistente "ida e volta da cidade": fecha a volta da hunt e abre o trecho da cidade
		local city = validName(msg.arg == nil and "cidade" or msg.arg)
		if not city or city == "hunt" then
			return false, "Escolha outro nome para o rótulo da cidade."
		end
		if findLabel(sc, city) then
			return false, "Já existe o rótulo " .. city .. "."
		end
		-- regras de volta vêm junto (o painel não espera o envio atrasado dos contadores)
		if msg.potions ~= nil or msg.mana ~= nil or msg.cap ~= nil then
			local function n(v, top)
				v = tonumber(v)
				return v and v == v and math.max(0, math.min(top, math.floor(v))) or 0
			end
			sc.leave = { potions = n(msg.potions, 2000), mana = n(msg.mana, 2000), cap = n(msg.cap, 100000) }
		end
		local lv = sc.leave or {}
		if (tonumber(lv.potions) or 0) <= 0 and (tonumber(lv.mana) or 0) <= 0 and (tonumber(lv.cap) or 0) <= 0 then
			return false, "Escolha quando voltar: poções de vida, de mana ou capacidade."
		end
		local hasHunt = findLabel(sc, "hunt") ~= nil
		if #sc.wp + (hasHunt and 3 or 4) > max then
			return false, "Máximo de " .. max .. " pontos."
		end
		if not hasHunt then
			table.insert(sc.wp, 1, { t = "label", arg = "hunt" })
		end
		sc.wp[#sc.wp + 1] = { t = "check", arg = city }
		sc.wp[#sc.wp + 1] = { t = "goto", arg = "hunt" }
		sc.wp[#sc.wp + 1] = { t = "label", arg = city }
	else
		return false, "Ação desconhecida."
	end
	return save(player, idx.active, sc)
end
