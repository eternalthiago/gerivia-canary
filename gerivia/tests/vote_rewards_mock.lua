-- Prêmio do voto no TopIdle: escolha dos suprimentos e entrega na caixa de entrada.
local root = arg[1] or "data/scripts"
Gerivia = {}
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_vote_rewards.lua")
local V = Gerivia.VoteRewards
INDEX_WHEREEVER, FLAG_NOLIMIT, RETURNVALUE_NOERROR, MESSAGE_EVENT_ADVANCE = 0, 1, 0, 1
local checks = 0
local function check(v, m)
	assert(v, m)
	checks = checks + 1
end

-- Escolha pela vocação e pelo nível.
local function ids(list)
	local out = {}
	for _, s in ipairs(list) do
		out[#out + 1] = s[1] .. "x" .. s[2]
	end
	return table.concat(out, ",")
end
check(ids(V.supplyFor(4, 8)) == "266x50,268x20", "knight nível 8")
check(ids(V.supplyFor(4, 80)) == "239x50,237x20", "knight 80 usa great health")
check(ids(V.supplyFor(4, 250)) == "23375x50,237x20", "knight 200+ usa supreme")
check(ids(V.supplyFor(1, 29)) == "268x50", "sorcerer sem runa antes do 30")
check(ids(V.supplyFor(1, 45)) == "268x50,3155x30", "sorcerer 45 ganha SD")
check(ids(V.supplyFor(2, 140)) == "23373x50,3160x20,3161x30", "druid 130+")
check(ids(V.supplyFor(3, 100)) == "7642x40,238x20", "paladin 80+ usa spirit")
check(ids(V.supplyFor(9, 60)) == "236x30,237x30", "monk 50")
check(ids(V.supplyFor(0, 1)) == "266x30,268x30", "sem vocação")
check(ids(V.supplyFor(77, 1)) == "266x30,268x30", "vocação desconhecida cai na sem vocação")

-- Todo item configurado tem quantidade positiva e o nível começa em 1.
for voc, rows in pairs(Gerivia.Config.voteRewards.supplies) do
	check(rows[1][1] == 1, "vocação " .. voc .. " começa no nível 1")
	for _, row in ipairs(rows) do
		for _, s in ipairs(row[2]) do
			check(type(s[1]) == "number" and s[2] > 0 and s[2] <= 200, "item válido")
		end
	end
end

-- Banco e jogo de mentira.
local rows, failMark, saveFails = {}, false, false
local function reset()
	rows, failMark, saveFails = {}, false, false
end
local function row(id, kind, account, player)
	rows[#rows + 1] = { id = id, kind = kind or "supply", account = account or 1, player = player or 10, status = "pending" }
end
db = {
	storeQuery = function(sql)
		local guid = tonumber(sql:match("`player_id`=(%d+)"))
		local account = tonumber(sql:match("`account_id`=(%d+)"))
		assert(guid and account, "a consulta precisa conferir o dono")
		local found = {}
		for _, r in ipairs(rows) do
			if r.player == guid and r.account == account and r.status == "pending" then
				found[#found + 1] = r
			end
		end
		table.sort(found, function(a, b)
			return a.id < b.id
		end)
		if #found == 0 then
			return false
		end
		return { list = found, index = 1 }
	end,
	query = function(sql)
		if failMark then
			return false
		end
		local id = tonumber(sql:match("`id`=(%d+)"))
		for _, r in ipairs(rows) do
			if r.id == id then
				r.status = "delivered"
			end
		end
		return true
	end,
}
Result = {
	getNumber = function(res, k)
		local r = res.list[res.index]
		return k == "id" and r.id or 0
	end,
	getString = function(res, k)
		return res.list[res.index].kind
	end,
	next = function(res)
		res.index = res.index + 1
		return res.list[res.index] ~= nil
	end,
	free = function() end,
}
local names = { [266] = "health potion", [268] = "mana potion", [239] = "great health potion", [237] = "strong mana potion", [3155] = "sudden death rune" }
function ItemType(id)
	return {
		getId = function()
			return names[id] and id or 0
		end,
		isStackable = function()
			return true
		end,
		getName = function()
			return names[id]
		end,
	}
end
local live = {}
Game = Game or {}
function Game.createItem(id, n)
	local item = { id = id, count = n }
	function item:remove()
		live[self] = nil
	end
	live[item] = true
	return item
end
Game = Game or {}
local function count(id)
	local n = 0
	for item in pairs(live) do
		if item.id == id then
			n = n + item.count
		end
	end
	return n
end
local function newPlayer(voc, level)
	local p = { storage = {}, msgs = {} }
	function p:getGuid()
		return 10
	end
	function p:getAccountId()
		return 1
	end
	function p:getLevel()
		return level
	end
	function p:getVocation()
		return {
			getBaseId = function()
				return voc
			end,
		}
	end
	function p:getStorageValue(k)
		return self.storage[k] or -1
	end
	function p:setStorageValue(k, v)
		self.storage[k] = v
	end
	function p:getInbox()
		return {
			addItemEx = function()
				return RETURNVALUE_NOERROR
			end,
		}
	end
	function p:saveNow()
		return not saveFails
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	return p
end

-- Entrega normal: knight 80 recebe great health e strong mana.
reset()
live = {}
row(5)
local p = newPlayer(4, 80)
local done, err = V.deliverTo(p)
check(done == 1 and not err, "entregou")
check(count(239) == 50 and count(237) == 20, "itens certos")
check(rows[1].status == "delivered", "marcou entregue")
check(p.msgs[1]:find("50x great health potion"), "mensagem com os itens")

-- Salvar falhou: nada fica com o jogador e a linha continua pendente.
reset()
live = {}
row(6)
saveFails = true
p = newPlayer(4, 80)
done, err = V.deliverTo(p)
check(done == 0 and err == "player save failed", "falha ao salvar")
check(count(239) == 0 and count(237) == 0, "desfez os itens")
check(rows[1].status == "pending", "continua pendente")
check(p:getStorageValue(950602) == -1, "recibo voltou")

-- Caiu depois de salvar e antes de marcar: o recibo impede entregar de novo.
reset()
live = {}
row(7)
failMark = true
p = newPlayer(4, 80)
done, err = V.deliverTo(p)
check(done == 1 and err == "delivery acknowledgement failed", "entregou mas não marcou")
check(count(239) == 50, "itens entregues uma vez")
failMark = false
done, err = V.deliverTo(p)
check(done == 0 and not err, "segunda rodada não entrega de novo")
check(count(239) == 50 and rows[1].status == "delivered", "sem duplicar e marcou")

-- Item que não existe: nada fica pela metade.
reset()
live = {}
row(8)
p = newPlayer(2, 140) -- druid 130+: ultimate mana não existe no mock
done, err = V.deliverTo(p)
check(done == 0 and err and err:find("não existe"), "item inexistente recusa")
check(next(live) == nil and rows[1].status == "pending", "não entregou nada")

-- Tipo desconhecido não é entregue.
reset()
live = {}
row(9, "vip")
done, err = V.deliverTo(newPlayer(4, 80))
check(done == 0 and err == "invalid delivery row", "tipo desconhecido recusado")

print("vote_rewards_mock: " .. checks .. " checks ok")
