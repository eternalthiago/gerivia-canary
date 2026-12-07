-- Teste: luajit gerivia/tests/admin_remote_mock.lua (na pasta do gerivia-server)
-- Pedidos da equipe (admin_remote.lua) e desempenho (server_stats.lua) com o banco e o jogo imitados.
local events = {}
function GlobalEvent(name) local g = { name = name } function g:interval() end function g:register() events[name] = self end return g end
function addEvent(fn, ms, ...) end
function systemTime() return 0 end
MESSAGE_EVENT_ADVANCE, CONST_ME_TELEPORT = 19, 11
logger = { info = function() end, error = function(...) error(table.concat({ ... }, " ")) end }

-- banco: players e anúncios em tabelas; queries guardadas
local queries = {}
local players = {
	[10] = { name = "Ana", account_id = 1, town_id = 2, deletion = 0, posx = 50, posy = 50, posz = 7, balance = 100 },
	[11] = { name = "Bia", account_id = 1, town_id = 2, deletion = 0, balance = 0 },
	[12] = { name = "Caio", account_id = 2, town_id = 2, deletion = 0, balance = 0 },
}
local listed = { [11] = true }
local banned = {}
local requests = {}
local nextHandle, results = 0, {}
local function store(rows)
	if #rows == 0 then return false end
	nextHandle = nextHandle + 1
	results[nextHandle] = { rows = rows, i = 1 }
	return nextHandle
end
db = {
	escapeString = function(s) return "'" .. tostring(s):gsub("'", "''") .. "'" end,
	storeQuery = function(sql)
		local id = tonumber(sql:match("FROM `players` WHERE `id` = (%d+)"))
		if id then return store(players[id] and { players[id] } or {}) end
		local seller = tonumber(sql:match("`seller_player_id` = (%d+)"))
		if seller then return store(listed[seller] and { { id = 1 } } or {}) end
		local acc = tonumber(sql:match("FROM `account_bans` WHERE `account_id` = (%d+)"))
		if acc then return store(banned[acc] and { banned[acc] } or {}) end
		if sql:find("`group_id` >= 3") then return store({ { id = 99 } }) end
		if sql:find("FROM `gerivia_admin_requests`") then
			local out = {}
			for _, r in ipairs(requests) do if r.status == "pending" then out[#out + 1] = r end end
			return store(out)
		end
		error("query inesperada: " .. sql)
	end,
	query = function(sql)
		queries[#queries + 1] = sql
		local x, y, z, id = sql:match("SET `posx` = (%d+), `posy` = (%d+), `posz` = (%d+) WHERE `id` = (%d+)")
		if id then local p = players[tonumber(id)]; p.posx, p.posy, p.posz = tonumber(x), tonumber(y), tonumber(z) end
		local del, did = sql:match("SET `deletion` = (%d+) WHERE `id` = (%d+)")
		if did then players[tonumber(did)].deletion = tonumber(del) end
		local gold, gid = sql:match("SET `balance` = `balance` %+ (%d+) WHERE `id` = (%d+)")
		if gid then local p = players[tonumber(gid)]; p.balance = p.balance + tonumber(gold) end
		local bacc, reason, exp = sql:match("INSERT INTO `account_bans` .- VALUES %((%d+), '(.-)', %d+, (%d+), 99%)")
		if bacc then banned[tonumber(bacc)] = { reason = reason, banned_at = 1, banned_by = 0, expires_at = tonumber(exp) } end
		local uacc = sql:match("DELETE FROM `account_bans` WHERE `account_id` = (%d+)")
		if uacc then banned[tonumber(uacc)] = nil end
		local st, msg, rid = sql:match("UPDATE `gerivia_admin_requests` SET `status` = '(%a+)', `message` = '(.-)', `done_at` = %d+ WHERE `id` = (%d+)")
		if rid then for _, r in ipairs(requests) do if r.id == tonumber(rid) then r.status, r.message = st, msg end end end
		return true
	end,
}
Result = {
	getNumber = function(h, k) local r = results[h]; return tonumber(r.rows[r.i][k]) or 0 end,
	getString = function(h, k) local r = results[h]; return tostring(r.rows[r.i][k] or "") end,
	next = function(h) local r = results[h]; r.i = r.i + 1; return r.rows[r.i] ~= nil end,
	free = function(h) results[h] = nil end,
}

-- jogo: Ana online
local temple = { x = 100, y = 200, z = 7 }
function Town(id) return id == 2 and { getTemplePosition = function() return temple end } or nil end
local online = {}
local msgs, broadcasts = {}, {}
local function mkPlayer(id)
	local p = { id = id, removed = false, bank = players[id].balance }
	function p:getId() return self.id end
	function p:getAccountId() return players[self.id].account_id end
	function p:getTown() return Town(players[self.id].town_id) end
	function p:teleportTo(pos) self.pos = pos; return true end
	function p:getPosition() return { sendMagicEffect = function() end } end
	function p:sendTextMessage(_, m) msgs[#msgs + 1] = m end
	function p:getBankBalance() return self.bank end
	function p:setBankBalance(v) self.bank = v end
	function p:remove() self.removed = true; online[self.id] = nil end
	return p
end
online[10] = mkPlayer(10)
function Player(id) return online[id] end
Game = {
	getPlayers = function() local out = {} for _, p in pairs(online) do out[#out + 1] = p end return out end,
	broadcastMessage = function(m) broadcasts[#broadcasts + 1] = m end,
	getPlayerCount = function() return 1 end,
	getMonsterCount = function() return 500 end,
}
local stopped = {}
Gerivia = { Config = { admin = { enabled = true, maxGold = 1000, maxText = 50, expireSeconds = 120 }, stats = { enabled = true, seconds = 60, keepDays = 30 } },
	Bot = { active = { [10] = {} }, stop = function(p) stopped[#stopped + 1] = p:getId() end } }

dofile("data/scripts/gerivia/admin_remote.lua")
dofile("data/scripts/gerivia/server_stats.lua")
local A = Gerivia.AdminRemote
local n = 0
local function check(cond, msg) n = n + 1; assert(cond, msg) end
local function run(req) req.amount = req.amount or 0; req.text = req.text or ""; return A.handle(req) end

-- templo: online teleporta; offline grava a posição
local st, m = run({ action = "temple", accountId = 1, playerId = 10 })
check(st == "done" and online[10].pos == temple and m:find("estava no jogo"), "templo online: " .. tostring(m))
st = run({ action = "temple", accountId = 1, playerId = 11 })
check(st == "done" and players[11].posx == 100 and players[11].posy == 200, "templo offline grava a posição")
st, m = run({ action = "temple", accountId = 2, playerId = 10 })
check(st == "failed" and m:find("nesta conta"), "conta errada é recusada")

-- apagar: online recusa; anunciado recusa; offline marca deletion
st, m = run({ action = "delete", accountId = 1, playerId = 10 })
check(st == "failed" and m:find("no jogo"), "não apaga online")
st, m = run({ action = "delete", accountId = 1, playerId = 11 })
check(st == "failed" and m:find("mercado"), "não apaga anunciado")
listed[11] = nil
st = run({ action = "delete", accountId = 1, playerId = 11 })
check(st == "done" and players[11].deletion > 0, "apaga offline")
st, m = run({ action = "delete", accountId = 1, playerId = 11 })
check(st == "failed" and m:find("já estava"), "não apaga duas vezes")
st, m = run({ action = "gold", accountId = 1, playerId = 11, amount = 10 })
check(st == "failed" and m:find("apagado"), "apagado não recebe nada")

-- ouro: online vai no banco do jogo; offline no banco de dados; limite
st = run({ action = "gold", accountId = 1, playerId = 10, amount = 500 })
check(st == "done" and online[10].bank == 600, "ouro online")
st = run({ action = "gold", accountId = 2, playerId = 12, amount = 1000 })
check(st == "done" and players[12].balance == 1000, "ouro offline")
st = run({ action = "gold", accountId = 2, playerId = 12, amount = 1001 })
check(st == "failed", "acima do limite")
st = run({ action = "gold", accountId = 2, playerId = 12, amount = 0 })
check(st == "failed", "zero")

-- aviso: corta e tira caracteres de controle
st = run({ action = "broadcast", text = "Manutenção\nàs 22h " .. string.rep("x", 100) })
check(st == "done" and #broadcasts == 1 and not broadcasts[1]:find("\n") and #broadcasts[1] <= 60, "aviso: " .. tostring(broadcasts[1]))
st = run({ action = "broadcast", text = "   " })
check(st == "failed", "aviso vazio")

-- banir: grava, para revezamento, tira do jogo (com o bot); desbanir move para o histórico
local ana = online[10]
st, m = run({ action = "ban", accountId = 1, amount = 7, text = "bot de fora" })
check(st == "done" and banned[1] and banned[1].expires_at > 0 and ana.removed and stopped[1] == 10, "ban: " .. tostring(m))
local sawRotation = false
for _, s in ipairs(queries) do if s:find("gerivia_bot_rotation") and s:find("account_id` = 1") then sawRotation = true end end
check(sawRotation, "ban para o revezamento")
st = run({ action = "ban", accountId = 0 })
check(st == "failed", "ban sem conta")
st = run({ action = "unban", accountId = 1 })
check(st == "done" and not banned[1], "desban")
st = run({ action = "unban", accountId = 1 })
check(st == "failed", "desban de quem não está banido")
st, m = run({ action = "kick", accountId = 2, playerId = 12 })
check(st == "failed" and m:find("não está"), "expulsar quem está fora")
st = run({ action = "xpto", accountId = 1 })
check(st == "failed", "ação desconhecida")

-- fila: expira velho, atende o resto
requests = {
	{ id = 1, action = "broadcast", account_id = 0, player_id = 0, amount = 0, text = "oi", requested_by = "x", status = "pending", created_at = os.time() - 500 },
	{ id = 2, action = "gold", account_id = 2, player_id = 12, amount = 5, text = "", requested_by = "x", status = "pending", created_at = os.time() },
}
check(A.poll() == 2, "lê 2")
check(requests[1].status == "failed" and requests[1].message:find("demorou"), "expira")
check(requests[2].status == "done" and players[12].balance == 1005, "atende")

-- desempenho
Gerivia.ServerStats.n, Gerivia.ServerStats.sum, Gerivia.ServerStats.max = 4, 40, 25
queries = {}
Gerivia.ServerStats.write(7200)
check(queries[1]:find("VALUES %(7200, 1, 1, 500, 10, 25%)") and queries[2] and queries[2]:find("DELETE"), "stats grava e limpa: " .. tostring(queries[1]))
queries = {}
Gerivia.ServerStats.write(7260)
check(#queries == 1 and queries[1]:find("0, 0%)"), "stats zera o período e só limpa 1x por hora")

print("admin_remote: " .. n .. " checks passed")
