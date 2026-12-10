-- Teste do mercado contra um MariaDB de verdade (procedures, carteira, venda, leilão,
-- entregas e transferência de personagem), com o resto da API do Canary imitada.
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

-- Itens e jogadores imitados ---------------------------------------------------------------
CONST_SLOT_BACKPACK, INDEX_WHEREEVER, FLAG_NOLIMIT = 3, -1, 1
MESSAGE_EVENT_ADVANCE, MESSAGE_GAME_HIGHLIGHT = 1, 2
local TYPES = {
	[3043] = { name = "crystal coin", stack = true },
	[3366] = { name = "magic plate armor" },
	[3079] = { name = "boots of haste" },
}
function ItemType(id)
	local t = TYPES[id] or { name = "item " .. id }
	return {
		getName = function()
			return t.name
		end,
		isStackable = function()
			return t.stack == true
		end,
		isPickupable = function()
			return true
		end,
		getId = function()
			return id
		end,
	}
end

local function newItem(id, count, attrs)
	local it = { id = id, count = count or 1, tier = 0, attrs = attrs or "", parent = nil }
	function it:getId()
		return self.id
	end
	function it:getCount()
		return self.count
	end
	function it:getSubType()
		return self.count
	end
	function it:getName()
		return TYPES[self.id].name
	end
	function it:getTier()
		return self.tier
	end
	function it:setTier(t)
		self.tier = t
	end
	function it:isContainer()
		return false
	end
	function it:canBeMoved()
		return true
	end
	function it:hasOwner()
		return false
	end
	function it:serializeAttributes()
		return self.attrs .. "|" .. self.tier .. "|" .. (TYPES[self.id].stack and self.count or 1)
	end
	function it:remove(n)
		n = n or self.count
		self.count = self.count - n
		if self.count <= 0 and self.parent then
			for i, x in ipairs(self.parent.items) do
				if x == self then
					table.remove(self.parent.items, i)
					break
				end
			end
		end
		return true
	end
	return it
end
Game = {
	createItem = function(id, count)
		return newItem(id, count)
	end,
}

local function newContainer()
	local c = { items = {} }
	function c:isContainer()
		return true
	end
	function c:getItems()
		local copy = {}
		for i, x in ipairs(self.items) do
			copy[i] = x
		end
		return copy
	end
	function c:addItem(id, n)
		local it = newItem(id, n)
		it.parent = self
		self.items[#self.items + 1] = it
		return it
	end
	function c:count(id)
		local t = 0
		for _, x in ipairs(self.items) do
			if x.id == id then
				t = t + x.count
			end
		end
		return t
	end
	return c
end

local online = {}
function Player(guid)
	return online[guid]
end

local function newPlayer(guid, accountId, name)
	local p = { guid = guid, account = accountId, name = name, bank = 0, backpack = newContainer(), inbox = newContainer(), msgs = {}, removed = false }
	function p:getGuid()
		return self.guid
	end
	function p:getAccountId()
		return self.account
	end
	function p:getName()
		return self.name
	end
	function p:getBankBalance()
		return self.bank
	end
	function p:setBankBalance(v)
		self.bank = v
	end
	function p:getSlotItem(slot)
		return slot == CONST_SLOT_BACKPACK and self.backpack or nil
	end
	function p:getInbox()
		return self.inbox
	end
	function p:sendTextMessage(_, text)
		self.msgs[#self.msgs + 1] = text
	end
	function p:remove()
		self.removed = true
		online[self.guid] = nil
	end
	return p
end

-- Carrega o mercado -------------------------------------------------------------------------
Gerivia = {}
dofile(root .. "/lib/gerivia_market_sql.lua")
dofile(root .. "/lib/gerivia_market.lua")
local M = Gerivia.Market

local pass, fail = 0, 0
local function check(cond, label)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FALHOU: " .. label)
	end
end

-- Banco limpo
for _, t in ipairs({ "gerivia_market_ops", "gerivia_market_transfers", "gerivia_market_deliveries", "gerivia_market_bids", "gerivia_market_listings", "gerivia_wallet_ledger", "gerivia_wallets", "gerivia_market_config", "gerivia_market_trials", "gerivia_online", "gerivia_market_sellers" }) do
	conn:execute("DROP TABLE IF EXISTS `" .. t .. "`")
end
conn:execute("CREATE TABLE IF NOT EXISTS `idle_hunts` (`id` int AUTO_INCREMENT PRIMARY KEY, `player_id` int NOT NULL, `status` varchar(16) NOT NULL)")
conn:execute("DELETE FROM `idle_hunts`")
conn:execute("DELETE FROM `players` WHERE `id` >= 100")
conn:execute("DELETE FROM `accounts` WHERE `id` >= 100")

check(Gerivia.MarketSQL.install(db.query, print), "instalar tabelas e procedures")
check(Gerivia.MarketSQL.install(db.query, print), "instalar de novo (idempotente)")

-- Contas: 100 vendedor (sem VIP), 101 comprador, 102 outro comprador
for _, a in ipairs({ 100, 101, 102 }) do
	db.query(string.format("INSERT INTO `accounts` (`id`, `name`, `password`, `creation`) VALUES (%d, 'acc%d', 'x', 0)", a, a))
end
local function addPlayer(id, name, acc, level)
	db.query(string.format("INSERT INTO `players` (`id`, `name`, `account_id`, `level`, `vocation`, `conditions`, `balance`, `lastlogout`) VALUES (%d, '%s', %d, %d, 4, '', 5000, %d)", id, name, acc, level, now - 3600))
end
addPlayer(100, "Vendedor", 100, 50)
addPlayer(110, "Cavaleiro Antigo", 100, 120)
addPlayer(101, "Comprador", 101, 30)
addPlayer(102, "Rival", 102, 30)

local seller = newPlayer(100, 100, "Vendedor")
local buyer = newPlayer(101, 101, "Comprador")
local rival = newPlayer(102, 102, "Rival")
online[100], online[101], online[102] = seller, buyer, rival
for _, g in ipairs({ 100, 101, 102 }) do
	db.query("INSERT INTO `gerivia_online` (`player_id`, `since`) VALUES (" .. g .. ", " .. now .. ")")
end

-- Carteira: depósito e saque ----------------------------------------------------------------
buyer.bank = 2000000
check(M.deposit(buyer, 1500000) == "ok", "depositar 1,5kk na carteira")
check(buyer.bank == 500000, "banco do comprador desconta o depósito")
check(select(1, M.wallet(101)) == 1500000, "carteira do comprador = 1,5kk")
check(M.deposit(buyer, 999999999) == "no_funds", "depósito sem saldo no banco é recusado")
check(M.withdraw(buyer, 2000000) == "no_funds", "saque maior que a carteira é recusado")
check(M.withdraw(buyer, 100000) == "ok" and buyer.bank == 600000, "sacar 100k da carteira para o banco")

-- Item: escrow -----------------------------------------------------------------------------
seller.backpack:addItem(3366, 1)
local dirty = seller.backpack:addItem(3079, 1)
dirty.attrs = "imbuement"
local sellable = M.sellableItems(seller)
check(#sellable == 1 and sellable[1].id == 3366, "só itens limpos aparecem para vender")
check(M.listItem(seller, 3079, 0, 1, "fixed", 1000, 86400) == "no_item", "item com atributo não é anunciado")

local r, mpa = M.listItem(seller, 3366, 0, 1, "fixed", 1000000, 7 * 86400)
check(r == "ok" and mpa > 0, "anunciar magic plate armor por 1kk")
check(seller.backpack:count(3366) == 0, "item saiu da mochila (escrow)")
check(M.listItem(seller, 3366, 0, 1, "fixed", 1000, 86400) == "no_item", "não dá para anunciar o mesmo item duas vezes")

seller.backpack:addItem(3043, 100)
check(M.listItem(seller, 3043, 0, 50, "fixed", 10, 86400) == "price_too_low", "preço abaixo do mínimo é recusado")
check(seller.backpack:count(3043) == 100, "item volta para a mochila quando o anúncio é recusado")

-- Compra a preço fixo
check(M.buy(seller, mpa) == "own_listing", "vendedor não compra o próprio anúncio")
check(M.buy(rival, mpa) == "no_funds", "comprar sem saldo é recusado")
local rb = M.buy(buyer, mpa)
check(rb == "ok", "comprador compra a magic plate armor")
check(M.buy(buyer, mpa) == "not_active", "segunda compra do mesmo anúncio é recusada")
check(select(1, M.wallet(101)) == 400000, "carteira do comprador desconta 1kk")
check(select(1, M.wallet(100)) == 950000, "vendedor recebe 1kk menos 5% de taxa")
local l = M.getListing(mpa)
check(l.status == "sold" and l.fee_amount == 50000, "anúncio vendido com taxa registrada")

M.tick()
check(buyer.inbox:count(3366) == 1, "item entregue na caixa de entrada do comprador")
M.tick()
check(buyer.inbox:count(3366) == 1, "entrega não se repete")

-- Leilão -----------------------------------------------------------------------------------
local r2, auc = M.listItem(seller, 3043, 0, 100, "auction", 100000, 86400)
check(r2 == "ok", "anunciar 100 crystal coins em leilão")
rival.bank = 1000000
M.deposit(rival, 1000000)
check(M.bid(rival, auc, 50000) == "bid_too_low", "lance abaixo do mínimo é recusado")
local rr, _, minNext = M.bid(rival, auc, 99999)
check(rr == "bid_too_low" and minNext == 100000, "recusa informa o lance mínimo")
check(M.bid(rival, auc, 100000) == "ok", "rival dá o lance inicial")
check(M.bid(rival, auc, 200000) == "already_winning", "não cobre o próprio lance")
check(M.bid(buyer, auc, 104999) == "bid_too_low", "novo lance precisa ser 5% maior")
check(M.bid(buyer, auc, 105000) == "ok", "comprador cobre com +5%")
check(select(1, M.wallet(102)) == 1000000, "lance coberto volta para a carteira do rival")
check(select(1, M.wallet(101)) == 295000, "lance do comprador fica bloqueado")
check(M.cancel(seller, auc) == "has_bids", "leilão com lance não pode ser cancelado")

-- Lance nos últimos minutos empurra o fim
local la = M.getListing(auc)
now = la.ends_at - 60
check(M.bid(rival, auc, 200000) == "ok", "lance no último minuto")
check(M.getListing(auc).ends_at == now + 300, "fim empurrado em 5 minutos")
check(select(1, M.wallet(101)) == 400000, "comprador recebe o lance de volta")

now = now + 301
M.tick()
local la2 = M.getListing(auc)
check(la2.status == "sold" and la2.buyer_account_id == 102, "leilão fecha para o maior lance")
check(rival.inbox:count(3043) == 100, "vencedor recebe as moedas")
check(select(1, M.wallet(100)) == 950000 + 190000, "vendedor recebe o lance menos 5%")

-- Anúncio sem lance expira e o item volta
seller.backpack:addItem(3079, 1)
local r3, exp = M.listItem(seller, 3079, 0, 1, "auction", 5000, 3600)
check(r3 == "ok", "anunciar boots em leilão de 1 h")
now = now + 3601
M.tick()
check(M.getListing(exp).status == "expired", "leilão sem lance expira")
check(seller.inbox:count(3079) == 1, "item volta para o vendedor quando expira")

-- Cancelar
seller.backpack:addItem(3366, 1)
local _, can = M.listItem(seller, 3366, 0, 1, "fixed", 5000, 86400)
check(M.cancel(buyer, can) == "not_found", "só o dono cancela")
check(M.cancel(seller, can) == "ok", "dono cancela anúncio sem lance")
M.tick()
check(seller.inbox:count(3366) == 1, "item cancelado volta")

-- Personagem -------------------------------------------------------------------------------
check(M.listCharacter(seller, 100, "fixed", 500000, 86400) == "char_online", "personagem online não pode ser anunciado")
check(M.listCharacter(seller, 101, "fixed", 500000, 86400) == "invalid", "personagem de outra conta não pode ser anunciado")
conn:execute("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `rng_seed`, `snapshot`, `status`) VALUES (110, 100, 'teste', 0, 3600, 0, '', 'active')")
check(M.listCharacter(seller, 110, "fixed", 500000, 86400) == "idle_active", "personagem em hunt idle não pode ser anunciado")
conn:execute("DELETE FROM `idle_hunts`")
local rc, charL = M.listCharacter(seller, 110, "fixed", 500000, 86400)
check(rc == "ok", "anunciar personagem deslogado")
check(M.isCharacterLocked(110), "personagem anunciado fica bloqueado")
check(M.listCharacter(seller, 110, "fixed", 1, 86400) ~= "ok", "não anuncia duas vezes")
local snap = M.getListing(charL).snapshot
check(snap:find('"level": ?120') ~= nil and snap:find('"balance": ?5000') ~= nil, "anúncio guarda nível e gold no banco do personagem")
buyer.bank = 1000000
M.deposit(buyer, 1000000)
check(M.buy(buyer, charL) == "ok", "comprador compra o personagem")
check(M.isCharacterLocked(110), "continua bloqueado até a transferência")
M.tick()
local res = db.storeQuery("SELECT `account_id` FROM `players` WHERE `id` = 110")
check(Result.getNumber(res, "account_id") == 101, "personagem foi para a conta do comprador")
check(not M.isCharacterLocked(110), "personagem liberado depois da transferência")
check(db.storeQuery("SELECT 1 FROM `gerivia_market_transfers` WHERE `listing_id` = " .. charL) ~= false, "transferência registrada")

-- Personagem anunciado que entra no jogo: anúncio anulado e lance devolvido
addPlayer(111, "Mago", 100, 60)
local _, charA = M.listCharacter(seller, 111, "auction", 100000, 86400)
check(M.bid(rival, charA, 100000) == "ok", "lance em personagem")
local rivalBefore = select(1, M.wallet(102))
online[111] = newPlayer(111, 100, "Mago")
M.tick()
check(M.getListing(charA).status == "cancelled", "anúncio anulado quando o personagem entra no jogo")
check(select(1, M.wallet(102)) == rivalBefore + 100000, "lance devolvido ao anular")
online[111] = nil

-- Reais: desligado e só VIP ----------------------------------------------------------------
local tok = M.token()
db.query(string.format("CALL gerivia_market_list_character('%s', 100, 111, 'brl', 'fixed', 5000, 86400, %d)", tok, now))
local rres = db.storeQuery("SELECT `result` FROM `gerivia_market_ops` WHERE `token` = '" .. tok .. "'")
check(Result.getString(rres, "result") == "brl_disabled", "venda em reais desligada por padrão")
db.query("UPDATE `gerivia_market_config` SET `value` = 1 WHERE `key` = 'brl_enabled'")
check(M.call("gerivia_market_list_character", 100, 111, "brl", "fixed", 5000, 86400, now) == "vip_required", "vender em reais exige VIP")
db.query("UPDATE `accounts` SET `lastday` = " .. (now + 86400) .. " WHERE `id` = 100")
check(M.call("gerivia_market_list_character", 100, 111, "brl", "fixed", 5000, 86400, now) == "mp_required", "vender em reais exige Mercado Pago conectado")
db.query("INSERT INTO `gerivia_market_sellers` (`account_id`, `mp_user_id`, `connected_at`) VALUES (100, 555, " .. now .. ")")
check(M.call("gerivia_market_list_character", 100, 111, "brl", "auction", 5000, 86400, now) == "brl_fixed_only", "leilão em reais não existe")
check(M.call("gerivia_market_list_character", 100, 111, "brl", "fixed", 5000, 86400, now) == "ok", "VIP com Mercado Pago anuncia em reais quando ligado")
-- Prazo por conta: pago não libera; sem débito/entrega enquanto restrito.
db.query("INSERT INTO gerivia_market_trials (account_id, until_at) VALUES (100, " .. (now + 86400) .. "), (101, " .. (now + 86400) .. ")")
check(M.call("gerivia_market_list_item", 100, 100, 3366, 1, 0, "Trial item", "brl", "fixed", 5000, 86400, now) == "trial_restricted", "teste VIP bloqueia anúncio em reais mesmo com VIP ativo")
db.query("UPDATE accounts SET lastday = " .. (now + 30 * 86400) .. " WHERE id = 100")
check(M.call("gerivia_market_list_item", 100, 100, 3366, 1, 0, "Trial item", "brl", "fixed", 5000, 86400, now) == "trial_restricted", "comprar VIP não antecipa o prazo")
local brlListing = db.storeQuery("SELECT id FROM gerivia_market_listings WHERE currency = 'brl' AND status = 'active' LIMIT 1")
local brlId = Result.getNumber(brlListing, "id"); Result.free(brlListing)
check(M.call("gerivia_market_buy", brlId, 101, 101, now) == "trial_restricted", "comprador em teste não compra por chamada direta")
db.query("UPDATE gerivia_market_listings SET mode = 'auction' WHERE id = " .. brlId)
check(M.call("gerivia_market_bid", brlId, 101, 101, 5000, now) == "trial_restricted", "comprador em teste não dá lance por chamada direta")
db.query("UPDATE gerivia_market_trials SET until_at = " .. now .. " WHERE account_id = 101")
check(M.call("gerivia_market_bid", brlId, 101, 101, 5000, now) == "trial_restricted", "anúncio de vendedor ainda em teste também fica protegido")
db.query("UPDATE gerivia_market_trials SET until_at = " .. now .. " WHERE account_id = 100")
local okTrial, pixItem = M.call("gerivia_market_list_item", 100, 100, 3366, 1, 0, "Trial item", "brl", "fixed", 5000, 86400, now)
check(okTrial == "ok", "limite exato de 24h deixa de restringir")

-- Reais por PIX direto: reserva e venda paga (sem carteira) -------------------------------
local function ledgerCount()
	local r = db.storeQuery("SELECT COUNT(*) AS n FROM gerivia_wallet_ledger")
	local n = Result.getNumber(r, "n"); Result.free(r)
	return n
end
check(M.call("gerivia_market_buy", pixItem, 101, 101, now) == "pix_required", "anúncio em reais não sai pela carteira")
check(M.call("gerivia_market_buy_paid", pixItem, 101, 101, 5000, "mp1", now) == "ok", "pagamento aprovado sem reserva prévia conclui se ninguém reservou")
db.query("UPDATE gerivia_market_listings SET status = 'active', settled = 1, buyer_account_id = 0, buyer_player_id = 0, sold_price = 0, fee_amount = 0, paid_ref = '' WHERE id = " .. pixItem)
db.query("DELETE FROM gerivia_market_deliveries WHERE listing_id = " .. pixItem)
check(M.call("gerivia_market_reserve", pixItem, 100, 100, now + 1800, now) == "own_listing", "vendedor não reserva o próprio anúncio")
local rv, _, rvAmount = M.call("gerivia_market_reserve", pixItem, 101, 101, now + 1800, now)
check(rv == "ok" and rvAmount == 5000, "comprador reserva e recebe o preço")
check(M.call("gerivia_market_reserve", pixItem, 102, 102, now + 1800, now) == "reserved", "outro comprador não reserva enquanto vale a reserva")
check(M.call("gerivia_market_reserve", pixItem, 101, 101, now + 1900, now) == "ok", "quem reservou pode renovar")
check(M.cancel(seller, pixItem) == "reserved", "vendedor não cancela durante o pagamento")
check(M.call("gerivia_market_buy_paid", pixItem, 102, 102, 5000, "mp2", now) == "reserved", "pagamento de outra pessoa não passa na frente")
check(M.call("gerivia_market_buy_paid", pixItem, 101, 101, 4999, "mp3", now) == "price_changed", "valor menor que o preço é recusado")
local before = ledgerCount()
db.query("UPDATE gerivia_market_listings SET ends_at = " .. (now - 1) .. " WHERE id = " .. pixItem)
db.query("CALL gerivia_market_close_expired(" .. now .. ")")
check(M.getListing(pixItem).status == "active", "anúncio reservado não expira durante o pagamento")
check(M.call("gerivia_market_buy_paid", pixItem, 101, 101, 5000, "mp4", now) == "ok", "pagamento aprovado conclui a venda")
check(M.call("gerivia_market_buy_paid", pixItem, 101, 101, 5000, "mp4", now) == "ok", "mesmo pagamento de novo não falha (webhook repetido)")
check(M.call("gerivia_market_buy_paid", pixItem, 102, 102, 5000, "mp5", now) == "not_active", "outro pagamento depois da venda é recusado (site estorna)")
local sold = M.getListing(pixItem)
check(sold.status == "sold" and sold.sold_price == 5000 and sold.fee_amount == 500, "venda registrada com a taxa de 10%")
check(ledgerCount() == before, "PIX direto não mexe em carteira (vendedor recebeu no Mercado Pago)")
local dres = db.storeQuery("SELECT player_id FROM gerivia_market_deliveries WHERE listing_id = " .. pixItem .. " AND reason = 'bought'")
check(dres and Result.getNumber(dres, "player_id") == 101, "item vai para a fila de entrega do comprador")
if dres then Result.free(dres) end
db.query("UPDATE gerivia_market_deliveries SET status = 'delivered' WHERE listing_id = " .. pixItem)
db.query("DELETE FROM gerivia_market_sellers WHERE account_id = 100")
local _, pixItem2 = M.call("gerivia_market_list_item", 100, 100, 3366, 1, 0, "Sem MP", "brl", "fixed", 5000, 86400, now)
check(pixItem2 == 0 or pixItem2 == nil, "sem Mercado Pago não anuncia em reais")
db.query("UPDATE `gerivia_market_config` SET `value` = 0 WHERE `key` = 'brl_enabled'")

-- Concorrência: duas compras do mesmo anúncio por conexões diferentes ---------------------
seller.backpack:addItem(3366, 1)
local _, race = M.listItem(seller, 3366, 0, 1, "fixed", 1000, 86400)
local conn2 = assert(env:connect(os.getenv("GERIVIA_DB") or "gtest", os.getenv("GERIVIA_DB_USER") or "gt", os.getenv("GERIVIA_DB_PASS") or "gt", os.getenv("GERIVIA_DB_HOST") or "localhost"))
conn2:execute(string.format("CALL gerivia_market_buy('race-a', %d, 102, 102, %d)", race, now))
local rB = M.buy(buyer, race)
check(rB == "not_active", "segunda compra simultânea perde")
local cur = conn2:execute("SELECT COUNT(*) AS n FROM gerivia_market_deliveries WHERE listing_id = " .. race)
check(tonumber(cur:fetch({}, "a").n) == 1, "só uma entrega por anúncio")
cur:close()

-- Menus e comandos no jogo (market.lua) ----------------------------------------------------
local talks, events, windows = {}, {}, {}
function TalkAction(w)
	local t = { w = w }
	function t:separator() end
	function t:groupType() end
	function t:register()
		talks[self.w] = self
	end
	return t
end
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		events[self.n] = self
	end
	return e
end
function GlobalEvent(n)
	local e = { n = n }
	function e:interval() end
	function e:register()
		events[self.n] = self
	end
	return e
end
Gerivia.Menu = {
	window = function(player, title, message, choices, buttons)
		windows[#windows + 1] = { player = player, title = title, message = message, choices = choices or {}, buttons = buttons }
	end,
	main = function() end,
}
dofile(root .. "/gerivia/market.lua")
local function lastWin()
	return windows[#windows]
end
local function press(btn, choiceText)
	local w = lastWin()
	local idx
	for i, c in ipairs(w.choices) do
		if choiceText and c:find(choiceText, 1, true) then
			idx = i
			break
		end
	end
	for _, b in ipairs(w.buttons) do
		if b[1] == btn then
			return b[2](w.player, idx)
		end
	end
	error("botão não encontrado: " .. btn .. " em " .. w.title)
end
local function say(player, words, param)
	talks[words].onSay(player, words, param)
	return player.msgs[#player.msgs]
end

local menuSeller = newPlayer(120, 100, "Lojista")
addPlayer(120, "Lojista", 100, 40)
online[120] = menuSeller
menuSeller.backpack:addItem(3043, 30)
say(menuSeller, "!mercado", "")
check(lastWin().title == "Mercado", "!mercado abre o menu")
press("Abrir", "Vender um item")
check(lastWin().title == "Vender item" and #lastWin().choices == 1, "menu lista o item vendável")
press("Escolher", "crystal coin")
check(lastWin().title == "crystal coin", "item empilhável pergunta a quantidade")
press("Escolher", "25x")
press("Escolher", "Leilão de 3 dias")
check(say(menuSeller, "!preco", "abc"):find("inválido") ~= nil, "!preco com valor inválido")
local m = say(menuSeller, "!preco", "1,5k")
check(m:find("anúncio #%d+ criado") ~= nil and menuSeller.backpack:count(3043) == 5, "!preco cria o leilão e tira 25 da mochila")
local auctionId = tonumber(m:match("#(%d+)"))
check(say(menuSeller, "!preco", "100"):find("escolha antes") ~= nil, "!preco sem venda pendente")

say(buyer, "!mercado", "crystal")
check(lastWin().title == "Itens à venda" and lastWin().choices[1]:find("#" .. auctionId, 1, true) ~= nil, "busca por nome acha o anúncio")
press("Ver", "#" .. auctionId)
check(lastWin().title == "Leilão #" .. auctionId, "detalhe do leilão")
press("Dar lance", "Lance mínimo")
check(M.getListing(auctionId).bid == 1500 and M.getListing(auctionId).bidder_account_id == 101, "lance pelo menu")
check(say(rival, "!lance", auctionId .. " 1k"):find("Mínimo: 1.575") ~= nil, "!lance baixo mostra o mínimo")
check(say(rival, "!lance", "#" .. auctionId .. " 2k"):find("lance de 2.000") ~= nil, "!lance com valor")

-- Compra a preço fixo pelo menu
menuSeller.backpack:addItem(3366, 1)
local _, fixedId = M.listItem(menuSeller, 3366, 0, 1, "fixed", 20000, 86400)
say(buyer, "!mercado", "")
press("Abrir", "Itens à venda")
press("Ver", "#" .. fixedId .. " ")
press("Comprar")
check(lastWin().title == "Confirmar compra", "pede confirmação")
local before = buyer.inbox:count(3366)
press("Comprar")
check(buyer.inbox:count(3366) == before + 1, "compra pelo menu entrega na hora")

-- Carteira pelo menu e por comando
buyer.bank = 20000
say(buyer, "!carteira", "")
press("Confirmar", "Depositar 10.000")
check(buyer.bank == 10000, "depósito pelo menu")
local w0 = select(1, M.wallet(101))
say(buyer, "!carteira", "sacar 5k")
check(select(1, M.wallet(101)) == w0 - 5000 and buyer.bank == 15000, "!carteira sacar")

-- Vender personagem pelo menu e login bloqueado
addPlayer(121, "Alt", 100, 20)
say(menuSeller, "!mercado", "")
press("Abrir", "Vender um personagem")
press("Escolher", "Alt")
press("Escolher", "Preço fixo por 7 dias")
check(say(menuSeller, "!preco", "50k"):find("criado") ~= nil, "personagem anunciado pelo menu")
local alt = newPlayer(121, 100, "Alt")
alt.sendCancelMessage = function() end
check(events.GeriviaMarketLogin.onLogin(alt) == false, "personagem anunciado não entra no jogo")
check(events.GeriviaMarketLogin.onLogin(menuSeller) == true, "outro personagem entra normal")

-- Meus anúncios: cancelar o que não tem lance
say(menuSeller, "!mercado", "")
press("Abrir", "Meus anúncios")
press("Cancelar anúncio", "Alt")
check(not M.isCharacterLocked(121), "cancelar libera o personagem")

-- Saldo nunca negativo e extrato fecha com a carteira
local bal = db.storeQuery("SELECT w.`account_id`, w.`gold`, (SELECT `balance_after` FROM `gerivia_wallet_ledger` l WHERE l.`account_id` = w.`account_id` AND l.`currency` = 'gold' ORDER BY l.`id` DESC LIMIT 1) AS last FROM `gerivia_wallets` w")
local okLedger = true
repeat
	if Result.getNumber(bal, "gold") ~= Result.getNumber(bal, "last") then
		okLedger = false
	end
until not Result.next(bal)
check(okLedger, "extrato bate com o saldo de cada carteira")

print(string.format("%d/%d verificações do mercado passaram", pass, pass + fail))
os.exit(fail == 0 and 0 or 1)
