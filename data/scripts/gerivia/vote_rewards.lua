-- Entrega os prêmios do voto no TopIdle (gerivia_vote_rewards, gravada pelo site).
local V = Gerivia.VoteRewards

local poll = GlobalEvent("GeriviaVoteRewardsDeliveries")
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
	local res = db.storeQuery("SELECT DISTINCT player_id,account_id FROM gerivia_vote_rewards WHERE status='pending' AND player_id IN (" .. table.concat(ids, ",") .. ")")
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
			local _, err = V.deliverTo(player)
			if err then
				logger.error("[GeriviaVote] {}", "player " .. guid .. ": " .. err)
			end
		end
	end
	return true
end
poll:interval(5000)
poll:register()
