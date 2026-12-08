-- Outfits e montarias da Loja Gerivia (pagos no portal, entregues aqui no personagem escolhido).
-- A entrega é idempotente: dar de novo um outfit/montaria que o personagem já tem não muda nada.
-- Por isso basta salvar o personagem antes de marcar a entrega como feita; se o jogo cair no meio,
-- a próxima rodada entrega de novo sem duplicar.
Gerivia = Gerivia or {}
Gerivia.Cosmetics = Gerivia.Cosmetics or {}
local C = Gerivia.Cosmetics
C.maxDeliveryId = 2147483647

function C.catalog()
	return Gerivia.CosmeticsCatalog or { enabled = false, products = {} }
end

function C.product(id)
	for _, p in ipairs(C.catalog().products) do
		if p.id == id then
			return p
		end
	end
end

function C.validInteger(value, min, max)
	return type(value) == "number" and value == value and value % 1 == 0 and value >= min and value <= max
end

function C.canSell(p)
	return type(Player) == "table" and type(Player.saveNow) == "function" and C.catalog().enabled == true and p ~= nil and C.validInteger(p.priceCents, 1, 100000000)
end

function C.label(p)
	if p.kind == "mount" then
		return "a montaria " .. p.name
	end
	return "o outfit " .. p.name .. (p.addons == 3 and " com os 2 addons" or "")
end

-- Dá o produto ao personagem (os dois sexos no caso de outfit, como a loja nativa).
function C.grant(player, p)
	if p.kind == "mount" then
		-- addMount grava o bit (hasMount devolveria falso para montaria premium sem VIP)
		return player:addMount(p.mountId) == true
	end
	for _, look in ipairs({ p.male, p.female }) do
		if p.addons > 0 then
			player:addOutfitAddon(look, p.addons)
		else
			player:addOutfit(look)
		end
	end
	return true
end

function C.deliverTo(player)
	if not player or not player.saveNow then
		return 0, "durable save API unavailable"
	end
	local guid, account = player:getGuid(), player:getAccountId()
	local res = db.storeQuery("SELECT `id`,`product_id` FROM `gerivia_cosmetic_deliveries` WHERE `status`='pending' AND `player_id`=" .. guid .. " AND `account_id`=" .. account .. " ORDER BY `id` LIMIT 10")
	if not res then
		return 0
	end
	local rows = {}
	repeat
		rows[#rows + 1] = { id = Result.getNumber(res, "id"), productId = Result.getString(res, "product_id") }
	until not Result.next(res)
	Result.free(res)
	local done = 0
	for _, row in ipairs(rows) do
		local product = C.product(row.productId)
		if not C.validInteger(row.id, 1, C.maxDeliveryId) or not product then
			return done, "invalid delivery " .. tostring(row.id)
		end
		if not C.grant(player, product) then
			return done, "grant failed " .. row.productId
		end
		local ok, saved = pcall(player.saveNow, player)
		if not ok or saved ~= true then
			return done, "player save failed"
		end
		local marked = db.query("UPDATE `gerivia_cosmetic_deliveries` SET `status`='delivered',`delivered_at`=" .. os.time() .. " WHERE `status`='pending' AND `id`=" .. row.id .. " AND `player_id`=" .. guid .. " AND `account_id`=" .. account)
		if not marked then
			return done, "delivery acknowledgement failed"
		end
		done = done + 1
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Loja Gerivia: você recebeu " .. C.label(product) .. ". Escolha na janela de Outfit.")
	end
	return done
end
