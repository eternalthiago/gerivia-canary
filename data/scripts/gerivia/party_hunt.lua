-- Gerivia: hunt em party com o bot online (14/12, Thiago).
-- O líder da party (VIP) escolhe uma hunt dedicada e chama a party. Quem aceita entra com ele numa
-- sala só da party (mais monstros conforme o tamanho do grupo) e o bot de cada um assume o papel da
-- vocação:
--   knight  = tanque: anda a sala, segura os monstros e usa exeta res quando um vira para outro membro
--   druid   = curandeiro: segue o líder e cura quem cair (exura sio), ataca quando todos estão bem
--   sorcerer / paladin / monk = dano: seguem o líder e atacam o alvo dele
-- A XP é compartilhada. No fim, o loot e os gastos são divididos igual entre quem terminou junto:
-- o resultado de cada um é a variação do banco durante a hunt (venda de loot menos reposição).
-- Quem sai antes fica com o próprio resultado.
-- Reaproveita as funções de grupo do bot (online_bot_war.lua: líder, seguir, combo, curar amigo)
-- por cima da configuração do jogador, sem PvP.

Gerivia = Gerivia or {}
Gerivia.PartyHunt = Gerivia.PartyHunt or { groups = {}, invites = {}, byMember = {} }
local P = Gerivia.PartyHunt

local function baseVoc(c)
	local v = c and c:getVocation()
	return v and v.getBaseId and v:getBaseId() or 0
end


local function cfg()
	return Gerivia.Config.party
end

-- Papel de quem recebe cura na party: jogador pelo grupo; mercenário (monstro, sem getGuid) pelo
-- nome (17/12: paladina só com mercenários travava o bot inteiro com erro em getGuid).
local function roleOf(group, f)
	if f.isPlayer and not f:isPlayer() then
		local name = f.getName and f:getName() or ""
		for role, n in pairs(Gerivia.Mercs and Gerivia.Mercs.NAMES or {}) do
			if n == name then
				return role
			end
		end
		return nil
	end
	local m = group and group.members[f:getGuid()]
	return m and m.role or nil
end

local function bot()
	return Gerivia.Bot
end

local function nowMs()
	return systemTime and systemTime() or os.time() * 1000
end

-- 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk (ids base do Canary)
P.ROLES = { [1] = "damage", [2] = "healer", [3] = "damage", [4] = "tank", [9] = "melee" }
P.ROLE_NAMES = { tank = "puxa e segura os monstros", healer = "cura a party", damage = "ataca o alvo do líder", melee = "ataca colado no tanque" }

function P.role(player)
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	if base == 0 and voc and voc.getId then
		base = voc:getId()
	end
	return P.ROLES[base] or "damage"
end

function P.partyMembers(player)
	local party = player:getParty()
	if not party then
		return nil
	end
	local list, seen = {}, {}
	local function add(p)
		if p and not seen[p:getGuid()] then
			seen[p:getGuid()] = true
			list[#list + 1] = p
		end
	end
	add(party:getLeader())
	for _, m in ipairs(party:getMembers() or {}) do
		add(m)
	end
	return list
end

local function huntById(id)
	for _, h in ipairs(Gerivia.PrivateHuntConfig and Gerivia.PrivateHuntConfig.hunts or {}) do
		if h.id == id then
			return h
		end
	end
	return nil
end

local function inPz(player)
	local tile = player:getTile()
	return tile ~= nil and tile:hasFlag(TILESTATE_PROTECTIONZONE) and not player:isPzLocked()
end

local function msg(player, text)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Party] " .. text)
end

-- Hunts que a party pode chamar: as dedicadas cujo nível mínimo cabe no menor nível da party.
function P.huntsFor(leader)
	local members = P.partyMembers(leader) or { leader }
	local minLevel = math.huge
	for _, m in ipairs(members) do
		minLevel = math.min(minLevel, m:getLevel())
	end
	local out = {}
	-- primeiro as hunts de party (salas maiores), depois as dedicadas de sempre
	for _, list in ipairs({ Gerivia.privateHuntsForMenu(true), Gerivia.privateHuntsForMenu() }) do
		for _, h in ipairs(list) do
			if #h.rooms > 0 and h.minLevel - P.levelAllowance(leader) <= minLevel then
				out[#out + 1] = h
			end
		end
	end
	return out, minLevel
end

-- Com mercenários (o líder VIP com a opção ligada) a party entra até alguns níveis abaixo.
function P.levelAllowance(leader)
	return Gerivia.Mercs and Gerivia.Mercs.levelAllowance(leader) or 0
end

-- 15/12 (Thiago: "e se na hunt em party eu for caçar sozinho? com os mercenários"): sem party (ou
-- sozinho nela), VIP e com os mercenários ligados, o líder entra sozinho e eles fazem os outros papéis.
function P.soloWithMercs(leader)
	if cfg().soloWithMercs == false then
		return false
	end
	local party = leader:getParty()
	if party and #(P.partyMembers(leader) or {}) > 1 then
		return false
	end
	return Gerivia.Mercs ~= nil and Gerivia.Mercs.wants(leader)
end

-- Convite --------------------------------------------------------------------------------

function P.canCall(leader, huntId)
	if not cfg().enabled then
		return false, "Hunt em party desligada no servidor."
	end
	local party = leader:getParty()
	local solo = P.soloWithMercs(leader)
	if not solo and (not party or party:getLeader():getGuid() ~= leader:getGuid()) then
		return false, "Só o líder da party pode chamar a hunt em party."
	end
	if not leader:isVip() then
		return false, "Hunt em party usa as hunts dedicadas: o líder precisa ser VIP."
	end
	if P.groups[leader:getGuid()] or P.invites[leader:getGuid()] then
		return false, "Sua party já está numa hunt em party (ou esperando respostas)."
	end
	local h = huntById(huntId)
	if not h then
		return false, "Hunt desconhecida."
	end
	local members = solo and { leader } or P.partyMembers(leader)
	-- fase de teste: só contas liberadas (Gerivia.PartyAccess)
	local Access = Gerivia.PartyAccess
	if Access then
		for _, m in ipairs(members) do
			if not Access.allowed(m) then
				return false, m:getGuid() == leader:getGuid() and "A hunt em party ainda está em teste e não está liberada para a sua conta."
					or string.format("A hunt em party ainda está em teste e não está liberada para %s.", m:getName())
			end
		end
	end
	-- todos VIP (15/12, Thiago): cada um repõe pelo banco para manter a hunt
	for _, m in ipairs(members) do
		if m:getGuid() ~= leader:getGuid() and not m:isVip() then
			return false, string.format("Na hunt em party todos precisam ser VIP (a reposição automática mantém a hunt). %s não é VIP.", m:getName())
		end
	end
	if #members < cfg().minMembers and not solo then
		return false, "Chame pelo menos mais um jogador para a party (ou ligue os mercenários para ir sozinho)."
	end
	if #members > cfg().maxMembers then
		return false, string.format("A hunt em party aceita até %d jogadores.", cfg().maxMembers)
	end
	-- toda party precisa de druida: a cura rápida da party é dele (14/12, Thiago)
	if cfg().requireDruid ~= false and not solo then
		local druid = false
		for _, m in ipairs(members) do
			druid = druid or baseVoc(m) == 2
		end
		if not druid then
			return false, "A hunt em party precisa de um druida na party: é ele que cura o grupo."
		end
	end
	local below = P.levelAllowance(leader)
	for _, m in ipairs(members) do
		if m:getLevel() < h.minLevel - below then
			return false, string.format("%s precisa de nível %d para %s.", m:getName(), h.minLevel, h.name)
		end
	end
	return true, nil, h, members, solo
end

function P.call(leader, huntId)
	local ok, err, h, members, solo = P.canCall(leader, huntId)
	if not ok then
		return false, err
	end
	local inv = { huntId = h.id, huntName = h.name, answers = { [leader:getGuid()] = true }, members = {}, session = (P.counter or 0) + 1, solo = solo or nil }
	P.counter = inv.session
	for _, m in ipairs(members) do
		inv.members[#inv.members + 1] = m:getGuid()
	end
	P.invites[leader:getGuid()] = inv
	for _, m in ipairs(members) do
		if m:getGuid() ~= leader:getGuid() then
			local Hud = Gerivia.BotHud
			local wizard = Hud and Hud.partyWizard and Hud.partyWizard(m, { mode = "invite", hunt = h.id, name = h.name, minLevel = h.minLevel,
				leader = leader:getGuid(), leaderName = leader:getName(), role = P.ROLE_NAMES[P.role(m)], seconds = cfg().inviteSeconds })
			if not wizard and Gerivia.Menu and Gerivia.Menu.partyInvite then
				Gerivia.Menu.partyInvite(m, leader:getName(), leader:getGuid(), h, P.role(m))
			end
		end
	end
	if solo then
		-- sozinho: começa já, os mercenários entram no lugar da party
		P.launch(leader:getGuid(), inv.session)
		return true
	end
	if Gerivia.PartyLobby then
		Gerivia.PartyLobby.push(leader:getGuid())
	end
	msg(leader, string.format("Convite enviado: %s. A hunt começa quando todos responderem (até %d s).", h.name, cfg().inviteSeconds))
	addEvent(P.launch, cfg().inviteSeconds * 1000, leader:getGuid(), inv.session)
	return true
end

function P.answer(player, leaderGuid, yes)
	local inv = P.invites[leaderGuid]
	if not inv then
		return msg(player, "Esse convite já terminou.")
	end
	if yes and not player:isVip() then
		msg(player, "Na hunt em party todos precisam ser VIP: a reposição automática mantém a hunt.")
		yes = false
	end
	inv.answers[player:getGuid()] = yes and true or false
	local leader = Player(leaderGuid)
	if leader then
		msg(leader, string.format("%s %s.", player:getName(), yes and "aceitou" or "recusou"))
	end
	-- sala de espera (party_lobby.lua): todos veem quem já está pronto
	if Gerivia.PartyLobby then
		Gerivia.PartyLobby.push(leaderGuid)
	end
	for _, guid in ipairs(inv.members) do
		if inv.answers[guid] == nil then
			return
		end
	end
	P.launch(leaderGuid, inv.session)
end

-- Começa a hunt com quem aceitou e está em zona protegida.
-- chamada que terminou (começou, faltou gente, tempo acabou): a sala de espera de todos sai do
-- "chamando" (party_lobby.lua)
function P.launch(leaderGuid, session)
	local r = { P.launchCall(leaderGuid, session) }
	if Gerivia.PartyLobby then
		Gerivia.PartyLobby.push(leaderGuid)
	end
	return unpack(r)
end

function P.launchCall(leaderGuid, session)
	local inv = P.invites[leaderGuid]
	if not inv or inv.session ~= session then
		return
	end
	P.invites[leaderGuid] = nil
	local leader = Player(leaderGuid)
	if not leader then
		return
	end
	local Bot = bot()
	local going = {}
	for _, guid in ipairs(inv.members) do
		local m = Player(guid)
		if m and inv.answers[guid] then
			if not inPz(m) then
				msg(m, "Você precisa estar no templo ou no depot (zona protegida) para entrar na hunt em party.")
				if guid ~= leaderGuid then msg(leader, m:getName() .. " ficou de fora: não estava em zona protegida.") end
			elseif m:getParty() ~= leader:getParty() then
				msg(leader, m:getName() .. " ficou de fora: saiu da party.")
			else
				going[#going + 1] = m
			end
		end
	end
	if (#going < cfg().minMembers and not (inv.solo and #going == 1)) or not going[1] or going[1]:getGuid() ~= leaderGuid then
		msg(leader, "A hunt em party não começou: faltou gente (ou o líder não estava em zona protegida).")
		return
	end
	if cfg().requireDruid ~= false and not inv.solo then
		local druid = false
		for _, m in ipairs(going) do
			druid = druid or baseVoc(m) == 2
		end
		if not druid then
			for _, m in ipairs(going) do
				msg(m, "A hunt em party não começou: o druida não entrou, e sem ele ninguém cura a party.")
			end
			return
		end
	end
	for _, m in ipairs(going) do
		if Bot and Bot.active[m:getId()] then
			Bot.stop(m, "hunt em party")
		end
	end
	local PH = Gerivia.PrivateHunt
	local room, err = PH.enter(leader, inv.huntId, false, true)
	if not room then
		msg(leader, "A hunt em party não começou: " .. tostring(err))
		return
	end
	local entry = PH.rooms[room.key]
	if entry then
		local spawns = PH.spawnTotal and PH.spawnTotal(entry) or #entry.room.spawns
		local cap = (cfg().maxMonstersHunt or {})[inv.huntId or ""] or cfg().maxMonsters or spawns
		entry.count = math.min(spawns, cap, math.ceil((entry.count or spawns) * (1 + cfg().extraPerMember * (#going - 1))))
		entry.party = leaderGuid
		entry.groupSize = #going -- 18/12: trocar a dificuldade mantém os monstros a mais da party
	end
	local group = { leaderGuid = leaderGuid, huntId = inv.huntId, huntName = inv.huntName, room = room, members = {}, order = {}, startedAt = os.time() }
	group.barrier = P.barrierRune(inv.huntId)
	P.groups[leaderGuid] = group
	if Gerivia.PartyLobby then
		Gerivia.PartyLobby.push(leaderGuid) -- started: o assistente fecha
	end
	local party = leader:getParty()
	if party and party.setSharedExperience then
		party:setSharedExperience(true)
	end
	-- PH.enter devolve { key, route, ... } (sem a entrada): os outros vão para onde o líder chegou
	local entryPos = entry and entry.room and entry.room.entry or leader:getPosition()
	-- formação: tanque na frente (lado dos monstros), paladino no meio, magos atrás; a rota do
	-- líder fica só no lado da frente
	local formation = not group.barrier and entry and entry.spawnMap
	group.formation = formation and true or nil
	if formation then
		group.anchor = Position(entryPos.x + (cfg().tankFront or 3), entryPos.y, entryPos.z)
		group.maxAnchorX = entryPos.x + (cfg().tankFront or 3) + (cfg().anchorSlack or 1)
		group.homeAnchor = group.anchor -- posição original: o bloco volta para cá sempre que der
		group.face = { 1, 0 }
	end
	if formation then
		local front = {}
		for _, rp in ipairs(room.route or {}) do
			if rp.x >= entryPos.x then
				front[#front + 1] = rp
			end
		end
		if #front > 0 then
			room.route = front
			group.route = front
		end
	end
	for i, m in ipairs(going) do
		local role = P.role(m)
		if i > 1 or formation then
			local dx = formation and P.formationOffset(m, role, i) or 0
			local dest = Position(entryPos.x + dx, entryPos.y + (formation and role ~= "tank" and ((i % 2 == 0) and -1 or 1) or 0), entryPos.z)
			if not (formation and m:teleportTo(dest)) then
				m:teleportTo(entryPos)
			end
		end
		group.members[m:getGuid()] = { name = m:getName(), role = role, startBank = m:getBankBalance(), startExp = m:getExperience(), joinedAt = os.time(), lastActive = os.time() }
		if (role == "damage" or role == "healer") and baseVoc(m) ~= 3 then
			group.mageCount = (group.mageCount or 0) + 1
			group.members[m:getGuid()].diag = group.mageCount -- 1 = mais perto, 2 = um atrás na diagonal
		end
		group.order[#group.order + 1] = m:getGuid()
		P.byMember[m:getGuid()] = leaderGuid
	end
	-- 19/12 (Thiago: "na hunt em party, os outros 3 andam e o meu fica parado"): a forma��o gira em
	-- volta do tanque jogador (lugares, isca, �ncora). Sem tanque jogador (sozinho com mercen�rios,
	-- ou o tanque � o mercen�rio) ningu�m tinha lugar e o l�der n�o andava: fica a party normal, o
	-- l�der ca�a pela rota e os outros (e os mercen�rios) o seguem.
	P.formationNeedsTank(group)
	entryPos:sendMagicEffect(CONST_ME_TELEPORT)
	for _, m in ipairs(going) do
		local ok, startErr = Bot.start(m, { party = { leaderGuid = leaderGuid, leaderName = leader:getName(), role = group.members[m:getGuid()].role, room = room } })
		if not ok then
			msg(m, "Seu bot não ligou: " .. tostring(startErr))
			P.memberLeft(m, "bot não ligou")
		else
			local role = group.members[m:getGuid()].role
			local extra = ""
			if group.barrier and (role == "damage" or role == "healer") then
				extra = m:getItemCount(group.barrier.id) > 0 and string.format(" Os monstros daqui não atravessam field: jogue %s em volta da party (o bot faz isso).", group.barrier.name)
					or string.format(" Leve %s: os monstros daqui não atravessam field e o bot fecha a party com elas.", group.barrier.name)
			end
			if role == "tank" and cfg().challengeVocations and not cfg().challengeVocations[m:getVocation():getId()] then
				extra = extra .. " Sem a promoção o bot não usa exeta res e os monstros podem ir atrás da party."
			end
			msg(m, string.format("Hunt em party em %s. Seu papel: %s.%s", inv.huntName, P.ROLE_NAMES[role], extra))
		end
	end
	-- mercenários do líder completam os papéis que faltam
	local Mercs = Gerivia.Mercs
	if Mercs and Mercs.wants(leader) and Bot.active[leader:getId()] then
		local roles, guids = {}, {}
		for guid, m in pairs(group.members) do
			local p = Player(guid)
			roles[p and Mercs.vocRole and Mercs.vocRole(p) or m.role] = true -- 18/12: pela vocação (4 profissões)
			guids[#guids + 1] = guid
		end
		local e = Mercs.summon(leader, roles, guids)
		group.mercs = e ~= nil
		-- 18/12 (Thiago: "a hunt tem que valer a pena pela quantidade de monstros mortos"): cada
		-- mercenário conta como um membro a mais nos monstros da sala
		if e and PH.setGroupSize and PH.rooms[room.key] then
			PH.setGroupSize(PH.rooms[room.key], #going + Mercs.count(e))
		end
	end
	return true
end

-- Bot ligado sozinho com os mercenários (16/12, Thiago) ------------------------------------
-- VIP com a opção mercs, sem party de jogadores e com uma hunt dedicada escolhida no menu normal:
-- o Bot.start (e a volta depois de reinício) entra no modo hunt em party de verdade (formação,
-- papéis, foco/peel), como pela "Hunt em party", sem convite nem assistente.

-- A hunt escolhida se o modo party solo vale para este jogador agora; nil = segue a hunt solo.
function P.soloHuntFor(player)
	local PH = Gerivia.PrivateHunt
	if not cfg().enabled or cfg().autoSoloWithMercs == false or not PH or not PH.chosen or not player:isVip() then
		return nil
	end
	local h = PH.chosen(player)
	if not h or h.partyOnly or not P.soloWithMercs(player) then
		return nil
	end
	-- fora de zona protegida ou bloqueada (morte/fuga): a hunt solo dá o aviso de sempre
	if not inPz(player) or (PH.blockedSeconds and PH.blockedSeconds(player, h.id) > 0) then
		return nil
	end
	local listed = false
	for _, x in ipairs(P.huntsFor(player)) do
		listed = listed or x.id == h.id
	end
	if not listed then
		return nil
	end
	local ok, _, hunt, _, solo = P.canCall(player, h.id)
	return ok and solo and hunt or nil
end

-- Monta o grupo só com o jogador e lança. true = o bot ligou no modo party; false = nada mudou
-- (o Bot.start segue com a hunt solo de sempre).
function P.startSoloWithMercs(player)
	local h = P.soloHuntFor(player)
	if not h then
		return false
	end
	local guid = player:getGuid()
	P.counter = (P.counter or 0) + 1
	local inv = { huntId = h.id, huntName = h.name, answers = { [guid] = true }, members = { guid }, session = P.counter, solo = true }
	P.invites[guid] = inv
	local ran, err = pcall(P.launch, guid, inv.session)
	if not ran and logger then
		logger.error("[Gerivia] party solo com mercenarios: {}", tostring(err))
	end
	local Bot = bot()
	if P.groups[guid] and Bot.active[player:getId()] then
		return true
	end
	P.abortSolo(player)
	return false
end

-- O lançamento não terminou: desfaz o que ficou (convite, grupo, sala, mercenários).
function P.abortSolo(player)
	local guid = player:getGuid()
	P.invites[guid] = nil
	local group = P.groups[guid]
	if not group then
		return
	end
	P.groups[guid] = nil
	for g in pairs(group.members) do
		P.byMember[g] = nil
	end
	if Gerivia.Mercs then
		Gerivia.Mercs.dismiss(player, false)
	end
	local PH = Gerivia.PrivateHunt
	if group.room and PH and PH.leave then
		PH.leave(player, group.room, true) -- volta ao templo (zona protegida) para a hunt solo
	end
end

-- Barreira de field ------------------------------------------------------------------------

-- Runa de bomba que serve para a hunt: nenhum monstro dela atravessa o field. nil = não serve.
P.barrierCache = P.barrierCache or {}
function P.barrierRune(huntId)
	local c = cfg().barrier
	if not c or not c.enabled then
		return nil
	end
	if P.barrierCache[huntId] ~= nil then
		return P.barrierCache[huntId] or nil
	end
	local h = huntById(huntId)
	local found = false
	if h and MonsterType then
		for _, r in ipairs(c.runes) do
			local monsters = h.monsters or {}
			local all = #monsters > 0
			for _, name in ipairs(monsters) do
				local mt = MonsterType(name)
				local walks = not mt or (r.field == "fire" and mt:canWalkOnFire()) or (r.field == "energy" and mt:canWalkOnEnergy()) or (r.field == "poison" and mt:canWalkOnPoison())
				if walks then
					all = false
					break
				end
			end
			if all then
				found = r
				break
			end
		end
	end
	P.barrierCache[huntId] = found
	return found or nil
end

local function sign(n)
	return n > 0 and 1 or (n < 0 and -1 or 0)
end

-- Quadrado da bomba: barrierDistance quadrados do centro, na direção do monstro.
function P.bombSpot(center, mpos, distance)
	local dx, dy = mpos.x - center.x, mpos.y - center.y
	local len = math.max(math.abs(dx), math.abs(dy))
	if len == 0 then
		return nil
	end
	local fx = sign(dx) * math.floor(math.abs(dx) * distance / len + 0.5)
	local fy = sign(dy) * math.floor(math.abs(dy) * distance / len + 0.5)
	return Position(center.x + fx, center.y + fy, center.z)
end

-- Mago da party: bomba no caminho do monstro que vem e ainda não tem field na frente.
function P.throwBomb(player, state, group, rune)
	local c = cfg().barrier
	if nowMs() < (state.nextBomb or 0) or player:getItemCount(rune.id) < 1 then
		return false
	end
	local leader = Player(group.leaderGuid)
	if not leader then
		return false
	end
	local center = leader:getPosition()
	local best, bestD
	for _, spec in ipairs(Game.getSpectators(center, false, false, 7, 7, 6, 6)) do
		if spec:isMonster() and not spec:getMaster() and spec:getHealth() > 0 then
			local d = center:getDistance(spec:getPosition())
			if d > c.distance - 1 and d <= 7 and (not bestD or d < bestD) then
				best, bestD = spec, d
			end
		end
	end
	if not best then
		return false
	end
	local spot = P.bombSpot(center, best:getPosition(), c.distance)
	local tile = spot and Tile(spot)
	if not tile or tile:getFieldItem() then
		return false
	end
	state.nextBomb = nowMs() + c.bombMs
	if player:useRuneOnPosition(rune.id, spot) then
		group.bombs = (group.bombs or 0) + 1
		return true
	end
	return false
end

-- Durante a hunt --------------------------------------------------------------------------

-- Configuração do bot por cima da do jogador: funções de grupo ligadas, sem PvP.
-- Runa de cura que o membro carrega para apoiar a party em emergência (ou nada).
function P.friendRune(player)
	for _, name in ipairs(cfg().friendRunes or { "ultimate healing rune", "intense healing rune" }) do
		local it = ItemType and ItemType(name)
		if it and it:getId() > 0 and player:getItemCount(it:getId()) > 0 then
			return name
		end
	end
	return ""
end

-- 15/12 (Thiago: "use UH também caso tenha pouca mana"): druida ou feiticeiro com mana abaixo de
-- runeHealManaAt cura com a runa de cura (nele e nos outros) e a mana tem tempo de voltar. "" = não.
function P.lowManaRune(player)
	local base = baseVoc(player)
	if base ~= 1 and base ~= 2 or not player.getMaxMana then
		return ""
	end
	local mp = player:getMana() * 100 / math.max(1, player:getMaxMana())
	if mp >= (cfg().runeHealManaAt or 40) then
		return ""
	end
	return P.friendRune(player)
end

-- Regras de cura com a runa na frente e sem as magias de cura (healSpellFirst lançaria a magia antes).
-- Sem regras (cura simples): monta com a poção de vida e a de mana do jogador.
function P.runeFirstRules(s, rune)
	local B = bot()
	local rules = B and B.parseHealRules and B.parseHealRules(s.healRules) or {}
	local at = math.max(tonumber(s.healSpellAt) or 0, 50)
	local out = {}
	if #rules == 0 then
		if (s.healPotion or "") ~= "" then
			rules[#rules + 1] = { kind = "health", name = s.healPotion, pct = tonumber(s.healAt) or 50, enabled = true }
		end
		if (s.manaPotion or "") ~= "" then
			rules[#rules + 1] = { kind = "mana", name = s.manaPotion, pct = tonumber(s.manaAt) or 50, enabled = true }
		end
	else
		for _, r in ipairs(rules) do
			if r.kind == "spell" and r.enabled then
				at = math.max(at, r.pct)
			end
		end
	end
	out[1] = string.format("rune=%s:%d:1", rune, math.min(95, at))
	for _, r in ipairs(rules) do
		if r.kind ~= "spell" and r.name ~= rune and #out < 8 then
			out[#out + 1] = string.format("%s=%s:%d:%d", r.kind, r.name, r.pct, r.enabled and 1 or 0)
		end
	end
	return table.concat(out, ";")
end

-- Primeira runa de área (partyAreaRunes) que o personagem carrega e pode usar.
-- Runa de área: primeiro as da hunt (elemento que pega nos monstros dela: nunca fogo em dragão,
-- fogo em morto-vivo), depois a lista geral.
function P.areaRune(player, huntId)
	local list = {}
	for _, name in ipairs((cfg().partyHuntRunes or {})[huntId or ""] or {}) do
		list[#list + 1] = name
	end
	if #list == 0 then
		list = cfg().partyAreaRunes or {}
	end
	for _, name in ipairs(list) do
		local it = ItemType and ItemType(name)
		if it and it:getId() > 0 and player:getItemCount(it:getId()) > 0 then
			return name
		end
	end
	return nil
end

function P.overlay(player, state, s)
	local p = state.party
	local isLeader = player:getGuid() == p.leaderGuid
	local o = setmetatable({}, { __index = s })
	o.warEnabled = 1
	o.enemyMode = "off"
	o.enemyAlert = 0
	o.fleeAt = 0
	o.antiPush = 0
	o.paralyzeRune = ""
	o.wallRune = ""
	o.leader = isLeader and "" or p.leaderName
	-- na formação ninguém segue o líder: cada um vai para o seu lugar (P.regroup/P.toSlot). Seguir
	-- o líder atropelava a ida ao lugar e o paladino ficava parado (14/12, Thiago)
	local grp0 = P.groups[p.leaderGuid]
	o.followLeader = (isLeader or (grp0 and grp0.formation)) and 0 or 1
	o.partyRegroup = isLeader and 0 or 1 -- líder fora da tela: anda até ele (P.regroup), sem aviso
	-- 14/12: cada um escolhe o alvo de menor vida (sem deixar fugir) e tira o monstro do mago
	-- primeiro (P.peelTarget); não segue mais o alvo do líder
	o.combo = 0
	o.targetMode = "lowest"
	if (state.partyDodgeUntil or 0) > nowMs() then
		o.chaseMode = "stand" -- passando pelo tanque: não recua no meio do caminho
	end
	local group = P.groups[p.leaderGuid]
	if group and group.barrier then
		-- barreira: todos parados em volta do líder, atacando de dentro
		o.chaseMode = "stand"
		o.chaseLowHp = 0
		if isLeader then
			o.walkEnabled = 0
		end
	end
	-- monstro fugindo (com pouca vida): todos vão atrás para não deixar correr (14/12, Thiago)
	-- quem vai atrás: o paladino (o tanque segura e os magos ficam); sem paladino, o tanque
	local wasChasing = state.partyChasing
	local fleeing = group and not group.barrier and P.isChaser(player, group) and P.fleeingTarget(player, group)
	state.partyChasing = fleeing and true or nil
	if fleeing and player:getTarget() ~= fleeing then
		player:setTarget(fleeing)
	end
	if wasChasing and not state.partyChasing then
		state.backToSlot = true -- matou (ou desistiu): volta para o lugar dele na formação
	end
	local wasRescuing = state.partyRescue
	local rescue = not fleeing and P.mageRescueTarget(player, state)
	state.partyRescue = rescue and true or nil
	if rescue then
		o.chaseMode = "chase" -- monstro num mago: vai até ele
		if player:getTarget() ~= rescue then
			player:setTarget(rescue)
		end
	end
	if wasRescuing and not state.partyRescue then
		state.backToSlot = true
	end
	-- a party anda junta: o líder espera quem ficou longe e quem está longe volta para perto dele
	-- formação: cada um luta do seu jeito (paladino e magos mantêm distância e andam), mas sem sair
	-- de perto do seu lugar (P.toSlot puxa de volta quem passou de slotLeash) (14/12, Thiago)
	if state.partyChasing or state.partyRescue then
		o.chaseMode = "chase"
	elseif not isLeader and p.role ~= "melee" and group and not group.barrier and nowMs() - (state.partyHitAt or 0) < (cfg().hitHoldMs or 2000) then
		o.chaseMode = "stand" -- com monstro em mim: não recua para longe da party
	elseif group and not group.barrier then
		local farFromSpot = isLeader and group.formation and group.anchor
			and player:getPosition():getDistance(group.anchor) > (cfg().tankLeash or 2)
		if isLeader and (state.partyPulling or farFromSpot or P.someoneFar(group, player)) then
			o.walkEnabled = 0 -- puxando (anda pelo P.tick) ou esperando quem ficou longe
		elseif not isLeader and (P.farFromLeader(player, p) or (group.formation and (baseVoc(player) == 3 or p.role == "melee"))) then
			-- formação: o paladino fica no lugar (não recua do alvo; os magos ainda mantêm distância
			-- perto do lugar); monstro em cima dele = passa pelo tanque (14/12, Thiago: "sempre q puder, voltar pra formação")
			o.chaseMode = "stand"
		end
	end
	-- magos: runa de área nos monstros que o tanque segura e perto o bastante para a magia de
	-- ataque alcançar (14/12, Thiago)
	if (p.role == "damage" or p.role == "healer") and baseVoc(player) ~= 3 and not (group and group.barrier) then
		local rune = P.areaRune(player, group and group.huntId)
		if rune then
			o.attackRune = rune
		end
		o.keepDistance = cfg().mageKeepDistance or 3
	end
	-- haste: na party todos andam com utani hur (14/12, Thiago: o paladino andava devagar)
	if (s.hasteSpell or "") == "" then
		o.hasteSpell = cfg().partyHaste or "utani hur"
	end
	-- vida: abaixo do healAt a poção vai junto com a magia de cura (como na mão), não só sem mana
	o.potionWithSpell = 1
	-- mana: na party todos bebem poção para ficar acima de partyManaAt (14/12, Thiago)
	if (cfg().partyManaAt or 0) > 0 then
		o.manaAt = math.max(tonumber(s.manaAt) or 0, Gerivia.partyManaAt and Gerivia.partyManaAt(baseVoc(player)) or cfg().partyManaAt)
		o.manaEnabled = 1
	end
	-- 15/12: druida e feiticeiro levam runa de cura (mageFriendRune) na reposição só durante a party
	local base = baseVoc(player)
	local uh, uhQty = cfg().mageFriendRune, tonumber(cfg().mageFriendRuneQty) or 0
	if (base == 1 or base == 2) and uh and uhQty > 0 then
		local list = s.refillList or ""
		if not list:find(uh .. "=", 1, true) then
			o.refillList = (list ~= "" and list .. ";" or "") .. uh .. "=" .. uhQty
		end
	end
	-- cura: cada um com as próprias curas (iguais às da hunt individual); além disso apoia a party.
	-- Druida: foca tanque e paladino (healerHealAt); os outros só em emergência. Os demais
	-- membros ajudam só em emergência, com runa de cura (14/12, Thiago).
	local emergency = cfg().friendEmergencyAt or 35
	if p.role == "healer" then
		o.healFriendAt = math.max(tonumber(s.healFriendAt) or 0, cfg().healerHealAt)
		if (s.healFriendSpell or "") == "" and (s.healFriendRune or "") == "" then
			o.healFriendSpell = cfg().healerSpell
		end
		local focus = cfg().healerHealAt
		o.healFriendAtFor = function(f)
			-- mercenários (tanque e arqueiro na frente): cura forte, como no tanque e no paladino
			if f.isPlayer and not f:isPlayer() then
				return focus
			end
			local m = group and group.members[f:getGuid()]
			if not m then
				return emergency
			end
			-- cura forte em quem fica na frente: tanque, quem luta colado (monge) e o paladino; os
			-- outros abaixo de healerOthersAt (14/12, Thiago)
			if m.role == "tank" or m.role == "melee" or baseVoc(f) == 3 then
				return focus
			end
			return cfg().healerOthersAt or 60
		end
	else
		o.healFriendAt = math.max(tonumber(s.healFriendAt) or 0, emergency)
		if (s.healFriendSpell or "") == "" and (s.healFriendRune or "") == "" then
			o.healFriendRune = P.friendRune(player)
		end
		-- party sem druida (14/12, Thiago: "o cavaleiro está ficando com a vida muito baixa"): o monge
		-- cura o tanque com exura tio sio a partir de noHealerTankAt; os outros ajudam com runa antes
		-- da emergência
		local hasHealer = false
		for _, m in pairs(group and group.members or {}) do
			hasHealer = hasHealer or m.role == "healer"
		end
		-- 15/12 (Thiago: "o monge e o sorcerer curam o druid também?"): com druida, o monge cura o
		-- druida com exura tio sio abaixo de monkHelpHealerAt (no Inferno o druida apanhava e ninguém
		-- curava: runa de cura ninguém carrega); os outros, em emergência
		-- feiticeiro: runa de cura no druida abaixo de monkHelpHealerAt (15/12, Thiago: "sorcerer e druid
		-- curam um ao outro"); o feiticeiro não tem magia de cura em outro
		if group and hasHealer and baseVoc(player) == 1 and (o.healFriendRune or "") ~= "" then
			local healerAt = cfg().monkHelpHealerAt or 50
			o.healFriendAt = math.max(o.healFriendAt, healerAt)
			o.healFriendAtFor = function(f)
				local m = { role = roleOf(group, f) } -- mercenário não tem getGuid
				return (m and m.role == "healer") and healerAt or emergency
			end
		end
		if group and hasHealer and baseVoc(player) == 9 then
			local monkSpell = cfg().monkFriendSpell or "exura tio sio"
			local B = bot()
			if (s.healFriendSpell or "") == "" and B and B.canUseSpell and B.canUseSpell(player, monkSpell) then
				o.healFriendSpell, o.healFriendRune = monkSpell, nil
				local healerAt = cfg().monkHelpHealerAt or 50
				o.healFriendAt = math.max(o.healFriendAt, healerAt)
				o.healFriendAtFor = function(f)
					local m = { role = roleOf(group, f) } -- mercenário não tem getGuid
					return (m and m.role == "healer") and healerAt or emergency
				end
			end
		end
		if group and not hasHealer then
			local monkSpell = cfg().monkFriendSpell or "exura tio sio"
			local B = bot()
			if baseVoc(player) == 9 and B and B.canUseSpell and B.canUseSpell(player, monkSpell) then
				o.healFriendSpell, o.healFriendRune = monkSpell, nil
			end
			local tankAt = baseVoc(player) == 9 and (cfg().noHealerTankAt or 70) or (cfg().noHealerHelpAt or 50)
			o.healFriendAt = math.max(o.healFriendAt, tankAt)
			o.healFriendAtFor = function(f)
				local m = { role = roleOf(group, f) } -- mercenário não tem getGuid
				if m and m.role == "tank" then
					return tankAt
				end
				return emergency
			end
		end
	end
	-- mana baixa: runa de cura antes da magia, nele e nos outros (a mana volta)
	local lowRune = P.lowManaRune(player)
	if lowRune ~= "" then
		o.healFriendRune = lowRune
		o.healRules = P.runeFirstRules(o, lowRune)
		o.runeHealing = true
	end
	return o
end

local function partyGuids(group)
	local set = {}
	for guid in pairs(group.members) do
		set[guid] = true
	end
	return set
end

-- Uma vez por ciclo do bot de cada membro.
function P.tick(player, state, s)
	local p = state.party
	local group = p and P.groups[p.leaderGuid]
	if not group then
		return
	end
	local me = group.members[player:getGuid()]
	if not me then
		return
	end
	P.markStart(me, state)
	P.fundTopUp(group, player, me)
	if P.checkSupplies(player, state, group, me) then
		return
	end
	if player:getTarget() or (state.friendHeals or 0) ~= (me.heals or 0) then
		me.lastActive = os.time()
		me.heals = state.friendHeals or 0
	end
	local Bot = bot()
	local members = partyGuids(group)
	local pos = player:getPosition()
	local hitMe, hitOther = false, false
	local loose, looseDist, looseNear = nil, nil, false
	local onMe = {}
	for _, spec in ipairs(Game.getSpectators(pos, false, false, 7, 7, 5, 5)) do
		if spec:isMonster() and not (spec.getMaster and spec:getMaster()) then
			local t = spec:getTarget()
			if t and t:isPlayer() and members[t:getGuid()] then
				if t:getGuid() == player:getGuid() then
					hitMe = true
					onMe[#onMe + 1] = spec
				elseif group.members[t:getGuid()].role ~= "tank" then
					hitOther = true
					local sp = spec:getPosition()
					local d = sp.z == pos.z and pos:getDistance(sp) or 99
					if d <= 1 then
						looseNear = true
					elseif not looseDist or d < looseDist then
						loose, looseDist = spec, d
					end
				end
			end
		end
	end
	-- tanque: o exeta res só pega quem está do lado dele. Monstro colado num mago: o tanque vai até
	-- ele e puxa (14/12, Thiago: "o kina não foi puxar").
	state.partyPulling = nil
	if p.role == "tank" then
		-- exeta res: só pega quem está do lado do tanque
		if hitOther and looseNear and nowMs() >= (state.nextChallenge or 0) then
			state.nextChallenge = nowMs() + cfg().challengeMs
			if Bot.cast(player, cfg().challengeSpell) then
				state.challenges = (state.challenges or 0) + 1
			end
		end
		if group.formation and group.anchor then
			P.lure(player, state, group, onMe, hitOther, loose, looseDist)
		elseif hitOther and loose and looseDist <= (cfg().pullMaxDistance or 2) and Bot.walkTowards then
			state.partyPulling = true
			if Bot.walkTowards(player, state, loose:getPosition()) then
				state.pulls = (state.pulls or 0) + 1
			end
		end
	end
	-- mago apanhando com a vida caindo: escudo de mana; nas hunts de shieldHunts fica sempre
	-- ligado na entrada (14/12, Thiago: "dependendo da hunt, eles terão que usar utamo vita").
	-- 15/12: só no começo (shieldEntrySeconds): ligado a hunt toda, todo dano saía da mana e a
	-- Cripta dava prejuízo (557 ultimate mana potions em 30 min)
	local alwaysShield = (cfg().shieldHunts or {})[group.huntId or ""]
		and os.time() - (group.startedAt or 0) < (cfg().shieldEntrySeconds or 60)
	if (hitMe or alwaysShield) and (p.role == "healer" or p.role == "damage") and nowMs() >= (state.nextShield or 0) then
		local hp = player:getHealth() * 100 / math.max(1, player:getMaxHealth())
		local voc = player:getVocation()
		local base = voc and voc.getBaseId and voc:getBaseId() or 0
		-- 15/12 (Thiago: "quando o monstro virar pra ele, não é melhor usar o utamo vita?"): monstro
		-- mirando o mago já liga, sem esperar a vida cair (shieldWhenTargeted)
		local targeted = hitMe and cfg().shieldWhenTargeted ~= false
		if (alwaysShield or targeted or hp < cfg().shieldAtHp) and (base == 1 or base == 2) and not (CONDITION_MANASHIELD and player:getCondition(CONDITION_MANASHIELD)) then
			-- 15/12: só espera shieldMs se a magia saiu; falhou (cooldown de ataque), tenta no próximo ciclo.
			-- Antes marcava sempre e o mago ficava 10 s sem escudo: no Inferno o druida morria na entrada
			if Bot.cast(player, cfg().shieldSpell) then
				state.nextShield = nowMs() + cfg().shieldMs
			end
		end
	end
	-- monstro em mim: não recua para longe da party (levaria o monstro para onde os outros não
	-- alcançam); vai para o lado do tanque (14/12, Thiago: "o paladin ficou com bixos longe")
	state.partyHitAt = hitMe and nowMs() or state.partyHitAt
	if hitMe and p.role ~= "tank" then
		state.targetedTicks = (state.targetedTicks or 0) + 1
		P.dodgeToTank(player, state, group, onMe)
	end
	if group.barrier and (p.role == "damage" or p.role == "healer") then
		P.throwBomb(player, state, group, group.barrier)
	end
	if P.leaveField(player, state, group) then
		return
	end
	if group.formation and P.ueBurst(player, state, group, hitMe) then
		return
	end
	-- formação: cada um volta para o seu lugar atrás do tanque
	if group.formation then
		if not state.partyChasing and not state.partyRescue then
			P.toSlot(player, state, group)
		end
		return
	end
	-- 19/12 (Thiago: "ela precisa andar junto"): sem tanque jogador, o Mercenário Tanque puxa os
	-- monstros e anda pela sala; quem não é tanque fica a mercTankLeash dele (atirando no caminho)
	local bv = baseVoc(player)
	if not group.barrier and p.role ~= "tank" and bv ~= 1 and bv ~= 2 and not state.partyChasing and not state.partyRescue and P.followMercTank(player, state, group) then
		return
	end
	-- longe do líder (mesmo lutando): anda até ele; a magia e o ataque continuam no caminho
	if not group.barrier and player:getGuid() ~= p.leaderGuid and P.farFromLeader(player, p) then
		P.regroup(player, state)
	end
end

-- Saída e divisão ---------------------------------------------------------------------------

local function settleOne(group, guid)
	local m = group.members[guid]
	group.members[guid] = nil
	P.byMember[guid] = nil
	return m
end

-- Caixa da party (14/12): o ouro do loot cai no banco de quem recolhe, mas cada um paga a própria
-- reposição. Quem fica com pouco no banco recebe do GANHO de outro membro (nunca do dinheiro que ele
-- tinha antes). A soma dos resultados não muda (um -x, outro +x) e a divisão no fim iguala todos.
-- Resultado de cada um na hunt (15/12, code review): só o ouro da hunt (loot recolhido, venda do
-- bot, reposição e o caixa da party), e não a variação do banco. Antes, lance ou venda no mercado e
-- ouro dado pela equipe durante a hunt entravam na divisão.
local function counters(st)
	return { gold = st and st.partyGold or 0, sold = st and st.lootValue or 0, spent = st and st.suppliesSpent or 0 }
end

function P.markStart(me, st)
	if not me.s0 then
		me.s0 = counters(st)
	end
end

function P.huntNet(me, st)
	local c, s0 = counters(st), me.s0 or counters(nil)
	return (c.gold - s0.gold) + (c.sold - s0.sold) - (c.spent - s0.spent) + (me.fund or 0)
end

function P.fundTopUp(group, player, me)
	local c = cfg()
	local min, want = c.fundMin or 10000, c.fundTopUp or 30000
	local bank = player:getBankBalance()
	if bank >= min then
		return 0
	end
	local donor, donorM, best = nil, nil, 0
	for guid, m in pairs(group.members) do
		local pl = guid ~= player:getGuid() and Player(guid)
		local gain = pl and P.huntNet(m, bot().active[pl:getId()]) or 0
		if gain > best then
			donor, donorM, best = pl, m, gain
		end
	end
	local amount = math.min(want - bank, best)
	if not donor or amount <= 0 then
		return 0
	end
	amount = math.min(amount, donor:getBankBalance())
	if amount <= 0 then
		return 0
	end
	donor:setBankBalance(donor:getBankBalance() - amount)
	player:setBankBalance(bank + amount)
	donorM.fund = (donorM.fund or 0) - amount
	me.fund = (me.fund or 0) + amount
	return amount
end

-- Divide o resultado (variação do banco) igual entre quem terminou junto e esteve ativo.
-- Devolve a lista { name, net, share } para o resumo.
function P.split(group, players, feePct)
	local list, total = {}, 0
	for _, pl in ipairs(players) do
		local m = group.members[pl:getGuid()]
		if m and os.time() - (m.lastActive or 0) <= cfg().activeSeconds then
			local net = m.net or P.huntNet(m, bot() and bot().active[pl:getId()])
			list[#list + 1] = { player = pl, name = m.name, net = net }
			total = total + net
		end
	end
	if #list < 2 and not (feePct and #list == 1) then
		return list, total, 0, 0
	end
	local fee = (feePct and total > 0) and math.floor(total * feePct / 100) or 0
	local share = math.floor((total - fee) / #list)
	-- quem não tem como pagar o acerto inteiro paga o que tem; o que faltou sai de quem recebe,
	-- na proporção (a soma do grupo não muda)
	local short, receive = 0, 0
	for _, e in ipairs(list) do
		local delta = share - e.net
		if delta < 0 and e.player:getBankBalance() + delta < 0 then
			short = short + (-delta - e.player:getBankBalance())
			e.delta = -e.player:getBankBalance()
		else
			e.delta = delta
		end
		if e.delta > 0 then
			receive = receive + e.delta
		end
	end
	for _, e in ipairs(list) do
		e.share = share
		if short > 0 and e.delta > 0 and receive > 0 then
			e.delta = e.delta - math.ceil(short * e.delta / receive)
		end
		e.player:setBankBalance(math.max(0, e.player:getBankBalance() + e.delta))
	end
	return list, total, share, fee
end

local function fmtGold(n)
	local s = tostring(math.abs(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")
	return (n < 0 and "-" or "") .. out
end

-- Fim da hunt (o bot do líder parou): para os outros, divide e manda o resumo para todos.
function P.finish(leaderGuid, reason, leaderState)
	local group = P.groups[leaderGuid]
	if not group then
		return
	end
	P.groups[leaderGuid] = nil
	local Bot = bot()
	for guid, m in pairs(group.members) do -- antes de desligar os bots (o estado some no stop)
		local pl = Player(guid)
		local st = guid == leaderGuid and leaderState or (pl and Bot.active[pl:getId()])
		m.net = P.huntNet(m, st)
	end
	local players = {}
	for _, guid in ipairs(group.order) do
		local pl = Player(guid)
		if pl and group.members[guid] then
			players[#players + 1] = pl
			if guid ~= leaderGuid and Bot.active[pl:getId()] then
				Bot.active[pl:getId()].party = nil
				Bot.active[pl:getId()].privateRoom = nil
				Bot.stop(pl, "a hunt em party terminou")
				local town = pl:getTown()
				if town and pl:getHealth() > 0 then -- vivo sai da sala, mesmo quando o líder morreu
					pl:teleportTo(town:getTemplePosition())
				end
			end
		end
	end
	local feePct = nil
	local leader = Player(leaderGuid)
	if group.mercs and Gerivia.Mercs then
		Gerivia.Mercs.dismiss(leader, false)
		feePct = Gerivia.Config.mercs.goldCutPct
	elseif leader and Gerivia.Mercs and Gerivia.Mercs.byOwner[leader:getId()] then
		Gerivia.Mercs.dismiss(leader, false) -- substituto de quem caiu: sai junto e não cobra
	end
	local list, total, share, fee = P.split(group, players, feePct)
	local lines = { string.format("Hunt em party em %s terminou (%s).", group.huntName, reason or "fim") }
	if #list >= 2 or (feePct and #list == 1) then
		lines[#lines + 1] = string.format("Resultado do grupo: %s gp%s. Cada um ficou com %s gp.", fmtGold(total), fee > 0 and string.format(" (mercenários: %s gp)", fmtGold(fee)) or "", fmtGold(share))
		for _, e in ipairs(list) do
			lines[#lines + 1] = string.format("%s: %s gp na hunt, acerto %s%s gp.", e.name, fmtGold(e.net), (share - e.net) >= 0 and "+" or "", fmtGold(share - e.net))
		end
	else
		lines[#lines + 1] = "Sem divisão: menos de dois jogadores ativos no fim."
	end
	local text = table.concat(lines, "\n")
	for _, pl in ipairs(players) do
		msg(pl, text)
		-- sem o jogo aberto: o resumo abre no próximo login
		if Bot and Bot.hasClient and not Bot.hasClient(pl) then
			P.saveSummary(pl:getGuid(), text)
		end
	end
	for guid in pairs(group.members) do
		P.byMember[guid] = nil
	end
end

-- Um membro (não líder) saiu antes do fim: fica com o próprio resultado e volta ao templo.
function P.memberLeft(player, reason)
	local leaderGuid = P.byMember[player:getGuid()]
	local group = leaderGuid and P.groups[leaderGuid]
	if not group then
		return
	end
	local gone = settleOne(group, player:getGuid())
	local leader = Player(leaderGuid)
	local count = 0
	for _ in pairs(group.members) do
		count = count + 1
	end
	-- quem caiu ou morreu vira um mercenário do mesmo papel e a party continua (15/12, Thiago)
	local replaced = gone and leader and P.droppedOut(player, reason) and bot().active[leader:getId()] and P.replaceWithMerc(leader, group, gone)
	P.saveLeftSummary(player, group, gone, reason, replaced)
	if replaced then
		for guid in pairs(group.members) do
			local pl = Player(guid)
			if pl then
				msg(pl, string.format("%s saiu da hunt (%s). Um mercenário (%s) entrou no lugar.", player:getName(), reason or "saiu", replaced))
			end
		end
	elseif leader and bot().active[leader:getId()] then
		msg(leader, string.format("%s saiu da hunt em party (%s).", player:getName(), reason or "saiu"))
		if reason == "morte" then
			-- alguém morreu: a party inteira sai (14/12, Thiago)
			bot().stop(leader, string.format("%s morreu", player:getName()))
		elseif count < 2 then
			bot().stop(leader, "a party ficou sem membros")
		elseif gone and gone.role == "healer" and cfg().requireDruid ~= false then
			local healer = false
			for _, m in pairs(group.members) do
				healer = healer or m.role == "healer"
			end
			if not healer then
				bot().stop(leader, "a party ficou sem druida")
			end
		end
	end
end

-- Mercenário no lugar de quem saiu (Gerivia.Mercs.replace). Devolve o nome do papel ou nil.
function P.replaceWithMerc(leader, group, gone)
	local Mercs = Gerivia.Mercs
	if cfg().replaceWithMerc == false or not Mercs or not Mercs.replace or not gone then
		return nil
	end
	local guids = {}
	for _, guid in ipairs(group.order) do
		if group.members[guid] then
			guids[#guids + 1] = guid
		end
	end
	local label = Mercs.replace(leader, gone.role, guids)
	if label and gone.role == "healer" then
		group.mercHealer = true -- a curandeira cobre a exigência de druida
	end
	return label
end

-- Resumo para quem caiu ou morreu: abre no próximo login (15/12, Thiago: "caso alguém caia da
-- hunt, deve abrir um resumo ao logar avisando o que aconteceu").
local function summaryStore(guid)
	return kv and kv.scoped and kv.scoped("player"):scoped(tostring(guid)):scoped("gerivia-party") or nil
end

function P.saveSummary(guid, text)
	local store = summaryStore(guid)
	if store then
		store:set("resumo", text)
	end
end

function P.takeSummary(guid)
	local store = summaryStore(guid)
	local text = store and store:get("resumo")
	if type(text) == "string" and text ~= "" then
		store:remove("resumo")
		return text
	end
	return nil
end

-- Caiu (conexão/logout) ou morreu; quem desliga o bot por vontade própria não conta, nem pelo app
-- (sem cliente aberto: por isso decide só pelo motivo, 15/12 code review).
function P.droppedOut(player, reason)
	return reason == "morte" or reason == "logout"
end

local REASONS = { morte = "seu personagem morreu", logout = "a conexão caiu" }

function P.saveLeftSummary(player, group, gone, reason, replaced)
	if not P.droppedOut(player, reason) or not gone then
		return
	end
	local mins = math.max(1, math.floor((os.time() - (gone.joinedAt or group.startedAt or os.time())) / 60))
	local xp = math.max(0, player:getExperience() - (gone.startExp or player:getExperience()))
	local gold = player:getBankBalance() - (gone.startBank or player:getBankBalance())
	local lines = {
		string.format("Hunt em party em %s", group.huntName or "?"),
		"",
		string.format("Você saiu da hunt: %s.", REASONS[reason] or reason or "saiu"),
		string.format("Tempo na hunt: %d min. XP ganha: %s.", mins, fmtGold(xp)),
		string.format("Ouro: %s%s gp (fica com você).", gold >= 0 and "+" or "", fmtGold(gold)),
	}
	if replaced then
		lines[#lines + 1] = string.format("Um mercenário (%s) entrou no seu lugar e a party continuou caçando.", replaced)
	else
		lines[#lines + 1] = "Nenhum mercenário entrou no seu lugar."
	end
	P.saveSummary(player:getGuid(), table.concat(lines, "\n"))
end

-- Poções da mochila (as que o personagem pode beber) de uma lista do bot (manaPotions/healthPotions).
function P.potionCount(player, list)
	local Bot = bot()
	local n = 0
	for name in pairs(list or {}) do
		local it = ItemType(name)
		local id = it and it:getId() or 0
		if id > 0 and not (Bot and Bot.potionProblem and Bot.potionProblem(player, name)) then
			n = n + player:getItemCount(id)
		end
	end
	return n
end

-- Druida sem poção de mana (a reposição do VIP não deu, ex.: sem ouro no banco) ou alguém sem
-- nenhuma poção: a party inteira sai, como numa morte (15/12, Thiago: "o druid não pode ficar sem poção")
function P.checkSupplies(player, state, group, me)
	if nowMs() < (state.nextSupplyCheck or 0) then
		return false
	end
	state.nextSupplyCheck = nowMs() + (cfg().supplyCheckMs or 3000)
	local bc = Gerivia.BotConfig
	if not bc or not bc.manaPotions then
		return false
	end
	local mana = P.potionCount(player, bc.manaPotions)
	local why
	if me.role == "healer" and mana == 0 then
		why = string.format("%s ficou sem poção de mana", player:getName())
	elseif mana == 0 and P.potionCount(player, bc.healthPotions) == 0 then
		why = string.format("%s ficou sem poções", player:getName())
	end
	if not why then
		return false
	end
	local leader = Player(group.leaderGuid)
	if leader and bot().active[leader:getId()] then
		bot().stop(leader, why)
		return true
	end
	return false
end

-- Chamado pelo Bot.stop. Devolve true se a sala NÃO deve ser liberada (membro que não é o líder).
function P.onBotStop(player, state, reason)
	local p = state.party
	if not p then
		return false
	end
	if player:getGuid() == p.leaderGuid then
		P.finish(p.leaderGuid, reason, state)
		return false
	end
	P.memberLeft(player, reason)
	if reason ~= "morte" then
		local town = player:getTown()
		if town then
			player:teleportTo(town:getTemplePosition())
		end
	end
	return true
end

-- Distância máxima entre o líder e cada membro (no mesmo andar).
local function spread()
	return cfg().maxSpread or 3
end

-- Membro a mais que stackSpread do líder (1 = colado nele, como em hunt de time: o exeta res do
-- tanque só puxa o que está em volta dele, então quem fica longe vira alvo).
function P.farFromLeader(player, p)
	local leader = Player(p.leaderGuid)
	if not leader then
		return false
	end
	local a, b = player:getPosition(), leader:getPosition()
	return a.z == b.z and a:getDistance(b) > P.memberSpread(p)
end

-- Colado no líder só quando o líder é o tanque (é ele quem puxa com exeta res); sem tanque,
-- colar no druida/mago líder só junta os monstros em cima dele.
function P.memberSpread(p)
	local group = P.groups[p.leaderGuid]
	local lead = group and group.members[p.leaderGuid]
	if lead and lead.role == "tank" then
		return cfg().stackSpread or 1
	end
	return spread()
end

function P.someoneFar(group, leader)
	local pos = leader:getPosition()
	local limit = group.formation and ((cfg().mageBack or 4) + 2) or spread()
	for guid in pairs(group.members) do
		if guid ~= group.leaderGuid then
			local m = Player(guid)
			local mp = m and m:getPosition()
			if mp and mp.z == pos.z and mp:getDistance(pos) > limit then
				return true
			end
		end
	end
	return false
end

-- Parado em cima de field (fogo do Dragon Lord, veneno, energia): dá um passo para um quadrado
-- livre sem field, sem se afastar do líder. Na party todo mundo fica parado (colado no tanque ou
-- atrás da barreira) e sem isso ficava queimando até morrer.
local STEPS = {
	{ 0, -1, "DIRECTION_NORTH" }, { 1, 0, "DIRECTION_EAST" }, { 0, 1, "DIRECTION_SOUTH" }, { -1, 0, "DIRECTION_WEST" },
	{ 1, -1, "DIRECTION_NORTHEAST" }, { 1, 1, "DIRECTION_SOUTHEAST" }, { -1, 1, "DIRECTION_SOUTHWEST" }, { -1, -1, "DIRECTION_NORTHWEST" },
}

function P.leaveField(player, state, group)
	local pos = player:getPosition()
	local tile = Tile(pos)
	if not tile or not tile:getFieldItem() or nowMs() < (state.nextFieldStep or 0) then
		return false
	end
	state.nextFieldStep = nowMs() + (cfg().fieldStepMs or 1000)
	local leader = Player(group.leaderGuid)
	local lp = leader and leader:getId() ~= player:getId() and leader:getPosition() or nil
	local limit = math.max(P.memberSpread(state.party), 1)
	for _, d in ipairs(STEPS) do
		local np = Position(pos.x + d[1], pos.y + d[2], pos.z)
		local t = Tile(np)
		if t and not t:getFieldItem() and t:queryAdd(player) == RETURNVALUE_NOERROR
			and (not lp or np:getDistance(lp) <= limit) then
			player:move(_G[d[3]])
			state.fieldSteps = (state.fieldSteps or 0) + 1
			return true
		end
	end
	return false
end

-- Membro sem alvo que perdeu o líder de vista (sala de party é maior que a tela): anda até ele.
function P.isChaser(player, group)
	local hasPaladin = false
	for guid in pairs(group.members) do
		local m = Player(guid)
		if m and baseVoc(m) == 3 then
			hasPaladin = true
		end
	end
	if hasPaladin then
		return baseVoc(player) == 3
	end
	local me = group.members[player:getGuid()]
	return me and me.role == "tank" or false
end

-- Alvo fugindo (vida abaixo do runHealth do monstro) perto do ponto da party.
local function isFleeing(t, base)
	if not t or not t.isMonster or not t:isMonster() or t:getHealth() <= 0 or (t.getMaster and t:getMaster()) then
		return false
	end
	local ok, run = pcall(function()
		local mt = t.getType and t:getType()
		return mt and mt.runHealth and mt:runHealth() or 0
	end)
	run = ok and tonumber(run) or 0
	if run <= 0 or t:getHealth() > run then
		return false
	end
	local tp = t:getPosition()
	return tp.z == base.z and base:getDistance(tp) <= (cfg().fleeChaseMax or 8) -- longe demais: deixa
end

-- Monstro com pouca vida fugindo: o alvo atual, ou qualquer um na tela (o de menos vida). Quem
-- persegue (paladino) troca o alvo para ele (14/12, Thiago: "o paladin precisa correr atrás dos
-- monstros com vida baixa").
function P.fleeingTarget(player, group)
	local base = group.anchor or player:getPosition()
	local t = player:getTarget()
	if isFleeing(t, base) then
		return t
	end
	local best, bestHp
	for _, spec in ipairs(Game.getSpectators(player:getPosition(), false, false, 7, 7, 5, 5)) do
		if isFleeing(spec, base) and (not bestHp or spec:getHealth() < bestHp) then
			best, bestHp = spec, spec:getHealth()
		end
	end
	return best
end

-- Caça de party "manual" (sala com formação): o tanque busca monstros (vai até eles, eles viram
-- para ele por ser o mais perto), traz até o ponto da party, segura ali com exeta res e os outros
-- batem do lugar deles. Ciclo: hold (segurando) -> out (buscando) -> back (trazendo) -> hold.
function P.lure(player, state, group, onMe, hitOther, loose, looseDist)
	local Bot = bot()
	local pos, a = player:getPosition(), group.anchor
	local hp = player:getHealth() * 100 / math.max(1, player:getMaxHealth())
	state.lure = state.lure or "hold"
	if state.partyChasing then
		return -- indo atrás do monstro que foge; depois volta ao ponto
	end
	if state.lure == "out" then
		local m = state.lureTarget and Creature(state.lureTarget)
		if not m or #onMe >= (cfg().lureCount or 3) or hp < (cfg().lureReturnHp or 60) or hitOther
			or pos:getDistance(m:getPosition()) <= 1 or pos:getDistance(a) > (cfg().lureMaxDistance or 12) then
			state.lure = "back"
		else
			state.partyPulling = true
			Bot.walkTowards(player, state, m:getPosition())
			return
		end
	end
	if state.lure == "back" then
		state.backSince = state.backSince or nowMs()
		if nowMs() - state.backSince >= (cfg().regroupAtTankMs or 4000) then
			-- não consegue voltar (monstros no caminho): o ponto da party vem até ele
			P.setAnchor(group, pos)
			a = group.anchor
			state.regroups = (state.regroups or 0) + 1
		end
		if pos:getDistance(a) <= 1 then
			state.backSince = nil
			state.lure = "hold"
			state.lures = (state.lures or 0) + 1
		else
			state.partyPulling = true
			Bot.walkTowards(player, state, a)
			return
		end
	end
	-- 15/12 (Thiago: "o Knight precisa vir puxar o monstro se precisar"): monstro preso num mago há
	-- tankRescueMs: o tanque vai até ele mesmo segurando outros; do lado, o exeta res puxa. No Inferno
	-- o Dark Torturer ficou no druida e o tanque, segurando os Demons a 3 quadrados, não foi.
	if hitOther and loose then
		state.looseSince = state.looseSince or nowMs()
		if nowMs() - state.looseSince >= (cfg().tankRescueMs or 2500) and looseDist <= (cfg().tankRescueDistance or 7)
			and hp >= (cfg().tankRescueMinHp or 40) then
			state.partyPulling = true
			state.tankRescues = (state.tankRescues or 0) + 1
			Bot.walkTowards(player, state, loose:getPosition())
			return
		end
	else
		state.looseSince = nil
	end
	-- hold: segura no ponto. Longe do ponto (perseguiu o alvo): volta, para os magos alcançarem
	-- (14/12, Thiago: "o knight foi pra muito longe e não voltou")
	-- não conseguiu voltar (preso, cercado): o ponto da party vai até ele e os outros acompanham
	-- (14/12, Thiago: "se o knight for e não voltar os magos precisam acompanhar")
	if pos:getDistance(a) > (cfg().tankLeash or 2) + 1 then
		state.awaySince = state.awaySince or nowMs()
		if nowMs() - state.awaySince >= (cfg().regroupAtTankMs or 4000) then
			P.setAnchor(group, pos)
			a = group.anchor
			state.awaySince = nil
			state.regroups = (state.regroups or 0) + 1
		end
	else
		state.awaySince = nil
	end
	if pos:getDistance(a) > (cfg().tankLeash or 2) + 1 and not (hitOther and loose and looseDist <= 1) then
		state.partyPulling = true
		Bot.walkTowards(player, state, a)
		return
	end
	if hitOther and loose and looseDist <= (cfg().pullMaxDistance or 2) then
		state.partyPulling = true
		if Bot.walkTowards(player, state, loose:getPosition()) then
			state.pulls = (state.pulls or 0) + 1
		end
		return
	end
	if #onMe >= (cfg().lureMin or 2) or hitOther then
		state.lureIdleSince = nil
		if pos:getDistance(a) > 2 then
			state.partyPulling = true
			Bot.walkTowards(player, state, a) -- empurrado para longe: volta ao ponto com os monstros
		end
		return
	end
	if #onMe == 0 and pos:getDistance(a) > 1 then
		state.partyPulling = true
		Bot.walkTowards(player, state, a)
		return
	end
	state.lureIdleSince = state.lureIdleSince or nowMs()
	if nowMs() - state.lureIdleSince < (cfg().lureIdleMs or 2000) then
		return
	end
	-- 14/12 (Thiago): "sempre que der, o bloco todo recua para a posição original", longe dos
	-- spawns (senão nasce monstro perto do druida). Sala calma e o ponto saiu de lá: volta primeiro
	local home = group.formation and group.homeAnchor
	if home and #onMe == 0 and (a.x ~= home.x or a.y ~= home.y) then
		P.setAnchor(group, home)
		state.homes = (state.homes or 0) + 1
		state.lureIdleSince = nil
		state.partyPulling = true
		Bot.walkTowards(player, state, home)
		return
	end
	-- sala calma: vai buscar o monstro mais perto do ponto; sem nenhum perto, a party anda junta
	-- para o próximo ponto da rota (o ponto da party muda e todos vão para o lugar deles)
	local best, bestD
	for _, spec in ipairs(Game.getSpectators(a, false, false, 14, 14, 12, 12)) do
		local onTank = spec.getTarget and spec:getTarget() and spec:getTarget():getId() == player:getId()
		if spec:isMonster() and not onTank and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 then
			local sp = spec:getPosition()
			local d = sp.z == a.z and a:getDistance(sp) or 99
			if d >= 3 and d <= (cfg().lureSeek or 8) and (not bestD or d < bestD) then
				best, bestD = spec, d
			end
		end
	end
	if best then
		state.lure, state.lureTarget, state.lureIdleSince = "out", best:getId(), nil
		P.face(group, a, best:getPosition())
		state.partyPulling = true
		Bot.walkTowards(player, state, best:getPosition())
		return
	end
	if #onMe == 0 and not home then
		P.advance(group) -- em formação a party fica na posição original e o tanque puxa de lá
	end
	state.lureIdleSince = nil
end

-- Muda o ponto da party sem passar para o lado dos spawns (os magos iriam junto para o meio dos
-- monstros; 14/12, Thiago: "o druid saiu da formação e não voltou mais").
function P.setAnchor(group, pos)
	local x = pos.x
	if group.maxAnchorX and x > group.maxAnchorX then
		x = group.maxAnchorX
	end
	group.anchor = Position(x, pos.y, pos.z)
end

-- Para onde a party olha (de onde vêm os monstros): os outros ficam do lado oposto.
function P.face(group, from, to)
	local dx, dy = to.x - from.x, to.y - from.y
	local fx = dx > 0 and 1 or (dx < 0 and -1 or 0)
	local fy = dy > 0 and 1 or (dy < 0 and -1 or 0)
	if math.abs(dx) > 2 * math.abs(dy) then fy = 0 end
	if math.abs(dy) > 2 * math.abs(dx) then fx = 0 end
	if fx ~= 0 or fy ~= 0 then
		group.face = { fx, fy }
	end
end

-- Ponto da party anda até advanceStep quadrados para o próximo ponto da rota.
function P.advance(group)
	local route = group.route
	if not route or #route == 0 then
		return
	end
	group.routeIdx = (group.routeIdx or 0) % #route + 1
	local target = route[group.routeIdx]
	local a = group.anchor
	local step = cfg().advanceStep or 6
	local dx, dy = target.x - a.x, target.y - a.y
	local d = math.max(math.abs(dx), math.abs(dy))
	local nx, ny = target.x, target.y
	if d > step then
		nx = a.x + math.floor(dx * step / d + 0.5)
		ny = a.y + math.floor(dy * step / d + 0.5)
		group.routeIdx = group.routeIdx - 1 -- ainda não chegou no ponto da rota
	end
	P.face(group, a, target)
	P.setAnchor(group, Position(nx, ny, a.z))
	group.advances = (group.advances or 0) + 1
end

-- Linha da formação: distância atrás do tanque (para o lado sem monstros). Paladino no meio,
-- para pegar o monstro que passar; druida e feiticeiro atrás; monge colado no tanque.
function P.lineBack(player, role)
	if role == "tank" then
		return 0
	end
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	local c = cfg()
	if base == 3 then
		return c.paladinBack or 2
	elseif role == "melee" then
		return 1
	end
	return c.mageBack or 4
end

-- Deslocamento x na entrada: tanque à frente (+), os outros atrás dele.
function P.formationOffset(player, role, i)
	return (cfg().tankFront or 3) - P.lineBack(player, role)
end

-- Forma��o s� com tanque jogador entre os membros; sem ele desliga (devolve true se desligou).
function P.formationNeedsTank(group)
	if not group or not group.formation then
		return false
	end
	for _, m in pairs(group.members or {}) do
		if m.role == "tank" then
			return false
		end
	end
	group.formation, group.anchor, group.maxAnchorX, group.homeAnchor, group.face = nil, nil, nil, nil, nil
	return true
end

-- Lugar do membro na formação: atrás do tanque, na mesma altura (os magos um acima/abaixo).
function P.formationSlot(player, state, group)
	local p = state.party
	if not group.formation or p.role == "tank" then
		return nil
	end
	local tank
	for guid, m in pairs(group.members) do
		if m.role == "tank" then
			tank = Player(guid)
		end
	end
	if not tank then
		return nil
	end
	local kp = group.anchor or tank:getPosition()
	local back = P.lineBack(player, p.role)
	-- padrão fixo: todos à esquerda do tanque, monstros à direita (os spawns da sala de party ficam
	-- do lado direito). Não gira quando o tanque vai buscar (14/12, Thiago)
	local f = { 1, 0 }
	-- magos na diagonal do tanque, fora da linha da onda/sopro de dragon e dragon lord; os dois na
	-- mesma diagonal, atrás e para o lado (14/12, Thiago)
	-- 14/12, Thiago: paladino na diagonal perto do tanque (2 atrás, 2 abaixo); magos na mesma linha,
	-- mais à esquerda (druida 4 atrás, o segundo mago mais 2), um sem bater no outro
	local me = group.members[player:getGuid()]
	local c = cfg()
	local wide = c.formationRow or 2
	-- magos do lado da sala com menos espaço (party na metade de cima = magos acima da linha do
	-- tanque); paladino e monge do outro lado, entre os magos e os monstros que vêm de lá (14/12, Thiago)
	local vs = P.mageSide(group, kp)
	if baseVoc(player) == 3 then
		back, wide = c.paladinBack or 2, -vs * wide
	elseif p.role == "melee" then
		back, wide = c.monkBack or 0, -vs * (c.monkSide or 1)
	elseif p.role == "damage" or p.role == "healer" then
		local k = (me and me.diag or 1) - 1
		back, wide = (c.mageSlotBack or 4) + (c.mageGap or 2) * k, vs * wide
	else
		wide = 0
	end
	return Position(kp.x - f[1] * back - f[2] * wide, kp.y - f[2] * back + f[1] * wide, kp.z)
end

-- Lado dos magos (-1 acima, 1 abaixo da linha do tanque): o lado da sala mais perto da parede,
-- onde nascem menos monstros. Sem sala conhecida: abaixo (como antes).
function P.mageSide(group, kp)
	local area = group.room and group.room.area
	if not area or not kp then
		return 1
	end
	local cy = (area.from.y + area.to.y) / 2
	return kp.y < cy and -1 or 1
end

-- Fora do lugar da formação (mais de 1 quadrado): anda até ele.
-- Outro membro (fora o tanque) a 1 quadrado de mim.
function P.crowded(player, group)
	local pos = player:getPosition()
	for guid, m in pairs(group.members) do
		if guid ~= player:getGuid() and m.role ~= "tank" then
			local o = Player(guid)
			if o and o:getPosition().z == pos.z and o:getPosition():getDistance(pos) <= 1 then
				return true
			end
		end
	end
	return false
end

-- UE (14/12, Thiago: "quando der, o druid e o mago chegarem próximos e darem UE"): com vários
-- monstros colados no tanque, a party bem de vida e mana sobrando, o druida/feiticeiro chega pelo
-- lado esquerdo do tanque, solta a magia de área forte do assistente (exevo gran mas ...) e volta
-- para o lugar dele na formação.
function P.ueBurst(player, state, group, hitMe)
	local p = state.party
	local base = baseVoc(player)
	if not (p.role == "damage" or p.role == "healer") or not (base == 1 or base == 2) or hitMe or state.partyChasing then
		state.ueSince = nil
		return false
	end
	local c = cfg()
	if nowMs() < (state.nextUE or 0) then
		return false
	end
	local Bot = bot()
	local words = Bot and Bot.getSettings(player).areaSpell or ""
	if not words:find("^exevo gran mas") or not Bot.canUseSpell(player, words) or not Bot.spellReady(player, words) then
		return false
	end
	local sp = Spell(words)
	local cost = sp and sp.mana and tonumber(sp:mana()) or 0
	local reserve = (p.role == "healer" and (c.ueHealerManaPct or 50) or (c.ueManaPct or 30)) * player:getMaxMana() / 100
	if player:getMana() < cost + reserve then
		return false
	end
	local tank
	for guid, m in pairs(group.members) do
		local pl = Player(guid)
		if pl and pl:getHealth() * 100 / math.max(1, pl:getMaxHealth()) < (c.uePartyHp or 70) then
			return false -- alguém precisando de cura: o druida fica curando
		end
		if m.role == "tank" then
			tank = pl
		end
	end
	-- 16/12 (Thiago: "a UE ele está dando sem chegar perto, ficando sempre parado"): sem tanque
	-- jogador, o Mercenário Tanque segura o bolo e o druida/feiticeiro chega perto dele para a UE
	if not tank and Gerivia.Mercs and Gerivia.Mercs.activeFor then
		local entry = Gerivia.Mercs.activeFor(player)
		local mt = entry and entry.ids and entry.ids.tank and Creature(entry.ids.tank)
		if mt and mt:getHealth() > 0 then
			tank = mt
		end
	end
	if not tank then
		return false
	end
	local kp, pos = tank:getPosition(), player:getPosition()
	if kp.z ~= pos.z then
		return false
	end
	local pile, inRange = 0, 0
	local radius = c.ueRadius or 4
	for _, spec in ipairs(Game.getSpectators(kp, false, false, 3, 3, 3, 3)) do
		local t = spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getTarget()
		if t and t:getId() == tank:getId() then
			pile = pile + 1
			if pos:getDistance(spec:getPosition()) <= radius then
				inRange = inRange + 1
			end
		end
	end
	local need = c.ueMin or 4
	if pile < need then
		state.ueSince = nil
		return false
	end
	if inRange >= need then
		state.ueSince = nil
		if Bot.cast(player, words) then
			state.ues = (state.ues or 0) + 1
			state.nextUE = nowMs() + (c.ueEveryMs or 4000)
			return false -- soltou: volta para o lugar
		end
		state.nextUE = nowMs() + 1000
		return false
	end
	state.ueSince = state.ueSince or nowMs()
	if nowMs() - state.ueSince > (c.ueApproachMs or 4000) then
		state.ueSince, state.nextUE = nil, nowMs() + 6000 -- não chegou: desiste por um tempo
		return false
	end
	-- chega pelo lado da party (esquerda do tanque), fora da linha dos beams
	local spot = P.beamSafeSlot(player, group, Position(kp.x - (c.ueSpotBack or 2), kp.y, kp.z))
	return Bot.walkTowards(player, state, spot) and true or false
end

-- Beams e ondas (14/12, Thiago: "o druid ficou na reta das beams"): monstro de beam acerta tudo na
-- mesma linha ou coluna dele; de onda (cone), também 1 quadrado para o lado. beamMonsters dá a
-- folga por monstro (0 = só a linha, 1 = cone). Só conta quem está a até beamRange quadrados.
function P.inBeam(pos, group, monsters)
	local list = cfg().beamMonsters or {}
	local range = cfg().beamRange or 8
	for _, m in ipairs(monsters) do
		local w = list[m:getName():lower()]
		local mp = w and m:getPosition()
		if mp and mp.z == pos.z then
			local dx, dy = math.abs(mp.x - pos.x), math.abs(mp.y - pos.y)
			if (dx <= w and dy <= range) or (dy <= w and dx <= range) then
				return true
			end
		end
	end
	return false
end

local function beamMonstersNear(pos)
	local out = {}
	local list = cfg().beamMonsters or {}
	for _, spec in ipairs(Game.getSpectators(pos, false, false, 9, 9, 9, 9)) do
		if spec:isMonster() and list[spec:getName():lower()] and not (spec.getMaster and spec:getMaster()) then
			out[#out + 1] = spec
		end
	end
	return out
end

-- Lugar da formação fora das linhas de beam: o próprio, ou o quadrado livre mais perto dele (até 2),
-- sem passar para a direita dele (o lado dos monstros).
function P.beamSafeSlot(player, group, slot)
	local monsters = beamMonstersNear(slot)
	if #monsters == 0 or not P.inBeam(slot, group, monsters) then
		return slot
	end
	local best, bestD
	for r = 1, cfg().beamDodge or 2 do
		for dx = -r, 0 do
			for dy = -r, r do
				if math.max(math.abs(dx), math.abs(dy)) == r then
					local np = Position(slot.x + dx, slot.y + dy, slot.z)
					local t = Tile(np)
					local mine = player:getPosition()
					local free = t and not t:getFieldItem() and ((np.x == mine.x and np.y == mine.y) or t:queryAdd(player) == RETURNVALUE_NOERROR)
					if free and not P.inBeam(np, group, monsters) then
						local d = math.abs(dx) + math.abs(dy)
						if not bestD or d < bestD then
							best, bestD = np, d
						end
					end
				end
			end
		end
		if best then
			return best
		end
	end
	return slot
end

function P.toSlot(player, state, group)
	if (state.partyDodgeUntil or 0) > nowMs() then
		return false
	end
	local slot = P.formationSlot(player, state, group)
	if not slot then
		return false
	end
	local pos = player:getPosition()
	local leash = state.backToSlot and 0 or (cfg().slotLeash or 2)
	if P.crowded(player, group) then
		leash = 0 -- colado em outro da party: volta para o seu lugar
	end
	local p = state.party
	if p and p.role == "melee" then
		leash = 0 -- monge: sempre no lugar ao lado do tanque, nunca à frente dele
	end
	if p and (p.role == "damage" or p.role == "healer") then
		local safe = P.beamSafeSlot(player, group, slot)
		if safe ~= slot then
			slot, leash = safe, 0 -- na linha de um beam: vai exatamente para o quadrado seguro
		end
	end
	if slot.z ~= pos.z or pos:getDistance(slot) <= leash then
		state.backToSlot = nil
		return false
	end
	local Bot = bot()
	local walking = Bot and Bot.walkTowards and Bot.walkTowards(player, state, slot) or false
	if not walking and Bot and Bot.fieldPath and player.autoWalk
		and player:getHealth() * 100 >= (cfg().fieldBackMinHp or 50) * math.max(1, player:getMaxHealth()) then
		-- sem caminho limpo (o chão do Inferno fica cheio de fogo e a busca normal não pisa em
		-- campo): volta pelo fogo, poucos passos por vez (15/12, o monge ficava parado a 9 do lugar)
		local path = Bot.fieldPath(player, pos, slot, 12)
		if path and path[1] then
			local steps = {}
			for i = 1, math.min(#path, 3) do
				steps[i] = path[i]
			end
			player:autoWalk(steps)
			walking = true
		end
	end
	if walking then
		-- voltando para o lugar: trocar de alvo no caminho não corta os passos (o monge batia no
		-- que encostava e nunca voltava para o lado do tanque, 15/12)
		state.slotWalkAt = nowMs()
	end
	return walking
end

-- Monstro virou para o mago/paladino/druida: se o tanque tem espaço em volta e não há risco de
-- morrer num combo, passa por dentro do tanque (vai para o lado dele oposto ao monstro); o
-- monstro vem atrás, fica colado no tanque e o exeta res pega (14/12, Thiago).
function P.dodgeToTank(player, state, group, onMe)
	local p = state.party
	if not (p.role == "damage" or p.role == "healer") or #onMe == 0 or nowMs() < (state.nextDodge or 0) then
		return false
	end
	-- com paladino ou monge na party, o mago fica no lugar: quem vem tirar o monstro é ele
	-- (P.mageRescueTarget). Atravessando o tanque o druida ia parar à direita, no meio dos
	-- monstros (14/12, Thiago)
	if group.formation and baseVoc(player) ~= 3 then
		for guid in pairs(group.members) do
			local o = Player(guid)
			if o and o:getHealth() > 0 and P.isRescuer(o, group) then
				return false
			end
		end
	end
	local tank
	for guid, m in pairs(group.members) do
		if m.role == "tank" then
			tank = Player(guid)
		end
	end
	if not tank then
		return false
	end
	local pos, kp = player:getPosition(), tank:getPosition()
	-- paladino vai de mais longe (fica entre o tanque e os magos); mago só de perto, senão
	-- atravessa para o lado dos monstros (14/12, Thiago: "o sorcerer ficou do lado direito")
	local maxD = baseVoc(player) == 3 and (cfg().dodgeMaxDistancePaladin or 7) or (cfg().dodgeMaxDistance or 4)
	if kp.z ~= pos.z or pos:getDistance(kp) > maxD then
		return false
	end
	local Bot0 = bot()
	local ts = Bot0 and Bot0.active and Bot0.active[tank:getId()]
	if group.formation and ts and ts.lure and ts.lure ~= "hold" then
		return false -- tanque buscando monstro: o mago fica no lugar
	end
	local hp = player:getHealth() * 100 / math.max(1, player:getMaxHealth())
	if hp < (cfg().dodgeMinHp or 50) or #onMe > (cfg().dodgeMaxAttackers or 2) then
		return false -- risco de combo: fica com a cura/fuga normal do bot
	end
	local away = false
	for _, m in ipairs(onMe) do
		if m:getPosition():getDistance(kp) > 1 then
			away = true -- tem monstro fora do alcance do exeta res
		end
	end
	if not away then
		return false
	end
	local best, bestScore
	for _, d in ipairs(STEPS) do
		local np = Position(kp.x + d[1], kp.y + d[2], kp.z)
		local t = (not group.formation or d[1] <= 0) and Tile(np) -- formação: só do lado esquerdo do tanque
		if t and not t:getFieldItem() and (np.x ~= pos.x or np.y ~= pos.y) and t:queryAdd(player) == RETURNVALUE_NOERROR then
			local score = 0
			for _, m in ipairs(onMe) do
				score = score + np:getDistance(m:getPosition())
			end
			if not bestScore or score > bestScore then
				best, bestScore = np, score
			end
		end
	end
	if not best then
		return false -- tanque cercado: fica e os outros matam o monstro do mago primeiro
	end
	local path = player:getPathTo(best, 0, 0, true, true, 10)
	if not path or not path[1] then
		return false
	end
	local Bot = bot()
	path = Bot.forwardPath and Bot.forwardPath(path) or path
	state.nextDodge = nowMs() + (cfg().dodgeMs or 3000)
	state.partyDodgeUntil = nowMs() + (cfg().dodgeMs or 3000)
	state.dodges = (state.dodges or 0) + 1
	if player.autoWalk then
		player:autoWalk(path)
	else
		player:move(path[1])
	end
	return true
end

-- Monstro com pouca vida na tela: todos focam nele para terminar (14/12, Thiago).
function P.focusTarget(player, state)
	local p = state.party
	local group = p and P.groups[p.leaderGuid]
	if not group then
		return nil
	end
	local pos = player:getPosition()
	local best, bestHp
	for _, spec in ipairs(Game.getSpectators(pos, false, false, 7, 7, 5, 5)) do
		if spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 and spec:getPosition().z == pos.z then
			local hp = spec:getHealth() * 100 / math.max(1, spec:getMaxHealth())
			if hp <= (cfg().focusAt or 40) and (not bestHp or hp < bestHp) then
				best, bestHp = spec, hp
			end
		end
	end
	return best
end

-- Alvo na party: primeiro o monstro que está num membro que não é o tanque (o de menor vida);
-- com o tanque segurando o resto, os outros tiram o monstro de cima do mago.
function P.peelTarget(player, state)
	local p = state.party
	local group = p and P.groups[p.leaderGuid]
	if not group or p.role == "tank" then
		return nil
	end
	local pos = player:getPosition()
	local best, bestHp
	for _, spec in ipairs(Game.getSpectators(pos, false, false, 7, 7, 5, 5)) do
		if spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 then
			local t = spec:getTarget()
			local m = t and t:isPlayer() and group.members[t:getGuid()]
			if m and m.role ~= "tank" and spec:getPosition().z == pos.z then
				local hp = spec:getHealth() * 100 / math.max(1, spec:getMaxHealth())
				if not bestHp or hp < bestHp then
					best, bestHp = spec, hp
				end
			end
		end
	end
	return best
end

-- Monstro num mago (druida/feiticeiro): o paladino e o monge vão até ele, para o mago não
-- ficar apanhando sozinho; matou, voltam para o lugar (14/12, Thiago). Só o mais perto do
-- rescuer, até rescueMax quadrados.
function P.isRescuer(player, group)
	local m = group and group.members[player:getGuid()]
	return m ~= nil and (m.role == "melee" or baseVoc(player) == 3)
end

function P.mageRescueTarget(player, state)
	local p = state.party
	local group = p and P.groups[p.leaderGuid]
	if not group or not group.formation or group.barrier or not P.isRescuer(player, group) then
		return nil
	end
	local pos = player:getPosition()
	local maxD = cfg().rescueMax or 8
	-- só monstro perto do lugar dele na formação: socorrendo um atrás do outro o monge ia parar a
	-- 20 quadrados do grupo (15/12)
	local slot = P.formationSlot(player, state, group)
	if slot and (slot.z ~= pos.z or pos:getDistance(slot) > maxD) then
		return nil
	end
	local best, bestD
	for _, spec in ipairs(Game.getSpectators(pos, false, false, maxD, maxD, maxD, maxD)) do
		if spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 then
			local t = spec:getTarget()
			local m = t and t:isPlayer() and group.members[t:getGuid()]
			local sp = spec:getPosition()
			if m and (m.role == "damage" or m.role == "healer") and baseVoc(t) ~= 3 and sp.z == pos.z then
				local d = pos:getDistance(sp)
				if d <= maxD and (not slot or sp:getDistance(slot) <= maxD) and (not bestD or d < bestD) then
					best, bestD = spec, d
				end
			end
		end
	end
	return best
end

-- Monstro mais perto do paladino/magos (até threatRadius): é o que mais pode virar para eles.
-- Empate: o de menor vida (14/12, Thiago: "tem q vir o monstro mais perto primeiro").
function P.threatTarget(player, state)
	local p = state.party
	local group = p and P.groups[p.leaderGuid]
	if not group or p.role == "tank" then
		return nil
	end
	local backs = {}
	for guid, m in pairs(group.members) do
		local pl = m.role ~= "tank" and Player(guid)
		if pl then
			backs[#backs + 1] = pl:getPosition()
		end
	end
	local pos = player:getPosition()
	local radius = cfg().threatRadius or 2
	local best, bestD, bestHp
	for _, spec in ipairs(Game.getSpectators(pos, false, false, 7, 7, 5, 5)) do
		if spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 then
			local sp = spec:getPosition()
			local d
			for _, bp in ipairs(backs) do
				if bp.z == sp.z then
					local dd = bp:getDistance(sp)
					d = (not d or dd < d) and dd or d
				end
			end
			if d and d <= radius then
				local hp = spec:getHealth() * 100 / math.max(1, spec:getMaxHealth())
				if not bestD or d < bestD or (d == bestD and hp < bestHp) then
					best, bestD, bestHp = spec, d, hp
				end
			end
		end
	end
	return best
end

-- Tanque mercen�rio vivo quando a party n�o tem tanque jogador (nil se tem ou se n�o h�).
function P.mercTank(player, group)
	for _, m in pairs(group.members or {}) do
		if m.role == "tank" then
			return nil
		end
	end
	local Mercs = Gerivia.Mercs
	local entry = Mercs and Mercs.activeFor and Mercs.activeFor(player)
	local mt = entry and entry.ids and entry.ids.tank and Creature(entry.ids.tank)
	return mt and mt:getHealth() > 0 and mt or nil
end

-- Lugar entre o Mercenário Tanque e os magos (druida e feiticeiro): mercTankLeash sqm do tanque na
-- direção deles, para segurar quem passar do tanque (19/12, Thiago: "se posicionar entre o knight e
-- os magos pra proteger eles"). Sem magos vivos: o próprio tanque.
function P.mercGuardSpot(player, tank)
	local Mercs = Gerivia.Mercs
	local entry = Mercs and Mercs.activeFor and Mercs.activeFor(player)
	local kp = tank:getPosition()
	local sx, sy, n = 0, 0, 0
	for _, role in ipairs({ "healer", "mage" }) do
		local m = entry and entry.ids and entry.ids[role] and Creature(entry.ids[role])
		local mp = m and m:getHealth() > 0 and m:getPosition()
		if mp and mp.z == kp.z then
			sx, sy, n = sx + mp.x, sy + mp.y, n + 1
		end
	end
	if n == 0 then
		return kp, cfg().mercTankLeash or 3
	end
	local dx, dy = sx / n - kp.x, sy / n - kp.y
	local len = math.sqrt(dx * dx + dy * dy)
	local step = math.min(len / 2, 2)
	if len < 1 then
		return kp, 1
	end
	return Position(kp.x + math.floor(dx / len * step + 0.5), kp.y + math.floor(dy / len * step + 0.5), kp.z), 1
end

-- Sozinho com mercen�rios (sem party), lutando e sem ser mago: vai para o lugar entre o tanque e os
-- magos. Devolve "walking", "hold" ou nil (sem alvo/sem tanque: o bot segue a rota como sempre).
function P.soloMercGuard(player, state)
	local bv = baseVoc(player)
	local target = player:getTarget()
	if bv == 1 or bv == 2 or not target then
		return nil
	end
	local Mercs = Gerivia.Mercs
	local entry = Mercs and Mercs.byOwner and Mercs.byOwner[player:getId()]
	local mt = entry and entry.ids and entry.ids.tank and Creature(entry.ids.tank)
	if not mt or mt:getHealth() <= 0 then
		return nil
	end
	local to, leash = P.mercGuardSpot(player, mt)
	local from = player:getPosition()
	local c = cfg()
	if from.z ~= to.z or from:getDistance(to) > (c.regroupMaxDistance or 40) then
		return nil
	end
	-- 19/12 (Thiago: "os mercen�rios se mexem e ca�am em grupo e ela tem que acompanhar"; "n�o quero
	-- ela parada, quero ela se posicionando junto no grupo"): lutando, sempre no lugar entre o tanque
	-- e os magos, que anda com eles; no lugar atira de l�. S� sai do grupo se o alvo estiver fora do
	-- alcance do lugar (sem isso ficava parada sem acertar, #190)
	if from:getDistance(to) > leash then
		local Bot = bot()
		return Bot and Bot.walkTowards and Bot.walkTowards(player, state, to) and "walking" or nil
	end
	local tp = target:getPosition()
	if tp.z ~= to.z or to:getDistance(tp) > (c.guardShotRange or 5) or (to.isSightClear and not to:isSightClear(tp)) then
		return nil
	end
	return "hold"
end

-- Anda para o lugar entre o tanque e os magos quando saiu dele. Devolve true se andou.
function P.followMercTank(player, state, group)
	local mt = P.mercTank(player, group)
	if not mt then
		return false
	end
	local to, leash = P.mercGuardSpot(player, mt)
	local from = player:getPosition()
	if from.z ~= to.z or from:getDistance(to) <= leash then
		return false
	end
	local Bot = bot()
	return Bot and Bot.walkTowards and Bot.walkTowards(player, state, to) or false
end

function P.regroup(player, state)
	local p = state.party
	if not p or player:getGuid() == p.leaderGuid then
		return false
	end
	local group = P.groups[p.leaderGuid]
	if group and group.formation then
		if player.getFollowCreature and player:getFollowCreature() then
			player:setFollowCreature(nil)
			state.followId = nil
		end
		P.toSlot(player, state, group)
		return true -- sem alvo: fica no lugar dele (não sai andando pela rota)
	end
	local leader = Player(p.leaderGuid)
	if not leader then
		return false
	end
	local from, to = player:getPosition(), leader:getPosition()
	if from.z ~= to.z or from:getDistance(to) <= P.memberSpread(p) or from:getDistance(to) > (cfg().regroupMaxDistance or 40) then
		return false
	end
	local Bot = bot()
	return Bot and Bot.walkTowards and Bot.walkTowards(player, state, to) or false
end

-- Dois jogadores na mesma hunt em party (o dono de um summon conta como o jogador).
function P.sameHunt(a, b)
	if not a or not b or a:getId() == b:getId() then
		return false
	end
	local la = P.byMember[a:getGuid()]
	return la ~= nil and la == P.byMember[b:getGuid()]
end

local function ownerPlayer(c)
	if c:isPlayer() then
		return c
	end
	local master = c.getMaster and c:getMaster()
	return master and master:isPlayer() and master or nil
end

-- Na sala da party a magia de área não pega os companheiros (o servidor é PvP: sem isso o
-- bot não usava área com alguém da party perto, e a mão acertava o amigo e ganhava skull).
-- Quem recolhe o loot da party: o tanque segura, então o loot dos monstros dele vai para quem luta
-- colado (monge); sem monge, para o paladino (14/12, Thiago).
function P.looter(group)
	local pick
	for guid, m in pairs(group.members) do
		local pl = m.role ~= "tank" and Player(guid)
		if pl and pl:getHealth() > 0 then
			if m.role == "melee" then
				return pl
			elseif baseVoc(pl) == 3 then
				pick = pick or pl
			end
		end
	end
	return pick
end

local COIN_VALUE = { [3031] = 1, [3035] = 100, [3043] = 10000 }

-- Recolhe o corpo na hora da morte, igual ao loot automático da hunt sozinho: moedas vão para o
-- banco e os itens para a mochila de quem recolhe. Mochila cheia: o resto fica no corpo (o tanque
-- recolhe pelo loot automático dele).
function P.collectCorpse(group, corpse)
	local looter = P.looter(group)
	local bp = looter and looter:getSlotItem(CONST_SLOT_BACKPACK)
	if not bp or not corpse or not corpse.getItems then
		return 0
	end
	local cp, lp = corpse:getPosition(), looter:getPosition()
	if cp.z ~= lp.z or cp:getDistance(lp) > (cfg().lootRange or 7) then
		return 0
	end
	local B = bot()
	local st = B and B.active[looter:getId()]
	-- o que o jogador marcou "não pegar" no loot (assistente) fica no corpo, igual ao loot automático
	local skip = B and B.lootSkipIds and B.lootSkipIds(looter, st) or {}
	local moved, gold = 0, 0
	for _, item in ipairs(corpse:getItems()) do
		local coin = COIN_VALUE[item:getId()]
		if skip[item:getId()] then
			-- fica no corpo
		elseif coin then
			gold = gold + coin * item:getCount()
			item:remove()
		elseif item:moveTo(bp) then
			moved = moved + 1
		end
	end
	if gold > 0 then
		looter:setBankBalance(looter:getBankBalance() + gold)
	end
	if st then
		st.partyLooted = (st.partyLooted or 0) + moved
		st.partyGold = (st.partyGold or 0) + gold
	end
	return moved, gold
end

if EventCallback then
	local pl = EventCallback("GeriviaPartyHuntLoot")
	function pl.monsterPostDropLoot(monster, corpse)
		local ownerId = corpse and corpse.getCorpseOwner and corpse:getCorpseOwner()
		local owner = ownerId and ownerId ~= 0 and Player(ownerId)
		local leaderGuid = owner and P.byMember[owner:getGuid()]
		local group = leaderGuid and P.groups[leaderGuid]
		local me = group and group.members[owner:getGuid()]
		if me and me.role == "tank" and group.formation then
			P.collectCorpse(group, corpse)
		end
	end
	pl:register()
end

if EventCallback then
	local ff = EventCallback("GeriviaPartyHuntNoFriendlyFire")
	function ff.creatureOnTargetCombat(attacker, target)
		if attacker and target and target:isPlayer() then
			local a = ownerPlayer(attacker)
			if a and P.sameHunt(a, target) then
				return false -- o Canary lê o retorno como booleano: false bloqueia
			end
		end
		return true
	end
	ff:register()
end

-- Saiu da party no jogo = sai da hunt.
local logout = CreatureEvent("GeriviaPartyHuntLogout")
function logout.onLogout(player)
	local leaderGuid = P.byMember[player:getGuid()]
	if leaderGuid and bot() and bot().active[player:getId()] then
		bot().stop(player, "logout")
	end
	return true
end
logout:register()

local login = CreatureEvent("GeriviaPartyHuntLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaPartyHuntLogout")
	local text = not P.byMember[player:getGuid()] and P.takeSummary(player:getGuid())
	if text then
		local guid = player:getGuid()
		addEvent(function()
			local p = Player(guid)
			if p then
				if Gerivia.Text and Gerivia.Text.show then
					Gerivia.Text.show(p, 2160, text)
				else
					p:showTextDialog(2160, text)
				end
			end
		end, 2000)
	end
	return true
end
login:register()
