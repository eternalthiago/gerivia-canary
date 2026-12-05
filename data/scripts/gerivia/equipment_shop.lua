-- Publishes the authoritative catalog; the portal queues paid purchases, only the game gives items.
local E=Gerivia.Equipment
E.SQL={
[[CREATE TABLE IF NOT EXISTS `gerivia_equipment_products` (
 `id` varchar(32) NOT NULL PRIMARY KEY,`item_id` int unsigned NOT NULL UNIQUE,
 `name` varchar(80) NOT NULL,`category` varchar(24) NOT NULL,`tier` varchar(16) NOT NULL,
 `price_cents` int unsigned DEFAULT NULL,`enabled` tinyint NOT NULL DEFAULT 0,
 `min_level` int unsigned NOT NULL,`vocations` varchar(80) NOT NULL,`sort` int NOT NULL DEFAULT 0,
 `catalog_hash` char(64) NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]],
[[CREATE TABLE IF NOT EXISTS `gerivia_equipment_deliveries` (
 `id` int NOT NULL AUTO_INCREMENT PRIMARY KEY,
 `account_id` int unsigned NOT NULL,`player_id` int NOT NULL,
 `product_id` varchar(32) NOT NULL,`item_id` int unsigned NOT NULL,
 `ref` varchar(96) NOT NULL,`status` enum('pending','delivered') NOT NULL DEFAULT 'pending',
 `created_at` int unsigned NOT NULL,`delivered_at` int unsigned NOT NULL DEFAULT 0,
 UNIQUE KEY `equipment_purchase_ref` (`account_id`,`ref`),
 INDEX `equipment_pending` (`status`,`player_id`,`account_id`),
 CONSTRAINT `equipment_delivery_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]}

function E.createTables()
    for _,sql in ipairs(E.SQL) do if not db.query(sql) then return false end end
    -- Fail closed if publishing the new catalog is interrupted.
    if not db.query('UPDATE `gerivia_equipment_products` SET `enabled`=0') then return false end
    local active={}
    for i,p in ipairs(E.catalog().products) do
        if E.canSell(p) then active[#active+1]=db.escapeString(p.id) end
        local price=E.validInteger(p.priceCents,1,100000000) and tostring(p.priceCents) or 'NULL'
        local sql=string.format([[INSERT INTO gerivia_equipment_products
         (id,item_id,name,category,tier,price_cents,enabled,min_level,vocations,sort,catalog_hash)
         VALUES (%s,%d,%s,%s,%s,%s,%d,%d,%s,%d,%s)
         ON DUPLICATE KEY UPDATE item_id=VALUES(item_id),name=VALUES(name),category=VALUES(category),
         tier=VALUES(tier),price_cents=VALUES(price_cents),enabled=VALUES(enabled),min_level=VALUES(min_level),
         vocations=VALUES(vocations),sort=VALUES(sort),catalog_hash=VALUES(catalog_hash)]],
         db.escapeString(p.id),p.registeredItemId,db.escapeString(p.name),db.escapeString(p.category),
         db.escapeString(p.tier),price,0,p.minLevelProposal,
         db.escapeString(table.concat(p.vocations,',')),i,db.escapeString(E.catalog().sourceHash))
        if not db.query(sql) then return false end
    end
    if #active>0 and not db.query('UPDATE gerivia_equipment_products SET enabled=1 WHERE id IN ('..table.concat(active,',')..') AND catalog_hash='..db.escapeString(E.catalog().sourceHash)) then return false end
    return true
end

local startup=GlobalEvent('GeriviaEquipmentShopStartup')
function startup.onStartup()
    if not E.createTables() then logger.error('[GeriviaEquipment] catalog initialization failed') end
    return true
end
startup:register()

local poll=GlobalEvent('GeriviaEquipmentShopDeliveries')
function poll.onThink()
    -- Query only online targets. A backlog of offline buyers must not starve
    -- delivery to a player who is currently connected.
    local online,ids={},{}
    for _,player in ipairs(Game.getPlayers()) do
        online[player:getGuid()]=player
        ids[#ids+1]=tostring(player:getGuid())
    end
    if #ids==0 then return true end
    local res=db.storeQuery("SELECT DISTINCT player_id,account_id FROM gerivia_equipment_deliveries WHERE status='pending' AND player_id IN ("..table.concat(ids,',')..")")
    if not res then return true end
    local wanted={}
    repeat wanted[Result.getNumber(res,'player_id')]=Result.getNumber(res,'account_id') until not Result.next(res)
    Result.free(res)
    for guid,account in pairs(wanted) do
        local player=online[guid]
        if player and player:getAccountId()==account then
            local _,err=E.deliverTo(player)
            if err then logger.error('[GeriviaEquipment] player '..guid..': '..err) end
        end
    end
    return true
end
poll:interval(5000)
poll:register()
