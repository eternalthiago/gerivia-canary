-- Gerivia: fun√ß√µes de guerra (PvP) do bot online, para todos os jogadores.
-- Amigos (lista + party + guild + l√≠der) e inimigos (lista, guilds inimigas ou todos),
-- seguir o l√≠der, combo no alvo do l√≠der, curar amigos, paralyze no inimigo,
-- aviso de inimigo na tela e fugir com vida baixa.
-- As regras do jogo continuam valendo: modo seguro, zona protegida, tipo de mundo, skulls.

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot
Bot.War = Bot.War or {}
local War = Bot.War

local function cfg()
	return Gerivia.BotConfig
end

local function warCfg()
	return cfg().war or {}
end

local function nowMs()
	return systemTime and systemTime() or os.time() * 1000
end

local function lowerSet(str)
	local out = {}
	for _, n in ipairs(Bot.split(str or "")) do
		out[n:lower()] = true
	end
	return out
end

-- cache por string (as listas mudam pouco e o tick roda a cada 500 ms)
local setCache = {}
local function cachedSet(str)
	str = str or ""
	local s = setCache[str]
	if not s then
		s = lowerSet(str)
		setCache[str] = s
	end
	return s
end

War.ENEMY_MODES = { "off", "list", "all" }

function War.enabled(s)
	return (tonumber(s.warEnabled) or 0) ~= 0
end

local function guildName(p)
	local g = p.getGuild and p:getGuild()
	return g and g.getName and g:getName():lower() or nil
end

local function guildId(p)
	local g = p.getGuild and p:getGuild()
	return g and g.getId and g:getId() or nil
end

function War.isLeader(s, other)
	return (s.leader or "") ~= "" and other:getName():lower() == s.leader:lower()
end

function War.isFriend(player, s, other)
	if other:getId() == player:getId() then
		return true
	end
	local name = other:getName():lower()
	if cachedSet(s.friends)[name] or War.isLeader(s, other) then
		return true
	end
	local party = player:getParty()
	if party and other:getParty() and other:getParty() == party then
		return true
	end
	local gid = guildId(player)
	local ogid = guildId(other)
	if gid and gid == ogid then
		return true
	end
	-- guilda aliada (gerivia_guild.lua) conta como amiga
	if gid and ogid and Gerivia.Guild and Gerivia.Guild.allied(gid, ogid) then
		return true
	end
	return false
end

function War.isEnemy(player, s, other)
	if not other:isPlayer() or War.isFriend(player, s, other) then
		return false
	end
	if other.isInGhostMode and other:isInGhostMode() then
		return false
	end
	if s.enemyMode == "all" then
		return true
	end
	if s.enemyMode == "off" then
		return false
	end
	if cachedSet(s.enemies)[other:getName():lower()] then
		return true
	end
	-- guilda em guerra com a sua entra como inimiga no modo "lista"
	if isInWar and isInWar(player:getId(), other:getId()) then
		return true
	end
	local g = guildName(other)
	return g ~= nil and cachedSet(s.enemyGuilds)[g] == true
end

local function hpPercent(c)
	return c:getHealth() * 100 / math.max(1, c:getMaxHealth())
end
War.hpPercent = hpPercent

-- Jogadores √† vista (mesmo andar), separados em amigos e inimigos.
function War.scan(player, s)
	local friends, enemies = {}, {}
	local rx, ry = cfg().targetRangeX or 7, cfg().targetRangeY or 5
	local z = player:getPosition().z
	for _, spec in ipairs(Game.getSpectators(player:getPosition(), false, true, rx, rx, ry, ry)) do
		if spec:getId() ~= player:getId() and spec:getPosition().z == z then
			if War.isFriend(player, s, spec) then
				friends[#friends + 1] = spec
			elseif War.isEnemy(player, s, spec) then
				enemies[#enemies + 1] = spec
			end
		end
	end
	return friends, enemies
end

function War.findLeader(player, s, friends)
	if (s.leader or "") == "" then
		return nil
	end
	for _, f in ipairs(friends) do
		if War.isLeader(s, f) then
			return f
		end
	end
	return nil
end

local runeIds = {}
local function runeId(name)
	local id = runeIds[name]
	if not id then
		local it = ItemType(name)
		id = it and it:getId() or 0
		runeIds[name] = id
	end
	return id
end

local function useRune(player, name, creature)
	if (name or "") == "" or not player.useRuneOnCreature then
		return false
	end
	local id = runeId(name)
	if id == 0 or player:getItemCount(id) < 1 then
		return false
	end
	return player:useRuneOnCreature(id, creature)
end

-- Cura o amigo com menos vida abaixo de healFriendAt: runa (ex.: UH) ou magia (exura sio "nome").
-- Vida em que o prÛprio bot se cura (maior limite de cura por vida: magia, poÁ„o ou regra).
function War.selfHealAt(s)
	local at = math.max(tonumber(s.healSpellAt) or 0, tonumber(s.healAt) or 0)
	local B = Gerivia.Bot
	if B and B.parseHealRules then
		for _, rule in ipairs(B.parseHealRules(s.healRules) or {}) do
			if rule.enabled ~= false and rule.kind ~= "mana" then
				at = math.max(at, tonumber(rule.pct) or 0)
			end
		end
	end
	return at
end

-- Mercen·rios da party (do dono ou do lÌder) perto e no mesmo andar: tambÈm s„o curados
-- (16/12, Thiago: "meu druid n„o curou o paladin", o Mercen·rio Arqueiro). O War.scan sÛ vÍ jogadores.
function War.mercFriends(player)
	local M = Gerivia.Mercs
	local entry = M and M.activeFor and M.activeFor(player)
	local out = {}
	if not entry or type(entry.ids) ~= "table" then
		return out
	end
	local pos = player:getPosition()
	local rx, ry = cfg().targetRangeX or 7, cfg().targetRangeY or 5
	for _, id in pairs(entry.ids) do
		local c = Creature(id)
		if c and c:getHealth() > 0 then
			local cp = c:getPosition()
			if cp.z == pos.z and math.abs(cp.x - pos.x) <= rx and math.abs(cp.y - pos.y) <= ry then
				out[#out + 1] = c
			end
		end
	end
	return out
end

-- Cura com a magia de amigo num mercen·rio: exura sio sÛ mira jogador, ent„o o servidor aplica
-- a mesma cura (fÛrmula do exura sio) e cobra a mana da magia.
function War.healMerc(player, words, target)
	local mana = 140 -- custo do exura sio
	-- guarda 20% da mana para a prÛpria cura
	if player:getMana() < mana + math.floor(player:getMaxMana() * 0.2) then
		return false
	end
	local level, ml = player:getLevel(), player:getMagicLevel()
	local lo = math.floor(level / 5 + ml * 10)
	local hi = math.floor(level / 5 + ml * 14)
	local M = Gerivia.Mercs
	if not (M and M.heal) then
		return false
	end
	player:addMana(-mana)
	M.heal(player, target, lo, hi, CONST_ME_MAGIC_BLUE)
	return true
end

function War.healFriends(player, state, s, friends)
	local at = tonumber(s.healFriendAt) or 0
	if nowMs() < (state.nextFriendHeal or 0) then
		return false
	end
	local mercs = War.mercFriends(player)
	-- druida com mercen·rios: ele È a cura da party (n„o vem a Mercen·ria Druida), ent„o cura os
	-- mercen·rios mesmo sem "curar amigos" ligado, com o exura sio da hunt em party
	local voc = #mercs > 0 and player.getVocation and player:getVocation()
	if at <= 0 and #mercs > 0 and voc and voc.getBaseId and voc:getBaseId() == 2 then
		local pc = Gerivia.Config.party or {}
		at = tonumber(pc.healerHealAt) or 80
		if (s.healFriendSpell or "") == "" and (s.healFriendRune or "") == "" then
			local copy = {}
			for k, v in pairs(s) do
				copy[k] = v
			end
			copy.healFriendSpell = pc.healerSpell or "exura sio"
			s = copy
		end
	end
	if at <= 0 then
		return false
	end
	if #mercs > 0 then
		local all = {}
		for _, f in ipairs(friends) do
			all[#all + 1] = f
		end
		for _, m in ipairs(mercs) do
			all[#all + 1] = m
		end
		friends = all
	end
	-- limite por amigo (hunt em party: o druida foca tanque e paladino, os outros s√≥ em emerg√™ncia)
	local atFor = type(s.healFriendAtFor) == "function" and s.healFriendAtFor or nil
	local worst, worstHp, worstGap
	for _, f in ipairs(friends) do
		local hp = hpPercent(f)
		local limit = atFor and atFor(f) or at
		local gap = hp - limit
		if hp < limit and f:getHealth() > 0 and (not worstGap or gap < worstGap) then
			worst, worstHp, worstGap = f, hp, gap
		end
	end
	if not worst then
		return false
	end
	-- 14/12: quem cura a party se cura primeiro (antes gastava a mana nos outros e morria)
	-- (15/12, code review: sÛ quando ele mesmo est· abaixo do prÛprio limite de cura; acima disso ele
	-- n„o se cura, e pular o amigo deixava os dois sem cura)
	if hpPercent(player) < worstHp and hpPercent(player) < War.selfHealAt(s) then
		return false
	end
	state.nextFriendHeal = nowMs() + (warCfg().friendHealMs or 1000)
	if useRune(player, s.healFriendRune, worst) then
		state.friendHeals = (state.friendHeals or 0) + 1
		return true
	end
	if (s.healFriendSpell or "") ~= "" and worst.isPlayer and not worst:isPlayer() then
		if War.healMerc(player, s.healFriendSpell, worst) then
			state.friendHeals = (state.friendHeals or 0) + 1
			return true
		end
		return false
	end
	if (s.healFriendSpell or "") ~= "" and player.castSpellByWords then
		if Bot.cast(player, string.format('%s "%s"', s.healFriendSpell, worst:getName())) then
			state.friendHeals = (state.friendHeals or 0) + 1
			return true
		end
	end
	return false
end

-- Inimigo para atacar: o alvo do l√≠der (combo), sen√£o o inimigo com menos vida.
function War.pickEnemy(player, s, enemies, leader)
	if leader and (tonumber(s.combo) or 0) ~= 0 then
		local t = leader:getTarget()
		if t and t:getHealth() > 0 and t:getId() ~= player:getId() and not (t:isPlayer() and War.isFriend(player, s, t)) then
			local d = player:getPosition():getDistance(t:getPosition())
			if d <= (cfg().targetRangeX or 7) and t:getPosition().z == player:getPosition().z then
				return t, "combo"
			end
		end
	end
	if s.enemyMode == "off" then
		return nil
	end
	local best, bestHp
	for _, e in ipairs(enemies) do
		local hp = hpPercent(e)
		if e:getHealth() > 0 and (not bestHp or hp < bestHp) then
			best, bestHp = e, hp
		end
	end
	return best, best and "enemy" or nil
end

local function paralyzed(c)
	return CONDITION_PARALYZE and c.hasCondition and c:hasCondition(CONDITION_PARALYZE) or false
end

-- Paralyze no inimigo atacado que ainda n√£o est√° paralisado.
function War.paralyze(player, state, s, enemy)
	if (s.paralyzeRune or "") == "" or not enemy or not enemy:isPlayer() or paralyzed(enemy) or nowMs() < (state.nextParalyze or 0) then
		return false
	end
	state.nextParalyze = nowMs() + (warCfg().paralyzeMs or 2000)
	return useRune(player, s.paralyzeRune, enemy)
end

local function nearest(player, list)
	local pos, best, bestD = player:getPosition(), nil, nil
	for _, c in ipairs(list) do
		local d = pos:getDistance(c:getPosition())
		if not bestD or d < bestD then
			best, bestD = c, d
		end
	end
	return best
end

-- Um ciclo de guerra. Devolve { target, reason, flee, leader } para o tick do bot.
function War.tick(player, state, s)
	if not War.enabled(s) then
		state.war = nil
		-- sem o modo guerra a cura de amigos ainda cuida dos mercen·rios (hunt com mercen·rios sem party)
		War.healFriends(player, state, s, {})
		return nil
	end
	local friends, enemies = War.scan(player, s)
	local leader = War.findLeader(player, s, friends)
	local out = { leader = leader, enemies = #enemies, friends = #friends }
	state.war = out

	if #enemies > 0 and (tonumber(s.enemyAlert) or 1) ~= 0 then
		local names = {}
		for i = 1, math.min(3, #enemies) do
			names[i] = enemies[i]:getName()
		end
		Bot.alert(player, "enemy", string.format("Inimigo na tela: %s%s.", table.concat(names, ", "), #enemies > 3 and (" e mais " .. (#enemies - 3)) or ""), state)
	end
	if (s.leader or "") ~= "" and not leader and (tonumber(s.followLeader) or 0) ~= 0 and (tonumber(s.partyRegroup) or 0) == 0 then
		Bot.alert(player, "leader-lost", "L√≠der " .. s.leader .. " fora da tela.", state)
	end

	War.healFriends(player, state, s, friends)

	local fleeAt = tonumber(s.fleeAt) or 0
	if fleeAt > 0 and #enemies > 0 and hpPercent(player) < fleeAt then
		out.flee = nearest(player, enemies)
		out.enemyList = enemies
		return out
	end

	if s.attackEnabled ~= 0 then
		out.target, out.reason = War.pickEnemy(player, s, enemies, leader)
	end
	return out
end

-- Parede (magic wall / wild growth) no quadrado entre voc√™ e o inimigo, ao fugir.
function War.wallBetween(player, state, s, enemy)
	if (s.wallRune or "") == "" or not enemy or not player.useRuneOnPosition or nowMs() < (state.nextWall or 0) then
		return false
	end
	local id = runeId(s.wallRune)
	if id == 0 or player:getItemCount(id) < 1 then
		return false
	end
	local p, e = player:getPosition(), enemy:getPosition()
	if p.z ~= e.z or p:getDistance(e) > 4 then
		return false
	end
	local dx = e.x > p.x and 1 or (e.x < p.x and -1 or 0)
	local dy = e.y > p.y and 1 or (e.y < p.y and -1 or 0)
	local pos = Position(p.x + dx, p.y + dy, p.z)
	if pos.x == e.x and pos.y == e.y then
		return false -- o inimigo j√° est√° colado: a parede n√£o cabe
	end
	local tile = Tile(pos)
	if not tile or tile:getCreatureCount() > 0 then
		return false
	end
	state.nextWall = nowMs() + (warCfg().wallMs or 2000)
	return player:useRuneOnPosition(id, pos)
end

-- Voltar ao lugar quando um inimigo empurra (antiPush). O bot guarda onde estava parado;
-- se andou 1 quadrado sem ele mesmo mandar andar, com jogador n√£o amigo colado, volta.
function War.antiPush(player, state, s)
	if (tonumber(s.antiPush) or 0) == 0 or not War.enabled(s) then
		state.pushAnchor = nil
		return false
	end
	local pos = player:getPosition()
	local walking = (player.getAutoWalkSize and player:getAutoWalkSize() > 0) or state.followId ~= nil or nowMs() < (state.manualUntil or 0)
	local anchor = state.pushAnchor
	if walking or not anchor or anchor.z ~= pos.z then
		state.pushAnchor = Position(pos.x, pos.y, pos.z)
		return false
	end
	local moved = math.max(math.abs(anchor.x - pos.x), math.abs(anchor.y - pos.y))
	if moved == 0 then
		return false
	end
	if moved > 1 or nowMs() < (state.nextAntiPush or 0) or (state.lastBotStep or 0) > nowMs() - 1500 then
		state.pushAnchor = Position(pos.x, pos.y, pos.z)
		return false
	end
	local pusher = false
	for _, spec in ipairs(Game.getSpectators(pos, false, true, 1, 1, 1, 1) or {}) do
		if spec ~= player and spec:isPlayer() and not War.isFriend(player, s, spec) then
			pusher = true
		end
	end
	if not pusher then
		state.pushAnchor = Position(pos.x, pos.y, pos.z)
		return false
	end
	state.nextAntiPush = nowMs() + (warCfg().antiPushMs or 1000)
	local path = player:getPathTo(anchor, 0, 0, true, true, 3)
	if path and #path > 0 and player.autoWalk then
		player:autoWalk(Bot.forwardPath(path))
		state.phase = "anti-push"
		return true
	end
	return false
end

-- Recua do inimigo mais perto (fugir com vida baixa).
function War.flee(player, state, enemy, enemies)
	War.wallBetween(player, state, Bot.getSettings(player), enemy)
	if player.getAutoWalkSize and player:getAutoWalkSize() > 0 then
		return
	end
	local dir = Bot.retreatDirection(player, enemy, enemies)
	if dir then
		if player.autoWalk then
			player:autoWalk({ dir })
		else
			player:move(dir)
		end
	end
	state.phase = "fleeing"
end

-- Sem alvo: segue o l√≠der (no lugar da rota/explorar).
function War.followLeader(player, state, s, leader)
	if not leader or (tonumber(s.followLeader) or 0) == 0 then
		return false
	end
	if state.followId ~= leader:getId() then
		Bot.stopWalking(player)
		player:setFollowCreature(leader)
		state.followId = leader:getId()
	end
	state.phase = "following"
	return true
end

-- Painel: parede ao fugir e voltar se empurrado (chaves novas de 05/12/2026)
Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.war = {
	keys = { wallRune = true, antiPush = true },
	settings = function(player, s)
		return { wallRune = s.wallRune or "", antiPush = (tonumber(s.antiPush) or 0) ~= 0 }
	end,
	options = function()
		return { wallRunes = warCfg().wallRunes or {} }
	end,
	apply = function(player, key, value)
		if key == "antiPush" then
			if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
				return false, "Valor inv√°lido."
			end
			Bot.set(player, key, (value == true or value == 1) and 1 or 0)
			return true
		end
		value = type(value) == "string" and value:lower() or nil
		local ok = value == ""
		for _, r in ipairs(warCfg().wallRunes or {}) do
			ok = ok or r == value
		end
		if value == nil or not ok then
			return false, "Runa inv√°lida."
		end
		Bot.set(player, key, value)
		return true
	end,
}
