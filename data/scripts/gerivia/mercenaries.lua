-- Gerivia: party de mercenários do bot (14/12, Thiago). Incluída no VIP, sem aumentar o preço.
-- Na hunt dedicada (sala privada) com o bot ligado, o VIP pode levar mercenários que completam os
-- papéis que faltam: tanque, curandeira e arqueiro. São companheiros (summons) com nome claro: não
-- entram na lista de online, no ranking nem nas contas, e somem quando o bot desliga.
-- O servidor controla tudo por script (sem magia nem mana):
--   tanque     puxa para ele os monstros que atacam o dono ou a party
--   curandeira cura quem da party estiver com menos vida
--   arqueiro   ataca o alvo do dono
-- 18/12: são 4 (tanque, druida, arqueiro e feiticeiro), completam as vocações e todos atacam.
-- Força pelo nível do dono. Pagamento: a XP é dividida como numa party, cada um conta como jogador
-- (M.xpFactor, chamado em data/events/scripts/player.lua), e ficam com 20%
-- do resultado em ouro da hunt. Com eles a hunt aceita até 15 níveis abaixo do mínimo.
-- Números em gerivia_config.lua (Gerivia.Config.mercs).

Gerivia = Gerivia or {}
Gerivia.Mercs = Gerivia.Mercs or { byOwner = {} }
local M = Gerivia.Mercs

local function cfg()
	return Gerivia.Config.mercs
end

local function nowMs()
	return systemTime and systemTime() or os.time() * 1000
end

-- 18/12 (Thiago: "vamos colocar as 4 profissões", "todos devem atacar e dividir exp"): os
-- mercenários completam knight (tanque), druid (druida), paladin (arqueiro) e sorcerer (feiticeiro).
-- Cada um conta como um jogador da party na divisão da XP (M.xpFactor).
M.ROLES = { "tank", "healer", "damage", "mage" }
M.NAMES = { tank = "Mercenario Tanque", healer = "Mercenaria Druida", damage = "Mercenario Arqueiro", mage = "Mercenario Feiticeiro" }
M.LABELS = { tank = "tanque", healer = "druida", damage = "arqueiro", mage = "feiticeiro" }
-- vocação base de cada papel (para contar as vocações da party) e papel de cada vocação do jogador
M.ROLE_VOC = { tank = 4, healer = 2, damage = 3, mage = 1 }
M.VOC_ROLE = { [1] = "mage", [2] = "healer", [3] = "damage", [4] = "tank", [9] = "melee" }

-- Tipos de monstro dos mercenários (sem ataques próprios: o script faz tudo).
local OUTFITS = {
	tank = { lookType = 131, lookHead = 95, lookBody = 113, lookLegs = 113, lookFeet = 115, lookAddons = 3 },
	healer = { lookType = 148, lookHead = 95, lookBody = 86, lookLegs = 86, lookFeet = 115, lookAddons = 3 }, -- druida
	damage = { lookType = 129, lookHead = 95, lookBody = 116, lookLegs = 120, lookFeet = 115, lookAddons = 3 },
	mage = { lookType = 130, lookHead = 95, lookBody = 94, lookLegs = 94, lookFeet = 115, lookAddons = 3 }, -- feiticeiro
}

function M.registerTypes()
	if not Game.createMonsterType then
		return
	end
	for role, name in pairs(M.NAMES) do
		local mType = Game.createMonsterType(name)
		if mType then
			local m = {}
			m.description = "um mercenario"
			m.experience = 0
			m.outfit = OUTFITS[role]
			m.health = 500
			m.maxHealth = 500
			m.race = "blood"
			m.corpse = 0
			m.speed = 230
			m.manaCost = 0
			m.changeTarget = { interval = 4000, chance = 0 }
			m.strategiesTarget = { nearest = 100 }
			m.flags = {
				summonable = false,
				attackable = true,
				hostile = false,
				convinceable = false,
				pushable = false,
				rewardBoss = false,
				illusionable = false,
				canPushItems = true,
				canPushCreatures = true,
				staticAttackChance = 90,
				targetDistance = role == "tank" and 1 or 3,
				runHealth = 0,
				healthHidden = false,
				isBlockable = false,
				canWalkOnEnergy = true,
				canWalkOnFire = true,
				canWalkOnPoison = true,
			}
			m.light = { level = 0, color = 0 }
			m.voices = { interval = 5000, chance = 0 }
			m.loot = {}
			m.attacks = {}
			local rc = cfg()[role] or {}
			m.defenses = { defense = rc.defense or 20, armor = rc.armor or 20, mitigation = role == "tank" and 1.2 or 0.6 }
			m.elements = {}
			m.immunities = { { type = "paralyze", condition = true }, { type = "invisible", condition = true } }
			mType:register(m)
		end
	end
end
M.registerTypes()

-- Quem pode e quer levar mercenários -------------------------------------------------------

function M.wants(player)
	if not cfg().enabled or not player:isVip() then
		return false
	end
	if Gerivia.PartyAccess and not Gerivia.PartyAccess.allowed(player) then
		return false -- fase de teste: só contas liberadas
	end
	local Bot = Gerivia.Bot
	return Bot and Bot.getSettings and (tonumber(Bot.getSettings(player).mercs) or 0) ~= 0 or false
end

-- Quantos níveis abaixo do mínimo da hunt o jogador pode entrar.
function M.levelAllowance(player)
	return M.wants(player) and cfg().levelBelow or 0
end

-- Vocação base do jogador (0 se não tiver).
local function baseVoc(player)
	local voc = player and player.getVocation and player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	if base == 0 and voc and voc.getId then
		base = voc:getId()
	end
	return base
end
M.baseVoc = baseVoc

-- Papel de mercenário que a vocação do jogador já cobre: knight tank, druid healer, paladin damage,
-- sorcerer mage, monk melee (o monk ocupa o lugar do arqueiro).
function M.vocRole(player)
	return M.VOC_ROLE[baseVoc(player)] or "damage"
end

-- Papéis que faltam: roles = { tank = true, ... } dos jogadores presentes (M.vocRole).
function M.missingRoles(roles)
	local out = {}
	local covered = {
		tank = roles.tank,
		healer = roles.healer,
		damage = roles.damage or roles.melee,
		mage = roles.mage,
	}
	for _, r in ipairs(M.ROLES) do
		if not covered[r] then
			out[#out + 1] = r
		end
	end
	return out
end

local function scaled(role, key, level)
	local c = cfg()[role]
	local v = c[key]
	return math.floor(v[1] + v[2] * level)
end

-- Chama os mercenários dos papéis que faltam. members: lista de guids da party (ou só o dono).
-- 16/12 (Thiago: "ela e os mercenários não ficaram em party"): o C++ mostra o escudo de party
-- nos mercenários e no dono sozinho com eles (Player::getCreatureShield); aqui só pede ao cliente do
-- dono para redesenhar o próprio escudo quando eles chegam ou vão embora.
function M.refreshShield(owner)
	if owner and owner.sendCreatureShield then
		owner:sendCreatureShield(owner)
	end
end

function M.summon(owner, roles, members)
	if M.byOwner[owner:getId()] then
		return M.byOwner[owner:getId()]
	end
	local missing = M.missingRoles(roles or {})
	if #missing == 0 then
		return nil
	end
	local entry = { ownerGuid = owner:getGuid(), ids = {}, roles = {}, startBank = owner:getBankBalance(), members = members or { owner:getGuid() }, startedAt = os.time() }
	local Bot = Gerivia.Bot
	entry.gold0 = M.huntGold(Bot and Bot.active and Bot.active[owner:getId()])
	local level = owner:getLevel()
	local names = {}
	for _, role in ipairs(missing) do
		local m = Game.createMonster(M.NAMES[role], owner:getPosition(), true, true)
		if m then
			m:setMaster(owner)
			local hp = scaled(role, "hp", level)
			m:setMaxHealth(hp)
			m:addHealth(hp)
			entry.ids[role] = m:getId()
			entry.roles[#entry.roles + 1] = role
			names[#names + 1] = M.LABELS[role]
		end
	end
	if #entry.roles == 0 then
		return nil
	end
	M.byOwner[owner:getId()] = entry
	M.refreshShield(owner)
	local share = math.floor(M.xpFactor(owner) * 100 + 0.5)
	owner:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Mercenários com você: %s. A XP é dividida como numa party (cada mercenário conta como um jogador): você fica com %d%% da XP de cada monstro. Eles ficam com %d%% do ouro da hunt.", table.concat(names, ", "), share, cfg().goldCutPct))
	return entry
end

function M.activeFor(player)
	local entry = M.byOwner[player:getId()]
	if entry then
		return entry
	end
	-- membro de party cujo líder levou mercenários
	local P = Gerivia.PartyHunt
	local leaderGuid = P and P.byMember[player:getGuid()]
	local leader = leaderGuid and Player(leaderGuid)
	return leader and M.byOwner[leader:getId()] or nil
end

-- Bônus da XP compartilhada do Canary (data/events/scripts/party.lua): pelo número de vocações
-- diferentes (até 4) e o tamanho do grupo. 1 vocação 1,2; 2 1,3; 3 1,6; 4 2,0.
function M.shareMult(unique, size)
	local m = 0.1 * unique * unique - 0.2 * unique + 1.3
	if size >= 4 then
		m = m - 0.1
	end
	return m
end

-- Mercenários (vivos ou esperando voltar) do grupo.
function M.count(entry)
	local n = 0
	for _ in pairs(entry and entry.ids or {}) do
		n = n + 1
	end
	return n
end

-- Multiplicador da XP (data/events/scripts/player.lua). 18/12 (Thiago: "a divisão tem que ser igual
-- uma party real, como cada mercenário fosse um player"): XP x bônus das vocações / tamanho do grupo,
-- contando os mercenários como jogadores. Na party de jogadores o Canary já dividiu entre eles
-- (bônus das vocações deles / jogadores); aqui só corrige para o grupo com os mercenários.
function M.xpFactor(player)
	local entry = M.activeFor(player)
	local mercs = M.count(entry)
	if mercs == 0 then
		return 1
	end
	local vocs, players = {}, {}
	for _, guid in ipairs(entry.members or {}) do
		local p = Player(guid)
		if p then
			players[#players + 1] = p
		end
	end
	if #players == 0 then
		players[1] = player
	end
	local realVocs, realCount = {}, 0
	for _, p in ipairs(players) do
		local b = baseVoc(p)
		if not realVocs[b] then
			realVocs[b] = true
			realCount = realCount + 1
		end
		vocs[b] = true
	end
	for role in pairs(entry.ids) do
		vocs[M.ROLE_VOC[role] or 0] = true
	end
	local unique = 0
	for _ in pairs(vocs) do
		unique = unique + 1
	end
	unique = math.min(unique, 4)
	local size = #players + mercs
	local want = M.shareMult(unique, size) / size
	-- o que o Canary já aplicou: XP compartilhada da party (só os jogadores) ou nada (sozinho)
	local party = player.getParty and player:getParty()
	local shared = party and party.isSharedExperienceActive and party:isSharedExperienceActive()
		and party.isSharedExperienceEnabled and party:isSharedExperienceEnabled()
	if shared and #players > 1 then
		local have = M.shareMult(math.min(realCount, 4), #players) / #players
		return want / have
	end
	return want
end

-- Ouro da hunt pelo estado do bot (loot recolhido, venda e reposição), não pela variação do banco:
-- lance ou venda no mercado durante a hunt não entra na conta (15/12, code review).
function M.huntGold(st)
	if not st then
		return 0
	end
	return (st.partyGold or 0) + (st.lootValue or 0) - (st.suppliesSpent or 0)
end

-- Some com os mercenários. chargeGold: cobra a parte deles do ouro ganho (hunt solo; na party
-- a cobrança entra na divisão). state: estado do bot (para medir o ouro da hunt).
function M.dismiss(owner, chargeGold, state)
	local entry = owner and M.byOwner[owner:getId()]
	if not entry then
		return 0
	end
	M.byOwner[owner:getId()] = nil
	for _, id in pairs(entry.ids) do
		local c = Creature(id)
		if c then
			c:remove()
		end
	end
	M.refreshShield(owner)
	local fee = 0
	if chargeGold then
		local gain = state and (M.huntGold(state) - (entry.gold0 or 0)) or (owner:getBankBalance() - entry.startBank)
		gain = math.min(gain, owner:getBankBalance())
		if gain > 0 then
			fee = math.floor(gain * cfg().goldCutPct / 100)
			owner:setBankBalance(owner:getBankBalance() - fee)
			owner:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Os mercenários ficaram com %d gp (%d%% do ouro da hunt).", fee, cfg().goldCutPct))
		end
	end
	return fee
end

-- Uma vez por ciclo do bot do dono ------------------------------------------------------------

local function alive(id)
	local c = id and Creature(id)
	return c and c:getHealth() > 0 and c or nil
end

local function hpPct(c)
	return c:getHealth() * 100 / math.max(1, c:getMaxHealth())
end

-- 16/12 ("ele parece não recuperar a vida do knight"): o Canary descarta a cura de um summon
-- em quem não é jogador (combat.cpp, COMBAT_HEALING com caster summon). Em mercenário a vida
-- entra direto; em jogador segue pelo combate (aparece "You were healed").
-- Elementos de cada mago mercenário: druida gelo/terra; feiticeiro fogo/energia/morte. Cada um com o
-- efeito do strike e o da runa de área (avalanche, stone shower, great fireball, thunderstorm...).
function M.elements(role)
	if role == "mage" then
		return {
			{ COMBAT_FIREDAMAGE, CONST_ME_FIREATTACK, CONST_ME_FIREAREA },
			{ COMBAT_ENERGYDAMAGE, CONST_ME_ENERGYHIT, CONST_ME_ENERGYAREA },
			{ COMBAT_DEATHDAMAGE, CONST_ME_MORTAREA, CONST_ME_MORTAREA },
		}
	end
	return {
		{ COMBAT_EARTHDAMAGE, CONST_ME_SMALLPLANTS, CONST_ME_STONES },
		{ COMBAT_ICEDAMAGE, CONST_ME_ICEATTACK, CONST_ME_ICEAREA },
	}
end

-- Elemento do ataque: o que o monstro resiste menos entre os da vocação (dragões resistem 80% a terra
-- e levam mais de gelo; frost dragons o contrário). Devolve o tipo, o efeito do strike e o da runa.
function M.bestElement(monster, role)
	local mt = monster and monster.getType and monster:getType()
	local list = mt and mt.getElementList and mt:getElementList() or {}
	local best, bestPct
	for _, e in ipairs(M.elements(role)) do
		if e[1] then
			local pct = tonumber(list[e[1]]) or 0
			if not bestPct or pct < bestPct then
				best, bestPct = e, pct
			end
		end
	end
	if not best then
		return COMBAT_PHYSICALDAMAGE, CONST_ME_HITAREA, CONST_ME_HITAREA
	end
	return best[1], best[2] or CONST_ME_HITAREA, best[3] or best[2] or CONST_ME_HITAREA, bestPct
end

-- Monstros na reta do mercenário (4 direções, até length sqm, largura 1). Devolve a direção com mais
-- monstros e a lista deles.
function M.beamLine(pos, length)
	local dirs = { { 0, -1, DIRECTION_NORTH }, { 1, 0, DIRECTION_EAST }, { 0, 1, DIRECTION_SOUTH }, { -1, 0, DIRECTION_WEST } }
	local bestDir, bestList = nil, {}
	local found = M.monstersAround(pos, length)
	for _, d in ipairs(dirs) do
		local list = {}
		for _, mon in ipairs(found) do
			local mp = mon:getPosition()
			local dx, dy = mp.x - pos.x, mp.y - pos.y
			local along = dx * d[1] + dy * d[2]
			local side = d[1] ~= 0 and dy or dx
			if side == 0 and along >= 1 and along <= length then
				list[#list + 1] = mon
			end
		end
		if #list > #bestList then
			bestDir, bestList = d, list
		end
	end
	return bestDir, bestList
end

-- Monstros (sem dono, vivos, no mesmo andar) até radius sqm de pos.
function M.monstersAround(pos, radius)
	local out = {}
	for _, spec in ipairs(Game.getSpectators(pos, false, false, radius, radius, radius, radius)) do
		if spec:isMonster() and not spec:getMaster() and spec:getHealth() > 0 and spec:getPosition().z == pos.z then
			out[#out + 1] = spec
		end
	end
	return out
end

function M.nearestMonster(pos, range)
	local target, best
	for _, spec in ipairs(Game.getSpectators(pos, false, false, range, range, range, range)) do
		if spec:isMonster() and not spec:getMaster() and spec:getHealth() > 0 and spec:getPosition().z == pos.z then
			local d = pos:getDistance(spec:getPosition())
			if d <= range and (not best or d < best) then
				target, best = spec, d
			end
		end
	end
	return target
end

-- 16/12 (Thiago: "a maly deveria priorizar o ataque dos monstros proximos do druid", "e ela ataca
-- os monstros proximo do knight", "por ser paladin ela deveria defender os magos"): alvo do dono
-- com mercenários. 1º quem ataca (ou está colado na) druida ou o arqueiro; 2º quem ataca o tanque
-- ou está colado nele. Entre iguais, o de menos vida; o alvo atual fica se tiver a mesma prioridade.
function M.protectTarget(owner, canHit)
	local entry = M.byOwner[owner:getId()]
	if not entry then
		return nil
	end
	local guards = {}
	for role, id in pairs(entry.ids) do
		local m = alive(id)
		if m then
			guards[#guards + 1] = { m = m, prio = role == "tank" and 1 or 2 }
		end
	end
	if #guards == 0 then
		return nil
	end
	local current = owner:getTarget()
	local best, bestPrio, bestHp, currentPrio
	for _, spec in ipairs(Game.getSpectators(owner:getPosition(), false, false, 8, 8, 6, 6)) do
		if spec:isMonster() and not spec:getMaster() and spec:getHealth() > 0 then
			local t, sp = spec:getTarget(), spec:getPosition()
			local prio = (t and t:getId() == owner:getId()) and 1 or 0 -- quem bate no dono vale como o do tanque
			for _, g in ipairs(guards) do
				if (t and t:getId() == g.m:getId()) or g.m:getPosition():getDistance(sp) <= 1 then
					prio = math.max(prio, g.prio)
				end
			end
			if prio > 0 and (not canHit or canHit(spec)) then
				local hp = spec:getHealth() * 100 / math.max(1, spec:getMaxHealth())
				if current and spec:getId() == current:getId() then
					currentPrio = prio
				end
				if not bestPrio or prio > bestPrio or (prio == bestPrio and hp < bestHp) then
					best, bestPrio, bestHp = spec, prio, hp
				end
			end
		end
	end
	if currentPrio and currentPrio >= bestPrio then
		return current
	end
	return best
end

function M.heal(healer, target, lo, hi, effect)
	if target:isPlayer() then
		return doTargetCombatHealth(healer, target, COMBAT_HEALING, lo, hi, effect)
	end
	local amount = math.random(lo, math.max(lo, hi))
	target:addHealth(amount)
	target:getPosition():sendMagicEffect(effect)
	return true
end

-- Strike (a cada strikeMs) e runa de área (a cada runeMs, com runeMinMonsters+ em volta do alvo) de
-- um mago mercenário. Recargas próprias por papel (entry.cd).
function M.casterAttack(entry, role, caster, now, ownerTarget, level)
	if not caster then
		return
	end
	local c = cfg()
	entry.cd = entry.cd or {}
	local cd = entry.cd[role] or {}
	entry.cd[role] = cd
	local hpos = caster:getPosition()
	local reach = c.strikeRange or 6
	local t = ownerTarget and hpos:getDistance(ownerTarget:getPosition()) <= reach and ownerTarget or M.nearestMonster(hpos, reach)
	if not t or (hpos.isSightClear and not hpos:isSightClear(t:getPosition())) then
		return
	end
	local el, fx, areaFx = M.bestElement(t, role)
	if now >= (cd.strike or 0) then
		cd.strike = now + (c.strikeMs or 2000)
		doTargetCombatHealth(caster, t, el, -scaled(role, "dmgMin", level), -scaled(role, "dmgMax", level), fx)
	end
	-- 19/12 (Thiago: "os magos deveriam soltar beams quando tiver 2+ monstros na reta, somente caso tenha
	-- efeito no monstro caçado"): beam no elemento que mais pega, se o alvo resiste menos que beamMaxResist%
	if (c.beamMs or 0) > 0 and now >= (cd.beam or 0) and cfg()[role].beamMin then
		local dir, line = M.beamLine(hpos, c.beamLength or 5)
		local _, _, _, resist = M.bestElement(t, role)
		if dir and #line >= (c.beamMinMonsters or 2) and (resist or 0) < (c.beamMaxResist or 50) then
			cd.beam = now + c.beamMs
			if caster.setDirection then
				caster:setDirection(dir[3])
			end
			local lo, hi = scaled(role, "beamMin", level), scaled(role, "beamMax", level)
			for i = 1, c.beamLength or 5 do
				local fp = Position(hpos.x + dir[1] * i, hpos.y + dir[2] * i, hpos.z)
				if fp.sendMagicEffect then
					fp:sendMagicEffect(areaFx)
				end
			end
			for _, mon in ipairs(line) do
				doTargetCombatHealth(caster, mon, el, -lo, -hi, CONST_ME_NONE)
			end
			return
		end
	end
	if (c.runeMs or 0) > 0 and now >= (cd.rune or 0) then
		local around = M.monstersAround(t:getPosition(), c.runeRadius or 2)
		if #around >= (c.runeMinMonsters or 2) then
			cd.rune = now + c.runeMs
			local lo, hi = scaled(role, "runeMin", level), scaled(role, "runeMax", level)
			for _, mon in ipairs(around) do
				doTargetCombatHealth(caster, mon, el, -lo, -hi, areaFx)
			end
		end
	end
end

function M.respawnDead(owner, entry, now)
	local wait = (cfg().respawnSeconds or 0) * 1000
	if wait <= 0 then
		return
	end
	entry.deadAt = entry.deadAt or {}
	for role, id in pairs(entry.ids) do
		if not alive(id) then
			local since = entry.deadAt[role]
			if not since then
				entry.deadAt[role] = now
			elseif now - since >= wait then
				local m = Game.createMonster(M.NAMES[role], owner:getPosition(), true, true)
				if m then
					m:setMaster(owner)
					local hp = scaled(role, "hp", owner:getLevel())
					m:setMaxHealth(hp)
					m:addHealth(hp)
					entry.ids[role] = m:getId()
					entry.deadAt[role] = nil
					owner:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Mercenário de volta: " .. M.LABELS[role] .. ".")
				end
			end
		end
	end
end

function M.tick(owner, state)
	local entry = M.byOwner[owner:getId()]
	if not entry then
		return
	end
	local c = cfg()
	local level = owner:getLevel()
	local now = nowMs()
	local allies = {}
	for _, guid in ipairs(entry.members) do
		local p = Player(guid)
		if p and p:getPosition().z == owner:getPosition().z and p:getPosition():getDistance(owner:getPosition()) <= 10 then
			allies[#allies + 1] = p
		end
	end
	local allySet = {}
	for _, p in ipairs(allies) do
		allySet[p:getId()] = true
	end
	-- o tanque também puxa quem bate na curandeira e no arqueiro (16/12: a curandeira morria no meio
	-- dos monstros e a hunt ficava sem cura)
	for role, id in pairs(entry.ids) do
		if role ~= "tank" and alive(id) then
			allySet[id] = true
		end
	end

	local tank = alive(entry.ids.tank)
	if tank and now >= (entry.nextTaunt or 0) then
		entry.nextTaunt = now + c.tauntMs
		local r = c.tauntRange or 7
		for _, spec in ipairs(Game.getSpectators(tank:getPosition(), false, false, r, r, r, r)) do
			if spec:isMonster() and not spec:getMaster() then
				local t = spec:getTarget()
				if t and allySet[t:getId()] and spec.selectTarget and math.random(100) <= (c.tauntChance or 100) then
					spec:selectTarget(tank)
					entry.taunts = (entry.taunts or 0) + 1
				end
			end
		end
	end

	-- 16/12 ("os mercenarios não estão atacando"): antes só batiam no alvo do dono e o tanque só se
	-- estivesse colado nele; sem alvo do dono (ou longe) ficavam parados. Agora: alvo do dono se der,
	-- senão o monstro mais perto (o tanque, um colado nele; o arqueiro, até 6 sqm)
	local ownerTarget = owner:getTarget()
	if ownerTarget and not (ownerTarget:getHealth() > 0 and ownerTarget:isMonster() and not ownerTarget:getMaster()) then
		ownerTarget = nil
	end
	if now >= (entry.nextHit or 0) then
		entry.nextHit = now + c.hitMs
		for _, role in ipairs({ "tank", "damage" }) do
			local m = alive(entry.ids[role])
			if m then
				local range = role == "tank" and 1 or 6
				local mpos = m:getPosition()
				local target = ownerTarget and mpos:getDistance(ownerTarget:getPosition()) <= range and ownerTarget or M.nearestMonster(mpos, range)
				if target then
					local lo, hi = scaled(role, "dmgMin", level), scaled(role, "dmgMax", level)
					doTargetCombatHealth(m, target, COMBAT_PHYSICALDAMAGE, -lo, -hi, role == "tank" and CONST_ME_DRAWBLOOD or CONST_ME_HITAREA)
				elseif role == "tank" and ownerTarget and m.setFollowCreature then
					m:setFollowCreature(ownerTarget) -- anda até o alvo do dono
				end
			end
		end
	end

	-- regeneração (botas Gerivia): cada mercenário vivo recupera regenPct da vida máxima
	if (c.regenPct or 0) > 0 and now >= (entry.nextRegen or 0) then
		entry.nextRegen = now + c.healMs
		for _, id in pairs(entry.ids) do
			local mm = alive(id)
			if mm and mm:getHealth() < mm:getMaxHealth() then
				mm:addHealth(math.max(1, math.floor(mm:getMaxHealth() * c.regenPct / 100)))
			end
		end
	end

	-- quem morreu volta depois de respawnSeconds, perto do dono (só dentro da hunt com o bot ligado)
	M.respawnDead(owner, entry, now)

	-- 16/12 ("não vi o druid atacando"): o strike tem recarga própria, como no Tibia (cura e ataque
	-- são grupos separados). 18/12: druida e feiticeiro atacam igual (strike + runa de área), cada
	-- um com os elementos da vocação (M.ELEMENTS)
	local healer = alive(entry.ids.healer)
	M.casterAttack(entry, "healer", healer, now, ownerTarget, level)
	M.casterAttack(entry, "mage", alive(entry.ids.mage), now, ownerTarget, level)
	-- 18/12 (Thiago: "o knight da exori, exori gran também?"): exori em volta do tanque com 2+ monstros
	-- colados; exori gran (mais forte, recarga maior) com 3+
	if tank and now >= (entry.nextExori or 0) then
		local adj = M.monstersAround(tank:getPosition(), 1)
		local gran = #adj >= (c.exoriGranMinMonsters or 3) and now >= (entry.nextExoriGran or 0)
		if gran or #adj >= (c.exoriMinMonsters or 2) then
			entry.nextExori = now + (c.exoriMs or 4000)
			local lo, hi
			if gran then
				entry.nextExoriGran = now + (c.exoriGranMs or 8000)
				lo, hi = scaled("tank", "exoriGranMin", level), scaled("tank", "exoriGranMax", level)
			else
				lo, hi = scaled("tank", "exoriMin", level), scaled("tank", "exoriMax", level)
			end
			for _, mon in ipairs(adj) do
				doTargetCombatHealth(tank, mon, COMBAT_PHYSICALDAMAGE, -lo, -hi, CONST_ME_HITAREA)
			end
			entry.exoris = (entry.exoris or 0) + 1
		end
	end
	if healer and now >= (entry.nextHeal or 0) then
		-- todos que ela cura: jogadores perto e os mercenários (ela mesma também). Sio em quem tiver
		-- a menor vida; jogador ganha 10 pontos de vantagem (empate vai para o jogador)
		local worst, worstHp
		local pool = {}
		for _, p in ipairs(allies) do
			pool[#pool + 1] = { c = p, pct = hpPct(p) - 10 }
		end
		for _, role in ipairs({ "tank", "damage", "healer" }) do
			local mm = alive(entry.ids[role])
			if mm then
				pool[#pool + 1] = { c = mm, pct = hpPct(mm) }
			end
		end
		local low = 0
		for _, e in ipairs(pool) do
			if hpPct(e.c) < (c.masAt or 60) then
				low = low + 1
			end
			if hpPct(e.c) < c.healAt and (not worstHp or e.pct < worstHp) then
				worst, worstHp = e.c, e.pct
			end
		end
		-- cura em área (exura gran mas res): 2+ com pouca vida, metade do sio em todos
		if low >= 2 and now >= (entry.nextMas or 0) then
			entry.nextMas = now + (c.masMs or 2000)
			local lo, hi = scaled("healer", "healMin", level), scaled("healer", "healMax", level)
			for _, e in ipairs(pool) do
				M.heal(healer, e.c, math.floor(lo / 2), math.floor(hi / 2), CONST_ME_MAGIC_GREEN)
			end
		end
		-- druida de verdade: tira o paralyze de quem está perto (ação à parte da cura)
		for _, p in ipairs(allies) do
			if p.getCondition and p:getCondition(CONDITION_PARALYZE) then
				p:removeCondition(CONDITION_PARALYZE)
				p:getPosition():sendMagicEffect(CONST_ME_MAGIC_BLUE)
			end
		end
		if worst then
			entry.nextHeal = now + (c.sioMs or c.healMs)
			M.heal(healer, worst, scaled("healer", "healMin", level), scaled("healer", "healMax", level), CONST_ME_MAGIC_BLUE)
		end
	end
end

-- Saiu do jogo: mercenários somem (sem cobrar: o bot já parou e cobrou).
local logout = CreatureEvent("GeriviaMercsLogout")
function logout.onLogout(player)
	M.dismiss(player, false)
	return true
end
logout:register()

local login = CreatureEvent("GeriviaMercsLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaMercsLogout")
	return true
end
login:register()

-- Substituto (15/12, Thiago: "caso alguém caia ou morra, substituir por um bot nosso"): na hunt em
-- party, quem cai ou morre vira um mercenário do mesmo papel (monge e paladino viram arqueiro).
-- O substituto não cobra parte do ouro; na XP conta como o jogador que saiu (18/12: cada mercenário
-- conta como um jogador da party).
M.ROLE_FOR = { tank = "tank", healer = "healer", damage = "damage", melee = "damage" }

function M.replace(owner, role, members)
	if not cfg().enabled then
		return nil
	end
	local r = M.ROLE_FOR[role] or "damage"
	local entry = M.byOwner[owner:getId()]
	if entry and alive(entry.ids[r]) then
		return nil -- já tem um desse papel
	end
	if not entry then
		entry = { ownerGuid = owner:getGuid(), ids = {}, roles = {}, startBank = owner:getBankBalance(), members = members or { owner:getGuid() }, startedAt = os.time(), free = true }
	elseif members then
		entry.members = members
	end
	local m = Game.createMonster(M.NAMES[r], owner:getPosition(), true, true)
	if not m then
		return nil
	end
	m:setMaster(owner)
	local hp = scaled(r, "hp", owner:getLevel())
	m:setMaxHealth(hp)
	m:addHealth(hp)
	entry.ids[r] = m:getId()
	entry.roles[#entry.roles + 1] = r
	entry.replaced = (entry.replaced or 0) + 1
	M.byOwner[owner:getId()] = entry
	return M.LABELS[r]
end
