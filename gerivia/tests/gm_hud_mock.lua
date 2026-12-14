-- Teste do HUD de GM (gm_hud.lua, lib/gerivia_gm.lua) com uma imitação mínima da API do Canary.
-- Uso: luajit gerivia/tests/gm_hud_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"

local now = 1800000000
os.time = function() return now end

local handlers = {}
function CreatureEvent(n)
	local e = { n = n }
	function e:register() handlers[self.n] = self end
	return e
end

dofile(root .. "/lib/gerivia_json.lua")
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_gm.lua")

local online, sent = {}, {}
local function newPlayer(id, name, accountType, opts)
	opts = opts or {}
	local p = { id = id, name = name, type = accountType, events = {}, ghost = opts.ghost or false, level = opts.level or 50 }
	function p:getId() return self.id end
	function p:getName() return self.name end
	function p:getLevel() return self.level end
	function p:getAccountType() return self.type end
	function p:isInGhostMode() return self.ghost end
	function p:getVocation() return { getName = function() return opts.voc or "Knight" end } end
	function p:getPosition() return { x = 100, y = 200, z = 7 } end
	function p:registerEvent(n) self.events[n] = true end
	function p:sendExtendedOpcode(op, buf)
		sent[#sent + 1] = { to = self.id, op = op, msg = Gerivia.fromJson(buf) }
		return true
	end
	online[#online + 1] = p
	return p
end
Game = { getPlayers = function() return online end }

dofile(root .. "/gerivia/gm_hud.lua")
local G = Gerivia.GmHud

local checks = 0
local function check(cond, what)
	checks = checks + 1
	if not cond then error("falhou: " .. what, 2) end
end
local function last(id)
	for i = #sent, 1, -1 do
		if sent[i].to == id then return sent[i].msg, sent[i].op end
	end
end
local function count(id)
	local n = 0
	for _, s in ipairs(sent) do if s.to == id then n = n + 1 end end
	return n
end
local function say(p, msg) handlers.GeriviaGmHud.onExtendedOpcode(p, 207, Gerivia.toJson(msg)) end

local player = newPlayer(1, "Zeca", 1)
local gm = newPlayer(2, "Tutor GM", 4)
local god = newPlayer(3, "GOD Gerivia", 6, { ghost = true })
local hidden = newPlayer(4, "GM Oculto", 4, { ghost = true })
local bot = newPlayer(5, "Alice", 1, { ghost = false, level = 120, voc = "Elite Knight" })

-- login: só GM recebe hello e o evento
handlers.GeriviaGmHudLogin.onLogin(player)
check(count(1) == 0 and not player.events.GeriviaGmHud, "jogador comum não recebe nada")
handlers.GeriviaGmHudLogin.onLogin(gm)
local m, op = last(2)
check(op == 207 and m.t == "hello" and m.v == 1, "GM recebe hello no opcode 207")
check(gm.events.GeriviaGmHud, "GM registra o evento")

-- jogador comum mandando mensagem não recebe nada
say(player, { a = "hello" })
say(player, { a = "players" })
check(count(1) == 0, "mensagem de conta comum é ignorada")

-- catálogo do GM: sem os comandos de god
local before = count(2)
say(gm, { a = "hello" })
check(count(2) == before + 2, "hello responde catálogo e estado")
local cat = sent[#sent - 1].msg
check(cat.t == "catalog" and #cat.groups > 0, "catálogo veio")
local ids, groups = {}, {}
for _, g in ipairs(cat.groups) do
	groups[g.group] = true
	for _, it in ipairs(g.items) do ids[it.id] = it end
end
check(ids.ghost and ids["goto"] and ids.kick and ids.ban, "GM vê ghost, goto, kick e ban")
check(not ids.item and not ids.money and not ids.save, "GM não vê comandos de god")
check(not groups["Criar (god)"], "grupo de god não aparece para GM")
check(ids.kick.confirm == true and ids["goto"].confirm == nil, "kick pede confirmação, goto não")
check(ids["goto"].args[1].k == "player", "goto pede jogador")
check(#ids.ban.args == 3, "ban pede jogador, dias e motivo")
local st = last(2)
check(st.t == "state" and st.ghost == false and st.z == 7 and st.online == 5, "estado do GM")

-- god vê tudo
say(god, { a = "hello" })
local gcat = sent[#sent - 1].msg
local gids = {}
for _, g in ipairs(gcat.groups) do for _, it in ipairs(g.items) do gids[it.id] = true end end
check(gids.item and gids.money and gids.save and gids.ghost, "god vê comandos de god e de GM")
check(last(3).ghost == true, "estado mostra invisível")

-- todo comando da lista começa com / e tem texto de ajuda
for _, g in ipairs(G.COMMANDS) do
	for _, it in ipairs(g.items) do
		check(it.cmd:sub(1, 1) == "/" and it.help ~= "" and it.label ~= "", "comando " .. it.id .. " completo")
	end
end

-- lista de jogadores: sem o próprio e sem GM invisível, em ordem
say(gm, { a = "players" })
local pl = last(2)
check(pl.t == "players", "lista de jogadores")
local names = {}
for _, e in ipairs(pl.list) do names[#names + 1] = e.n end
check(table.concat(names, ",") == "Alice,GOD Gerivia,Zeca" or table.concat(names, ",") == "Alice,Zeca", "ordem e filtros: " .. table.concat(names, ","))
local seenHidden, seenSelf = false, false
for _, e in ipairs(pl.list) do
	if e.n == "GM Oculto" or e.n == "GOD Gerivia" then seenHidden = true end
	if e.n == "Tutor GM" then seenSelf = true end
end
check(not seenHidden and not seenSelf, "sem GM invisível e sem o próprio")
check(pl.list[1].l == 120 and pl.list[1].v == "Elite Knight", "nível e vocação")

-- mensagens ruins
local n = count(2)
handlers.GeriviaGmHud.onExtendedOpcode(gm, 207, "{nao e json")
say(gm, { a = 5 })
say(gm, { x = "hello" })
say(gm, { a = "desconhecido" })
handlers.GeriviaGmHud.onExtendedOpcode(gm, 206, Gerivia.toJson({ a = "hello" }))
check(count(2) == n, "mensagem inválida ou de outro opcode não responde")

-- limite por segundo
now = now + 10
n = count(2)
for _ = 1, 10 do say(gm, { a = "state" }) end
check(count(2) - n == 4, "no máximo 4 por segundo")
now = now + 1
say(gm, { a = "state" })
check(count(2) - n == 5, "no segundo seguinte volta")

-- desligado
Gerivia.Config.gmHud.enabled = false
n = count(2)
say(gm, { a = "state" })
check(count(2) == n, "desligado não responde")
Gerivia.Config.gmHud.enabled = true

handlers.GeriviaGmHudLogout.onLogout(gm)
print(checks .. " verificações do HUD de GM passaram")
