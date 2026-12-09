-- Gerivia: mercado (bazar) de personagens e itens, lado do jogo.
-- A regra de negócio fica nas procedures de gerivia_market_sql.lua (as mesmas que o site usa).
-- Aqui ficam só as partes que mexem no personagem: tirar o item (escrow), entregar item e
-- gold, trocar a conta do personagem vendido e bloquear o login de personagem anunciado.

Gerivia = Gerivia or {}
Gerivia.Market = Gerivia.Market or {}
local M = Gerivia.Market

M.MAX_STACK = 100
M.pending = M.pending or {} -- playerGuid -> venda esperando o !preco

M.ERRORS = {
	invalid = "Pedido inválido.",
	invalid_duration = "Duração inválida.",
	brl_disabled = "Vendas em reais ainda não estão abertas.",
	trial_restricted = "Mercado em reais: somente consulta durante as 24h de VIP de teste, mesmo comprando VIP. Aguarde o fim do prazo.",
	vip_required = "Vender por dinheiro real é só para VIP.",
	price_too_low = "Preço abaixo do mínimo.",
	too_many_listings = "Você já tem o máximo de anúncios ativos.",
	char_online = "O personagem precisa estar deslogado há pelo menos 1 minuto.",
	level_too_low = "Nível do personagem abaixo do mínimo para venda.",
	guild_leader = "Líder de guild não pode ser vendido. Passe a liderança antes.",
	idle_active = "O personagem está numa hunt idle.",
	already_listed = "Esse personagem já está anunciado.",
	not_found = "Anúncio não encontrado.",
	not_active = "Esse anúncio já terminou.",
	is_auction = "Esse anúncio é leilão: dê um lance.",
	not_auction = "Esse anúncio é de preço fixo.",
	own_listing = "Você não pode comprar o próprio anúncio.",
	already_winning = "Seu lance já é o maior.",
	no_funds = "Saldo insuficiente na carteira do mercado.",
	bid_too_low = "Lance abaixo do mínimo.",
	has_bids = "Anúncio com lance não pode ser cancelado.",
	error = "Erro no mercado. Tente de novo.",
	not_clean = "Esse item tem atributos especiais e não pode ir ao mercado.",
	no_item = "Você não tem esse item (limpo) na mochila nessa quantidade.",
	brl_fixed_only = "Em reais só existe preço fixo (o comprador paga por PIX).",
	mp_required = "Para vender em reais, conecte sua conta Mercado Pago no site, na carteira do mercado.",
	pix_required = "Anúncio em reais: compre pelo site, com PIX.",
	reserved = "Alguém está pagando esse anúncio agora. Tente de novo em alguns minutos.",
	seller_unavailable = "O vendedor não pode receber agora. Tente outro anúncio.",
	price_changed = "Valor pago diferente do preço.",
}

function M.errorText(code)
	return M.ERRORS[code] or ("Erro: " .. tostring(code))
end

function M.fmt(n)
	n = math.floor(tonumber(n) or 0)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
	return (out:gsub("^%.", ""))
end

function M.money(amount, currency)
	if currency == "brl" then
		local cents = math.floor(tonumber(amount) or 0)
		return string.format("R$ %s,%02d", M.fmt(math.floor(cents / 100)), cents % 100)
	end
	return M.fmt(amount) .. " gp"
end

-- "15000", "15.000", "15k", "1,5kk", "2kk" -> número inteiro
function M.parseAmount(text)
	if not text then
		return nil
	end
	local s = text:lower():gsub("%s", "")
	local mult = 1
	if s:sub(-2) == "kk" then
		mult, s = 1000000, s:sub(1, -3)
	elseif s:sub(-1) == "k" then
		mult, s = 1000, s:sub(1, -2)
	end
	if mult > 1 then
		s = s:gsub(",", ".")
	else
		s = s:gsub("[%.,]", "")
	end
	local n = tonumber(s)
	if not n or n <= 0 then
		return nil
	end
	return math.floor(n * mult + 0.5)
end

-- Reais: "25", "25,50", "25.50", "R$ 1.234,56" -> centavos
function M.parseBrl(text)
	if not text then
		return nil
	end
	local s = text:lower():gsub("r%$", ""):gsub("%s", "")
	local int, frac = s:match("^([%d%.]+),(%d%d?)$")
	if not int then
		int, frac = s:match("^(%d+)%.(%d%d)$")
	end
	if not int then
		int, frac = s:match("^([%d%.]+)$"), "0"
	end
	if not int then
		return nil
	end
	int = int:gsub("%.", "")
	local n = tonumber(int)
	if not n then
		return nil
	end
	if #frac == 1 then
		frac = frac .. "0"
	end
	local cents = n * 100 + tonumber(frac)
	return cents > 0 and cents or nil
end

function M.formatLeft(seconds)
	if seconds <= 0 then
		return "encerrando"
	end
	if seconds >= 86400 then
		return string.format("%dd%02dh", math.floor(seconds / 86400), math.floor((seconds % 86400) / 3600))
	end
	return Gerivia.formatDuration and Gerivia.formatDuration(seconds) or (math.floor(seconds / 60) .. " min")
end

-- Banco -----------------------------------------------------------------------------------

local counter = 0
function M.token()
	counter = counter + 1
	return string.format("g%d-%d-%d", os.time(), counter, math.random(100000000, 999999999))
end

local function q(v)
	if type(v) == "number" then
		return tostring(math.floor(v))
	end
	return db.escapeString(tostring(v))
end

-- Chama uma procedure e devolve (resultado, listing_id, amount).
function M.call(proc, ...)
	local token = M.token()
	local args = { q(token) }
	for _, v in ipairs({ ... }) do
		args[#args + 1] = q(v)
	end
	db.query("CALL `" .. proc .. "`(" .. table.concat(args, ", ") .. ")")
	local res = db.storeQuery("SELECT `result`, `listing_id`, `amount` FROM `gerivia_market_ops` WHERE `token` = " .. q(token))
	if not res then
		return "error", 0, 0
	end
	local r, id, amount = Result.getString(res, "result"), Result.getNumber(res, "listing_id"), Result.getNumber(res, "amount")
	Result.free(res)
	return r, id, amount
end

function M.rows(sql)
	local out = {}
	local res = db.storeQuery(sql)
	if not res then
		return out
	end
	repeat
		out[#out + 1] = res
	until not Result.next(res)
	return out, res
end

local LISTING_NUM = { "id", "seller_account_id", "seller_player_id", "item_id", "item_count", "item_tier", "price", "bid", "bidder_account_id", "bids", "fee_bp", "created_at", "ends_at", "settled", "buyer_account_id", "sold_price", "fee_amount" }
local LISTING_STR = { "kind", "status", "title", "snapshot", "currency", "mode" }

local function readListings(sql)
	local list = {}
	local res = db.storeQuery(sql)
	if not res then
		return list
	end
	repeat
		local l = {}
		for _, k in ipairs(LISTING_NUM) do
			l[k] = Result.getNumber(res, k)
		end
		for _, k in ipairs(LISTING_STR) do
			l[k] = Result.getString(res, k)
		end
		list[#list + 1] = l
	until not Result.next(res)
	Result.free(res)
	return list
end

local LISTING_COLS = "`id`, `kind`, `status`, `settled`, `seller_account_id`, `seller_player_id`, `item_id`, `item_count`, `item_tier`, `title`, `snapshot`, `currency`, `mode`, `price`, `bid`, `bidder_account_id`, `bids`, `fee_bp`, `created_at`, `ends_at`, `buyer_account_id`, `sold_price`, `fee_amount`"

function M.getListing(id)
	return readListings("SELECT " .. LISTING_COLS .. " FROM `gerivia_market_listings` WHERE `id` = " .. q(id))[1]
end

-- Anúncios ativos. search = parte do nome (opcional).
function M.activeListings(kind, search, limit)
	local where = "`status` = 'active' AND `ends_at` > " .. os.time() .. " AND `kind` = " .. q(kind)
	if search and search ~= "" then
		where = where .. " AND `title` LIKE " .. db.escapeString("%" .. search:gsub("[%%_]", "") .. "%")
	end
	return readListings("SELECT " .. LISTING_COLS .. " FROM `gerivia_market_listings` WHERE " .. where .. " ORDER BY `id` DESC LIMIT " .. (limit or 40))
end

function M.myListings(accountId, limit)
	return readListings("SELECT " .. LISTING_COLS .. " FROM `gerivia_market_listings` WHERE `seller_account_id` = " .. q(accountId) .. " ORDER BY (`status` = 'active') DESC, `id` DESC LIMIT " .. (limit or 30))
end

function M.config()
	local cfg = {}
	local res = db.storeQuery("SELECT `key`, `value` FROM `gerivia_market_config`")
	if res then
		repeat
			cfg[Result.getString(res, "key")] = Result.getNumber(res, "value")
		until not Result.next(res)
		Result.free(res)
	end
	return cfg
end

function M.minBid(listing, cfg)
	if listing.bid == 0 then
		return listing.price
	end
	local step = math.max(1, math.ceil(listing.bid * (cfg or M.config()).bid_step_bp / 10000))
	return listing.bid + step
end

function M.wallet(accountId)
	local gold, brl = 0, 0
	local res = db.storeQuery("SELECT `gold`, `brl_cents` FROM `gerivia_wallets` WHERE `account_id` = " .. q(accountId))
	if res then
		gold, brl = Result.getNumber(res, "gold"), Result.getNumber(res, "brl_cents")
		Result.free(res)
	end
	return gold, brl
end

-- Itens -----------------------------------------------------------------------------------

-- Item "limpo": igual a um item novo do mesmo tipo, quantidade e tier (sem imbuement, texto,
-- dono, duração em andamento etc.). Só assim dá para guardar no banco e recriar idêntico.
function M.isClean(item)
	if item:isContainer() or not item:canBeMoved() then
		return false
	end
	local it = ItemType(item:getId())
	if not it or not it:isPickupable() then
		return false
	end
	if item:hasOwner() then
		return false
	end
	local ref = Game.createItem(item:getId(), item:getSubType())
	if not ref then
		return false
	end
	local tier = item:getTier() or 0
	if tier > 0 then
		ref:setTier(tier)
	end
	return item:serializeAttributes() == ref:serializeAttributes()
end

-- Itens limpos da mochila agrupados por (id, tier): { {id, tier, count, name}, ... }
function M.sellableItems(player)
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	local groups, order = {}, {}
	if not backpack or not backpack:isContainer() then
		return order
	end
	for _, item in ipairs(backpack:getItems(true)) do
		if M.isClean(item) then
			local tier = item:getTier() or 0
			local key = item:getId() .. ":" .. tier
			local g = groups[key]
			if not g then
				g = { id = item:getId(), tier = tier, count = 0, name = item:getName() }
				groups[key] = g
				order[#order + 1] = g
			end
			g.count = g.count + item:getCount()
		end
	end
	table.sort(order, function(a, b)
		return a.name < b.name
	end)
	return order
end

-- Tira `count` unidades limpas do item (id, tier) da mochila. Devolve true se tirou tudo.
function M.takeItems(player, id, tier, count)
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not backpack or not backpack:isContainer() then
		return false
	end
	local found, total = {}, 0
	for _, item in ipairs(backpack:getItems(true)) do
		if item:getId() == id and (item:getTier() or 0) == tier and M.isClean(item) then
			found[#found + 1] = item
			total = total + item:getCount()
			if total >= count then
				break
			end
		end
	end
	if total < count then
		return false
	end
	local left = count
	for _, item in ipairs(found) do
		local n = math.min(left, item:getCount())
		if ItemType(id):isStackable() then
			item:remove(n)
		else
			item:remove()
		end
		left = left - n
		if left <= 0 then
			break
		end
	end
	return true
end

-- Põe itens na caixa de entrada (inbox) do depot. Devolve quantos entraram.
function M.giveItems(player, id, tier, count)
	local inbox = player:getInbox()
	if not inbox then
		return 0
	end
	local it = ItemType(id)
	local given = 0
	while given < count do
		local n = it:isStackable() and math.min(M.MAX_STACK, count - given) or 1
		local item = inbox:addItem(id, n, INDEX_WHEREEVER, FLAG_NOLIMIT)
		if not item then
			break
		end
		if tier > 0 and item.setTier then
			item:setTier(tier)
		end
		given = given + n
	end
	return given
end

-- Depois de tirar item/gold do personagem e gravar no banco do mercado (ou o contrário), pede para
-- salvar o personagem logo. Sem isso, se o servidor caísse antes do próximo save, o personagem
-- voltava com o item/gold E o anúncio/carteira também ficavam: duplicava.
function M.persist(player)
	if player and player.save then
		player:save()
	end
end

-- Anunciar ----------------------------------------------------------------------------------

function M.listItem(player, id, tier, count, mode, price, seconds, currency)
	currency = currency == "brl" and "brl" or "gold"
	local it = ItemType(id)
	if not M.takeItems(player, id, tier, count) then
		return "no_item"
	end
	local title = it:getName()
	if tier > 0 then
		title = title .. " (tier " .. tier .. ")"
	end
	local r, listingId = M.call("gerivia_market_list_item", player:getAccountId(), player:getGuid(), id, count, tier, title, currency, mode, price, seconds, os.time())
	if r ~= "ok" then
		-- Devolve o que saiu da mochila.
		local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
		local left = count
		while left > 0 do
			local n = it:isStackable() and math.min(M.MAX_STACK, left) or 1
			local item = backpack and backpack:addItem(id, n)
			if not item then
				break
			end
			if tier > 0 then
				item:setTier(tier)
			end
			left = left - n
		end
		if left > 0 then
			M.giveItems(player, id, tier, left)
		end
		return r
	end
	M.persist(player)
	logger.info("[Gerivia] Mercado: {} anunciou {}x {} (anúncio {})", player:getName(), count, title, listingId)
	return r, listingId
end

function M.listCharacter(player, playerId, mode, price, seconds, currency)
	currency = currency == "brl" and "brl" or "gold"
	return M.call("gerivia_market_list_character", player:getAccountId(), playerId, currency, mode, price, seconds, os.time())
end

function M.buy(player, listingId)
	return M.call("gerivia_market_buy", listingId, player:getAccountId(), player:getGuid(), os.time())
end

function M.bid(player, listingId, amount)
	return M.call("gerivia_market_bid", listingId, player:getAccountId(), player:getGuid(), amount, os.time())
end

function M.cancel(player, listingId)
	return M.call("gerivia_market_cancel", listingId, player:getAccountId(), os.time())
end

-- Carteira <-> banco do personagem (só com o personagem online).
function M.deposit(player, amount)
	amount = math.floor(amount)
	if amount <= 0 or player:getBankBalance() < amount then
		return "no_funds"
	end
	player:setBankBalance(player:getBankBalance() - amount)
	local r = M.call("gerivia_wallet_deposit", player:getAccountId(), "gold", amount, "deposito_banco", os.time())
	if r ~= "ok" then
		player:setBankBalance(player:getBankBalance() + amount)
	else
		M.persist(player)
	end
	return r
end

function M.withdraw(player, amount)
	amount = math.floor(amount)
	local r = M.call("gerivia_wallet_withdraw", player:getAccountId(), "gold", amount, "saque_banco", os.time())
	if r == "ok" then
		player:setBankBalance(player:getBankBalance() + amount)
		M.persist(player)
	end
	return r
end

-- Entregas e transferências (só o jogo faz) -----------------------------------------------

local REASON_TEXT = { bought = "Compra no mercado", returned = "Devolvido do mercado", withdraw = "Saque da carteira do mercado" }

function M.deliverTo(player)
	local res = db.storeQuery("SELECT `id`, `kind`, `reason`, `item_id`, `amount`, `item_tier` FROM `gerivia_market_deliveries` WHERE `status` = 'pending' AND `player_id` = " .. player:getGuid() .. " ORDER BY `id` LIMIT 50")
	if not res then
		return 0
	end
	local rows = {}
	repeat
		rows[#rows + 1] = {
			id = Result.getNumber(res, "id"),
			kind = Result.getString(res, "kind"),
			reason = Result.getString(res, "reason"),
			itemId = Result.getNumber(res, "item_id"),
			amount = Result.getNumber(res, "amount"),
			tier = Result.getNumber(res, "item_tier"),
		}
	until not Result.next(res)
	Result.free(res)

	local done = 0
	for _, d in ipairs(rows) do
		local text
		if d.kind == "gold" then
			player:setBankBalance(player:getBankBalance() + d.amount)
			text = string.format("%s: %s no banco.", REASON_TEXT[d.reason] or "Mercado", M.fmt(d.amount) .. " gp")
		else
			local given = M.giveItems(player, d.itemId, d.tier, d.amount)
			if given < d.amount then
				-- Inbox cheia: entrega o que deu e deixa o resto para depois.
				if given > 0 then
					db.query(string.format("UPDATE `gerivia_market_deliveries` SET `amount` = `amount` - %d WHERE `id` = %d", given, d.id))
					M.persist(player)
				end
				player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Mercado: sua caixa de entrada do depot está cheia. Libere espaço para receber o resto.")
				break
			end
			text = string.format("%s: %dx %s na caixa de entrada do depot.", REASON_TEXT[d.reason] or "Mercado", d.amount, ItemType(d.itemId):getName())
		end
		db.query(string.format("UPDATE `gerivia_market_deliveries` SET `status` = 'delivered', `delivered_at` = %d WHERE `id` = %d", os.time(), d.id))
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, text)
		done = done + 1
	end
	if done > 0 then
		M.persist(player)
	end
	return done
end

-- Personagem anunciado (ou vendido e ainda não transferido) não pode entrar no jogo.
function M.isCharacterLocked(playerGuid)
	local res = db.storeQuery("SELECT `id` FROM `gerivia_market_listings` WHERE `kind` = 'character' AND `seller_player_id` = " .. playerGuid .. " AND (`status` = 'active' OR (`status` = 'sold' AND `settled` = 0)) LIMIT 1")
	if res then
		Result.free(res)
		return true
	end
	return false
end

-- Troca a conta dos personagens vendidos. O jogo não grava `account_id` ao salvar o
-- personagem, então a troca não é sobrescrita. Se o personagem estiver online (anunciado
-- pelo site segundos depois de entrar), ele é desconectado e a troca acontece na próxima volta.
function M.processTransfers()
	local list = readListings("SELECT " .. LISTING_COLS .. " FROM `gerivia_market_listings` WHERE `kind` = 'character' AND `status` = 'sold' AND `settled` = 0 LIMIT 20")
	for _, l in ipairs(list) do
		local online = Player(l.seller_player_id)
		if online then
			online:sendTextMessage(MESSAGE_GAME_HIGHLIGHT or MESSAGE_EVENT_ADVANCE, "Este personagem foi vendido no mercado.")
			-- saída de propósito: o cliente web não deve tentar reconectar
			if Gerivia.BotHud and Gerivia.BotHud.send then
				pcall(Gerivia.BotHud.send, online, { t = "noreconnect" })
			end
			local pid = online:getId()
			addEvent(function()
				local p = Player(pid)
				if p then
					p:remove()
				end
			end, 1000)
		else
			db.query(string.format("UPDATE `players` SET `account_id` = %d WHERE `id` = %d AND `account_id` = %d", l.buyer_account_id, l.seller_player_id, l.seller_account_id))
			db.query(string.format("INSERT IGNORE INTO `gerivia_market_transfers` (`listing_id`, `player_id`, `from_account_id`, `to_account_id`, `created_at`) VALUES (%d, %d, %d, %d, %d)", l.id, l.seller_player_id, l.seller_account_id, l.buyer_account_id, os.time()))
			db.query(string.format("UPDATE `gerivia_market_listings` SET `settled` = 1 WHERE `id` = %d", l.id))
			logger.info("[Gerivia] Mercado: personagem {} transferido da conta {} para {} (anúncio {})", l.title, l.seller_account_id, l.buyer_account_id, l.id)
		end
	end
end

-- Personagem anunciado que está online (anunciado pelo site logo depois de entrar):
-- o anúncio é cancelado e o lance, se houver, volta para quem deu.
function M.voidOnlineCharacterListings()
	local list = readListings("SELECT " .. LISTING_COLS .. " FROM `gerivia_market_listings` WHERE `kind` = 'character' AND `status` = 'active'")
	for _, l in ipairs(list) do
		local online = Player(l.seller_player_id)
		if online then
			M.call("gerivia_market_void", l.id, os.time())
			online:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Mercado: o anúncio deste personagem foi cancelado porque ele entrou no jogo.")
		end
	end
end

-- Volta de manutenção, chamada a cada poucos segundos.
function M.tick()
	db.query("CALL `gerivia_market_close_expired`(" .. os.time() .. ")")
	M.voidOnlineCharacterListings()
	M.processTransfers()
	local res = db.storeQuery("SELECT DISTINCT d.`player_id` FROM `gerivia_market_deliveries` d JOIN `gerivia_online` o ON o.`player_id` = d.`player_id` WHERE d.`status` = 'pending' LIMIT 500")
	if res then
		local ids = {}
		repeat
			ids[#ids + 1] = Result.getNumber(res, "player_id")
		until not Result.next(res)
		Result.free(res)
		for _, pid in ipairs(ids) do
			local p = Player(pid)
			if p then
				M.deliverTo(p)
			end
		end
	end
end
