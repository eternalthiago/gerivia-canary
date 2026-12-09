-- Gerivia: guildas pelo jogo (painel do cliente) com guerra e aliança.
--
-- Mesmas regras do site (gerivia-site src/realms/adapters/canary-community.js): criar com nível
-- 20+, até 60 membros e 30 convites, cargos Líder (3), Vice-líder (2) e Membro (1). O que é feito
-- aqui vale na hora para quem está online (Game.loadGuild, player:setGuild); o que o site muda vale
-- no próximo login do personagem.
--
-- Guerra: tabelas nativas do Canary (guild_wars, guildwar_kills). O líder declara com limite de
-- abates e duração; o líder da outra guilda aceita ou recusa. Em guerra, matar membro da guilda
-- inimiga não dá caveira e cada abate conta no placar (creaturescripts/player/death.lua). Acaba
-- quando alguém chega ao limite, quando o prazo vence ou quando um líder se rende.
--   status: 0 convite, 1 em guerra, 2 recusada, 3 cancelada/expirou, 4 terminou, 5 rendição
--
-- Aliança: gerivia_guild_alliances. Aliados não guerreiam entre si e o bot trata membros de
-- guilda aliada como amigos.
--   status: 0 convite, 1 aliadas, 2 recusada, 3 cancelada/expirou, 4 desfeita

Gerivia = Gerivia or {}
Gerivia.Guild = Gerivia.Guild or {}
local Gd = Gerivia.Guild

Gd.Config = {
	minLevel = 20,
	maxMembers = 60,
	maxInvites = 30,
	maxPublicGroupId = 1, -- personagens da equipe (grupo maior) não entram em guilda pelo jogo
	rankNames = { [3] = "Líder", [2] = "Vice-líder", [1] = "Membro" },
	war = { minFrags = 5, maxFrags = 500, defaultFrags = 50, minDays = 1, maxDays = 14, defaultDays = 7, maxOpen = 3 },
	maxAllies = 3,
	proposalSeconds = 3 * 86400, -- convite de guerra/aliança sem resposta expira
}

local WAR_STATUS = { [0] = "convite", [1] = "em guerra", [2] = "recusada", [3] = "cancelada", [4] = "terminou", [5] = "rendição" }
Gd.WAR_STATUS = WAR_STATUS

local function n(v)
	return tonumber(v) or 0
end

local function q(sql, ...)
	return db.query(string.format(sql, ...))
end

-- Linhas de uma consulta como tabelas { campo = valor } (números já convertidos onde pedido).
local function rows(sql, fields)
	local out = {}
	local id = db.storeQuery(sql)
	if not id then
		return out
	end
	repeat
		local r = {}
		for k, kind in pairs(fields) do
			r[k] = kind == "n" and Result.getNumber(id, k) or Result.getString(id, k)
		end
		out[#out + 1] = r
	until not Result.next(id)
	Result.free(id)
	return out
end

local function one(sql, fields)
	return rows(sql, fields)[1]
end

local function esc(s)
	return db.escapeString(s)
end

--- Nome de guilda: 3 a 29 letras (acentos valem), espaço e apóstrofo, sem espaço duplo.
function Gd.validName(name)
	local s = tostring(name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local plain = s:gsub("\195[\128-\191]", "a")
	if #plain < 3 or #plain > 29 then
		return nil, "O nome precisa ter de 3 a 29 letras."
	end
	if not plain:match("^[A-Za-z][A-Za-z' ]*[A-Za-z]$") then
		return nil, "Use só letras, espaço e apóstrofo."
	end
	if plain:find("  ", 1, true) then
		return nil, "Não use dois espaços seguidos."
	end
	return s
end

--- Guilda e cargo de um personagem (pelo banco).
function Gd.membership(playerId)
	return one(string.format([[SELECT m.guild_id AS guild_id, r.level AS level, g.name AS name, g.motd AS motd
		FROM guild_membership m JOIN guild_ranks r ON r.id = m.rank_id JOIN guilds g ON g.id = m.guild_id
		WHERE m.player_id = %d]], n(playerId)), { guild_id = "n", level = "n", name = "s", motd = "s" })
end

local function guildById(id)
	return one(string.format("SELECT id, name, ownerid FROM guilds WHERE id = %d", n(id)), { id = "n", name = "s", ownerid = "n" })
end

local function guildByName(name)
	return one(string.format("SELECT id, name, ownerid FROM guilds WHERE name = %s", esc(tostring(name or ""):sub(1, 40))), { id = "n", name = "s", ownerid = "n" })
end

local function rankId(guildId, level)
	local r = one(string.format("SELECT id FROM guild_ranks WHERE guild_id = %d AND level = %d ORDER BY id LIMIT 1", guildId, level), { id = "n" })
	return r and r.id or 0
end

local function memberCount(guildId)
	local r = one(string.format("SELECT COUNT(*) AS c FROM guild_membership WHERE guild_id = %d", guildId), { c = "n" })
	return r and r.c or 0
end

-- Na memória do servidor ---------------------------------------------------------------------

local function onlinePlayer(playerId)
	return Player and Player(n(playerId)) or nil
end

--- Aplica no personagem online a guilda/cargo do banco (nil = saiu) e recarrega as guerras.
function Gd.applyLive(playerId)
	local p = onlinePlayer(playerId)
	if not p then
		return
	end
	local m = Gd.membership(playerId)
	if m and Game.loadGuild then
		local g = Game.loadGuild(m.guild_id)
		if g then
			p:setGuild(g)
			p:setGuildLevel(m.level)
		end
	else
		p:setGuild(nil)
	end
	if p.reloadGuildWars then
		p:reloadGuildWars()
	end
end

local function membersOnline(guildId)
	local out = {}
	for _, m in ipairs(rows(string.format("SELECT player_id FROM guild_membership WHERE guild_id = %d", guildId), { player_id = "n" })) do
		local p = onlinePlayer(m.player_id)
		if p then
			out[#out + 1] = p
		end
	end
	return out
end

--- Recarrega as guerras de quem está online nas guildas dadas.
local function reloadWars(...)
	for _, gid in ipairs({ ... }) do
		for _, p in ipairs(membersOnline(gid)) do
			if p.reloadGuildWars then
				p:reloadGuildWars()
			end
		end
	end
end

--- Aviso para todos os membros online de uma guilda.
function Gd.notify(guildId, text, minLevel)
	for _, p in ipairs(membersOnline(guildId)) do
		if not minLevel or (p:getGuildLevel() or 0) >= minLevel then
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, text)
		end
	end
end

-- Quem age -----------------------------------------------------------------------------------

local function actor(player, minLevel)
	local m = Gd.membership(player:getGuid())
	if not m then
		return nil, "Você não está numa guilda."
	end
	if m.level < minLevel then
		return nil, minLevel >= 3 and "Só o líder da guilda pode fazer isso." or "Só o líder ou o vice-líder pode fazer isso."
	end
	return m
end

local function isStaff(player)
	return player:getGroup():getId() > Gd.Config.maxPublicGroupId
end

-- Membros, convites e cargos -----------------------------------------------------------------

function Gd.create(player, name)
	local c = Gd.Config
	local clean, problem = Gd.validName(name)
	if not clean then
		return false, problem
	end
	if isStaff(player) then
		return false, "Personagens da equipe não criam guildas."
	end
	if player:getLevel() < c.minLevel then
		return false, string.format("Você precisa de nível %d para criar uma guilda.", c.minLevel)
	end
	if Gd.membership(player:getGuid()) then
		return false, "Você já está numa guilda. Saia dela antes."
	end
	if guildByName(clean) then
		return false, "Já existe uma guilda com esse nome."
	end
	if not q("INSERT INTO guilds (name, ownerid, creationdata, motd) VALUES (%s, %d, %d, '')", esc(clean), player:getGuid(), os.time()) then
		return false, "Já existe uma guilda com esse nome."
	end
	local g = guildByName(clean)
	if not g then
		return false, "Não deu certo agora. Tente de novo."
	end
	-- o trigger do schema cria os cargos em inglês: deixa em português (sem trigger, cria aqui)
	for level = 3, 1, -1 do
		local id = rankId(g.id, level)
		if id > 0 then
			q("UPDATE guild_ranks SET name = %s WHERE id = %d", esc(c.rankNames[level]), id)
		else
			q("INSERT INTO guild_ranks (guild_id, name, level) VALUES (%d, %s, %d)", g.id, esc(c.rankNames[level]), level)
		end
	end
	q("INSERT INTO guild_membership (player_id, guild_id, rank_id, nick) VALUES (%d, %d, %d, '')", player:getGuid(), g.id, rankId(g.id, 3))
	q("DELETE FROM guild_invites WHERE player_id = %d", player:getGuid())
	Gd.applyLive(player:getGuid())
	return true, string.format("Guilda %s criada. Você é o líder.", clean)
end

function Gd.invite(player, targetName)
	local m, err = actor(player, 2)
	if not m then
		return false, err
	end
	local t = one(string.format("SELECT id, name, group_id FROM players WHERE name = %s AND deletion = 0", esc(tostring(targetName or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 40))), { id = "n", name = "s", group_id = "n" })
	if not t or t.group_id > Gd.Config.maxPublicGroupId then
		return false, "Personagem não encontrado."
	end
	if Gd.membership(t.id) then
		return false, t.name .. " já está numa guilda."
	end
	local inv = one(string.format("SELECT COUNT(*) AS c FROM guild_invites WHERE guild_id = %d", m.guild_id), { c = "n" })
	if inv.c >= Gd.Config.maxInvites then
		return false, "Limite de convites pendentes atingido. Cancele alguns antes."
	end
	q("INSERT IGNORE INTO guild_invites (player_id, guild_id, date) VALUES (%d, %d, %d)", t.id, m.guild_id, os.time())
	local tp = onlinePlayer(t.id)
	if tp then
		tp:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("%s convidou você para a guilda %s. Aceite em Mundo > Minha guilda.", player:getName(), m.name))
	end
	return true, string.format("Convite enviado para %s.", t.name)
end

function Gd.cancelInvite(player, targetId)
	local m, err = actor(player, 2)
	if not m then
		return false, err
	end
	q("DELETE FROM guild_invites WHERE guild_id = %d AND player_id = %d", m.guild_id, n(targetId))
	return true, "Convite cancelado."
end

function Gd.answerInvite(player, guildId, yes)
	guildId = n(guildId)
	local inv = one(string.format("SELECT 1 AS ok FROM guild_invites WHERE player_id = %d AND guild_id = %d", player:getGuid(), guildId), { ok = "n" })
	local g = guildById(guildId)
	if not inv or not g then
		return false, "Esse convite não existe mais."
	end
	if not yes then
		q("DELETE FROM guild_invites WHERE player_id = %d AND guild_id = %d", player:getGuid(), guildId)
		return true, "Convite recusado."
	end
	if Gd.membership(player:getGuid()) then
		return false, "Você já está numa guilda."
	end
	if memberCount(guildId) >= Gd.Config.maxMembers then
		return false, "A guilda está cheia."
	end
	q("INSERT INTO guild_membership (player_id, guild_id, rank_id, nick) VALUES (%d, %d, %d, '')", player:getGuid(), guildId, rankId(guildId, 1))
	q("DELETE FROM guild_invites WHERE player_id = %d", player:getGuid())
	Gd.applyLive(player:getGuid())
	Gd.notify(guildId, string.format("%s entrou na guilda.", player:getName()))
	return true, string.format("Você entrou na guilda %s.", g.name)
end

function Gd.leave(player)
	local m = Gd.membership(player:getGuid())
	if not m then
		return false, "Você não está numa guilda."
	end
	if m.level >= 3 then
		return false, "O líder não pode sair. Passe a liderança para outro membro ou desfaça a guilda."
	end
	q("DELETE FROM guild_membership WHERE player_id = %d", player:getGuid())
	Gd.applyLive(player:getGuid())
	Gd.notify(m.guild_id, string.format("%s saiu da guilda.", player:getName()))
	return true, string.format("Você saiu da guilda %s.", m.name)
end

function Gd.kick(player, targetId)
	local m, err = actor(player, 2)
	if not m then
		return false, err
	end
	local t = Gd.membership(targetId)
	if not t or t.guild_id ~= m.guild_id then
		return false, "Esse personagem não é da guilda."
	end
	if t.level >= m.level then
		return false, "Você só pode remover quem tem cargo menor que o seu."
	end
	q("DELETE FROM guild_membership WHERE player_id = %d", n(targetId))
	Gd.applyLive(targetId)
	local tp = onlinePlayer(targetId)
	if tp then
		tp:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Você foi removido da guilda %s.", m.name))
	end
	return true, "Membro removido."
end

--- Líder muda o cargo (1 membro, 2 vice) ou passa a liderança (3).
function Gd.setRank(player, targetId, level)
	level = n(level)
	if level < 1 or level > 3 then
		return false, "Cargo inválido."
	end
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	targetId = n(targetId)
	if targetId == player:getGuid() then
		return false, "Escolha outro membro."
	end
	local t = Gd.membership(targetId)
	if not t or t.guild_id ~= m.guild_id then
		return false, "Esse personagem não é da guilda."
	end
	q("UPDATE guild_membership SET rank_id = %d WHERE player_id = %d", rankId(m.guild_id, level), targetId)
	if level == 3 then
		q("UPDATE guilds SET ownerid = %d WHERE id = %d", targetId, m.guild_id)
		q("UPDATE guild_membership SET rank_id = %d WHERE player_id = %d", rankId(m.guild_id, 2), player:getGuid())
		Gd.applyLive(player:getGuid())
	end
	Gd.applyLive(targetId)
	return true, level == 3 and "Liderança passada. Agora você é vice-líder." or "Cargo alterado."
end

function Gd.setMotd(player, text)
	local m, err = actor(player, 2)
	if not m then
		return false, err
	end
	text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):sub(1, 255)
	q("UPDATE guilds SET motd = %s WHERE id = %d", esc(text), m.guild_id)
	local g = Game.loadGuild and Game.loadGuild(m.guild_id)
	if g and g.setMotd then
		g:setMotd(text)
	end
	return true, "Mensagem da guilda salva."
end

function Gd.disband(player)
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local war = one(string.format("SELECT id FROM guild_wars WHERE status = 1 AND (guild1 = %d OR guild2 = %d) LIMIT 1", m.guild_id, m.guild_id), { id = "n" })
	if war then
		return false, "A guilda está em guerra. Termine a guerra (ou se renda) antes de desfazer."
	end
	local members = rows(string.format("SELECT player_id FROM guild_membership WHERE guild_id = %d", m.guild_id), { player_id = "n" })
	q("UPDATE guild_wars SET status = 3, ended = %d WHERE status = 0 AND (guild1 = %d OR guild2 = %d)", os.time(), m.guild_id, m.guild_id)
	q("UPDATE gerivia_guild_alliances SET status = 4, ended = %d WHERE status IN (0, 1) AND (guild1 = %d OR guild2 = %d)", os.time(), m.guild_id, m.guild_id)
	q("DELETE FROM guild_membership WHERE guild_id = %d", m.guild_id)
	q("DELETE FROM guild_invites WHERE guild_id = %d", m.guild_id)
	q("DELETE FROM guilds WHERE id = %d", m.guild_id)
	for _, r in ipairs(members) do
		Gd.applyLive(r.player_id)
		local p = onlinePlayer(r.player_id)
		if p and p:getGuid() ~= player:getGuid() then
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("A guilda %s foi desfeita pelo líder.", m.name))
		end
	end
	if Game.unloadGuild then
		Game.unloadGuild(m.guild_id)
	end
	Gd.allyCache = nil
	return true, string.format("A guilda %s foi desfeita.", m.name)
end

-- Guerra -------------------------------------------------------------------------------------

local WAR_FIELDS = { id = "n", guild1 = "n", guild2 = "n", name1 = "s", name2 = "s", status = "n", started = "n", ended = "n", frags_limit = "n", duration_days = "n" }

local function warById(id)
	return one(string.format("SELECT * FROM guild_wars WHERE id = %d", n(id)), WAR_FIELDS)
end

local function openWarBetween(a, b)
	return one(string.format("SELECT id, status FROM guild_wars WHERE status IN (0, 1) AND ((guild1 = %d AND guild2 = %d) OR (guild1 = %d AND guild2 = %d)) LIMIT 1", a, b, b, a), { id = "n", status = "n" })
end

local function allianceBetween(a, b, statuses)
	return one(string.format("SELECT id, status, guild1, guild2 FROM gerivia_guild_alliances WHERE status IN (%s) AND ((guild1 = %d AND guild2 = %d) OR (guild1 = %d AND guild2 = %d)) LIMIT 1", statuses or "0, 1", a, b, b, a), { id = "n", status = "n", guild1 = "n", guild2 = "n" })
end

--- Placar de uma guerra: abates de cada lado.
function Gd.warScore(war)
	local s = { [war.guild1] = 0, [war.guild2] = 0 }
	for _, r in ipairs(rows(string.format("SELECT killerguild, COUNT(*) AS c FROM guildwar_kills WHERE warid = %d GROUP BY killerguild", war.id), { killerguild = "n", c = "n" })) do
		s[r.killerguild] = r.c
	end
	return s[war.guild1] or 0, s[war.guild2] or 0
end

--- Termina a guerra (status 4 limite/prazo, 5 rendição) e avisa as duas guildas.
function Gd.endWar(war, status, text)
	if not q("UPDATE guild_wars SET status = %d, ended = %d WHERE id = %d AND status = 1", status, os.time(), war.id) then
		return false
	end
	reloadWars(war.guild1, war.guild2)
	if text then
		Gd.notify(war.guild1, text)
		Gd.notify(war.guild2, text)
	end
	return true
end

function Gd.declareWar(player, enemyName, frags, days)
	local c = Gd.Config.war
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local e = guildByName(enemyName)
	if not e then
		return false, "Guilda não encontrada. Confira o nome."
	end
	if e.id == m.guild_id then
		return false, "Escolha outra guilda."
	end
	frags = math.floor(n(frags))
	days = math.floor(n(days))
	if frags < c.minFrags or frags > c.maxFrags then
		return false, string.format("O limite de abates vai de %d a %d.", c.minFrags, c.maxFrags)
	end
	if days < c.minDays or days > c.maxDays then
		return false, string.format("A duração vai de %d a %d dias.", c.minDays, c.maxDays)
	end
	if allianceBetween(m.guild_id, e.id, "1") then
		return false, "Vocês são aliados. Desfaça a aliança antes de declarar guerra."
	end
	if openWarBetween(m.guild_id, e.id) then
		return false, "Já existe uma guerra ou um convite de guerra entre as duas guildas."
	end
	local open = one(string.format("SELECT COUNT(*) AS c FROM guild_wars WHERE status IN (0, 1) AND (guild1 = %d OR guild2 = %d)", m.guild_id, m.guild_id), { c = "n" })
	if open.c >= c.maxOpen then
		return false, string.format("Sua guilda já tem %d guerras abertas (máximo).", c.maxOpen)
	end
	q("DELETE FROM gerivia_guild_alliances WHERE status = 0 AND ((guild1 = %d AND guild2 = %d) OR (guild1 = %d AND guild2 = %d))", m.guild_id, e.id, e.id, m.guild_id)
	q("INSERT INTO guild_wars (guild1, guild2, name1, name2, status, started, ended, frags_limit, payment, duration_days) VALUES (%d, %d, %s, %s, 0, %d, 0, %d, 0, %d)",
		m.guild_id, e.id, esc(m.name), esc(e.name), os.time(), frags, days)
	Gd.notify(e.id, string.format("A guilda %s declarou guerra à sua guilda (%d abates, %d dias). O líder aceita ou recusa em Mundo > Minha guilda.", m.name, frags, days), 2)
	return true, string.format("Guerra declarada a %s. Ela começa quando o líder deles aceitar.", e.name)
end

--- Líder responde (aceitar/recusar) um convite de guerra recebido ou cancela um que enviou.
function Gd.answerWar(player, warId, action)
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local w = warById(warId)
	if not w or w.status ~= 0 then
		return false, "Esse convite de guerra não existe mais."
	end
	if action == "cancel" then
		if w.guild1 ~= m.guild_id then
			return false, "Só quem declarou pode cancelar."
		end
		q("UPDATE guild_wars SET status = 3, ended = %d WHERE id = %d AND status = 0", os.time(), w.id)
		Gd.notify(w.guild2, string.format("A guilda %s retirou a declaração de guerra.", w.name1), 2)
		return true, "Declaração de guerra cancelada."
	end
	if w.guild2 ~= m.guild_id then
		return false, "Só a guilda desafiada responde."
	end
	if action == "reject" then
		q("UPDATE guild_wars SET status = 2, ended = %d WHERE id = %d AND status = 0", os.time(), w.id)
		Gd.notify(w.guild1, string.format("A guilda %s recusou a guerra.", w.name2), 2)
		return true, "Guerra recusada."
	end
	if allianceBetween(w.guild1, w.guild2, "1") then
		return false, "Vocês são aliados. Desfaça a aliança antes."
	end
	q("UPDATE guild_wars SET status = 1, started = %d WHERE id = %d AND status = 0", os.time(), w.id)
	reloadWars(w.guild1, w.guild2)
	local text = string.format("Começou a guerra %s x %s: vence quem fizer %d abates em até %d dias. Abates de membros da guilda inimiga não dão caveira.", w.name1, w.name2, w.frags_limit, w.duration_days)
	Gd.notify(w.guild1, text)
	Gd.notify(w.guild2, text)
	return true, "Guerra aceita. Boa sorte!"
end

function Gd.surrender(player, warId)
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local w = warById(warId)
	if not w or w.status ~= 1 or (w.guild1 ~= m.guild_id and w.guild2 ~= m.guild_id) then
		return false, "Essa guerra não está acontecendo."
	end
	local winner = w.guild1 == m.guild_id and w.name2 or w.name1
	Gd.endWar(w, 5, string.format("A guilda %s se rendeu. %s venceu a guerra.", m.name, winner))
	return true, "Rendição feita. A guerra acabou."
end

--- Guerras que venceram o prazo e convites sem resposta. Chamado a cada minuto.
function Gd.tick(now)
	now = now or os.time()
	local due = rows(string.format("SELECT * FROM guild_wars WHERE status = 1 AND duration_days > 0 AND started + duration_days * 86400 <= %d", now), WAR_FIELDS)
	for _, w in ipairs(due) do
		local a, b = Gd.warScore(w)
		local result = a == b and "empate" or (a > b and (w.name1 .. " venceu") or (w.name2 .. " venceu"))
		Gd.endWar(w, 4, string.format("Acabou o prazo da guerra %s x %s: %d a %d, %s.", w.name1, w.name2, a, b, result))
	end
	q("UPDATE guild_wars SET status = 3, ended = %d WHERE status = 0 AND started <= %d", now, now - Gd.Config.proposalSeconds)
	q("UPDATE gerivia_guild_alliances SET status = 3, ended = %d WHERE status = 0 AND created_at <= %d", now, now - Gd.Config.proposalSeconds)
	return #due
end

-- Aliança ------------------------------------------------------------------------------------

function Gd.proposeAlliance(player, otherName)
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local o = guildByName(otherName)
	if not o then
		return false, "Guilda não encontrada. Confira o nome."
	end
	if o.id == m.guild_id then
		return false, "Escolha outra guilda."
	end
	if openWarBetween(m.guild_id, o.id) then
		return false, "As guildas estão em guerra (ou com convite de guerra). Resolvam isso antes."
	end
	if allianceBetween(m.guild_id, o.id) then
		return false, "Já existe uma aliança ou um convite de aliança entre as duas guildas."
	end
	local mine = one(string.format("SELECT COUNT(*) AS c FROM gerivia_guild_alliances WHERE status = 1 AND (guild1 = %d OR guild2 = %d)", m.guild_id, m.guild_id), { c = "n" })
	if mine.c >= Gd.Config.maxAllies then
		return false, string.format("Sua guilda já tem %d aliadas (máximo).", Gd.Config.maxAllies)
	end
	q("INSERT INTO gerivia_guild_alliances (guild1, guild2, status, created_by, created_at, started, ended) VALUES (%d, %d, 0, %d, %d, 0, 0)", m.guild_id, o.id, player:getGuid(), os.time())
	Gd.notify(o.id, string.format("A guilda %s propôs uma aliança. O líder aceita ou recusa em Mundo > Minha guilda.", m.name), 2)
	return true, string.format("Aliança proposta a %s.", o.name)
end

local function allianceById(id)
	return one(string.format("SELECT id, guild1, guild2, status FROM gerivia_guild_alliances WHERE id = %d", n(id)), { id = "n", guild1 = "n", guild2 = "n", status = "n" })
end

--- accept/reject (quem recebeu), cancel (quem propôs) ou end (qualquer uma das duas, aliança ativa).
function Gd.answerAlliance(player, allianceId, action)
	local m, err = actor(player, 3)
	if not m then
		return false, err
	end
	local a = allianceById(allianceId)
	if not a or (a.guild1 ~= m.guild_id and a.guild2 ~= m.guild_id) then
		return false, "Essa aliança não existe mais."
	end
	local otherId = a.guild1 == m.guild_id and a.guild2 or a.guild1
	local other = guildById(otherId)
	local otherName = other and other.name or "a outra guilda"
	if action == "end" then
		if a.status ~= 1 then
			return false, "Essa aliança não está ativa."
		end
		q("UPDATE gerivia_guild_alliances SET status = 4, ended = %d WHERE id = %d", os.time(), a.id)
		Gd.allyCache = nil
		Gd.notify(otherId, string.format("A guilda %s desfez a aliança.", m.name))
		return true, string.format("Aliança com %s desfeita.", otherName)
	end
	if a.status ~= 0 then
		return false, "Esse convite de aliança não existe mais."
	end
	if action == "cancel" then
		if a.guild1 ~= m.guild_id then
			return false, "Só quem propôs pode cancelar."
		end
		q("UPDATE gerivia_guild_alliances SET status = 3, ended = %d WHERE id = %d", os.time(), a.id)
		return true, "Proposta de aliança cancelada."
	end
	if a.guild2 ~= m.guild_id then
		return false, "Só a guilda convidada responde."
	end
	if action == "reject" then
		q("UPDATE gerivia_guild_alliances SET status = 2, ended = %d WHERE id = %d", os.time(), a.id)
		Gd.notify(otherId, string.format("A guilda %s recusou a aliança.", m.name), 2)
		return true, "Aliança recusada."
	end
	if openWarBetween(a.guild1, a.guild2) then
		return false, "As guildas estão em guerra. Resolvam isso antes."
	end
	local mine = one(string.format("SELECT COUNT(*) AS c FROM gerivia_guild_alliances WHERE status = 1 AND (guild1 = %d OR guild2 = %d)", m.guild_id, m.guild_id), { c = "n" })
	if mine.c >= Gd.Config.maxAllies then
		return false, string.format("Sua guilda já tem %d aliadas (máximo).", Gd.Config.maxAllies)
	end
	q("UPDATE gerivia_guild_alliances SET status = 1, started = %d WHERE id = %d AND status = 0", os.time(), a.id)
	Gd.allyCache = nil
	local text = string.format("%s e %s agora são guildas aliadas.", other and other.name or "", m.name)
	Gd.notify(a.guild1, text)
	Gd.notify(a.guild2, text)
	return true, text
end

--- As duas guildas são aliadas? (cache de 60 s; usado pelo bot a cada alvo)
function Gd.allied(a, b)
	a, b = n(a), n(b)
	if a == 0 or b == 0 or a == b then
		return false
	end
	local now = os.time()
	if not Gd.allyCache or Gd.allyCache.at + 60 <= now then
		local set = {}
		for _, r in ipairs(rows("SELECT guild1, guild2 FROM gerivia_guild_alliances WHERE status = 1", { guild1 = "n", guild2 = "n" })) do
			set[r.guild1 .. ":" .. r.guild2] = true
			set[r.guild2 .. ":" .. r.guild1] = true
		end
		Gd.allyCache = { at = now, set = set }
	end
	return Gd.allyCache.set[a .. ":" .. b] == true
end

--- Selo do botão Guilda: convites para entrar (sem guilda) ou propostas de guerra/aliança (líder).
function Gd.badge(player)
	local guid = player:getGuid()
	local m = Gd.membership(guid)
	if not m then
		local r = one(string.format("SELECT COUNT(*) AS c FROM guild_invites WHERE player_id = %d", guid), { c = "n" })
		return r and r.c or 0
	end
	if m.level < 3 then
		return 0
	end
	local r = one(string.format([[SELECT (SELECT COUNT(*) FROM guild_wars WHERE status = 0 AND guild2 = %d)
		+ (SELECT COUNT(*) FROM gerivia_guild_alliances WHERE status = 0 AND guild2 = %d) AS c]], m.guild_id, m.guild_id), { c = "n" })
	return r and r.c or 0
end

-- Estado para o painel -----------------------------------------------------------------------

local function warView(w, myGuild)
	local a, b = Gd.warScore(w)
	local mineFirst = w.guild1 == myGuild
	return {
		id = w.id,
		enemy = mineFirst and w.name2 or w.name1,
		status = w.status,
		statusText = WAR_STATUS[w.status] or "",
		incoming = w.status == 0 and w.guild2 == myGuild,
		mine = mineFirst and a or b,
		theirs = mineFirst and b or a,
		frags = w.frags_limit,
		days = w.duration_days,
		started = w.started,
		endsAt = w.status == 1 and (w.started + w.duration_days * 86400) or 0,
		left = w.status == 1 and math.max(0, w.started + w.duration_days * 86400 - os.time()) or 0,
		ended = w.ended,
	}
end

--- Tudo o que a tela "Guilda" do painel mostra para este personagem.
function Gd.state(player)
	local c = Gd.Config
	local guid = player:getGuid()
	local m = Gd.membership(guid)
	local d = {
		minLevel = c.minLevel,
		level = player:getLevel(),
		war = { minFrags = c.war.minFrags, maxFrags = c.war.maxFrags, defaultFrags = c.war.defaultFrags, minDays = c.war.minDays, maxDays = c.war.maxDays, defaultDays = c.war.defaultDays },
	}
	if not m then
		d.invites = rows(string.format("SELECT g.id AS id, g.name AS name, i.date AS date FROM guild_invites i JOIN guilds g ON g.id = i.guild_id WHERE i.player_id = %d ORDER BY i.date DESC LIMIT 20", guid), { id = "n", name = "s", date = "n" })
		return d
	end
	d.guild = { id = m.guild_id, name = m.name, motd = m.motd, rank = m.level, rankName = c.rankNames[m.level] or "" }
	d.members = rows(string.format([[SELECT p.id AS id, p.name AS name, p.level AS level, r.level AS rank,
		(SELECT COUNT(*) FROM players_online po WHERE po.player_id = p.id) AS online
		FROM guild_membership gm JOIN players p ON p.id = gm.player_id JOIN guild_ranks r ON r.id = gm.rank_id
		WHERE gm.guild_id = %d ORDER BY r.level DESC, p.level DESC LIMIT 100]], m.guild_id), { id = "n", name = "s", level = "n", rank = "n", online = "n" })
	for _, mem in ipairs(d.members) do
		mem.rankName = c.rankNames[mem.rank] or ""
		mem.online = mem.online > 0 or onlinePlayer(mem.id) ~= nil
	end
	d.maxMembers = c.maxMembers
	if m.level >= 2 then
		d.pending = rows(string.format("SELECT p.id AS id, p.name AS name, i.date AS date FROM guild_invites i JOIN players p ON p.id = i.player_id WHERE i.guild_id = %d ORDER BY i.date DESC LIMIT 30", m.guild_id), { id = "n", name = "s", date = "n" })
	end
	d.wars = {}
	for _, w in ipairs(rows(string.format("SELECT * FROM guild_wars WHERE (guild1 = %d OR guild2 = %d) AND (status IN (0, 1) OR ended > %d) ORDER BY status = 1 DESC, status = 0 DESC, id DESC LIMIT 15", m.guild_id, m.guild_id, os.time() - 14 * 86400), WAR_FIELDS)) do
		d.wars[#d.wars + 1] = warView(w, m.guild_id)
	end
	d.alliances = {}
	for _, a in ipairs(rows(string.format([[SELECT a.id AS id, a.status AS status, a.guild1 AS guild1, a.guild2 AS guild2, g1.name AS name1, g2.name AS name2
		FROM gerivia_guild_alliances a JOIN guilds g1 ON g1.id = a.guild1 JOIN guilds g2 ON g2.id = a.guild2
		WHERE (a.guild1 = %d OR a.guild2 = %d) AND a.status IN (0, 1) ORDER BY a.status DESC, a.id DESC LIMIT 15]], m.guild_id, m.guild_id), { id = "n", status = "n", guild1 = "n", guild2 = "n", name1 = "s", name2 = "s" })) do
		d.alliances[#d.alliances + 1] = { id = a.id, status = a.status, other = a.guild1 == m.guild_id and a.name2 or a.name1, incoming = a.status == 0 and a.guild2 == m.guild_id }
	end
	return d
end

return Gd
