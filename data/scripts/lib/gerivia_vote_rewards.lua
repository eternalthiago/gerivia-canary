-- Prêmio do voto no TopIdle (fila gerivia_vote_rewards, gravada pelo site).
-- O site sorteia o prêmio; quando sai "supply", grava uma linha aqui. O jogo escolhe os itens pela
-- vocação base e pelo nível do personagem na hora de entregar e põe na caixa de entrada do depot.
-- Itens não são idempotentes: um recibo crescente no storage do personagem, salvo junto com os
-- itens, impede entregar duas vezes se o jogo cair entre salvar e marcar a linha como entregue.
Gerivia = Gerivia or {}
Gerivia.VoteRewards = Gerivia.VoteRewards or {}
local V = Gerivia.VoteRewards
V.maxDeliveryId = 2147483647
V.kinds = { supply = true }

function V.cfg()
	return (Gerivia.Config and Gerivia.Config.voteRewards) or {}
end

function V.validInteger(value, min, max)
	return type(value) == "number" and value == math.floor(value) and value >= min and value <= max
end

-- Lista { { id, quantidade }, ... } para a vocação base e o nível.
function V.supplyFor(baseVocation, level)
	local supplies = V.cfg().supplies or {}
	local rows = supplies[baseVocation] or supplies[0] or {}
	local best, bestAt = nil, -1
	for _, row in ipairs(rows) do
		if row[1] <= level and row[1] > bestAt then
			best, bestAt = row[2], row[1]
		end
	end
	return best or {}
end

local function baseVocation(player)
	local v = player:getVocation()
	if not v then
		return 0
	end
	return v.getBaseId and v:getBaseId() or v:getId()
end

-- Põe os itens na caixa de entrada. Devolve a lista criada (para desfazer) e o texto da mensagem.
local function addSupplies(inbox, list)
	local created, names = {}, {}
	for _, s in ipairs(list) do
		local itemType = ItemType(s[1])
		if not itemType or itemType:getId() == 0 then
			return created, nil, "item " .. tostring(s[1]) .. " não existe"
		end
		local left = s[2]
		while left > 0 do
			local n = itemType:isStackable() and math.min(100, left) or 1
			local item = Game.createItem(s[1], n)
			if not item then
				return created, nil, "item " .. tostring(s[1]) .. " não foi criado"
			end
			if inbox:addItemEx(item, INDEX_WHEREEVER, FLAG_NOLIMIT) ~= RETURNVALUE_NOERROR then
				item:remove()
				return created, nil, "a caixa de entrada recusou o item"
			end
			created[#created + 1] = item
			left = left - n
		end
		names[#names + 1] = string.format("%dx %s", s[2], itemType:getName())
	end
	return created, table.concat(names, ", ")
end

function V.deliverTo(player)
	if not player or not player.saveNow then
		return 0, "durable save API unavailable"
	end
	local guid, account = player:getGuid(), player:getAccountId()
	local res = db.storeQuery("SELECT `id`,`kind` FROM `gerivia_vote_rewards` WHERE `status`='pending' AND `player_id`=" .. guid .. " AND `account_id`=" .. account .. " ORDER BY `id` LIMIT 10")
	if not res then
		return 0
	end
	local rows = {}
	repeat
		rows[#rows + 1] = { id = Result.getNumber(res, "id"), kind = Result.getString(res, "kind") }
	until not Result.next(res)
	Result.free(res)
	local storage = V.cfg().receiptStorage
	local done = 0
	for _, row in ipairs(rows) do
		if not V.validInteger(row.id, 1, V.maxDeliveryId) or not V.kinds[row.kind] then
			return done, "invalid delivery row"
		end
		local receipt = player:getStorageValue(storage)
		if row.id > math.max(0, receipt) then
			local inbox = player:getInbox()
			if not inbox then
				return done, "inbox unavailable"
			end
			local list = V.supplyFor(baseVocation(player), player:getLevel())
			local created, text, err = addSupplies(inbox, list)
			if err then
				for _, item in ipairs(created) do
					item:remove()
				end
				return done, err
			end
			player:setStorageValue(storage, row.id)
			local ok, saved = pcall(player.saveNow, player)
			if not ok or saved ~= true then
				-- Nada roda entre a entrega e este desfazer.
				for _, item in ipairs(created) do
					item:remove()
				end
				player:setStorageValue(storage, receipt)
				return done, "player save failed"
			end
			done = done + 1
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Prêmio do voto: chegou na caixa de entrada do depot: " .. text .. ".")
		end
		-- Se cair antes daqui, o recibo salvo no personagem evita entregar de novo.
		local marked = db.query("UPDATE `gerivia_vote_rewards` SET `status`='delivered',`delivered_at`=" .. os.time() .. " WHERE `status`='pending' AND `id`=" .. row.id .. " AND `player_id`=" .. guid .. " AND `account_id`=" .. account)
		if not marked then
			return done, "delivery acknowledgement failed"
		end
	end
	return done
end
