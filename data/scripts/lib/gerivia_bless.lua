-- Gerivia: comprar todas as bless que faltam pelo HUD/painel (opcode 201, {"a":"bless_buy"}).
-- Mesmo preço e regra do Blessings.BuyAllBlesses (data/libs/systems/blessing.lua: fora de combate ou
-- em área protegida; paga da mochila e depois do banco). Aqui a conferência vem antes, para o
-- jogador sempre saber o que aconteceu: o Canary só manda uma "cancel message" em inglês, e o aviso
-- do HUD do bot não aparece no PC quando o painel está fechado (10/12).
Gerivia = Gerivia or {}
Gerivia.Bless = Gerivia.Bless or {}
local B = Gerivia.Bless

B.TEXT = {
	unavailable = "Compra de bless indisponível.",
	already = "Você já tem todas as bless.",
	battle = "Bless só podem ser compradas fora de combate ou em área protegida.",
	money = "Faltam %d gp para comprar todas as bless (custam %d gp, pagos da mochila e do banco).",
	bought = "Bless compradas: você não perde itens ao morrer.",
	failed = "Não deu para comprar as bless. Tente de novo.",
}

-- quantas faltam e o preço de todas, como o Blessings.BuyAllBlesses calcula
function B.quote(player)
	if not Blessings or not Blessings.getBlessingCost or not player.getBlessings then
		return nil
	end
	local ok, quote = pcall(function()
		local missing = player:getBlessings(nil, function(p, b) return not p:hasBlessing(b) end)
		local hasToF = not (Blessings.Config and Blessings.Config.HasToF) or player:hasBlessing(1)
		local cost = 0
		for _, b in ipairs(missing) do
			cost = cost + Blessings.getBlessingCost(player:getLevel(), true, b.id >= 7)
		end
		if not hasToF and Blessings.getPvpBlessingCost then
			cost = cost + Blessings.getPvpBlessingCost(player:getLevel(), true)
		end
		return { missing = #missing + (hasToF and 0 or 1), cost = cost }
	end)
	return ok and quote or nil
end

-- mesma conferência de combate do Blessings.BuyAllBlesses
function B.inBattle(player)
	local tile = Tile(player:getPosition())
	if tile and tile:hasFlag(TILESTATE_PROTECTIONZONE) then
		return false
	end
	return player:isPzLocked() or player:getCondition(CONDITION_INFIGHT, CONDITIONID_DEFAULT) ~= nil
end

-- Compra e devolve ok, texto para o jogador (sempre um texto, comprando ou não).
-- ok = true também quando já tinha todas (nada a fazer, não é erro).
function B.buy(player)
	if not Blessings or not Blessings.BuyAllBlesses then
		return false, B.TEXT.unavailable
	end
	local before = B.quote(player)
	if not before then
		return false, B.TEXT.unavailable
	end
	if before.missing <= 0 then
		return true, B.TEXT.already
	end
	if B.inBattle(player) then
		return false, B.TEXT.battle
	end
	local cost = math.ceil(before.cost)
	local money = (player:getMoney() or 0) + (player:getBankBalance() or 0)
	if money < cost then
		return false, string.format(B.TEXT.money, cost - money, cost)
	end
	Blessings.BuyAllBlesses(player)
	local after = B.quote(player)
	if after and after.missing < before.missing then
		return true, B.TEXT.bought
	end
	return false, B.TEXT.failed
end
