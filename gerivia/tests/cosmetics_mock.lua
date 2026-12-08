-- Entrega de outfits/montarias da Loja Gerivia: dono, idempotência, falha ao salvar e ao marcar.
local root = arg[1] or "data/scripts"
dofile(root .. "/lib/gerivia_cosmetics_catalog.lua")
dofile(root .. "/lib/gerivia_cosmetics.lua")
local C = Gerivia.Cosmetics
MESSAGE_EVENT_ADVANCE = 1
local checks = 0
local function check(v, m)
	assert(v, m)
	checks = checks + 1
end

local rows, failMark = {}, false
local function row(id, product, account, player)
	rows[#rows + 1] = { id = id, product_id = product, account = account or 1, player = player or 10, status = "pending" }
	return rows[#rows]
end
db = {
	storeQuery = function(sql)
		local guid = tonumber(sql:match("`player_id`=(%d+)"))
		local account = tonumber(sql:match("`account_id`=(%d+)"))
		assert(guid and account, "a consulta precisa filtrar dono")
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
			if r.id == id and r.status == "pending" then
				r.status = "delivered"
			end
		end
		return true
	end,
}
Result = {
	getNumber = function(r, k)
		return r.list[r.index][k]
	end,
	getString = function(r, k)
		return r.list[r.index][k]
	end,
	next = function(r)
		r.index = r.index + 1
		return r.index <= #r.list
	end,
	free = function() end,
}

local function newPlayer()
	local p = { outfits = {}, mounts = {}, messages = {}, saves = 0 }
	function p:getGuid()
		return 10
	end
	function p:getAccountId()
		return 1
	end
	function p:addOutfit(look)
		self.outfits[look] = self.outfits[look] or 0
	end
	function p:addOutfitAddon(look, addons)
		self.outfits[look] = bit.bor(self.outfits[look] or 0, addons)
	end
	function p:addMount(id)
		if self.badMount then
			return false
		end
		self.mounts[id] = true
		return true
	end
	function p:hasMount(id)
		return self.mounts[id] == true
	end
	function p:saveNow()
		if self.throwSave then
			error("falha simulada")
		end
		if self.failSave then
			return false
		end
		self.saves = self.saves + 1
		return true
	end
	function p:sendTextMessage(_, text)
		self.messages[#self.messages + 1] = text
	end
	return p
end
Player = { saveNow = function() end }

-- Catálogo gerado
local catalog = C.catalog()
check(catalog.enabled == true and #catalog.products == 196, "196 produtos à venda")
local arb, horse, retro = C.product("outfit_1449"), C.product("mount_23"), C.product("outfit_974")
check(arb and arb.female == 1450 and arb.addons == 3 and arb.priceCents == 1190, "Arbalester completo a R$ 11,90")
check(horse and horse.mountId == 23 and horse.priceCents == 1790, "Armoured War Horse a R$ 17,90")
check(retro and retro.addons == 0, "Retro sem addons")
check(C.canSell(arb), "à venda")
for _, p in ipairs(catalog.products) do
	check(C.validInteger(p.priceCents, 100, 100000) and (p.kind == "mount" or p.kind == "outfit"), "preço e tipo: " .. p.id)
end

-- Entrega normal: outfit nos dois sexos com addons, montaria, outfit sem addon
row(1, "outfit_1449")
row(2, "mount_23")
row(3, "outfit_974")
row(4, "mount_23", 2, 10) -- outra conta, mesmo personagem: não entrega
local p = newPlayer()
local done, err = C.deliverTo(p)
check(done == 3 and not err, "3 entregas")
check(p.outfits[1449] == 3 and p.outfits[1450] == 3, "addons nos dois sexos")
check(p.outfits[974] == 0 and p.outfits[975] == 0, "outfit retro sem addon")
check(p.mounts[23], "montaria")
check(rows[1].status == "delivered" and rows[3].status == "delivered" and rows[4].status == "pending", "só as do dono")
check(p.saves == 3 and #p.messages == 3 and p.messages[1]:find("Arbalester com os 2 addons"), "salva e avisa")

-- Falha ao salvar: continua pendente e a próxima rodada entrega sem duplicar
rows = {}
row(5, "outfit_1449")
p = newPlayer()
p.failSave = true
done, err = C.deliverTo(p)
check(done == 0 and err == "player save failed" and rows[1].status == "pending", "save falhou: pendente")
p.failSave = nil
p.throwSave = true
done, err = C.deliverTo(p)
check(done == 0 and err == "player save failed" and rows[1].status == "pending", "save com erro: pendente")
p.throwSave = nil
done = C.deliverTo(p)
check(done == 1 and rows[1].status == "delivered" and p.outfits[1449] == 3, "entregue na rodada seguinte")

-- Falha ao marcar: entrega de novo depois, sem efeito duplicado
rows = {}
row(6, "mount_23")
p = newPlayer()
failMark = true
done, err = C.deliverTo(p)
check(done == 0 and err == "delivery acknowledgement failed" and p.mounts[23], "marcação falhou")
failMark = false
done = C.deliverTo(p)
check(done == 1 and rows[1].status == "delivered", "marcada depois")

-- Montaria que o jogo não aceita: não marca
rows = {}
row(8, "mount_23")
p = newPlayer()
p.badMount = true
done, err = C.deliverTo(p)
check(done == 0 and err == "grant failed mount_23" and rows[1].status == "pending" and p.saves == 0, "montaria recusada fica pendente")

-- Produto desconhecido: não entrega nada e não marca
rows = {}
row(7, "outfit_999999")
p = newPlayer()
done, err = C.deliverTo(p)
check(done == 0 and err and rows[1].status == "pending", "produto inválido fica pendente")

-- Venda desligada no catálogo
Gerivia.CosmeticsCatalog.enabled = false
check(not C.canSell(arb), "catálogo desligado não vende")

print("cosmetics_mock: " .. checks .. " checks ok")
