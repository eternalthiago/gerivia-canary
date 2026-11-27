-- Teste da segurança na inicialização (conta padrão @god/god).
--   luajit gerivia/tests/security_mock.lua data/scripts
local root = arg[1] or "data/scripts"
local passed, failed = 0, 0
local function check(cond, label)
	if cond then passed = passed + 1 else failed = failed + 1; print("FALHOU: " .. label) end
end

-- banco falso: accounts {id, email, password}, players {name, group_id, account_id, lastlogin}
local accounts, players, queries, logs = {}, {}, {}, {}
local results, nextResult = {}, 1
local function reset()
	accounts = {
		{ id = 1, email = "@god", password = "21298df8a3277357ee55b01df9530b535cf08ec1" },
		{ id = 2, email = "jogador@x.com", password = "$abc$def" },
	}
	players = { { name = "GOD", group_id = 6, account_id = 1, lastlogin = 0 }, { name = "Fulano", group_id = 1, account_id = 2, lastlogin = 5 } }
	queries, logs = {}, {}
end
local function store(rows)
	if #rows == 0 then return false end
	local id = nextResult; nextResult = nextResult + 1
	results[id] = { rows = rows, i = 1 }
	return id
end
db = {
	escapeString = function(s) return "'" .. tostring(s):gsub("'", "''") .. "'" end,
	storeQuery = function(q)
		if q:find("FROM `accounts`", 1, true) then
			local hash = q:match("`password` = '([^']*)'")
			local rows = {}
			for _, a in ipairs(accounts) do if a.password == hash then rows[#rows + 1] = a end end
			return store(rows)
		elseif q:find("FROM `players`", 1, true) then
			local rows = {}
			for _, p in ipairs(players) do if p.group_id > 1 then rows[#rows + 1] = p end end
			return store(rows)
		end
		return false
	end,
	query = function(q)
		queries[#queries + 1] = q
		local newPass, id, oldPass = q:match("SET `password` = '([^']*)' WHERE `id` = (%d+) AND `password` = '([^']*)'")
		for _, a in ipairs(accounts) do
			if a.id == tonumber(id) and a.password == oldPass then a.password = newPass end
		end
		return true
	end,
}
Result = {
	getNumber = function(id, k) local r = results[id]; return r.rows[r.i][k] end,
	getString = function(id, k) local r = results[id]; return r.rows[r.i][k] end,
	next = function(id) local r = results[id]; r.i = r.i + 1; return r.rows[r.i] ~= nil end,
	free = function(id) results[id] = nil end,
}
logger = {
	warn = function(m) logs[#logs + 1] = "W " .. m end,
	info = function(m) logs[#logs + 1] = "I " .. m end,
	error = function(m) logs[#logs + 1] = "E " .. m end,
}
local registered
function GlobalEvent(name)
	local ev = { name = name }
	function ev:register() registered = self end
	return ev
end

local realGetenv = os.getenv
reset()
dofile(root .. "/gerivia/security_startup.lua")
check(registered and registered.onStartup, "evento de inicialização registrado")
registered.onStartup()
check(accounts[1].password == "!desativada-gerivia", "senha padrão do @god desativada")
check(accounts[2].password == "$abc$def", "conta comum intocada")
local sawStaff = false
for _, l in ipairs(logs) do if l:find("GOD", 1, true) and l:find("grupo 6", 1, true) then sawStaff = true end end
check(sawStaff, "personagem da equipe no log")
check(Gerivia.Security.disableDefaultAccounts() == 0, "segunda vez não acha nada")

reset()
os.getenv = function(k) if k == "GERIVIA_KEEP_DEFAULT_ACCOUNTS" then return "1" end return realGetenv(k) end
check(Gerivia.Security.disableDefaultAccounts() == 0, "variável de teste mantém a conta")
check(accounts[1].password == "21298df8a3277357ee55b01df9530b535cf08ec1", "senha mantida com a variável")
os.getenv = realGetenv

print(string.format("%d/%d verificações de segurança passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
