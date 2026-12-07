-- Teste dos chamados pelo jogo (support.lua e a tela "support" do painel).
-- Parte 1 (sempre): regras puras. Parte 2 (com banco): SQL de verdade num MariaDB, imitando o site.
--   GERIVIA_TEST_DB=gtest luajit gerivia/tests/support_db.lua data/scripts
local root = arg[1] or "data/scripts"

local passed, failed = 0, 0
local function check(cond, label)
	if cond then
		passed = passed + 1
	else
		failed = failed + 1
		print("FALHOU: " .. label)
	end
end

Gerivia = {}
dofile(root .. "/lib/gerivia_json.lua")

local handlers = { ev = {}, global = {} }
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		handlers.ev[self.n] = self
	end
	return e
end
function GlobalEvent(n)
	local e = { n = n }
	function e:interval() end
	function e:register()
		handlers.global[self.n] = self
	end
	return e
end
local pending = {}
function addEvent(fn, delay, ...)
	pending[#pending + 1] = { fn = fn, args = { ... } }
end
MESSAGE_EVENT_ADVANCE = 1
logger = {
	info = function() end,
	error = function(m, ...)
		print("logger.error: " .. tostring(m), ...)
	end,
}

dofile(root .. "/gerivia/support.lua")
local Sup = Gerivia.Support

-- Parte 1 -------------------------------------------------------------------------------
check(Sup.clean("  oi\r\ntudo\1 bem  ", 100) == "oi\ntudo bem", "tira espaços, \\r e controle")
local cut = Sup.clean(string.rep("a", 9) .. "ção", 10)
check(cut == string.rep("a", 9), "corta sem partir caractere UTF-8: " .. cut)
check(#Sup.clean(string.rep("x", 5000), 2000) == 2000, "corta no tamanho")
local ids = {}
for _, c in ipairs(Sup.CATEGORIES) do
	ids[c.id] = true
end
for _, id in ipairs({ "bug", "conta", "pagamento", "mercado", "denuncia", "sugestao", "outro" }) do
	check(ids[id], "categoria igual à do site: " .. id)
end

-- Parte 2: banco de verdade ----------------------------------------------------------
local dbName = os.getenv("GERIVIA_TEST_DB")
if not dbName then
	print(string.format("%d/%d verificações do suporte passaram (sem banco: defina GERIVIA_TEST_DB para testar os SQLs)", passed, passed + failed))
	os.exit(failed == 0 and 0 or 1)
end
local mysqlCmd = (os.getenv("GERIVIA_TEST_MYSQL") or "mysql -uroot") .. " --default-character-set=utf8mb4 " .. dbName
local tmp = os.tmpname()
local function run(q, batch)
	local f = assert(io.open(tmp, "w"))
	f:write(q)
	f:close()
	local p = assert(io.popen(mysqlCmd .. (batch and " -B" or "") .. " < " .. tmp .. " 2>&1"))
	local out = p:read("*a")
	local ok = p:close()
	return ok, out
end

local now = 1765000000
os.time = function()
	return now
end

local sqlErrors = 0
db = {}
function db.escapeString(v)
	return "'" .. tostring(v):gsub("\\", "\\\\"):gsub("'", "\\'"):gsub("\n", "\\n") .. "'"
end
function db.query(q)
	local ok, out = run(q)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. q)
	end
	return ok
end
local results, nextRes = {}, 1
function db.storeQuery(q)
	local ok, out = run(q, true)
	if not ok then
		sqlErrors = sqlErrors + 1
		print("SQL com erro: " .. out .. "\n  " .. q)
		return false
	end
	local lines = {}
	for line in out:gmatch("[^\n]+") do
		lines[#lines + 1] = line
	end
	if #lines < 2 then
		return false
	end
	local header = {}
	for col in (lines[1] .. "\t"):gmatch("([^\t]*)\t") do
		header[#header + 1] = col
	end
	local rows = {}
	for i = 2, #lines do
		local row, c = {}, 1
		for v in (lines[i] .. "\t"):gmatch("([^\t]*)\t") do
			row[header[c]] = v
			c = c + 1
		end
		rows[#rows + 1] = row
	end
	results[nextRes] = { rows = rows, pos = 1 }
	nextRes = nextRes + 1
	return nextRes - 1
end
Result = {}
function Result.getNumber(id, k)
	return tonumber(results[id].rows[results[id].pos][k]) or 0
end
function Result.getString(id, k)
	return results[id].rows[results[id].pos][k] or ""
end
function Result.next(id)
	results[id].pos = results[id].pos + 1
	return results[id].rows[results[id].pos] ~= nil
end
function Result.free(id)
	results[id] = nil
end

local online = {}
local function makePlayer(id, guid, acc, name)
	local p = { msgs = {}, opcodes = {} }
	function p:getId() return id end
	function p:getGuid() return guid end
	function p:getAccountId() return acc end
	function p:getName() return name end
	function p:getLevel() return 42 end
	function p:getVocation() return { getName = function() return "Elite Knight" end } end
	function p:getPosition() return { x = 32369, y = 32241, z = 7 } end
	function p:isVip() return true end
	function p:getClient() return { version = 1525, os = 9 } end
	function p:sendTextMessage(_, text) self.msgs[#self.msgs + 1] = text end
	function p:sendExtendedOpcode(op, buffer) self.opcodes[#self.opcodes + 1] = { op = op, msg = Gerivia.fromJson(buffer) } end
	return p
end
Game = { getPlayers = function()
	local out = {}
	for _, p in pairs(online) do
		out[#out + 1] = p
	end
	return out
end }
Player = function(cid)
	return online[cid]
end

run("DROP TABLE IF EXISTS gerivia_support_inbox, gerivia_support_tickets")
handlers.global.GeriviaSupportSetup.onStartup()
check(sqlErrors == 0, "tabelas criadas")

local p = makePlayer(1001, 10, 7, "Cavaleiro")
online[1001] = p

-- abrir: validações
local ok, text = Sup.create(p, "xyz", "Título", "Texto grande o bastante", "")
check(not ok and text:find("assunto"), "assunto inválido")
ok, text = Sup.create(p, "bug", "ab", "Texto grande o bastante", "")
check(not ok and text:find("título"), "título curto")
ok, text = Sup.create(p, "bug", "Porta", "curto", "")
check(not ok and text:find("frase"), "texto curto")
ok, text = Sup.create(p, "bug", "Porta do depot", "A porta do depot não abre.\nTentei duas vezes.", "web 2026-12-06")
check(ok, "chamado aberto: " .. tostring(text))

local res = db.storeQuery("SELECT * FROM gerivia_support_inbox")
local ctx = Gerivia.fromJson(Result.getString(res, "context"))
check(Result.getNumber(res, "account_id") == 7 and Result.getNumber(res, "player_id") == 10 and Result.getNumber(res, "ticket_id") == 0, "linha do inbox")
check(Result.getString(res, "category") == "bug" and Result.getString(res, "player_name") == "Cavaleiro", "assunto e personagem")
check(ctx and ctx.nivel == 42 and ctx.posicao == "32369,32241,7" and ctx.protocolo == 1525 and ctx.cliente == "web 2026-12-06" and ctx.bot == false, "contexto do jogo")
Result.free(res)

-- lista: o novo aparece como "Enviando..."
local list, sending = Sup.list(7)
check(#list == 0 and #sending == 1 and sending[1].statusText == "Enviando...", "a caminho do site")
check(Sup.openCount(7) == 1, "conta o que está a caminho")

-- o site importa e espelha com uma resposta da equipe (o que support-sync.js faz)
run("UPDATE gerivia_support_inbox SET imported_at = 1765000010, ticket_id = 55, result = 'ok'")
run([[INSERT INTO gerivia_support_tickets (ticket_id, account_id, category, subject, status, updated_at, last_staff_id, unread, notified, messages)
 VALUES (55, 7, 'bug', 'Porta do depot', 'answered', 1765000020, 9, 1, 0, '[{"s":0,"b":"A porta do depot não abre.","t":1765000000},{"s":1,"b":"Já corrigimos.","t":1765000020}]'),
        (56, 8, 'bug', 'De outra conta', 'open', 1765000020, 0, 0, 1, '[]')]])
list, sending = Sup.list(7)
check(#list == 1 and list[1].id == 55 and list[1].unread and list[1].statusText == "Respondido", "lista do espelho")
check(#sending == 0, "importado sai de \"Enviando\"")

-- aviso: jogador online recebe a mensagem e o painel um "support"; só uma vez
Gerivia.Panel = { hasClient = function() return true end, send = function(pl, m) pl.opcodes[#pl.opcodes + 1] = { op = 203, msg = m } end }
handlers.global.GeriviaSupportReplies.onThink(30000)
check(#p.msgs == 1 and p.msgs[1]:find("Porta do depot"), "aviso de resposta")
check(#p.opcodes == 1 and p.opcodes[1].msg.t == "support" and p.opcodes[1].msg.unread == 1, "painel recebe o aviso")
handlers.global.GeriviaSupportReplies.onThink(30000)
check(#p.msgs == 1, "não repete o aviso")

-- quem entra com resposta não lida recebe o aviso ao entrar
local p2 = makePlayer(1002, 11, 7, "Outro Char")
online[1002] = p2
handlers.ev.GeriviaSupportLogin.onLogin(p2)
for _, e in ipairs(pending) do
	e.fn(table.unpack and table.unpack(e.args) or unpack(e.args))
end
pending = {}
check(#p2.msgs == 1, "aviso no login")

-- ler: só da própria conta; abrir pela tela marca como lido
check(Sup.get(7, 56) == nil, "chamado de outra conta não aparece")
local t = Sup.get(7, 55)
check(t and #t.messages == 2 and t.messages[2].s == 1, "conversa espelhada")
Sup.markRead(7, 55)
check(Sup.unreadCount(7) == 0, "lido")

-- responder: grava no inbox com o número do chamado; chamado de outra conta não
ok, text = Sup.reply(p, 56, "Tentando responder chamado dos outros.")
check(not ok, "resposta em chamado alheio")
ok, text = Sup.reply(p, 55, "Obrigado, funcionou agora!")
check(ok and text == "Mensagem enviada.", "resposta: " .. tostring(text))
res = db.storeQuery("SELECT ticket_id, body FROM gerivia_support_inbox WHERE ticket_id = 55 AND imported_at = 0")
check(res and Result.getString(res, "body") == "Obrigado, funcionou agora!", "resposta no inbox")

-- limites: 5 abertos por conta e 6 mensagens por hora
for i = 1, 4 do
	Sup.create(p, "outro", "Pedido " .. i, "Mais um pedido para testar.", "")
end
ok, text = Sup.create(p, "outro", "Pedido 5", "Este passa do limite de abertos.", "")
check(not ok and text:find("5 chamados"), "limite de abertos: " .. tostring(text))
run("DELETE FROM gerivia_support_tickets")
ok, text = Sup.create(p, "outro", "Pedido 6", "Este passa do limite por hora.", "")
check(not ok and text:find("pouco tempo"), "limite por hora: " .. tostring(text))
now = now + 3601
run("DELETE FROM gerivia_support_inbox WHERE ticket_id = 0 AND imported_at = 0")
ok = Sup.create(p, "outro", "Pedido 7", "Depois de uma hora pode de novo.", "")
check(ok, "uma hora depois")

check(sqlErrors == 0, "SQL sem erro")
run("DROP TABLE IF EXISTS gerivia_support_inbox, gerivia_support_tickets")
os.remove(tmp)
print(string.format("%d/%d verificações do suporte passaram", passed, passed + failed))
os.exit(failed == 0 and 0 or 1)
