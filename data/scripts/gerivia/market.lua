-- Gerivia: mercado no jogo. !mercado abre o menu (também pelo !menu -> Mercado).
--   !mercado <nome>        busca itens à venda pelo nome
--   !preco <valor>         define o preço do anúncio escolhido no menu (aceita 15k, 1,5kk)
--   !lance <id> <valor>    dá um lance num leilão
--   !carteira [depositar|sacar] <valor>
-- A regra de negócio está nas procedures do banco (gerivia_market_sql.lua), as mesmas do site.

Gerivia = Gerivia or {}
local M = Gerivia.Market
Gerivia.Menu = Gerivia.Menu or {} -- market.lua pode carregar antes de menus.lua (ordem do diretório)
local Menu = Gerivia.Menu

local MODES = {
	{ label = "Preço fixo por 7 dias", mode = "fixed", days = 7 },
	{ label = "Preço fixo por 30 dias", mode = "fixed", days = 30 },
	{ label = "Leilão de 1 dia", mode = "auction", days = 1 },
	{ label = "Leilão de 3 dias", mode = "auction", days = 3 },
	{ label = "Leilão de 7 dias", mode = "auction", days = 7 },
	-- Em reais: só VIP com Mercado Pago conectado no site; o comprador paga por PIX no site.
	{ label = "Em reais (PIX), preço fixo por 7 dias", mode = "fixed", days = 7, currency = "brl" },
	{ label = "Em reais (PIX), preço fixo por 30 dias", mode = "fixed", days = 30, currency = "brl" },
}
local QUANTITIES = { 1, 5, 10, 25, 50, 100 }
local WALLET_STEPS = { 10000, 100000, 1000000 }

local function msg(player, text)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Mercado: " .. text)
end

local function result(player, r, okText, extra)
	if r == "ok" then
		msg(player, okText)
		return true
	end
	local text = M.errorText(r)
	if r == "bid_too_low" and extra and extra > 0 then
		text = text .. " Mínimo: " .. M.fmt(extra) .. " gp."
	end
	msg(player, text)
	return false
end

local function window(...)
	return Menu.window(...)
end

local function listingLine(l)
	local left = M.formatLeft(l.ends_at - os.time())
	local what = l.kind == "item" and string.format("%dx %s", l.item_count, l.title) or l.title
	if l.mode == "auction" then
		local value = l.bid > 0 and ("lance " .. M.money(l.bid, l.currency)) or ("mínimo " .. M.money(l.price, l.currency))
		return string.format("#%d %s | leilão, %s | %s", l.id, what, value, left)
	end
	return string.format("#%d %s | %s | %s", l.id, what, M.money(l.price, l.currency), left)
end

local function charSummary(l)
	local s = l.snapshot or ""
	local function n(k)
		return tonumber(s:match('"' .. k .. '":%s*(%d+)')) or 0
	end
	local voc = Vocation and Vocation(n("vocation"))
	local vocName = voc and voc:getName() or ("vocação " .. n("vocation"))
	return string.format("%s, nível %d, %s\nVida %d, mana %d, magic level %d\nSkills: espada %d, machado %d, clava %d, distância %d, escudo %d\nGold no banco do personagem: %s (vai junto)", l.title, n("level"), vocName, n("health"), n("mana"), n("maglevel"), n("sword"), n("axe"), n("club"), n("dist"), n("shielding"), M.fmt(n("balance")) .. " gp")
end

-- Menu principal do mercado -------------------------------------------------------------

function Menu.market(player)
	local gold = M.wallet(player:getAccountId())
	local items = {
		{
			"Itens à venda",
			function(p)
				Menu.marketBrowse(p, "item")
			end,
		},
		{
			"Personagens à venda",
			function(p)
				Menu.marketBrowse(p, "character")
			end,
		},
		{ "Vender um item da mochila", Menu.marketSellItem },
		{ "Vender um personagem desta conta", Menu.marketSellCharacter },
		{ "Meus anúncios", Menu.marketMine },
		{ "Carteira do mercado", Menu.marketWallet },
	}
	local choices = {}
	for i, it in ipairs(items) do
		choices[i] = it[1]
	end
	local cfg = M.config()
	local text = string.format("Carteira do mercado: %s\nCompras e lances usam a carteira. Deposite gold do banco nela pelo menu Carteira.\nTaxa de venda: %d%%. Busque itens com !mercado <nome>.\nTambém no site, na página Mercado.", M.fmt(gold) .. " gp", math.floor((cfg.fee_gold_bp or 0) / 100))
	window(player, "Mercado", text, choices, {
		{
			"Abrir",
			function(p, idx)
				if items[idx or 0] then
					items[idx][2](p)
				end
			end,
		},
		{ "Voltar", Menu.main },
	})
end

function Menu.marketBrowse(player, kind, search)
	local list = M.activeListings(kind, search, 40)
	local choices = {}
	for i, l in ipairs(list) do
		choices[i] = listingLine(l)
	end
	local title = kind == "item" and "Itens à venda" or "Personagens à venda"
	local text
	if #list == 0 then
		text = search and ('Nada à venda com "' .. search .. '".') or "Nenhum anúncio no momento."
	else
		text = (search and ("Busca: " .. search .. "\n") or "") .. "Escolha um anúncio para ver os detalhes."
	end
	window(player, title, text, choices, {
		{
			"Ver",
			function(p, idx)
				local l = list[idx or 0]
				if l then
					Menu.marketListing(p, l.id)
				end
			end,
		},
		{ "Voltar", Menu.market },
	})
end

function Menu.marketListing(player, listingId)
	local l = M.getListing(listingId)
	if not l or l.status ~= "active" then
		msg(player, M.errorText("not_active"))
		return Menu.market(player)
	end
	local lines = {}
	if l.kind == "character" then
		lines[#lines + 1] = charSummary(l)
		lines[#lines + 1] = "Ao comprar, o personagem vai para a sua conta e aparece na lista de personagens."
	else
		lines[#lines + 1] = string.format("%dx %s", l.item_count, l.title)
		lines[#lines + 1] = "O item chega na caixa de entrada do depot deste personagem."
	end
	lines[#lines + 1] = "Termina em " .. M.formatLeft(l.ends_at - os.time())
	local gold = M.wallet(player:getAccountId())
	lines[#lines + 1] = "Sua carteira: " .. M.fmt(gold) .. " gp"

	if l.currency == "brl" then
		lines[#lines + 1] = "Preço: " .. M.money(l.price, "brl")
		lines[#lines + 1] = "Anúncio em reais: compre pelo site, com PIX (gerivia.com > Mercado)."
		return window(player, "Anúncio #" .. l.id, table.concat(lines, "\n"), {}, { { "Voltar", Menu.market } })
	end

	if l.mode == "fixed" then
		lines[#lines + 1] = "Preço: " .. M.fmt(l.price) .. " gp"
		return window(player, "Anúncio #" .. l.id, table.concat(lines, "\n"), {}, {
			{
				"Comprar",
				function(p)
					Menu.marketConfirmBuy(p, l)
				end,
			},
			{ "Voltar", Menu.market },
		})
	end

	local cfg = M.config()
	local minBid = M.minBid(l, cfg)
	lines[#lines + 1] = l.bid > 0 and string.format("Maior lance: %s gp (%d lances)", M.fmt(l.bid), l.bids) or ("Lance inicial: " .. M.fmt(l.price) .. " gp")
	lines[#lines + 1] = "O valor do lance sai da carteira e volta se alguém cobrir."
	lines[#lines + 1] = string.format("Outro valor: !lance %d <valor>", l.id)
	local options = { minBid, math.ceil(minBid * 1.1), math.ceil(minBid * 1.25) }
	local choices = {}
	for i, v in ipairs(options) do
		choices[i] = (i == 1 and "Lance mínimo: " or "Lance: ") .. M.fmt(v) .. " gp"
	end
	window(player, "Leilão #" .. l.id, table.concat(lines, "\n"), choices, {
		{
			"Dar lance",
			function(p, idx)
				local v = options[idx or 0]
				if v then
					local r, _, amount = M.bid(p, l.id, v)
					result(p, r, string.format("lance de %s gp no anúncio #%d.", M.fmt(v), l.id), amount)
				end
			end,
		},
		{ "Voltar", Menu.market },
	})
end

function Menu.marketConfirmBuy(player, l)
	local what = l.kind == "item" and string.format("%dx %s", l.item_count, l.title) or ("o personagem " .. l.title)
	window(player, "Confirmar compra", string.format("Comprar %s por %s gp?", what, M.fmt(l.price)), {}, {
		{
			"Comprar",
			function(p)
				local r = M.buy(p, l.id)
				if result(p, r, "compra feita: " .. what .. ".") then
					if l.kind == "item" then
						M.deliverTo(p)
					else
						M.tick()
						msg(p, "Saia e entre de novo para ver o personagem na sua lista.")
					end
				end
			end,
		},
		{ "Cancelar", Menu.market },
	})
end

-- Vender item -----------------------------------------------------------------------------

function Menu.marketSellItem(player)
	local items = M.sellableItems(player)
	local choices = {}
	for i, g in ipairs(items) do
		choices[i] = string.format("%s%s (%d)", g.name, g.tier > 0 and (" tier " .. g.tier) or "", g.count)
	end
	local text = #items > 0 and "Escolha o item. Ele sai da mochila quando o anúncio é criado e volta se não vender." or "Nenhum item da mochila pode ir ao mercado.\nSó entram itens sem atributos especiais (sem imbuement, texto ou dono)."
	window(player, "Vender item", text, choices, {
		{
			"Escolher",
			function(p, idx)
				local g = items[idx or 0]
				if not g then
					return Menu.market(p)
				end
				if g.count > 1 and ItemType(g.id):isStackable() then
					Menu.marketSellQuantity(p, g)
				else
					Menu.marketSellMode(p, { kind = "item", id = g.id, tier = g.tier, count = 1, name = g.name })
				end
			end,
		},
		{ "Voltar", Menu.market },
	})
end

function Menu.marketSellQuantity(player, g)
	local qtys = {}
	for _, n in ipairs(QUANTITIES) do
		if n < g.count and n <= M.MAX_STACK then
			qtys[#qtys + 1] = n
		end
	end
	qtys[#qtys + 1] = math.min(g.count, M.MAX_STACK)
	local choices = {}
	for i, n in ipairs(qtys) do
		choices[i] = n .. "x"
	end
	window(player, g.name, "Quantas unidades vender juntas?", choices, {
		{
			"Escolher",
			function(p, idx)
				local n = qtys[idx or 0]
				if n then
					Menu.marketSellMode(p, { kind = "item", id = g.id, tier = g.tier, count = n, name = g.name })
				end
			end,
		},
		{ "Voltar", Menu.marketSellItem },
	})
end

function Menu.marketSellMode(player, sale)
	local cfg = M.config()
	local modes, choices = {}, {}
	for _, m in ipairs(MODES) do
		if m.currency ~= "brl" or (cfg.brl_enabled or 0) == 1 then
			modes[#modes + 1] = m
			choices[#choices + 1] = m.label
		end
	end
	local feeText = string.format("Taxa de %d%% em gold", math.floor((cfg.fee_gold_bp or 0) / 100))
	if (cfg.brl_enabled or 0) == 1 then
		feeText = feeText .. string.format(" e %d%% em reais (o valor em reais cai na sua conta Mercado Pago na hora da venda)", math.floor((cfg.fee_brl_bp or 0) / 100))
	end
	window(player, "Tipo de anúncio", string.format("Como vender %s?\n%s.", sale.kind == "item" and (sale.count .. "x " .. sale.name) or sale.name, feeText), choices, {
		{
			"Escolher",
			function(p, idx)
				local m = modes[idx or 0]
				if not m then
					return
				end
				sale.mode, sale.days, sale.currency, sale.expires = m.mode, m.days, m.currency or "gold", os.time() + 300
				M.pending[p:getGuid()] = sale
				if sale.currency == "brl" then
					msg(p, "diga !preco <valor> com o preço em reais (ex.: !preco 25,00). Vale por 5 minutos.")
					return
				end
				local what = m.mode == "auction" and "o lance inicial" or "o preço"
				msg(p, string.format("diga !preco <valor> com %s em gold (ex.: !preco 150k). Vale por 5 minutos.", what))
			end,
		},
		{ "Voltar", Menu.market },
	})
end

-- Vender personagem ---------------------------------------------------------------------

function Menu.marketSellCharacter(player)
	local chars = {}
	local res = db.storeQuery(string.format("SELECT `id`, `name`, `level` FROM `players` WHERE `account_id` = %d AND `id` <> %d AND `deletion` = 0 ORDER BY `level` DESC", player:getAccountId(), player:getGuid()))
	if res then
		repeat
			chars[#chars + 1] = { id = Result.getNumber(res, "id"), name = Result.getString(res, "name"), level = Result.getNumber(res, "level") }
		until not Result.next(res)
		Result.free(res)
	end
	local choices = {}
	for i, c in ipairs(chars) do
		choices[i] = string.format("%s (nível %d)", c.name, c.level)
	end
	local text = #chars > 0 and "Escolha o personagem. Enquanto estiver anunciado ele não entra no jogo. Na venda ele vai com tudo: itens, depot, banco e casa." or "Você só pode vender outro personagem da sua conta (não o que está usando agora)."
	window(player, "Vender personagem", text, choices, {
		{
			"Escolher",
			function(p, idx)
				local c = chars[idx or 0]
				if c then
					Menu.marketSellMode(p, { kind = "character", playerId = c.id, name = c.name })
				end
			end,
		},
		{ "Voltar", Menu.market },
	})
end

-- Meus anúncios ---------------------------------------------------------------------------

local STATUS = { active = "ativo", sold = "vendido", cancelled = "cancelado", expired = "expirou" }

function Menu.marketMine(player)
	local list = M.myListings(player:getAccountId(), 30)
	local choices = {}
	for i, l in ipairs(list) do
		if l.status == "active" then
			choices[i] = listingLine(l)
		else
			local extra = l.status == "sold" and (" por " .. M.money(l.sold_price, l.currency)) or ""
			choices[i] = string.format("#%d %s | %s%s", l.id, l.title, STATUS[l.status] or l.status, extra)
		end
	end
	window(player, "Meus anúncios", #list > 0 and "Anúncio ativo sem lance pode ser cancelado; o item volta para a caixa de entrada do depot." or "Você ainda não anunciou nada.", choices, {
		{
			"Cancelar anúncio",
			function(p, idx)
				local l = list[idx or 0]
				if l then
					local r = M.cancel(p, l.id)
					if result(p, r, "anúncio #" .. l.id .. " cancelado.") then
						M.deliverTo(p)
					end
				end
			end,
		},
		{ "Voltar", Menu.market },
	})
end

-- Carteira --------------------------------------------------------------------------------

function Menu.marketWallet(player)
	local gold = M.wallet(player:getAccountId())
	local bank = player:getBankBalance()
	local ops = {}
	for _, v in ipairs(WALLET_STEPS) do
		if bank >= v then
			ops[#ops + 1] = { "Depositar " .. M.fmt(v) .. " gp", "in", v }
		end
	end
	if bank > 0 then
		ops[#ops + 1] = { "Depositar todo o banco (" .. M.fmt(bank) .. " gp)", "in", bank }
	end
	for _, v in ipairs(WALLET_STEPS) do
		if gold >= v then
			ops[#ops + 1] = { "Sacar " .. M.fmt(v) .. " gp para o banco", "out", v }
		end
	end
	if gold > 0 then
		ops[#ops + 1] = { "Sacar tudo (" .. M.fmt(gold) .. " gp) para o banco", "out", gold }
	end
	local choices = {}
	for i, o in ipairs(ops) do
		choices[i] = o[1]
	end
	local text = string.format("Carteira do mercado: %s gp\nBanco deste personagem: %s gp\nA carteira é da conta: vale para todos os seus personagens e no site.\nOutro valor: !carteira depositar <valor> ou !carteira sacar <valor>", M.fmt(gold), M.fmt(bank))
	window(player, "Carteira do mercado", text, choices, {
		{
			"Confirmar",
			function(p, idx)
				local o = ops[idx or 0]
				if not o then
					return Menu.market(p)
				end
				if o[2] == "in" then
					result(p, M.deposit(p, o[3]), M.fmt(o[3]) .. " gp depositados na carteira.")
				else
					result(p, M.withdraw(p, o[3]), M.fmt(o[3]) .. " gp sacados para o banco.")
				end
				Menu.marketWallet(p)
			end,
		},
		{ "Voltar", Menu.market },
	})
end

-- Comandos --------------------------------------------------------------------------------

local function talk(words, fn)
	local t = TalkAction(words)
	function t.onSay(player, _, param)
		fn(player, (param or ""):gsub("^%s+", ""):gsub("%s+$", ""))
		return true
	end
	t:separator(" ")
	t:groupType("normal")
	t:register()
end

talk("!mercado", function(player, param)
	if param == "" then
		Menu.market(player)
	else
		Menu.marketBrowse(player, "item", param)
	end
end)

talk("!preco", function(player, param)
	local sale = M.pending[player:getGuid()]
	if not sale or sale.expires < os.time() then
		M.pending[player:getGuid()] = nil
		msg(player, "escolha antes o que vender: !mercado -> Vender.")
		return
	end
	local brl = sale.currency == "brl"
	local price
	if brl then
		price = M.parseBrl(param)
	else
		price = M.parseAmount(param)
	end
	if not price then
		msg(player, brl and "valor inválido. Exemplo: !preco 25,00" or "valor inválido. Exemplo: !preco 150k")
		return
	end
	M.pending[player:getGuid()] = nil
	local seconds = sale.days * 86400
	local r, id
	if sale.kind == "item" then
		r, id = M.listItem(player, sale.id, sale.tier, sale.count, sale.mode, price, seconds, sale.currency)
	else
		r, id = M.listCharacter(player, sale.playerId, sale.mode, price, seconds, sale.currency)
	end
	result(player, r, string.format("anúncio #%d criado: %s por %s%s.", id or 0, sale.kind == "item" and (sale.count .. "x " .. sale.name) or sale.name, M.money(price, brl and "brl" or "gold"), sale.mode == "auction" and " (lance inicial)" or (brl and "; o comprador paga por PIX no site" or "")))
end)

talk("!lance", function(player, param)
	local id, value = param:match("^#?(%d+)%s+(.+)$")
	local amount = M.parseAmount(value)
	if not id or not amount then
		msg(player, "use !lance <número do anúncio> <valor>. Exemplo: !lance 12 200k")
		return
	end
	local r, _, minimum = M.bid(player, tonumber(id), amount)
	result(player, r, string.format("lance de %s gp no anúncio #%s.", M.fmt(amount), id), minimum)
end)

talk("!carteira", function(player, param)
	local action, value = param:match("^(%a+)%s+(.+)$")
	local amount = M.parseAmount(value)
	if action == "depositar" and amount then
		result(player, M.deposit(player, amount), M.fmt(amount) .. " gp depositados na carteira.")
	elseif action == "sacar" and amount then
		result(player, M.withdraw(player, amount), M.fmt(amount) .. " gp sacados para o banco.")
	else
		Menu.marketWallet(player)
	end
end)

-- Eventos ---------------------------------------------------------------------------------

local login = CreatureEvent("GeriviaMarketLogin")
function login.onLogin(player)
	if M.isCharacterLocked(player:getGuid()) then
		player:sendCancelMessage("Este personagem está anunciado no mercado. Cancele o anúncio no site para jogar com ele.")
		return false
	end
	db.query(string.format("REPLACE INTO `gerivia_online` (`player_id`, `since`) VALUES (%d, %d)", player:getGuid(), os.time()))
	M.deliverTo(player)
	return true
end
login:register()

local logout = CreatureEvent("GeriviaMarketLogout")
function logout.onLogout(player)
	db.query("DELETE FROM `gerivia_online` WHERE `player_id` = " .. player:getGuid())
	M.pending[player:getGuid()] = nil
	return true
end
logout:register()

local tick = GlobalEvent("GeriviaMarketTick")
function tick.onThink(interval)
	M.tick()
	return true
end
tick:interval(10000)
tick:register()
