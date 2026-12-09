-- Teste das guildas pelo jogo (criar, convites, cargos, guerra e aliança) contra um MariaDB de
-- verdade, com a API do Canary imitada. Mesmo preparo do market_db_test.lua:
--
-- Precisa de luasql-mysql (apt install lua-sql-mysql) e de um banco vazio com o schema.sql
-- do Canary carregado:
--   mariadb -e "CREATE DATABASE gtest" && mariadb gtest < schema.sql
--   GERIVIA_DB=gtest GERIVIA_DB_USER=gt GERIVIA_DB_PASS=gt luajit gerivia/tests/market_db_test.lua data/scripts
local root = arg[1] or "data/scripts"

local luasql = require("luasql.mysql")
local env = luasql.mysql()
local conn = assert(env:connect(os.getenv("GERIVIA_DB") or "gtest", os.getenv("GERIVIA_DB_USER") or "gt", os.getenv("GERIVIA_DB_PASS") or "gt", os.getenv("GERIVIA_DB_HOST") or "localhost"))

local now = 1800000000
os.time = function()
	return now
end

-- API db/Result do Canary sobre o luasql --------------------------------------------------
local lastError
db = {}
function db.escapeString(s)
	return "'" .. conn:escape(tostring(s)) .. "'"
end
function db.query(sql)
	local ok, err = conn:execute(sql)
	if not ok then
		lastError = err
		io.stderr:write("SQL ERRO: " .. tostring(err) .. "\n  " .. sql:sub(1, 200) .. "\n")
		return false
	end
	if type(ok) == "userdata" then
		ok:close()
	end
	return true
end
local results, nextId = {}, 0
function db.storeQuery(sql)
	local cur, err = conn:execute(sql)
	if not cur or type(cur) ~= "userdata" then
		if err then
			io.stderr:write("SQL ERRO: " .. tostring(err) .. "\n  " .. sql:sub(1, 200) .. "\n")
		end
		return false
	end
	local rows = {}
	local row = cur:fetch({}, "a")
	while row do
		rows[#rows + 1] = row
		row = cur:fetch({}, "a")
	end
	cur:close()
	if #rows == 0 then
		return false
	end
	nextId = nextId + 1
	results[nextId] = { rows = rows, i = 1 }
	return nextId
end
Result = {
	getNumber = function(id, k)
		return tonumber(results[id].rows[results[id].i][k]) or 0
	end,
	getString = function(id, k)
		return tostring(results[id].rows[results[id].i][k] or "")
	end,
	next = function(id)
		local r = results[id]
		r.i = r.i + 1
		return r.i <= #r.rows
	end,
	free = function(id)
		results[id] = nil
	end,
}
logger = {
	info = function() end,
	error = function(...)
		print("logger.error", ...)
	end,
}
MESSAGE_EVENT_ADVANCE = 1

-- Guildas e jogadores imitados --------------------------------------------------------------
local loaded, online = {}, {}
local function newGuild(id)
	local g = { id = id, motd = "" }
	function g:getId()
		return self.id
	end
	function g:setMotd(t)
		self.motd = t
	end
	return g
end
Game = {
	loadGuild = function(id)
		local r = db.storeQuery("SELECT id FROM guilds WHERE id = " .. id)
		if not r then
			return loaded[id]
		end
		Result.free(r)
		loaded[id] = loaded[id] or newGuild(id)
		return loaded[id]
	end,
	unloadGuild = function(id)
		loaded[id] = nil
		return true
	end,
}
function Player(id)
	return online[id]
end
local function newPlayer(guid, name, level, group)
	local p = { guid = guid, name = name, level = level, group = group or 1, guild = nil, guildLevel = 0, msgs = {}, warReloads = 0 }
	function p:getGuid()
		return self.guid
	end
	function p:getId()
		return self.guid
	end
	function p:getName()
		return self.name
	end
	function p:getLevel()
		return self.level
	end
	function p:getGroup()
		local gid = self.group
		return { getId = function()
			return gid
		end }
	end
	function p:setGuild(g)
		self.guild = g
		self.guildLevel = g and 1 or 0
	end
	function p:getGuild()
		return self.guild
	end
	function p:setGuildLevel(l)
		self.guildLevel = l
	end
	function p:getGuildLevel()
		return self.guildLevel
	end
	function p:reloadGuildWars()
		self.warReloads = self.warReloads + 1
	end
	function p:sendTextMessage(_, t)
		self.msgs[#self.msgs + 1] = t
	end
	function p:lastMsg()
		return self.msgs[#self.msgs] or ""
	end
	return p
end

Gerivia = {}
dofile(root .. "/lib/gerivia_guild.lua")
local Gd = Gerivia.Guild

local pass, fail = 0, 0
local function check(cond, label)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FALHOU: " .. label)
	end
end
local function ok(a, label)
	check(a == true, label)
end
local function no(pattern, label, a, b)
	check(a == false and tostring(b):find(pattern, 1, true) ~= nil, label .. " (" .. tostring(b) .. ")")
end

-- Banco limpo: tabelas do Gerivia como o db_setup.lua cria
conn:execute("DROP TABLE IF EXISTS `gerivia_guild_alliances`")
conn:execute("DELETE FROM `guildwar_kills`")
conn:execute("DELETE FROM `guild_wars`")
conn:execute("DELETE FROM `guild_invites`")
conn:execute("DELETE FROM `guild_membership`")
conn:execute("DELETE FROM `guilds`")
conn:execute("DELETE FROM `players` WHERE `id` >= 200 AND `id` < 300")
conn:execute("DELETE FROM `accounts` WHERE `id` >= 200 AND `id` < 300")
local setupSql = io.open(root .. "/gerivia/db_setup.lua"):read("*a")
local alliances = setupSql:match("(CREATE TABLE IF NOT EXISTS `gerivia_guild_alliances`.-COLLATE=utf8mb4_unicode_ci)")
check(alliances ~= nil and db.query(alliances), "criar gerivia_guild_alliances igual ao db_setup.lua")

db.query("INSERT INTO `accounts` (`id`, `name`, `password`, `creation`) VALUES (200, 'acc200', 'x', 0)")
local P = {}
local function add(id, name, level, group)
	db.query(string.format("INSERT INTO `players` (`id`, `name`, `account_id`, `level`, `vocation`, `conditions`, `group_id`) VALUES (%d, '%s', 200, %d, 4, '', %d)", id, name, level, group or 1))
	P[id] = newPlayer(id, name, level, group)
	online[id] = P[id]
	return P[id]
end
local lider = add(200, "Lider Norte", 80)
local vice = add(201, "Vice Norte", 40)
local novo = add(202, "Novato Norte", 10)
local rival = add(210, "Lider Sul", 90)
local soldado = add(211, "Soldado Sul", 60)
local terceiro = add(220, "Lider Leste", 70)
local gm = add(230, "Gm Teste", 200, 4)
add(240, "Offline Ana", 50)
online[240] = nil

-- Criar ------------------------------------------------------------------------------------
no("nível 20", "criar com nível baixo é recusado", Gd.create(novo, "Norte"))
no("equipe", "personagem da equipe não cria", Gd.create(gm, "Equipe"))
no("Use só letras", "nome com número é recusado", Gd.create(lider, "N0rte"))
no("3 a 29", "nome curto é recusado", Gd.create(lider, "ab"))
ok(Gd.create(lider, "Guardiões do Norte"), "líder cria a guilda (acentos valem)")
no("já está numa guilda", "não cria duas", Gd.create(lider, "Outra"))
no("Já existe", "nome repetido (sem diferença de maiúscula) é recusado", Gd.create(rival, "guardiões do norte"))
check(lider.guild ~= nil and lider.guildLevel == 3, "na hora: líder com a guilda e cargo 3")
local norte = Gd.membership(200)
check(norte and norte.level == 3 and norte.name == "Guardiões do Norte", "banco: líder com cargo 3")
local ranks = db.storeQuery("SELECT GROUP_CONCAT(name ORDER BY level DESC) AS n FROM guild_ranks WHERE guild_id = " .. norte.guild_id)
check(Result.getString(ranks, "n") == "Líder,Vice-líder,Membro", "cargos em português")
ok(Gd.create(rival, "Sul"), "rival cria Sul")
ok(Gd.create(terceiro, "Leste"), "terceiro cria Leste")

-- Convites e membros -----------------------------------------------------------------------
no("não está numa guilda", "sem guilda não convida", Gd.invite(vice, "Novato Norte"))
ok(Gd.invite(lider, "Vice Norte"), "líder convida")
ok(Gd.invite(lider, "Novato Norte"), "líder convida o novato")
ok(Gd.invite(lider, "Offline Ana"), "convida quem está offline")
no("não encontrado", "não convida equipe", Gd.invite(lider, "Gm Teste"))
check(vice:lastMsg():find("convidou", 1, true) ~= nil, "convidado online recebe aviso")
check(Gd.badge(vice) == 1, "selo: 1 convite")
check(#Gd.state(vice).invites == 1, "tela: convite aparece para quem não tem guilda")
ok(Gd.answerInvite(vice, norte.guild_id, true), "vice aceita")
ok(Gd.answerInvite(novo, norte.guild_id, true), "novato aceita (nível baixo pode entrar)")
check(vice.guild ~= nil and vice.guildLevel == 1, "na hora: entrou como membro")
no("não existe", "convite usado some", Gd.answerInvite(vice, norte.guild_id, true))
no("Só o líder", "membro não muda cargo", Gd.setRank(vice, 202, 2))
ok(Gd.setRank(lider, 201, 2), "líder promove a vice")
check(vice.guildLevel == 2, "na hora: virou vice")
no("cargo menor", "vice não remove o líder", Gd.kick(vice, 200))
no("já está numa guilda", "não convida quem já tem guilda", Gd.invite(vice, "Lider Leste"))
local st = Gd.state(vice)
check(st.guild.rank == 2 and #st.members == 3 and #st.pending == 1, "tela do vice: 3 membros e 1 convite (Ana)")
ok(Gd.cancelInvite(vice, 240), "vice cancela o convite da Ana")
ok(Gd.setMotd(vice, "  Hunt às 20h  "), "vice muda a mensagem")
check(loaded[norte.guild_id].motd == "Hunt às 20h", "na hora: mensagem da guilda")
no("O líder não pode sair", "líder não sai", Gd.leave(lider))
ok(Gd.kick(vice, 202), "vice remove o novato")
check(novo.guild == nil and novo:lastMsg():find("removido", 1, true), "na hora: novato sem guilda e avisado")
ok(Gd.invite(vice, "Novato Norte"), "convida de novo")
ok(Gd.answerInvite(novo, norte.guild_id, true), "novato volta")
ok(Gd.leave(novo), "novato sai")
check(novo.guild == nil and Gd.membership(202) == nil, "saiu na hora e no banco")

-- Guerra -----------------------------------------------------------------------------------
local sul = Gd.membership(210)
ok(Gd.invite(rival, "Soldado Sul"), "Sul convida soldado")
ok(Gd.answerInvite(soldado, sul.guild_id, true), "soldado entra no Sul")
no("Só o líder", "vice não declara guerra", Gd.declareWar(vice, "Sul", 10, 3))
no("não encontrada", "guilda inexistente", Gd.declareWar(lider, "Nada", 10, 3))
no("outra guilda", "não guerreia consigo", Gd.declareWar(lider, "Guardiões do Norte", 10, 3))
no("abates", "limite de abates baixo", Gd.declareWar(lider, "Sul", 2, 3))
no("dias", "duração longa", Gd.declareWar(lider, "Sul", 10, 30))
ok(Gd.declareWar(lider, "Sul", 10, 3), "Norte declara guerra ao Sul")
no("Já existe", "não duplica", Gd.declareWar(rival, "Guardiões do Norte", 10, 3))
check(rival:lastMsg():find("declarou guerra", 1, true) and not soldado:lastMsg():find("declarou", 1, true), "só líder/vice do Sul é avisado do convite")
check(Gd.badge(rival) == 1, "selo do líder do Sul: 1 convite de guerra")
local w = Gd.state(rival).wars[1]
check(w and w.incoming and w.enemy == "Guardiões do Norte" and w.status == 0, "tela do Sul: convite recebido")
no("desafiada", "quem declarou não aceita", Gd.answerWar(lider, w.id, "accept"))
no("Só o líder", "membro não aceita", Gd.answerWar(soldado, w.id, "accept"))
local before = soldado.warReloads
ok(Gd.answerWar(rival, w.id, "accept"), "Sul aceita")
check(soldado.warReloads == before + 1 and vice.warReloads >= 1, "na hora: guerras recarregadas nas duas guildas")
check(soldado:lastMsg():find("Começou a guerra", 1, true), "todos avisados do começo")
no("em guerra", "não desfaz em guerra", Gd.disband(lider))
no("guerra", "não se alia a quem está em guerra", Gd.proposeAlliance(lider, "Sul"))
-- abates (o death.lua grava assim)
for i = 1, 3 do
	db.query(string.format("INSERT INTO guildwar_kills (killer, target, killerguild, targetguild, warid, time) VALUES ('Lider Norte', 'Soldado Sul', %d, %d, %d, %d)", norte.guild_id, sul.guild_id, w.id, now))
end
db.query(string.format("INSERT INTO guildwar_kills (killer, target, killerguild, targetguild, warid, time) VALUES ('Soldado Sul', 'Vice Norte', %d, %d, %d, %d)", sul.guild_id, norte.guild_id, w.id, now))
local sw = Gd.state(rival).wars[1]
check(sw.mine == 1 and sw.theirs == 3 and sw.status == 1 and sw.endsAt == now + 3 * 86400, "placar do ponto de vista do Sul: 1 x 3")
local nw = Gd.state(lider).wars[1]
check(nw.mine == 3 and nw.theirs == 1, "placar do ponto de vista do Norte: 3 x 1")
-- prazo
check(Gd.tick(now + 3 * 86400 - 1) == 0, "antes do prazo a guerra continua")
check(Gd.tick(now + 3 * 86400) == 1, "no prazo a guerra termina")
check(lider:lastMsg():find("3 a 1, Guardiões do Norte venceu", 1, true), "aviso do fim com placar e vencedora")
check(Gd.state(lider).wars[1].status == 4, "guerra terminada (4)")
-- rendição
ok(Gd.declareWar(rival, "Guardiões do Norte", 20, 7), "Sul declara de volta")
local w2 = Gd.state(lider).wars[1]
check(w2.incoming and w2.status == 0, "Norte vê o convite")
ok(Gd.answerWar(lider, w2.id, "accept"), "Norte aceita")
ok(Gd.surrender(lider, w2.id), "Norte se rende")
check(soldado:lastMsg():find("se rendeu. Sul venceu", 1, true), "Sul avisado da vitória")
-- recusa, cancelamento e expiração
ok(Gd.declareWar(lider, "Leste", 10, 2), "Norte desafia Leste")
local w3 = Gd.state(terceiro).wars[1]
ok(Gd.answerWar(terceiro, w3.id, "reject"), "Leste recusa")
ok(Gd.declareWar(lider, "Leste", 10, 2), "Norte desafia de novo")
local w4 = Gd.state(lider).wars[1]
ok(Gd.answerWar(lider, w4.id, "cancel"), "Norte cancela")
ok(Gd.declareWar(lider, "Leste", 10, 2), "terceira vez")
Gd.tick(now + 3 * 86400 + 1)
check(Gd.state(terceiro).wars[1].status == 3, "convite sem resposta expira em 3 dias")

-- Aliança ----------------------------------------------------------------------------------
ok(Gd.proposeAlliance(lider, "Leste"), "Norte propõe aliança ao Leste")
no("Já existe", "não duplica a proposta", Gd.proposeAlliance(terceiro, "Guardiões do Norte"))
local a = Gd.state(terceiro).alliances[1]
check(a and a.incoming and a.other == "Guardiões do Norte", "Leste vê a proposta")
check(not Gd.allied(norte.guild_id, Gd.membership(220).guild_id), "proposta ainda não é aliança")
ok(Gd.answerAlliance(terceiro, a.id, "accept"), "Leste aceita")
local leste = Gd.membership(220).guild_id
check(Gd.allied(norte.guild_id, leste) and Gd.allied(leste, norte.guild_id), "aliadas nos dois sentidos")
no("aliados", "não declara guerra a aliado", Gd.declareWar(lider, "Leste", 10, 2))
ok(Gd.answerAlliance(lider, a.id, "end"), "Norte desfaz a aliança")
check(not Gd.allied(norte.guild_id, leste), "aliança desfeita na hora (cache limpo)")
check(terceiro:lastMsg():find("desfez a aliança", 1, true), "Leste avisado")

-- Liderança e desfazer ---------------------------------------------------------------------
ok(Gd.setRank(lider, 201, 3), "líder passa a liderança")
check(vice.guildLevel == 3 and lider.guildLevel == 2, "na hora: vice virou líder e líder virou vice")
ok(Gd.leave(lider), "ex-líder sai")
ok(Gd.disband(vice), "novo líder desfaz")
check(vice.guild == nil and loaded[norte.guild_id] == nil and Gd.membership(201) == nil, "guilda desfeita na hora e no banco")

print(string.format("%d ok, %d falharam", pass, fail))
os.exit(fail == 0 and 0 or 1)
