-- Quem pode usar a hunt em party e os mercenários (15/12, Thiago: "no começo liberarmos somente
-- para nossas contas de teste e usuários convidados, pra testar e depois liberar pra todos").
-- Gerivia.Config.party.access: "convidados" (equipe, contas de teste e gerivia_party_convidados),
-- "todos" ou "desligado" (só a equipe).
Gerivia = Gerivia or {}
Gerivia.PartyAccess = Gerivia.PartyAccess or { cache = {} }
local A = Gerivia.PartyAccess

local function invited(accountId)
	local now = os.time()
	local c = A.cache[accountId]
	if c and now - c.at < 60 then
		return c.value
	end
	local value = false
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_party_convidados` WHERE `account_id` = %d", accountId))
	if resultId then
		value = true
		Result.free(resultId)
	end
	A.cache[accountId] = { value = value, at = now }
	return value
end

function A.staff(player)
	local maxPublic = (Gerivia.Config.levelRace and Gerivia.Config.levelRace.maxPublicGroupId) or 1
	local group = player.getGroup and player:getGroup()
	return group and group:getId() > maxPublic or false
end

function A.allowed(player)
	local party = Gerivia.Config.party or {}
	local mode = party.access or "convidados"
	if mode == "todos" then
		return true
	end
	if A.staff(player) then
		return true
	end
	if mode ~= "convidados" then
		return false
	end
	local accountId = tonumber(player:getAccountId()) or 0
	if accountId <= 0 then
		return false
	end
	return (Gerivia.isTestAccount and Gerivia.isTestAccount(accountId)) or invited(accountId)
end
