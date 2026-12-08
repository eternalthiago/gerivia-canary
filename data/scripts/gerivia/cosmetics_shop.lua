-- Entrega dos outfits e montarias pagos no portal (gerivia_cosmetic_deliveries).
local C = Gerivia.Cosmetics
C.SQL = [[CREATE TABLE IF NOT EXISTS `gerivia_cosmetic_deliveries` (
 `id` int NOT NULL AUTO_INCREMENT PRIMARY KEY,
 `account_id` int unsigned NOT NULL,`player_id` int NOT NULL,
 `product_id` varchar(32) NOT NULL,`ref` varchar(96) NOT NULL,
 `status` enum('pending','delivered') NOT NULL DEFAULT 'pending',
 `created_at` int unsigned NOT NULL,`delivered_at` int unsigned NOT NULL DEFAULT 0,
 UNIQUE KEY `cosmetic_purchase_ref` (`account_id`,`ref`),
 INDEX `cosmetic_pending` (`status`,`player_id`,`account_id`),
 CONSTRAINT `cosmetic_delivery_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

local startup = GlobalEvent("GeriviaCosmeticsShopStartup")
function startup.onStartup()
	if not db.query(C.SQL) then
		logger.error("[GeriviaCosmetics] {}", "gerivia_cosmetic_deliveries não foi criada")
	end
	return true
end
startup:register()

local poll = GlobalEvent("GeriviaCosmeticsShopDeliveries")
function poll.onThink()
	-- Só personagens online: fila de quem está offline não atrasa quem está jogando.
	local online, ids = {}, {}
	for _, player in ipairs(Game.getPlayers()) do
		online[player:getGuid()] = player
		ids[#ids + 1] = tostring(player:getGuid())
	end
	if #ids == 0 then
		return true
	end
	local res = db.storeQuery("SELECT DISTINCT player_id,account_id FROM gerivia_cosmetic_deliveries WHERE status='pending' AND player_id IN (" .. table.concat(ids, ",") .. ")")
	if not res then
		return true
	end
	local wanted = {}
	repeat
		wanted[Result.getNumber(res, "player_id")] = Result.getNumber(res, "account_id")
	until not Result.next(res)
	Result.free(res)
	for guid, account in pairs(wanted) do
		local player = online[guid]
		if player and player:getAccountId() == account then
			local _, err = C.deliverTo(player)
			if err then
				logger.error("[GeriviaCosmetics] {}", "player " .. guid .. ": " .. err)
			end
		end
	end
	return true
end
poll:interval(5000)
poll:register()
