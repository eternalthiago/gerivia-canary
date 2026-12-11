-- Gerivia: áreas de hunt idle.
-- Cada área usa criaturas e itens do datapack do Canary (data-otservbr-global/monster).
-- Chances de loot = média das criaturas da área (arredondadas), em fração por abate.
-- xpPerKill = experiência base média da área (os stages de XP do servidor não entram aqui).
-- value = preço estimado de venda em NPC; usado no relatório e quando o item não cabe no inbox.
-- Valores de referência = o que um jogador ATIVO médio faz no nível recomendado.
-- O idle rende killsPerHour * eficiência * idleFactor.
-- 05/12/2026: suppliesPerHour pela metade; gold e chance de itens são multiplicados por
-- Gerivia.Config.economy na calculadora (os valores aqui continuam x1, iguais aos monstros).

Gerivia = Gerivia or {}

Gerivia.IdleAreas = {
	-- 07/12: desde que os Rotworms foram para o nível 20 não havia área abaixo do 15; novatos
	-- (8 a 14) ficavam sem hunt idle e recebiam tasks no Labirinto dos Minotauros (nível 15).
	{
		id = "trolls",
		name = "Pântano dos Swamp Trolls",
		recLevel = 10,
		recGear = 5,
		minLevel = 8,
		creatures = { "Swamp Troll" },
		killsPerHour = 300,
		xpPerKill = 25,
		goldMin = 0,
		goldMax = 5,
		suppliesPerHour = 15,
		loot = {
			{ name = "spear", chance = 0.13, min = 1, max = 1, value = 3 },
			{ name = "leather boots", chance = 0.095, min = 1, max = 1, value = 2 },
			{ name = "swamp grass", chance = 0.031, min = 1, max = 1, value = 20 },
			{ name = "troll green", chance = 0.012, min = 1, max = 1, value = 25 },
		},
	},
	{
		id = "trigal",
		name = "Caverna dos Rotworms",
		recLevel = 20,
		recGear = 15,
		minLevel = 20,
		creatures = { "Rotworm", "Carrion Worm" },
		killsPerHour = 250,
		xpPerKill = 55,
		goldMin = 0,
		goldMax = 17,
		suppliesPerHour = 25,
		loot = {
			{ name = "mace", chance = 0.022, min = 1, max = 1, value = 30 },
			{ name = "sword", chance = 0.015, min = 1, max = 1, value = 25 },
			{ name = "carrion worm fang", chance = 0.05, min = 1, max = 1, value = 35 },
			{ name = "legion helmet", chance = 0.009, min = 1, max = 1, value = 22 },
		},
	},
	{
		id = "bosque",
		name = "Labirinto dos Minotauros",
		recLevel = 20,
		recGear = 40,
		minLevel = 15,
		creatures = { "Minotaur", "Minotaur Archer" },
		killsPerHour = 350,
		xpPerKill = 58,
		goldMin = 0,
		goldMax = 20,
		suppliesPerHour = 150,
		loot = {
			{ name = "minotaur leather", chance = 0.014, min = 1, max = 1, value = 80 },
			{ name = "minotaur horn", chance = 0.02, min = 1, max = 2, value = 75 },
			{ name = "plate shield", chance = 0.10, min = 1, max = 1, value = 45 },
			{ name = "chain armor", chance = 0.05, min = 1, max = 1, value = 70 },
			{ name = "brass helmet", chance = 0.038, min = 1, max = 1, value = 30 },
			{ name = "bronze amulet", chance = 0.0006, min = 1, max = 1, value = 50, rare = true },
		},
	},
	{
		id = "minas",
		name = "Fortaleza dos Ciclopes",
		recLevel = 35,
		recGear = 70,
		minLevel = 28,
		creatures = { "Cyclops", "Cyclops Drone" },
		killsPerHour = 300,
		xpPerKill = 175,
		goldMin = 0,
		goldMax = 32,
		suppliesPerHour = 450,
		loot = {
			{ name = "cyclops toe", chance = 0.058, min = 1, max = 1, value = 55 },
			{ name = "battle shield", chance = 0.015, min = 1, max = 1, value = 95 },
			{ name = "plate shield", chance = 0.022, min = 1, max = 1, value = 45 },
			{ name = "halberd", chance = 0.0084, min = 1, max = 1, value = 400 },
			{ name = "dark helmet", chance = 0.002, min = 1, max = 1, value = 250 },
			{ name = "club ring", chance = 0.0009, min = 1, max = 1, value = 100, rare = true },
			{ name = "cyclops trophy", chance = 0.001, min = 1, max = 1, value = 500, rare = true },
		},
	},
	{
		id = "pantano",
		name = "Ninho dos Dragões",
		recLevel = 50,
		recGear = 110,
		minLevel = 42,
		creatures = { "Dragon", "Dragon Hatchling" },
		killsPerHour = 200,
		xpPerKill = 500,
		goldMin = 0,
		goldMax = 70,
		suppliesPerHour = 1000,
		loot = {
			{ name = "dragon ham", chance = 0.72, min = 1, max = 2, value = 4 },
			{ name = "dragon's tail", chance = 0.07, min = 1, max = 1, value = 100 },
			{ name = "steel shield", chance = 0.094, min = 1, max = 1, value = 80 },
			{ name = "plate legs", chance = 0.012, min = 1, max = 1, value = 115 },
			{ name = "double axe", chance = 0.0095, min = 1, max = 1, value = 260 },
			{ name = "green dragon leather", chance = 0.0064, min = 1, max = 1, value = 100 },
			{ name = "green dragon scale", chance = 0.006, min = 1, max = 1, value = 100 },
			{ name = "small diamond", chance = 0.0027, min = 1, max = 1, value = 300 },
			{ name = "wand of inferno", chance = 0.0034, min = 1, max = 1, value = 3000 },
			{ name = "dragon hammer", chance = 0.0014, min = 1, max = 1, value = 2000, rare = true },
			{ name = "dragonbone staff", chance = 0.001, min = 1, max = 1, value = 3000, rare = true },
			{ name = "dragon shield", chance = 0.00066, min = 1, max = 1, value = 4000, rare = true },
		},
	},
	{
		id = "ruinas",
		name = "Ninho das Aranhas Gigantes",
		recLevel = 80,
		recGear = 170,
		minLevel = 65,
		creatures = { "Giant Spider" },
		killsPerHour = 180,
		xpPerKill = 900,
		goldMin = 1,
		goldMax = 195,
		suppliesPerHour = 2500,
		loot = {
			{ name = "plate armor", chance = 0.10, min = 1, max = 1, value = 400 },
			{ name = "plate legs", chance = 0.083, min = 1, max = 1, value = 115 },
			{ name = "two handed sword", chance = 0.051, min = 1, max = 1, value = 450 },
			{ name = "steel helmet", chance = 0.05, min = 1, max = 1, value = 293 },
			{ name = "spider silk", chance = 0.02, min = 1, max = 1, value = 100 },
			{ name = "knight armor", chance = 0.005, min = 1, max = 1, value = 5000 },
			{ name = "knight legs", chance = 0.0084, min = 1, max = 1, value = 5000 },
			{ name = "time ring", chance = 0.0071, min = 1, max = 1, value = 2000 },
			{ name = "platinum amulet", chance = 0.0028, min = 1, max = 1, value = 2500, rare = true },
			{ name = "lightning headband", chance = 0.0027, min = 1, max = 1, value = 2500, rare = true },
		},
	},
}

-- Idle areas are persisted by ID, so every menu can share this level order.
local function sortAreas()
	table.sort(Gerivia.IdleAreas, function(a, b)
		if a.minLevel ~= b.minLevel then
			return a.minLevel < b.minLevel
		end
		return a.id < b.id
	end)
end
sortAreas()
Gerivia.sortIdleAreas = sortAreas

-- 09/12: a hunt idle tem as mesmas hunts do bot (Gerivia.PrivateHuntConfig.hunts). As 6 áreas
-- acima continuam com os números ajustados à mão; as outras são montadas dos monstros do
-- datapack (experiência, vida e loot) quando o servidor sobe (os monstros carregam depois das
-- libs). Hunt do bot que já tem área própria: IdleAreaOfHunt.
Gerivia.IdleAreaOfHunt = {
	swamp_trolls = "trolls",
	rotworms = "trigal",
	minotauros = "bosque",
	ciclopes = "minas",
	dragoes = "pantano",
	aranhas = "ruinas",
}

local Gen = {}
Gerivia.IdleAreaGen = Gen

Gen.coins = { [3031] = 1, [3035] = 100, [3043] = 10000 } -- gold, platinum e crystal coin
Gen.maxLoot = 12 -- itens por área (os que mais rendem por abate)
Gen.rareChance = 0.002 -- abaixo disso o item é raro (cai com rareChanceMultiplier no idle)
Gen.maxRecGear = 220 -- gearScore de um bom equipamento; acima disso ninguém chegaria
Gen.maxSuppliesShare = 0.4 -- supplies por hora: no máximo 40% do ouro + itens da hunt

local function round(v)
	return math.floor(v + 0.5)
end

-- Abates por hora de um jogador ativo: cai com a vida dos monstros (55 de vida ~ 280/h, 1.000 ~ 180/h,
-- 30.000 ~ 80/h). Mesma ordem dos números feitos à mão acima.
function Gen.killsPerHour(hp)
	local v = 420 - 80 * math.log(math.max(1, hp)) / math.log(10)
	return math.max(80, math.min(350, round(v)))
end

-- Monta uma área da hunt do bot. info(nome) devolve { xp, hp, loot = {{ id, chance (0..1), min, max }} }
-- ou nil; price(id) devolve { nome, preço } ou nil. Devolve nil se nenhum monstro existir.
function Gen.build(hunt, info, price)
	local mons, xp, hp = {}, 0, 0
	local drops, gold = {}, 0
	for _, name in ipairs(hunt.monsters or {}) do
		local m = info(name)
		if m then
			mons[#mons + 1] = name
			xp = xp + (m.xp or 0)
			hp = hp + (m.hp or 0)
			for _, l in ipairs(m.loot or {}) do
				local minC = math.max(1, l.min or 1)
				local maxC = math.max(minC, l.max or 1)
				local coin = Gen.coins[l.id]
				if coin then
					gold = gold + l.chance * (minC + maxC) / 2 * coin
				else
					local pr = price(l.id)
					if pr and (pr[2] or 0) > 0 then
						local d = drops[l.id]
						if not d then
							d = { id = l.id, name = pr[1], value = pr[2], chance = 0, min = minC, max = maxC }
							drops[l.id] = d
						end
						d.chance = d.chance + l.chance
						d.min = math.min(d.min, minC)
						d.max = math.max(d.max, maxC)
					end
				end
			end
		end
	end
	if #mons == 0 then
		return nil
	end
	local n = #mons
	local loot = {}
	for _, d in pairs(drops) do
		d.chance = d.chance / n
		if d.chance > 0 then
			loot[#loot + 1] = d
		end
	end
	table.sort(loot, function(a, b)
		local va, vb = a.chance * (a.min + a.max) * a.value, b.chance * (b.min + b.max) * b.value
		if va ~= vb then
			return va > vb
		end
		return a.id < b.id
	end)
	for i = #loot, Gen.maxLoot + 1, -1 do
		loot[i] = nil
	end
	for _, d in ipairs(loot) do
		d.chance = math.min(1, math.floor(d.chance * 100000 + 0.5) / 100000)
		d.rare = d.chance < Gen.rareChance or nil
	end
	local minLevel = math.max(1, math.floor(tonumber(hunt.minLevel) or 1))
	local rec = round(minLevel * 1.2)
	local kph = Gen.killsPerHour(hp / n)
	-- supplies: crescem com o nível, mas nunca passam de 40% do que a hunt rende por hora no idle
	local perKill = gold / n
	for _, d in ipairs(loot) do
		perKill = perKill + d.chance * (d.min + d.max) / 2 * d.value
	end
	local idleFactor = ((Gerivia.Config or {}).idle or {}).idleFactor or 0.5
	local supplies = math.min(0.4 * rec * rec, Gen.maxSuppliesShare * kph * idleFactor * perKill)
	return {
		id = hunt.id,
		name = hunt.name or hunt.id,
		recLevel = rec,
		recGear = math.min(Gen.maxRecGear, math.max(5, round(rec * 2.1))),
		minLevel = minLevel,
		creatures = mons,
		killsPerHour = kph,
		xpPerKill = round(xp / n),
		goldMin = 0,
		goldMax = round(2 * gold / n),
		suppliesPerHour = math.max(10, round(supplies)),
		loot = loot,
		generated = true,
	}
end

-- Acrescenta as hunts do bot que ainda não têm área. Pode chamar de novo: só faz uma vez, e só
-- quando os monstros já existem (MonsterType).
local built = false
function Gerivia.ensureIdleAreas(info, price)
	if built then
		return false
	end
	if not info then
		if not MonsterType then
			return false
		end
		info = function(name)
			local mt = MonsterType(name)
			if not mt then
				return nil
			end
			local loot = {}
			for _, l in ipairs(mt:getLoot() or {}) do
				loot[#loot + 1] = { id = l.itemId, chance = (tonumber(l.chance) or 0) / 100000, min = l.minCount, max = l.maxCount }
			end
			return { xp = mt:experience(), hp = mt:maxHealth(), loot = loot }
		end
		-- o primeiro monstro da lista tem de existir: senão os monstros ainda não carregaram
		local first = ((Gerivia.PrivateHuntConfig or {}).hunts or {})[1]
		if first and first.monsters and first.monsters[1] and not MonsterType(first.monsters[1]) then
			return false
		end
	end
	price = price or function(id)
		return (Gerivia.BotSellPrices or {})[id]
	end
	built = true
	local have = {}
	for _, a in ipairs(Gerivia.IdleAreas) do
		have[a.id] = true
	end
	local added = 0
	for _, hunt in ipairs(((Gerivia.PrivateHuntConfig or {}).hunts) or {}) do
		if type(hunt.id) == "string" and not have[hunt.id] and not Gerivia.IdleAreaOfHunt[hunt.id] then
			local area = Gen.build(hunt, info, price)
			if area then
				Gerivia.IdleAreas[#Gerivia.IdleAreas + 1] = area
				have[area.id] = true
				added = added + 1
			end
		end
	end
	sortAreas()
	if logger and added > 0 then
		logger.info("[Gerivia] hunt idle: {} hunts do bot viraram áreas idle ({} no total)", added, #Gerivia.IdleAreas)
	end
	return true
end

function Gerivia.getIdleArea(id)
	if not id then
		return nil
	end
	Gerivia.ensureIdleAreas()
	id = id:lower()
	for _, area in ipairs(Gerivia.IdleAreas) do
		if area.id == id then
			return area
		end
	end
	-- id da hunt do bot que usa uma área feita à mão (ex.: "rotworms" -> "trigal")
	local alias = Gerivia.IdleAreaOfHunt[id]
	if alias then
		return Gerivia.getIdleArea(alias)
	end
	return nil
end
