-- Permanent, tradable equipment: native item IDs; paid delivery with a durable receipt.
Gerivia = Gerivia or {}
Gerivia.Equipment = Gerivia.Equipment or {}
local E = Gerivia.Equipment
-- Reserved player_storage key. The receipt is committed in the same transaction as inbox items.
E.receiptStorage = 950600
E.maxDeliveryId = 2147483647

function E.catalog()
    return Gerivia.EquipmentCatalog or {enabled=false,products={}}
end

function E.product(id)
    for _,p in ipairs(E.catalog().products) do if p.id==id then return p end end
end

function E.itemProduct(id)
    for _,p in ipairs(E.catalog().products) do if p.registeredItemId==id then return p end end
end

function E.validInteger(value,min,max)
    return type(value)=='number' and value==value and value%1==0 and value>=min and value<=max
end

function E.canSell(p)
    return type(Player)=='table' and type(Player.saveNow)=='function'
        and E.catalog().enabled==true and p and p.status=='active'
        and E.validInteger(p.priceCents,1,100000000)
end

function E.deliverTo(player)
    if not player or not player.saveNow then return 0,'durable save API unavailable' end
    local guid,account=player:getGuid(),player:getAccountId()
    local res=db.storeQuery('SELECT `id`,`item_id`,`product_id`,`ref` FROM `gerivia_equipment_deliveries` WHERE `status`=\'pending\' AND `player_id`='..guid..' AND `account_id`='..account..' ORDER BY `id` LIMIT 10')
    if not res then return 0 end
    local rows={}
    repeat rows[#rows+1]={id=Result.getNumber(res,'id'),itemId=Result.getNumber(res,'item_id'),productId=Result.getString(res,'product_id'),ref=Result.getString(res,'ref')}
    until not Result.next(res)
    Result.free(res)
    local done=0
    for _,row in ipairs(rows) do
        local product=E.product(row.productId)
        if not E.validInteger(row.id,1,E.maxDeliveryId) or not product or product.registeredItemId~=row.itemId then
            return done,'invalid delivery snapshot'
        end
        local receipt=player:getStorageValue(E.receiptStorage)
        local last=math.max(0,receipt)
        if row.id>last then
            local inbox=player:getInbox()
            if not inbox then return done,'inbox unavailable' end
            local item=Game.createItem(row.itemId,1)
            if not item then return done,'item unavailable' end
            local added=inbox:addItemEx(item,INDEX_WHEREEVER,FLAG_NOLIMIT)
            if added~=RETURNVALUE_NOERROR then item:remove();return done,'inbox rejected item' end
            player:setStorageValue(E.receiptStorage,row.id)
            local ok,saved=pcall(player.saveNow,player)
            if not ok or saved~=true then
                -- No other game action runs between insertion and this rollback.
                item:remove()
                player:setStorageValue(E.receiptStorage,receipt)
                return done,'player save failed'
            end
            done=done+1
            local from=(type(row.ref)=='string' and row.ref:sub(1,7)=='premio-') and 'Prêmio Gerivia: ' or 'Loja Gerivia: '
            player:sendTextMessage(MESSAGE_EVENT_ADVANCE,from..'chegou na caixa de entrada do depot: '..E.itemProduct(row.itemId).name..'.')
        end
        -- A crash before this update is recovered by the committed player receipt.
        local marked=db.query('UPDATE `gerivia_equipment_deliveries` SET `status`=\'delivered\',`delivered_at`='..os.time()..' WHERE `status`=\'pending\' AND `id`='..row.id..' AND `player_id`='..guid..' AND `account_id`='..account)
        if not marked then return done,'delivery acknowledgement failed' end
    end
    return done
end

-- Aura do set Gerivia (cliente web): cabeça, corpo, pernas e pés com itens da linha Gerivia.
E.auraShader = 'Outfit - Gerivia Aura'
E.auraSlots = {CONST_SLOT_HEAD or 1, CONST_SLOT_ARMOR or 4, CONST_SLOT_LEGS or 7, CONST_SLOT_FEET or 8}

function E.isGeriviaTier(itemId)
    local p = E.itemProduct(itemId)
    return p ~= nil and p.tier == 'gerivia'
end

function E.hasFullGeriviaSet(player)
    for _, slot in ipairs(E.auraSlots) do
        local item = player:getSlotItem(slot)
        if not item or not E.isGeriviaTier(item:getId()) then return false end
    end
    return true
end

-- Liga/desliga a aura. Não mexe em shader que não seja o da aura.
function E.updateAura(player)
    if not player or type(player.setShader) ~= 'function' then return false end
    local want = E.hasFullGeriviaSet(player)
    local current = player:getShader() or ''
    if want and current ~= E.auraShader then
        player:setShader(E.auraShader)
    elseif not want and current == E.auraShader then
        player:setShader('')
    end
    return want
end
