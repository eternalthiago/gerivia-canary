-- Teste dos presets de cura e ataque do bot (online_bot_presets.lua).
-- Usa as magias e os monstros de verdade do datapack (lê os arquivos) e o resto do
-- ambiente do bot_mock.lua. Uso: luajit gerivia/tests/preset_mock.lua [data/scripts] [--tabela]
local root = arg[1] or "data/scripts"
local showTable = arg[2] == "--tabela"
local datapack = root:gsub("data/scripts$", "") .. "data-otservbr-global/monster"

-- carrega o ambiente do bot_mock (mocks do Canary + scripts do bot) sem rodar o os.exit dele
local realExit, realPrint = os.exit, print
os.exit = function() end
print = function() end
dofile(root:gsub("data/scripts$", "") .. "gerivia/tests/bot_mock.lua")
os.exit, print = realExit, realPrint
dofile(root .. "/lib/gerivia_bot_presets.lua")
dofile(root .. "/gerivia/online_bot_presets.lua")
dofile(root .. "/gerivia/online_bot_support.lua")
dofile(root .. "/gerivia/online_bot_targeting.lua")
dofile(root .. "/gerivia/online_bot_alarms.lua")
dofile(root .. "/gerivia/online_bot_runemaker.lua")
dofile(root .. "/gerivia/online_bot_stats.lua")

local Bot, Hud = Gerivia.Bot, Gerivia.BotHud
local checks, fails = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end

-- Magias de verdade (data/scripts/spells) -------------------------------------------------
local SPELLS = {}
for _, dir in ipairs({ "attack", "healing", "support", "conjuring" }) do
	local p = io.popen('ls "' .. root .. "/spells/" .. dir .. '"')
	for file in p:lines() do
		local f = io.open(root .. "/spells/" .. dir .. "/" .. file)
		local src = f:read("*a")
		f:close()
		local words = src:match('spell:words%("([^"]+)"%)')
		if words then
			local vocs = {}
			local v = src:match("spell:vocation%(([^)]*)%)") or ""
			for name in v:gmatch('"([%a ]+);true"') do
				vocs[#vocs + 1] = name
			end
			SPELLS[words] = {
				group = dir == "attack" and 1 or (dir == "healing" and 2 or 3),
				level = tonumber(src:match("spell:level%((%d+)%)")) or 0,
				ml = tonumber(src:match("spell:magicLevel%((%d+)%)")) or 0,
				premium = src:find("spell:isPremium%(true%)") ~= nil,
				soul = tonumber(src:match("spell:soul%((%d+)%)")) or 0,
				mana = tonumber(src:match("spell:mana%((%d+)%)")) or 0,
				vocs = vocs,
			}
		end
	end
	p:close()
end
function Spell(words)
	local s = SPELLS[words]
	if not s then
		return nil
	end
	return {
		words = function() return words end,
		name = function() return words end,
		group = function() return s.group, 0 end,
		isPremium = function() return s.premium end,
		level = function() return s.level end,
		magicLevel = function() return s.ml end,
		soul = function() return s.soul end,
		mana = function() return s.mana end,
		vocation = function()
			local t = {}
			for i, v in ipairs(s.vocs) do
				t[tostring(i)] = v
			end
			return t
		end,
	}
end

-- Monstros de verdade (data-otservbr-global/monster) --------------------------------------
COMBAT_PHYSICALDAMAGE, COMBAT_ENERGYDAMAGE, COMBAT_EARTHDAMAGE, COMBAT_FIREDAMAGE = 1, 2, 4, 8
COMBAT_ICEDAMAGE, COMBAT_HOLYDAMAGE, COMBAT_DEATHDAMAGE = 512, 1024, 2048
COMBAT_LIFEDRAIN, COMBAT_MANADRAIN, COMBAT_HEALING, COMBAT_DROWNDAMAGE = 128, 256, 32, 64
COMBAT_UNDEFINEDDAMAGE = 16
local IMMUNE_INDEX = { physical = 0, energy = 1, earth = 2, fire = 3, ice = 9, holy = 10, death = 11 }
local monsterCache, missing = {}, {}
function MonsterType(name)
	if monsterCache[name] ~= nil then
		return monsterCache[name] or nil
	end
	local p = io.popen("grep -ril 'createMonsterType(\"" .. name .. "\")' " .. datapack .. " 2>/dev/null | head -1")
	local file = p:read("*l")
	p:close()
	if not file then
		missing[#missing + 1] = name
		monsterCache[name] = false
		return nil
	end
	local f = io.open(file)
	local src = f:read("*a")
	f:close()
	local elements, immune = {}, {}
	local block = src:match("monster%.elements%s*=%s*(%b{})") or ""
	for t, pct in block:gmatch("type%s*=%s*([%u_]+),%s*percent%s*=%s*(%-?%d+)") do
		local v = _G[t]
		if v then
			elements[v] = tonumber(pct)
		end
	end
	local iblock = src:match("monster%.immunities%s*=%s*(%b{})") or ""
	for t, c in iblock:gmatch('type%s*=%s*"(%a+)",%s*combat%s*=%s*(%a+)') do
		if c == "true" and IMMUNE_INDEX[t] then
			immune[IMMUNE_INDEX[t]] = 1
		end
	end
	-- ataques (como o Canary monta em getAttackList): melee com skill/attack vira dano máximo
	local attacks = {}
	local ablock = src:match("monster%.attacks%s*=%s*(%b{})") or ""
	for entry in ablock:sub(2, -2):gmatch("%b{}") do
		local num = function(k) return tonumber(entry:match(k .. "%s*=%s*(%-?[%d%.]+)")) end
		local melee = entry:find('name%s*=%s*"melee"') ~= nil
		local lo, hi = num("minDamage") or 0, num("maxDamage") or 0
		if melee and num("skill") and num("attack") then
			lo, hi = 0, -math.ceil(num("skill") * (num("attack") * 0.05) + num("attack") * 0.5)
		end
		attacks[#attacks + 1] = { chance = num("chance") or 100, isMelee = melee and 1 or 0, minCombatValue = lo, maxCombatValue = hi, speed = num("interval") or 2000 }
	end
	local mt = {
		runHealth = function() return tonumber(src:match("runHealth%s*=%s*(%d+)")) or 0 end,
		getAttackList = function() return attacks end,
		getElementList = function() return elements end,
		combatImmunities = function() return immune end,
	}
	monsterCache[name] = mt
	return mt
end

-- Personagem de teste ---------------------------------------------------------------------
local VOC = {
	[1] = { "Sorcerer", "sorcerer" }, [2] = { "Druid", "druid" }, [3] = { "Paladin", "paladin" },
	[4] = { "Knight", "knight" }, [9] = { "Monk", "monk" },
}
local nextId = 5000
local function newChar(base, level, ml, vip)
	nextId = nextId + 1
	local kv = {}
	local p = { id = nextId, guid = nextId }
	local store = {
		get = function(_, k) return kv[k] end,
		set = function(_, k, v) kv[k] = v end,
		scoped = function(self) return self end,
		remove = function(_, k) kv[k] = nil end,
	}
	function p:getId() return self.id end
	function p:getGuid() return self.guid end
	function p:getName() return "Teste" .. self.id end
	function p:getLevel() return level end
	function p:getMagicLevel() return ml end
	function p:isPremium() return vip end
	function p:isVip() return vip end
	function p:getMaxMana() return p.maxmana or 1000 end
	function p:getBankBalance() return p.bank or 1000000 end
	function p:getMoney() return p.money or 0 end
	function p:getFreeCapacity() return (p.capOz or 5000) * 100 end
	function p:kv() return store end
	function p:getVocation()
		return { getName = function() return VOC[base][1] end, getBaseId = function() return base end, getId = function() return base end }
	end
	function p:getInstantSpells()
		local out = {}
		for words, s in pairs(SPELLS) do
			if s.level <= level then
				for _, v in ipairs(s.vocs) do
					if v == VOC[base][2] then
						out[#out + 1] = { words = words, name = words, level = s.level }
						break
					end
				end
			end
		end
		return out
	end
	p.kvStore = kv
	-- vida como no jogo: sorcerer/druid 5 por nível, paladin/monk 10, knight 15
	local hpLvl = ({ [1] = 5, [2] = 5, [3] = 10, [4] = 15, [9] = 10 })[base]
	local maxhp = 185 + hpLvl * (level - 8)
	p.hp, p.maxhp, p.conds, p.cast, p.slots, p.bag = maxhp, maxhp, {}, {}, {}, {}
	function p:getHealth() return self.hp end
	function p:sendTextMessage() end
	function p:getMaxHealth() return self.maxhp end
	function p:hasCondition(c) return self.conds[c] == true end
	function p:castSpellByWords(w) self.cast[#self.cast + 1] = w; return true end
	function p:getTile() local pl = self; return { hasFlag = function() return pl.pz == true end } end
	function p:getPosition() return Position(100, 100, 7) end
	local function mkItem(name, owner)
		local it = { name = name }
		function it:getId() return ItemType(self.name):getId() end
		function it:moveTo(bp)
			for slot, x in pairs(owner.slots) do if x == self then owner.slots[slot] = nil end end
			owner.bag[#owner.bag + 1] = self
			return true
		end
		function it:moveToSlot(pl, slot)
			for i, x in ipairs(owner.bag) do if x == self then table.remove(owner.bag, i) end end
			if owner.slots[slot] then return false end
			owner.slots[slot] = self
			return true
		end
		return it
	end
	p.give = function(name) p.bag[#p.bag + 1] = mkItem(name, p) end
	-- reposição (Bot.refill): uma pilha por compra, pelo nome do id
	function p:addItem(id, count)
		local t = ItemType(id)
		p.give(t and t.getName and t:getName() or tostring(id))
		p.bought = (p.bought or 0) + (count or 1)
		return p.bag[#p.bag]
	end
	function p:setBankBalance(v) p.bank = v end
	function p:getSlotItem(slot)
		if slot == CONST_SLOT_BACKPACK then return { backpack = true } end
		return self.slots[slot]
	end
	function p:getItemById(id)
		for _, x in ipairs(self.bag) do if x:getId() == id then return x end end
		return nil
	end
	function p:getItemCount(id)
		local n = 0
		for _, x in ipairs(self.bag) do if x:getId() == id then n = n + 1 end end
		return n
	end
	return p
end

local function has(list, v)
	for _, x in ipairs(list or {}) do
		if x == v then
			return true
		end
	end
	return false
end

-- 1. druid contra dragões: gelo (dragão leva +10%), nunca fogo nem terra (80% de resistência)
local druid = newChar(2, 120, 70, true)
local pr = Bot.preset(druid, "dragoes")
check(pr and pr.hunt == "dragoes", "preset da hunt pedida")
check(pr.attack.fightMode == "defensive", "druid: modo defesa (magia não perde dano)")
local function ruleOf(rules, name) for _, r in ipairs(rules) do if r.name == name then return r end end end
local rv, rg = ruleOf(pr.heal.healRules, "exura vita"), ruleOf(pr.heal.healRules, "exura gran")
check(rv and rg and rg.pct > rv.pct, "druid 120 cura em camadas: exura gran mais alto, exura vita mais baixo")
check(pr.heal.healSpell == "exura gran", "druid 120: magia leve no modo simples: " .. tostring(pr.heal.healSpell))
check(pr.attack.attackSpells[1] == "exori max frigo", "druid contra dragão: 1ª magia exori max frigo: " .. tostring(pr.attack.attackSpells[1]))
check(not has(pr.attack.attackSpells, "exori max tera") and not has(pr.attack.attackSpells, "exori flam"), "druid contra dragão sem terra nem fogo")
check(pr.attack.areaSpell == "exevo gran mas frigo", "área de gelo contra dragões: " .. tostring(pr.attack.areaSpell))
check(pr.heal.manaPotion ~= "ultimate mana potion" and pr.heal.manaPotion == "great mana potion", "druid 120 usa great mana potion")
check(pr.attack.attackRune == "avalanche rune", "druid ML 70 contra dragão: runa de área de gelo (08/12: runa vale pela área): " .. tostring(pr.attack.attackRune))

-- 1b. cartões da sugestão (07/12): cada magia/poção/runa com ícone e número em destaque
local function cardOf(list, g, name) for _, c in ipairs(list or {}) do if c.g == g and c.name == name then return c end end end
local cv = cardOf(pr.cards, "heal", "exura vita")
check(cv and cv.k == "spell" and cv.w == "exura vita" and cv.v == rv.pct .. "%" and cv.s == "vida", "cartão: exura vita com a % de vida")
local cmp = cardOf(pr.cards, "heal", "great mana potion")
check(cmp and cmp.k == "item" and (tonumber(cmp.id) or 0) > 0 and cmp.s == "mana", "cartão: poção de mana com id do item e % de mana")
local ca1 = cardOf(pr.cards, "attack", "exori max frigo")
check(ca1 and ca1.v == "1º" and ca1.el and ca1.el:find("gelo", 1, true), "cartão: 1ª magia de ataque com o elemento: " .. tostring(ca1 and ca1.el))
local car = cardOf(pr.cards, "attack", "exevo gran mas frigo")
check(car and car.v == pr.attack.areaMinMonsters .. "+" and car.s == "monstros", "cartão: área com o mínimo de monstros")
local crune = cardOf(pr.cards, "attack", "avalanche rune")
check(crune and crune.k == "item" and crune.tip == "runa de área" and crune.s == "na área", "cartão: runa de área com ícone de item")
local refill = Bot.presetRefillCards(druid, pr)
local rsd = cardOf(refill, "refill", "avalanche rune")
check(#refill >= 2 and rsd and tonumber(rsd.v) and tonumber(rsd.v) > 0, "cartão: reposição com quantidade da runa")
check(cardOf(refill, "refill", "great mana potion") ~= nil, "cartão: reposição com a poção de mana")

-- 1c. curas mais baixas (08/12, Thiago: "as sugestões de cura estão muito altas") ----------
local function realChar(base, lvl, ml)
	local ch = newChar(base, lvl, ml, true)
	ch.maxmana = 90 + ({ [1] = 30, [2] = 30, [3] = 15, [4] = 5, [9] = 10 })[base] * (lvl - 8)
	return ch
end
local function ruleKind(rules, kind) for _, r in ipairs(rules) do if r.kind == kind then return r end end end
-- caso real: paladin "Gerivia" com health potion em 85% e exura san em 90% (o "não desperdiçar"
-- da poção era piso: math.max). Agora a poção fica perto de 35% e abaixo da magia.
local pg = realChar(3, 50, 18)
local pgp = Bot.preset(pg, "orcs")
local pgPot = ruleKind(pgp.heal.healRules, "health")
check(pgPot and pgPot.pct <= 40, "paladin: poção de vida perto de 35% (era 85%): " .. tostring(pgPot and pgPot.pct))
check(pgp.heal.healSpellAt <= 80 and pgPot.pct < pgp.heal.healSpellAt, "paladin: magia principal até 80% (era 90%) e acima da poção: " .. pgp.heal.healSpellAt)
for _, r in ipairs(pgp.heal.healRules) do
	check(r.kind ~= "spell" or r.pct <= 85, "paladin: " .. r.name .. " até 85%: " .. r.pct)
end
for _, ch in ipairs({ { 4, 50, 8 }, { 3, 100, 25 }, { 9, 50, 15 }, { 4, 20, 4 } }) do
	local c = realChar(ch[1], ch[2], ch[3])
	local pp = Bot.preset(c, Bot.presetDefaultHunt(c) or "orcs")
	for _, r in ipairs(pp.heal.healRules) do
		if r.kind == "spell" then
			check(r.pct <= 85, string.format("voc %d nv %d: %s até 85%% (não passa muito de 100%% da vida): %d", ch[1], ch[2], r.name, r.pct))
		elseif r.kind == "health" then
			check(r.pct >= 25 and r.pct <= 40, string.format("voc %d nv %d: poção de vida entre 25 e 40%%: %d", ch[1], ch[2], r.pct))
		end
	end
	check(pp.heal.healSpellAt <= 80, string.format("voc %d nv %d: magia principal até 80%%: %d", ch[1], ch[2], pp.heal.healSpellAt))
end
-- exceção do Thiago: mago com exura mantém a vida cheia; a cura forte segue a regra nova
local dm = realChar(2, 100, 70)
local dmp = Bot.preset(dm, "wyrms")
local dmEx, dmVita = ruleOf(dmp.heal.healRules, "exura"), ruleOf(dmp.heal.healRules, "exura vita")
check(dmEx and dmEx.pct >= 85 and dmEx.pct <= 90, "druid 100: exura cedo (85-90%): " .. tostring(dmEx and dmEx.pct))
check(dmVita and dmVita.pct <= 80, "druid 100: exura vita até 80%: " .. tostring(dmVita and dmVita.pct))
-- mana: 50% ou mais; menos só se a poção encheria a mana; nunca abaixo da reserva para curar
for _, ch in ipairs({ { 2, 100, 70 }, { 1, 300, 100 }, { 3, 100, 25 } }) do
	local c = realChar(ch[1], ch[2], ch[3])
	local pp = Bot.preset(c, Bot.presetDefaultHunt(c) or "orcs")
	check(pp.heal.manaAt >= 50 and pp.heal.manaAt <= 95, string.format("voc %d nv %d: poção de mana a partir de 50%%: %d", ch[1], ch[2], pp.heal.manaAt))
end
local tiny = realChar(4, 8, 1)
tiny.maxmana = 150
local tAt = Bot.presetManaAt(tiny, "mana potion", { mana = 50 }, {}, 0)
check(tAt == 33, "mana pequena sem magia: a poção (100) não enche a mana (150): 33%, não 50: " .. tAt)
local ko = realChar(4, 20, 4)
local kop = Bot.preset(ko, "swamp_trolls")
local ico = ruleOf(kop.heal.healRules, "exura ico")
local icoMana = Spell("exura ico"):mana()
check(ico and kop.heal.manaAt * ko.maxmana >= 2 * icoMana * 100,
	string.format("knight 20 com exura ico: poção de mana guarda 2 curas (%d de mana): %d%% de %d", 2 * icoMana, kop.heal.manaAt, ko.maxmana))
local km = realChar(4, 20, 4)
km.maxmana = 300
local reserveAt = Bot.presetManaAt(km, "mana potion", { mana = 50 }, { main = { mana = 60 }, emergency = { mana = 50 } }, 0)
check(reserveAt == 57, "reserva (2 principais + 1 emergência = 170 de 300) vence os 50%: " .. reserveAt)
-- 11/12 (Thiago, knight 125 com strong mana em 87%): a sugestão nunca deixa a poção encher a mana
local k125 = realChar(4, 125, 12)
for _, hunt in ipairs({ Bot.presetDefaultHunt(k125) or "orcs", "minotauros" }) do
	local kp = Bot.preset(k125, hunt)
	local pot = kp.heal.manaPotion
	local range = pot ~= "" and Gerivia.BotConfig.manaPotions[pot]
	if range then
		local need = (range[1] + range[2]) / 2
		check(k125.maxmana * (100 - kp.heal.manaAt) / 100 >= need,
			string.format("knight 125 (%s): %s em %d%% falta >= %d de %d de mana", hunt, pot, kp.heal.manaAt, need, k125.maxmana))
	end
end
local bigReserve = Bot.presetManaAt(k125, "strong mana potion", { mana = 50 }, { main = { mana = 90 }, emergency = { mana = 200 } }, 340)
check(bigReserve == 77, "reserva grande (cura + ataque = 540 de 675) não passa do 'não encher' (77%): " .. bigReserve)
Bot.applyPreset(ko, "swamp_trolls", "heal")
local kChecks = Bot.presetChecks(ko)
local manaFix
for _, c in ipairs(kChecks) do if c.kind == "mana" then manaFix = c end end
check(manaFix == nil, "sugestão aplicada não dispara o aviso de mana do assistente: " .. tostring(manaFix and manaFix.text))

-- 2. knight: cura por magia + poção, sem runa, área com 2 monstros
local knight = newChar(4, 100, 9, true)
local pk = Bot.preset(knight, "minotauros")
local ri, rgi = ruleOf(pk.heal.healRules, "exura ico"), ruleOf(pk.heal.healRules, "exura gran ico")
check(ri and rgi and ri.pct > rgi.pct, "knight 100: exura ico antes (mais alto) de exura gran ico")
check(pk.heal.healPotion == "great health potion", "knight 100 com great health potion: " .. tostring(pk.heal.healPotion))
check(pk.attack.attackRune == "", "knight sem runa")
check(pk.attack.areaMinMonsters == 2, "knight usa área com 2 monstros")
check(pk.heal.healRules[1].kind == "health" and pk.heal.healRules[2].kind == "spell", "poção de vida (mais baixa) antes da magia na lista de regras")

-- 3. hunt puxada: cura mais cedo e modo balanceado
local low = newChar(4, 40, 5, true)
local hard = Bot.preset(low, "ciclopes")
check(hard.hard and hard.attack.fightMode == "balanced", "hunt puxada = balanceado")
check(pk.attack.fightMode == "offensive", "knight: modo ofensivo")
check(hard.heal.healSpellAt > pk.heal.healSpellAt or hard.heal.healSpellAt == 80, "hunt puxada cura mais cedo (teto 80): " .. hard.heal.healSpellAt .. " x " .. pk.heal.healSpellAt)

-- 4. sem magia: só poção e ataque com arma
local newbie = newChar(4, 8, 0, false)
local pn = Bot.preset(newbie, "swamp_trolls")
check(pn.heal.healPotion == "health potion", "nível 8 com health potion")
check(#pn.heal.healRules >= 1, "nível 8 com pelo menos uma regra de cura")

-- 5. hunt padrão: maior nível mínimo que o personagem tem
local def = Bot.presetDefaultHunt(newChar(3, 46, 20, false))
local h = nil
for _, x in ipairs(Bot.presetHunts()) do
	if x.id == def then
		h = x
	end
end
check(h and h.minLevel <= 46, "hunt padrão dentro do nível")

-- 6. aplicar pelo painel grava as mesmas validações do HUD
local ok, err = Bot.applyPreset(druid, "dragoes", "all")
check(ok, "aplica tudo: " .. tostring(err))
local s = Bot.getSettings(druid)
check(s.attackSpells:find("exori max frigo", 1, true) == 1, "magias gravadas")
check(s.healRules:find("exura vita", 1, true) and s.healRules:find("exura gran", 1, true) and s.healSpell == "exura gran", "cura em camadas gravada")
check(s.areaSpell == "exevo gran mas frigo" and s.fightMode ~= "", "área e modo gravados")
local sdRule = Bot.parseSpellOpts(s.spellOpts)["avalanche rune"]
check(s.attackRune == "avalanche rune" and sdRule and sdRule.min == pr.attack.areaMinMonsters, "runa de área do assistente já vem com o mínimo de monstros da área: " .. tostring(s.spellOpts))
local ok2 = Bot.applyPreset(druid, "dragoes", "nada")
check(not ok2, "parte inválida recusada")
check(Bot.preset(druid, "nao-existe") ~= nil, "hunt desconhecida cai na sugerida")

-- 8. suporte automático
local fakeMs = 0
function systemTime() return 2000000000000 + fakeMs end
CONDITION_POISON, CONDITION_HASTE, CONDITION_PARALYZE, CONDITION_MANASHIELD = 1, 5, 6, 10
CONDITION_FIRE, CONDITION_ENERGY, CONDITION_BLEEDING, CONDITION_CURSED = 2, 3, 4, 23
CONST_SLOT_RING, CONST_SLOT_NECKLACE, CONST_SLOT_BACKPACK = 9, 2, 3
TILESTATE_PROTECTIONZONE = 1
local ITEM_IDS = { ["might ring"] = 3048, ["life ring"] = 3052, ["stone skin amulet"] = 3081, ["platinum amulet"] = 3055 }
local oldItemType = ItemType
function ItemType(x)
	if type(x) == "number" then
		for n, id in pairs(ITEM_IDS) do
			if id == x then
				return { getId = function() return id end, getName = function() return n end }
			end
		end
	end
	if ITEM_IDS[x] then
		return { getId = function() return ITEM_IDS[x] end, getName = function() return x end }
	end
	return oldItemType(x)
end
local sorc = newChar(1, 60, 40, true)
local st = { }
Bot.set(sorc, "healSpell", "exura vita")
sorc.conds[CONDITION_PARALYZE] = true
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(sorc.cast[1] == "exura vita", "paralisado usa a magia de cura: " .. tostring(sorc.cast[1]))
sorc.conds[CONDITION_PARALYZE] = nil
sorc.conds[CONDITION_POISON] = true
fakeMs = fakeMs + 2000
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(sorc.cast[2] == "exana pox", "envenenado usa exana pox: " .. tostring(sorc.cast[2]))
sorc.conds[CONDITION_POISON] = nil
Bot.set(sorc, "manaShieldAt", 100)
Bot.set(sorc, "hasteSpell", "utani gran hur")
fakeMs = fakeMs + 2000
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(sorc.cast[3] == "utamo vita", "mana shield sempre: " .. tostring(sorc.cast[3]))
sorc.conds[CONDITION_MANASHIELD] = true
fakeMs = fakeMs + 2000
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(sorc.cast[4] == "utani gran hur", "haste: " .. tostring(sorc.cast[4]))
sorc.conds[CONDITION_HASTE] = true
fakeMs = fakeMs + 2000
local before = #sorc.cast
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(#sorc.cast == before, "com tudo ativo não lança nada")
sorc.pz = true
sorc.conds[CONDITION_HASTE] = nil
fakeMs = fakeMs + 2000
Bot.supportTick(sorc, st, Bot.getSettings(sorc))
check(#sorc.cast == before, "zona protegida: sem haste")
sorc.pz = false
-- anel: normal e de emergência
local kn = newChar(4, 100, 9, true)
local ks = {}
kn.give("life ring")
kn.give("might ring")
Bot.set(kn, "ringNormal", "life ring")
Bot.set(kn, "ringLow", "might ring")
Bot.set(kn, "ringLowAt", 40)
Bot.supportTick(kn, ks, Bot.getSettings(kn))
check(kn.slots[CONST_SLOT_RING] and kn.slots[CONST_SLOT_RING].name == "life ring", "equipa o anel normal")
kn.hp = 300
fakeMs = fakeMs + 2000
Bot.supportTick(kn, ks, Bot.getSettings(kn))
check(kn.slots[CONST_SLOT_RING].name == "might ring", "vida baixa: anel de emergência")
kn.hp = 500
fakeMs = fakeMs + 2000
Bot.supportTick(kn, ks, Bot.getSettings(kn))
check(kn.slots[CONST_SLOT_RING].name == "might ring", "volta só com folga acima do %")
kn.hp = 900
fakeMs = fakeMs + 2000
Bot.supportTick(kn, ks, Bot.getSettings(kn))
check(kn.slots[CONST_SLOT_RING].name == "life ring", "vida boa: volta o anel normal")
-- painel
local okA = Hud.apply(kn, "hasteSpell", "utani hur")
check(okA, "aceita haste da lista")
check(not Hud.apply(kn, "hasteSpell", "exori"), "recusa magia fora da lista de haste")
check(not Hud.apply(kn, "ringNormal", "gold coin"), "recusa item que não é anel da lista")
check(Hud.apply(kn, "buffSpells", { "utito tempo", "utura" }), "aceita buffs")
check(not Hud.apply(kn, "buffSpells", { "utito tempo", "utura", "utura gran", "utamo tempo" }), "máximo de buffs")

-- 9. regras por monstro e elemento do alvo
local tk = newChar(2, 120, 70, true)
check(Hud.apply(tk, "monsterRule", { name = "Dragon Lord", prio = 5 }), "regra de prioridade")
check(Hud.apply(tk, "monsterRule", { name = "dragon", prio = 0 }), "regra não atacar")
check(not Hud.apply(tk, "monsterRule", { name = "dragon", prio = 9 }), "prioridade fora de 0-5")
local ts = Bot.getSettings(tk)
check(ts.monsterRules == "dragon=0;dragon lord=5", "regras gravadas: " .. ts.monsterRules)
Bot.useMonsterRules(ts)
check(Bot.monsterPriority("Dragon") == 0 and Bot.monsterPriority("Dragon Lord") == 5 and Bot.monsterPriority("Rat") == 1, "prioridades")
check(Hud.apply(tk, "monsterRule", { name = "dragon" }), "tira regra")
check(Bot.getSettings(tk).monsterRules == "dragon lord=5", "regra tirada")
local dragon = { getName = function() return "Dragon" end }
local ord = Bot.orderByElement({ "exori flam", "exori tera", "exori frigo" }, dragon)
check(ord[1] == "exori frigo" and #ord == 2, "contra dragão: gelo primeiro e fogo (imune) fora: " .. table.concat(ord, ","))

-- 10. runemaker, alarmes e lucro
local rm = newChar(1, 60, 40, true)
function rm:getSoul() return 100 end
Bot.set(rm, "trainSpell", "adori gran mort")
local rs = Bot.getSettings(rm)
check(Bot.runeMakerWords(rm, { lastAlert = {} }, rs) == "adori blank", "sem runa em branco: faz a runa em branco primeiro")
ITEM_IDS["blank rune"] = 3147
rm.give("blank rune")
check(Bot.runeMakerWords(rm, { lastAlert = {} }, rs) == "adori gran mort", "com runa em branco: faz SD")
function rm:getSoul() return 2 end
check(Bot.runeMakerWords(rm, { lastAlert = {} }, rs) == nil, "sem alma: espera")
Bot.set(rm, "trainSpell", "exura")
check(Bot.runeMakerWords(rm, { lastAlert = {} }, Bot.getSettings(rm)) == "exura", "treino normal não muda")
check(Hud.apply(rm, "alarmKinds", { "death", "enemy" }) and Bot.getSettings(rm).alarmKinds == "death;enemy", "alarmes escolhidos")
check(not Hud.apply(rm, "alarmKinds", { "xyz" }), "alarme desconhecido recusado")
check(Hud.apply(rm, "playerNearAction", "stop") and not Hud.apply(rm, "playerNearAction", "fugir"), "ação com jogador perto")
local corpse = { getItems = function() return {
	{ getId = function() return 3031 end, getCount = function() return 50 end, getName = function() return "gold coin" end },
	{ getId = function() return 3035 end, getCount = function() return 2 end, getName = function() return "platinum coin" end },
} end }
check(Bot.corpseValue(corpse) == 250, "valor do loot em moedas: " .. Bot.corpseValue(corpse))
local stt = Bot.sessionStats(rm, { startedAt = os.time() - 3600, lootDropped = 1000, supplyCost = 400 })
check(stt.profit == 600 and stt.profitPerHour == 600, "lucro por hora")

-- 6b. cura calculada (06/12): Sorcerer 67 / ML 55 / 480 de vida nos dragões
local sorc67 = newChar(1, 67, 55, true)
check(sorc67:getMaxHealth() == 480, "sorcerer 67 com 480 de vida")
local ps = Bot.preset(sorc67, "dragoes")
local sv, sg, se = ruleOf(ps.heal.healRules, "exura vita"), ruleOf(ps.heal.healRules, "exura gran"), ruleOf(ps.heal.healRules, "exura")
check(sg and ps.heal.healSpell == "exura gran", "sorcerer 67: exura gran é a cura principal: " .. tostring(ps.heal.healSpell))
check(sv and sg and sv.pct < sg.pct, "sorcerer 67: exura vita só na emergência, abaixo da gran")
check(se and sg and se.pct > sg.pct, "sorcerer 67: exura para dano pequeno, acima da gran")
local hp = ruleOf(ps.heal.healRules, "health potion")
check(not hp or (sv and hp.pct <= sv.pct), "sorcerer 67: poção de vida no limite da emergência")
local danger = false
for _, n in ipairs(ps.notes or {}) do danger = danger or n:find("perigosa", 1, true) ~= nil end
check(danger, "sorcerer 67 nos dragões: aviso de hunt perigosa")
local dd = Bot.huntDanger({ "Dragon" })
check(dd.bad == 290, "dragon: turno ruim = mordida 120 + onda 170: " .. dd.bad)
if os.getenv("SHOW_HEAL") then
	for _, c in ipairs({ { 1, 67, 55, "dragoes" }, { 2, 120, 70, "dragoes" }, { 4, 100, 9, "minotauros" }, { 3, 90, 25, "dragoes" }, { 9, 90, 15, "dragoes" }, { 1, 30, 20, "ciclopes" } }) do
		local pp = Bot.preset(newChar(c[1], c[2], c[3], true), c[4])
		print(string.format("== %s nv%d ML%d %s vida %d", VOC[c[1]][2], c[2], c[3], c[4], newChar(c[1], c[2], c[3], true):getMaxHealth()))
		for _, l in ipairs(pp.healLines) do print("   " .. l) end
		for _, n in ipairs(pp.notes or {}) do print("   * " .. n) end
	end
end

-- 6c. assistente da hunt (06/12): reposição das poções/runa usadas e % da poção de mana
local sc = newChar(1, 120, 70, true)
check(Hud.apply(sc, "healRules", { { kind = "health", name = "health potion", pct = 50, enabled = true },
	{ kind = "spell", name = "exura vita", pct = 60, enabled = true },
	{ kind = "mana", name = "great mana potion", pct = 10, enabled = true } }), "assistente: regras de teste salvas")
Bot.set(sc, "attackSpells", "exori vis")
Bot.set(sc, "attackRune", "sudden death rune")
local function checkOf(list, kind) for _, c in ipairs(list) do if c.kind == kind then return c end end end
local cks = Bot.presetChecks(sc)
local cr, cm = checkOf(cks, "refill"), checkOf(cks, "mana")
check(cr and cr.fix == "refill" and cr.text:find("health potion", 1, true) and cr.text:find("sudden death rune", 1, true), "assistente: avisa poção e runa fora da reposição: " .. tostring(cr and cr.text))
check(cm and cm.fix == "mana" and cm.pct > 10, "assistente: mana 10% não paga exura vita + ataque: " .. tostring(cm and cm.text))
check(Bot.presetFix(sc, "refill"), "assistente: corrige a reposição")
local tg = Bot.refillTargets(Bot.getSettings(sc))
check((tg["health potion"] or 0) > 0 and (tg["great mana potion"] or 0) > 0 and (tg["sudden death rune"] or 0) > 0, "assistente: reposição com as três")
check(Bot.presetFix(sc, "mana"), "assistente: corrige a % de mana")
local mr
for _, r in ipairs(Bot.parseHealRules(Bot.getSettings(sc).healRules)) do if r.kind == "mana" then mr = r end end
check(mr and mr.pct == cm.pct and Bot.getSettings(sc).manaAt == cm.pct, "assistente: poção de mana no % sugerido")
check(checkOf(Bot.presetChecks(sc), "refill") == nil and checkOf(Bot.presetChecks(sc), "mana") == nil, "assistente: depois das correções não sobra aviso de reposição nem de mana")
local free = newChar(1, 120, 70, false)
Hud.apply(free, "healRules", { { kind = "health", name = "health potion", pct = 50, enabled = true } })
local fc = checkOf(Bot.presetChecks(free), "refill")
check(fc and ((fc.fix == "refill") == (Hud.tradeAllowed(free) == true)) and (fc.fix or fc.text:find("VIP", 1, true)), "assistente: sem reposição liberada só avisa (VIP); com tradeForAll oferece corrigir")

-- 6e. reposição pelo nível (07/12): nível 8 com pouco gold não compra 100 poções
local n8 = newChar(1, 8, 0, true)
n8.bank, n8.capOz = 1000, 400
Hud.apply(n8, "healRules", { { kind = "health", name = "health potion", pct = 50, enabled = true }, { kind = "mana", name = "mana potion", pct = 40, enabled = true } })
check(Bot.presetFix(n8, "refill"), "reposição nível 8: corrige")
local t8 = Bot.refillTargets(Bot.getSettings(n8))
check((t8["health potion"] or 0) >= 5 and (t8["health potion"] or 0) <= 15 and (t8["mana potion"] or 0) <= 15, "reposição nível 8: entre 5 e 15 de cada: " .. tostring(t8["health potion"]) .. "/" .. tostring(t8["mana potion"]))
local n150 = newChar(1, 150, 80, true)
Hud.apply(n150, "healRules", { { kind = "mana", name = "great mana potion", pct = 40, enabled = true } })
Bot.presetFix(n150, "refill")
check((Bot.refillTargets(Bot.getSettings(n150))["great mana potion"] or 0) == 100, "reposição nível 150 com gold: 100")

-- 6f. reposição da sugestão sozinha (08/12, Thiago: "já deixe os dois botões na tela")
local rs = newChar(1, 120, 70, true)
local rsPreset = Bot.preset(rs, "dragoes")
local rsRules = Bot.getSettings(rs).healRules
if Hud.tradeAllowed(rs) then
	check(Bot.applyPresetRefill(rs, "dragoes"), "reposição sugerida: aplica sem aplicar a cura antes")
	local rt = Bot.refillTargets(Bot.getSettings(rs))
	for _, name in ipairs({ rsPreset.heal.healPotion, rsPreset.heal.manaPotion, rsPreset.attack.attackRune }) do
		if name and name ~= "" then
			check((rt[name] or 0) > 0, "reposição sugerida: " .. name .. " entra na reposição")
		end
	end
	check(Bot.getSettings(rs).healRules == rsRules, "reposição sugerida: não mexe na cura")
	for _, c in ipairs(Bot.presetRefillCards(rs, rsPreset)) do
		check(c.s == "repõe", "reposição sugerida: cartão " .. c.name .. " passa a repor")
	end
	local before = Bot.getSettings(rs).refillList
	check(Bot.applyPresetRefill(rs, "dragoes") and Bot.getSettings(rs).refillList == before, "reposição sugerida: de novo não muda nada")
else
	local ok3, e3 = Bot.applyPresetRefill(rs, "dragoes")
	check(not ok3 and tostring(e3):find("VIP", 1, true), "reposição sugerida: sem reposição liberada volta erro")
end

-- 6g. comida na reposição sugerida (09/12, Thiago: "10 brown mushrooms caso aquela hunt não drope comida")
do
	local savedLoot = Bot.huntLoot
	Bot.huntLoot = function() return { { name = "gold coin", id = 3031 }, { name = "dragon scale mail", id = 3386 } } end
	local fp = Bot.preset(rs, "dragoes")
	local fname, fq = Bot.presetFood(fp)
	check(fname == "brown mushroom" and fq == 10, "comida: hunt sem comida sugere 10 brown mushroom")
	local fc = cardOf(Bot.presetRefillCards(rs, fp), "refill", "brown mushroom")
	local rt0 = Bot.refillTargets(Bot.getSettings(rs))
	check(fc and (fc.v == "10" or (rt0["brown mushroom"] or 0) > 0), "comida: cartão de reposição com 10 brown mushroom")
	if Hud.tradeAllowed(rs) then
		check(Bot.applyPresetRefill(rs, "dragoes") and (Bot.refillTargets(Bot.getSettings(rs))["brown mushroom"] or 0) == 10, "comida: usar a reposição sugerida põe 10 brown mushroom")
	end
	Bot.huntLoot = function() return { { name = "ham", id = 3582 } } end
	check(Bot.presetFood(fp) == nil, "comida: hunt que dropa ham não sugere comida")
	Bot.huntLoot = savedLoot
end

local ok4, e4 = Bot.applyPresetRefill(newChar(1, 120, 70, false), "dragoes")
check(Hud.tradeAllowed(newChar(1, 120, 70, false)) or (not ok4 and tostring(e4):find("VIP", 1, true)), "reposição sugerida: sem VIP volta erro")

-- 6h. troca de poção na reposição sugerida (10/12, bug do "Sorcerer Gerivia": ficavam 2 poções
-- de vida e 2 de mana). A antiga do mesmo papel sai e a nova herda a quantidade.
do
	local function refillOf(c, list)
		local l = {}
		for name, qty in pairs(list) do l[#l + 1] = { item = name, amount = qty } end
		check(Hud.apply(c, "refillList", l), "troca de poção: reposição de teste salva")
	end
	local so = newChar(1, 140, 80, true)
	if Hud.tradeAllowed(so) then
		local sp = Bot.preset(so, "dragoes")
		check(sp.heal.healPotion == "health potion" and sp.heal.manaPotion == "ultimate mana potion", "troca de poção: sorcerer 140 usa health/ultimate mana: " .. tostring(sp.heal.healPotion) .. "/" .. tostring(sp.heal.manaPotion))
		refillOf(so, { ["strong health potion"] = 60, ["great mana potion"] = 80, ["sudden death rune"] = 30 })
		check(Bot.applyPresetRefill(so, "dragoes"), "troca de poção: aplica")
		local t = Bot.refillTargets(Bot.getSettings(so))
		check(t["strong health potion"] == nil and t["health potion"] == 60, "troca de poção: vida troca e herda 60: " .. tostring(t["health potion"]))
		check(t["great mana potion"] == nil and t["ultimate mana potion"] == 80, "troca de poção: mana troca e herda 80: " .. tostring(t["ultimate mana potion"]))
		check(t["sudden death rune"] == 30, "troca de poção: runa fica como estava")
		for _, c in ipairs(Bot.presetRefillCards(so, sp)) do
			if c.name == "health potion" or c.name == "ultimate mana potion" then
				check(c.s == "repõe" and c.v == (c.name == "health potion" and "60" or "80"), "troca de poção: cartão " .. c.name .. " = " .. tostring(c.v))
			end
		end
		local before = Bot.getSettings(so).refillList
		check(Bot.applyPresetRefill(so, "dragoes") and Bot.getSettings(so).refillList == before, "troca de poção: de novo não muda nada")

		-- paladino 100: great spirit (vida) + great mana
		local pa = newChar(3, 100, 20, true)
		local pp = Bot.preset(pa, "dragoes")
		check(pp.heal.healPotion == "great spirit potion" and pp.heal.manaPotion == "great mana potion", "troca de poção: paladino 100 usa great spirit/great mana: " .. tostring(pp.heal.healPotion) .. "/" .. tostring(pp.heal.manaPotion))
		refillOf(pa, { ["strong health potion"] = 50, ["strong mana potion"] = 40 })
		Bot.applyPresetRefill(pa, "dragoes")
		t = Bot.refillTargets(Bot.getSettings(pa))
		check(t["great spirit potion"] == 50 and t["great mana potion"] == 40 and t["strong health potion"] == nil and t["strong mana potion"] == nil, "troca de poção: paladino troca as duas")

		-- spirit nos dois papéis (paladino 140: ultimate spirit de vida e de mana)
		local p2 = newChar(3, 140, 25, true)
		local pp2 = Bot.preset(p2, "dragoes")
		if pp2.heal.healPotion == "ultimate spirit potion" and pp2.heal.manaPotion == "ultimate spirit potion" then
			refillOf(p2, { ["great spirit potion"] = 70, ["great mana potion"] = 90 })
			Bot.applyPresetRefill(p2, "dragoes")
			t = Bot.refillTargets(Bot.getSettings(p2))
			check(t["ultimate spirit potion"] == 90 and t["great spirit potion"] == nil and t["great mana potion"] == nil, "troca de poção: ultimate spirit substitui as duas com 90: " .. Bot.getSettings(p2).refillList)
		else
			check(false, "troca de poção: paladino 140 deveria usar ultimate spirit nos dois papéis: " .. tostring(pp2.heal.healPotion) .. "/" .. tostring(pp2.heal.manaPotion))
		end

		-- spirit ainda usada no outro papel não sai (sugestão: strong health de vida, great spirit de mana)
		local savedPreset = Bot.preset
		Bot.preset = function(c, h)
			local pr = savedPreset(c, h)
			pr.heal.healPotion, pr.heal.manaPotion = "strong health potion", "great spirit potion"
			return pr
		end
		local p3 = newChar(3, 100, 20, true)
		refillOf(p3, { ["health potion"] = 30, ["great spirit potion"] = 70, ["mana potion"] = 20 })
		Bot.applyPresetRefill(p3, "dragoes")
		Bot.preset = savedPreset
		t = Bot.refillTargets(Bot.getSettings(p3))
		check(t["strong health potion"] == 30 and t["great spirit potion"] == 70 and t["health potion"] == nil and t["mana potion"] == nil, "troca de poção: spirit usada na mana fica; strong health herda 30")

		-- botão de corrigir (presetFix) sobre a cura atual: troca a que não é mais usada
		local p4 = newChar(3, 100, 20, true)
		Hud.apply(p4, "healRules", { { kind = "health", name = "strong health potion", pct = 50, enabled = true },
			{ kind = "mana", name = "great spirit potion", pct = 30, enabled = true } })
		refillOf(p4, { ["health potion"] = 40, ["mana potion"] = 25 })
		check(Bot.presetFix(p4, "refill"), "troca de poção: corrigir aplica")
		t = Bot.refillTargets(Bot.getSettings(p4))
		check(t["strong health potion"] == 40 and t["great spirit potion"] == 25 and t["health potion"] == nil and t["mana potion"] == nil, "troca de poção: corrigir troca vida (40) e mana (25), spirit não sai pela troca da vida")
		-- poção usada nas regras nunca sai, mesmo sendo do mesmo papel
		local p5 = newChar(1, 140, 80, true)
		Hud.apply(p5, "healRules", { { kind = "health", name = "health potion", pct = 50, enabled = true },
			{ kind = "mana", name = "great mana potion", pct = 40, enabled = true },
			{ kind = "mana", name = "ultimate mana potion", pct = 20, enabled = true } })
		refillOf(p5, { ["great mana potion"] = 50 })
		Bot.presetFix(p5, "refill")
		t = Bot.refillTargets(Bot.getSettings(p5))
		check(t["great mana potion"] == 50 and (t["ultimate mana potion"] or 0) > 0 and (t["health potion"] or 0) > 0, "troca de poção: duas poções de mana em uso ficam as duas")
		-- ordem dos botões: só a reposição não tira a poção que a cura atual ainda usa;
		-- aplicar a cura sugerida depois tira a antiga e a nova fica com a quantidade maior
		local p6 = newChar(1, 140, 80, true)
		Hud.apply(p6, "healRules", { { kind = "health", name = "strong health potion", pct = 50, enabled = true },
			{ kind = "mana", name = "great mana potion", pct = 30, enabled = true } })
		refillOf(p6, { ["strong health potion"] = 60, ["great mana potion"] = 80 })
		Bot.applyPresetRefill(p6, "dragoes")
		t = Bot.refillTargets(Bot.getSettings(p6))
		check(t["strong health potion"] == 60 and t["great mana potion"] == 80 and (t["health potion"] or 0) > 0 and (t["ultimate mana potion"] or 0) > 0, "troca de poção: só a reposição mantém as que a cura usa")
		check(Bot.applyPreset(p6, "dragoes", "heal"), "troca de poção: aplica a cura sugerida")
		t = Bot.refillTargets(Bot.getSettings(p6))
		check(t["strong health potion"] == nil and t["great mana potion"] == nil and (t["health potion"] or 0) >= 60 and (t["ultimate mana potion"] or 0) >= 80, "troca de poção: a cura sugerida tira as antigas da reposição: " .. Bot.getSettings(p6).refillList)
		-- 11/12: runa da hunt anterior sai ao aplicar o ataque sugerido; poção fica
		local p8 = newChar(1, 140, 80, true)
		refillOf(p8, { ["heavy magic missile rune"] = 8, ["health potion"] = 40 })
		check(Bot.applyPreset(p8, "dragoes", "attack"), "runa velha: aplica o ataque sugerido")
		t = Bot.refillTargets(Bot.getSettings(p8))
		check(t["heavy magic missile rune"] == nil and t["health potion"] == 40, "runa velha: sai da reposição, poção fica: " .. Bot.getSettings(p8).refillList)
		local p9 = newChar(1, 140, 80, true)
		Hud.apply(p9, "healRules", { { kind = "rune", name = "ultimate healing rune", pct = 40, enabled = true } })
		refillOf(p9, { ["ultimate healing rune"] = 20 })
		Bot.applyPreset(p9, "dragoes", "attack")
		check(Bot.refillTargets(Bot.getSettings(p9))["ultimate healing rune"] == 20, "runa velha: runa da cura em uso fica")
		-- cura primeiro, reposição depois
		local p7 = newChar(1, 140, 80, true)
		refillOf(p7, { ["strong health potion"] = 45, ["great mana potion"] = 55 })
		Bot.applyPreset(p7, "dragoes", "heal")
		t = Bot.refillTargets(Bot.getSettings(p7))
		check(t["strong health potion"] == nil and t["health potion"] == 45 and t["great mana potion"] == nil and t["ultimate mana potion"] == 55, "troca de poção: cura sugerida troca na reposição: " .. Bot.getSettings(p7).refillList)
		Bot.applyPresetRefill(p7, "dragoes")
		t = Bot.refillTargets(Bot.getSettings(p7))
		check(t["health potion"] == 45 and t["ultimate mana potion"] == 55 and t["strong health potion"] == nil, "troca de poção: reposição depois da cura não volta a antiga")
	end
end

-- 6d. posição (06/12): dragões soltam onda -> mago na diagonal, knight sai da linha
local pd = Bot.preset(newChar(1, 120, 70, true), "dragoes")
check(pd.attack.lineMode == "always", "posição: mago nos dragões fica na diagonal: " .. tostring(pd.attack.lineMode))
local pk2 = Bot.preset(newChar(4, 120, 10, true), "dragoes")
check(pk2.attack.lineMode == "beam", "posição: knight nos dragões só sai da linha: " .. tostring(pk2.attack.lineMode))
local hasLine = false
for _, l in ipairs(pd.attackLines) do hasLine = hasLine or l:find("diagonal", 1, true) ~= nil end
check(hasLine, "posição: a sugestão explica a diagonal")
local mag = newChar(1, 120, 70, true)
Bot.set(mag, "lineMode", "off")
check(Bot.applyPreset(mag, "dragoes", "attack") and Bot.getSettings(mag).lineMode == "always", "posição: aplicar a sugestão liga a diagonal")

-- 6e. perseguir quem foge (13/12): dragão foge com a vida baixa, cyclops não
check(pd.attack.chaseLowHp == 30, "perseguir: nos dragões liga com 30%: " .. tostring(pd.attack.chaseLowHp))
local pc = Bot.preset(newChar(3, 40, 10, true), "ciclopes")
check(pc and pc.attack.chaseLowHp == 0, "perseguir: nos ciclopes fica desligado: " .. tostring(pc and pc.attack.chaseLowHp))
local pal = newChar(3, 40, 10, true)
Bot.set(pal, "chaseLowHp", 30)
check(Bot.applyPreset(pal, "ciclopes", "attack") and Bot.getSettings(pal).chaseLowHp == 0, "perseguir: aplicar a sugestão dos ciclopes desliga")
check(Bot.applyPreset(pal, "dragoes", "attack") and Bot.getSettings(pal).chaseLowHp == 30, "perseguir: aplicar a sugestão dos dragões liga")

-- 6f. munição do paladino (07/12): pela arma na mão, nível e hunt; vai para a reposição
WEAPON_NONE, WEAPON_SWORD, WEAPON_SHIELD, WEAPON_DISTANCE, WEAPON_AMMO, WEAPON_MISSILE = 0, 1, 4, 5, 7, 8
AMMO_NONE, AMMO_BOLT, AMMO_ARROW = 0, 1, 2
CONST_SLOT_RIGHT, CONST_SLOT_LEFT, CONST_SLOT_AMMO = 5, 6, 10
local GEAR = {
	["spear"] = { 3277, 25, 2000 }, ["royal spear"] = { 7378, 35, 2500 }, ["enchanted spear"] = { 7367, 38, 2000 },
	["throwing star"] = { 3287, 30, 200 }, ["assassin star"] = { 7368, 65, 200 },
	["arrow"] = { 3447, 25, 70, AMMO_ARROW }, ["sniper arrow"] = { 7364, 28, 70, AMMO_ARROW }, ["onyx arrow"] = { 7365, 38, 70, AMMO_ARROW },
	["bolt"] = { 3446, 30, 80, AMMO_BOLT }, ["power bolt"] = { 3450, 40, 90, AMMO_BOLT },
	["bow"] = { 3350, 0, 3100, AMMO_ARROW, WEAPON_DISTANCE }, ["crossbow"] = { 3349, 0, 4000, AMMO_BOLT, WEAPON_DISTANCE },
	["sword"] = { 3264, 14, 3500, nil, WEAPON_SWORD }, ["wooden shield"] = { 3412, 0, 4000, nil, WEAPON_SHIELD },
}
local prevItemType = ItemType
function ItemType(x)
	for n, g in pairs(GEAR) do
		if x == n or x == g[1] then
			-- como no jogo: arremesso (spear, estrela) é WEAPON_MISSILE, o "missile" do script
			-- sobrescreve o "distance" do items.xml; arco/besta são WEAPON_DISTANCE
			local wt = g[5] or (g[4] and WEAPON_AMMO or WEAPON_MISSILE)
			return {
				getId = function() return g[1] end, getName = function() return n end,
				getWeight = function() return g[3] end, getAttack = function() return g[2] end,
				getAmmoType = function() return g[4] or AMMO_NONE end, getWeaponType = function() return wt end,
				getElementDamage = function() return 0 end, getElementType = function() return 0 end,
			}
		end
	end
	return prevItemType(x)
end
local function pal(level, hand)
	local c = newChar(3, level, 15, true)
	c.bank, c.capOz = 100000, 10000
	if hand then
		c.give(hand)
		c.bag[#c.bag]:moveToSlot(c, CONST_SLOT_LEFT)
	end
	return c
end
local function ammoOf(c) return Bot.preset(c, "dragoes").attack.ammo end
check(ammoOf(pal(20)) == "spear", "paladino 20 sem arco: spear (estrela cara fica de fora): " .. tostring(ammoOf(pal(20))))
check(ammoOf(pal(30)) == "royal spear", "paladino 30: royal spear: " .. tostring(ammoOf(pal(30))))
check(ammoOf(pal(50, "spear")) == "enchanted spear", "paladino 50 com spear na mão: enchanted spear")
check(ammoOf(pal(50, "bow")) == "onyx arrow", "paladino 50 com arco: onyx arrow: " .. tostring(ammoOf(pal(50, "bow"))))
check(ammoOf(pal(20, "bow")) == "sniper arrow", "paladino 20 com arco: sniper arrow")
check(ammoOf(pal(60, "crossbow")) == "power bolt", "paladino 60 com besta: power bolt: " .. tostring(ammoOf(pal(60, "crossbow"))))
check(Bot.preset(newChar(2, 50, 40, true), "dragoes").attack.ammo == "", "druid sem munição no preset")
local pl = Bot.preset(pal(30), "dragoes")
local ammoLine = false
for _, l in ipairs(pl.attackLines) do ammoLine = ammoLine or l:find("Munição: royal spear", 1, true) ~= nil end
check(ammoLine, "a sugestão mostra a munição")
-- aplicar: a munição entra na reposição no lugar da antiga (mantém a quantidade)
local pa = pal(30, "spear")
Hud.apply(pa, "refillList", { { item = "spear", amount = 120 }, { item = "health potion", amount = 50 } })
check(Bot.applyPreset(pa, "dragoes", "attack"), "aplica o ataque do paladino")
local tp = Bot.refillTargets(Bot.getSettings(pa))
check(tp["royal spear"] == 120 and not tp["spear"] and tp["health potion"] == 50, "royal spear no lugar da spear, poção intacta: " .. tostring(tp["royal spear"]))
local pb = pal(30)
check(Bot.applyPreset(pb, "dragoes", "attack"), "aplica sem reposição antes")
local qb = Bot.refillTargets(Bot.getSettings(pb))["royal spear"] or 0
check(qb == 120, "munição nova: 3x a quantidade das poções do nível (40): " .. qb)
-- conferência: spear na mão e fora da reposição -> avisa e corrige
local pc = pal(30, "spear")
local ck = nil
for _, c in ipairs(Bot.presetChecks(pc)) do if c.kind == "refill" then ck = c end end
check(ck and ck.text:find("spear", 1, true), "assistente avisa a spear da mão fora da reposição")
check(Bot.presetFix(pc, "refill") and (Bot.refillTargets(Bot.getSettings(pc))["spear"] or 0) == 120, "corrige com a quantidade de munição")
-- recarga: a mão ficou vazia -> põe a spear da mochila; com espada na mão não mexe
local pr2 = pal(30)
Hud.apply(pr2, "refillList", { { item = "spear", amount = 50 }, { item = "royal spear", amount = 50 } })
pr2.give("spear"); pr2.give("royal spear")
check(Bot.reloadAmmo(pr2, Bot.getSettings(pr2)) and pr2.slots[CONST_SLOT_LEFT].name == "royal spear", "mão vazia: põe a royal spear (mais ataque)")
check(not Bot.reloadAmmo(pr2, Bot.getSettings(pr2)), "mão com spear: não mexe")
-- 07/12: spear real é WEAPON_MISSILE; a recarga recusava e a mão ficava vazia com spear na mochila
check(Bot.ammoFits("spear", 0) and Bot.ammoFits("enchanted spear", 0), "spear (missile) serve como arremesso")
check(not Bot.ammoFits("spear", AMMO_ARROW) and not Bot.ammoFits("bow", 0), "spear não serve para arco; arco não é arremesso")
local pr3 = pal(20)
Hud.apply(pr3, "refillList", { { item = "spear", amount = 50 } })
pr3.give("spear")
check(Bot.reloadAmmo(pr3, Bot.getSettings(pr3)) and pr3.slots[CONST_SLOT_LEFT] and pr3.slots[CONST_SLOT_LEFT].name == "spear", "acabou a spear da mão: equipa a da mochila")
-- spear que veio do loot (fora da reposição): paladino equipa; knight não
local pr4 = pal(20)
pr4.give("spear")
check(Bot.reloadAmmo(pr4, Bot.getSettings(pr4)) and pr4.slots[CONST_SLOT_LEFT] and pr4.slots[CONST_SLOT_LEFT].name == "spear", "paladino: spear do loot (sem reposição) vai para a mão")
local kn = newChar(4, 20, 5, true)
kn.give("spear")
check(not Bot.reloadAmmo(kn, Bot.getSettings(kn)) and kn.slots[CONST_SLOT_LEFT] == nil, "knight: spear do loot fica na mochila")
local pk3 = pal(30, "sword")
Hud.apply(pk3, "refillList", { { item = "spear", amount = 50 } })
pk3.give("spear")
check(not Bot.reloadAmmo(pk3, Bot.getSettings(pk3)) and pk3.slots[CONST_SLOT_RIGHT] == nil, "com espada na mão não põe spear na outra")
local pw = pal(50, "bow")
Hud.apply(pw, "refillList", { { item = "onyx arrow", amount = 100 }, { item = "spear", amount = 10 } })
pw.give("spear"); pw.give("onyx arrow")
check(Bot.reloadAmmo(pw, Bot.getSettings(pw)) and pw.slots[CONST_SLOT_AMMO].name == "onyx arrow", "arco: flecha no slot de munição, não spear")
-- 09/12: a sugestão escolheu munição que não está equipada: quando a reposição traz, troca
local up = pal(80, "spear")
Hud.apply(up, "refillList", { { item = "assassin star", amount = 50 } })
check(not Bot.reloadAmmo(up, Bot.getSettings(up)) and up.slots[CONST_SLOT_LEFT].name == "spear", "estrela ainda não chegou: fica a spear")
up.give("assassin star")
check(Bot.reloadAmmo(up, Bot.getSettings(up)) and up.slots[CONST_SLOT_LEFT].name == "assassin star", "estrela da reposição na mochila: troca a spear")
check(up.bag[#up.bag].name == "spear", "a spear volta para a mochila")
check(not Bot.reloadAmmo(up, Bot.getSettings(up)), "já com a estrela: não mexe")
local upb = pal(50, "bow")
upb.give("arrow"); upb.bag[#upb.bag]:moveToSlot(upb, CONST_SLOT_AMMO)
Hud.apply(upb, "refillList", { { item = "onyx arrow", amount = 100 } })
upb.give("onyx arrow")
check(Bot.reloadAmmo(upb, Bot.getSettings(upb)) and upb.slots[CONST_SLOT_AMMO].name == "onyx arrow", "arco: flecha comum sai, onyx arrow da reposição entra")
local ap = pal(80, "spear")
local apAmmo = ammoOf(ap)
check(apAmmo == "assassin star", "paladino 80 com spear: sugestão é assassin star: " .. tostring(apAmmo))
check(Bot.applyPreset(ap, "dragoes", "attack") and ap.slots[CONST_SLOT_LEFT].name == "assassin star", "aplicar a sugestão: compra a estrela e já equipa no lugar da spear")
local ups = pal(80, "sword")
Hud.apply(ups, "refillList", { { item = "assassin star", amount = 50 } })
ups.give("assassin star")
check(not Bot.reloadAmmo(ups, Bot.getSettings(ups)) and ups.slots[CONST_SLOT_LEFT].name == "sword", "espada na mão: não troca por estrela")
local heavy = pal(30)
heavy.capOz = 1000
Bot.applyPreset(heavy, "dragoes", "attack")
check((Bot.refillTargets(Bot.getSettings(heavy))["royal spear"] or 0) == 20, "spear pesa: pouco cap, menos spear (metade do cap)")
ItemType = prevItemType

-- 6g. wand/rod de loja no assistente (14/12, Thiago) --------------------------------------
do
	CONST_SLOT_LEFT, CONST_SLOT_RIGHT, CONST_SLOT_BACKPACK = 6, 5, 3
	WEAPON_WAND = 6
	local WANDS = {}
	for voc, list in pairs(Gerivia.BotPresets.gear) do
		if type(voc) == "number" then
			for _, e in ipairs(list.items) do WANDS[e.id], WANDS[e.name] = e, e end
		end
	end
	WANDS[16096] = { id = 16096, name = "wand of defiance" }
	WANDS["wand of defiance"] = WANDS[16096]
	local baseItemType = ItemType
	function ItemType(x)
		local e = WANDS[x]
		if e then
			return { getId = function() return e.id end, getName = function() return e.name end,
				getWeight = function() return 1900 end, getWeaponType = function() return WEAPON_WAND end }
		end
		return baseItemType(x)
	end
	local function mage(base, level, vip, opts)
		opts = opts or {}
		local c = newChar(base, level, 30, vip)
		c.bank, c.money = opts.bank or 100000, opts.money or 0
		c.slots = {}
		local function mk(name)
			local it = { name = name }
			function it:getId() return WANDS[self.name].id end
			function it:getName() return self.name end
			function it:moveTo()
				if opts.bagFull then return false end
				for sl, x in pairs(c.slots) do if x == self then c.slots[sl] = nil end end
				c.bag[#c.bag + 1] = self
				return true
			end
			return it
		end
		if opts.hand then c.slots[CONST_SLOT_LEFT] = mk(opts.hand) end
		if opts.bag then c.bag[#c.bag + 1] = mk(opts.bag) end
		function c:getSlotItem(slot)
			if slot == CONST_SLOT_BACKPACK then
				return { getEmptySlots = function() return opts.bagFull and 0 or 5 end }
			end
			return self.slots[slot]
		end
		function c:removeMoneyBank(n)
			local total = self.money + self.bank
			if n > total then return false end
			local fromInv = math.min(self.money, n)
			self.money, self.bank = self.money - fromInv, self.bank - (n - fromInv)
			return true
		end
		function c:removeItem(id)
			for i, x in ipairs(self.bag) do if x:getId() == id then table.remove(self.bag, i) return true end end
			return false
		end
		function c:addItem(id, count, drop, sub, slot)
			if opts.addFails then return nil end
			local it = mk(WANDS[id].name)
			if slot then self.slots[slot] = it else self.bag[#self.bag + 1] = it end
			return it
		end
		return c
	end
	local function gearCheck(c, hunt)
		for _, ck in ipairs(Bot.presetChecks(c, hunt)) do if ck.kind == "gear" then return ck end end
	end
	check(Bot.presetGold(15000) == "15.000" and Bot.presetGold(500) == "500" and Bot.presetGold(1000000) == "1.000.000", "ouro com ponto de milhar")

	-- sorcerer 50 contra dragões (imunes a fogo): nunca wand de fogo
	local s50 = mage(1, 50, true)
	local g = Bot.presetGear(s50, "dragoes")
	check(g and g.item.el ~= "fire" and g.item.level <= 50, "sorcerer 50 em dragões: wand sem fogo: " .. tostring(g and g.item.name))
	check(g and g.item.level >= 37, "sorcerer 50: wand de nível alto: " .. tostring(g and g.item.name))
	local ck = gearCheck(s50, "dragoes")
	check(ck and ck.fix == "gear" and ck.label:find("Comprar e equipar", 1, true) and ck.text:find("Sem wand na mão", 1, true), "VIP sem wand: aviso com botão comprar: " .. tostring(ck and ck.label))
	-- contra monstros que sentem fogo, a de fogo pode ganhar; sempre a de maior pontuação
	local gr = Bot.presetGear(mage(1, 34, true), "rotworms")
	check(gr and gr.item.level <= 34, "sorcerer 34: só wand até o nível dele: " .. tostring(gr and gr.item.name))

	-- sem VIP: só o aviso
	local free = gearCheck(mage(1, 50, false), "dragoes")
	check(free and not free.fix and free.text:find("loja de magias", 1, true), "sem VIP: aviso sem botão, compre na loja")

	-- já com a melhor na mão: nada
	local best = g.item.name
	check(Bot.presetGear(mage(1, 50, true, { hand = best }), "dragoes") == nil, "com a melhor na mão não sugere")
	-- wand fraca na mão: sugere com o ganho
	local weak = mage(1, 50, true, { hand = "wand of vortex" })
	local gw = Bot.presetGear(weak, "dragoes")
	check(gw and gw.current and gw.current.name == "wand of vortex" and gw.gain >= 100, "wand of vortex na mão: sugere a melhor com ganho: " .. tostring(gw and gw.gain))
	local ckw = gearCheck(weak, "dragoes")
	check(ckw and ckw.text:find("bate", 1, true) and ckw.text:find("wand of vortex", 1, true), "texto compara com a da mão: " .. tostring(ckw and ckw.text))
	-- wand de fora da tabela (quest, coins): não mexe
	check(Bot.presetGear(mage(1, 50, true, { hand = "wand of defiance" }), "dragoes") == nil, "wand fora da tabela fica")
	-- nível baixo, knight (fase 2 desligada), monk: nada
	check(Bot.presetGear(mage(1, 5, true), "rotworms") == nil, "sorcerer nível 5: nenhuma wand ainda")
	check(Bot.presetGear(newChar(4, 50, 8, true), "dragoes") == nil, "knight: fase 2 desligada")
	check(Bot.presetGear(newChar(3, 50, 15, true), "dragoes") == nil, "paladino: fase 2 desligada")
	-- druid ganha rod, nunca wand
	local gd = Bot.presetGear(mage(2, 50, true), "dragoes")
	check(gd and gd.item.name:find("rod", 1, true), "druid: rod: " .. tostring(gd and gd.item.name))

	-- compra e equipa: mochila primeiro, depois o banco; a antiga vai para a mochila
	local buyer = mage(1, 50, true, { hand = "wand of vortex", money = 1000, bank = 50000 })
	local price = Bot.presetGear(buyer, "dragoes").item.price
	local ok, msg = Bot.presetGearFix(buyer, "dragoes")
	check(ok and msg:find("Comprou e equipou", 1, true) and msg:find("antiga", 1, true), "VIP compra e equipa: " .. tostring(msg))
	check(buyer.slots[CONST_SLOT_LEFT] and buyer.slots[CONST_SLOT_LEFT].name == best, "a nova fica na mão")
	check(buyer.money == 0 and buyer.bank == 51000 - price, "pagou com a mochila e o resto do banco: " .. buyer.bank)
	check(buyer:getItemCount(3074) == 1, "a wand of vortex foi para a mochila")
	check(Bot.presetGear(buyer, "dragoes") == nil and gearCheck(buyer, "dragoes") == nil, "depois da troca, sem aviso")

	-- sem VIP, sem ouro, mochila cheia, mãos ocupadas, falha ao equipar
	local okF, msgF = Bot.presetGearFix(mage(1, 50, false), "dragoes")
	check(not okF and msgF:find("VIP", 1, true), "sem VIP não compra")
	local poor = mage(1, 50, true, { bank = 100, money = 50 })
	local okP, msgP = Bot.presetGearFix(poor, "dragoes")
	check(not okP and msgP:find("Sem ouro", 1, true) and poor.bank == 100 and not poor.slots[CONST_SLOT_LEFT], "sem ouro: não cobra nem equipa: " .. tostring(msgP))
	local full = mage(1, 50, true, { hand = "wand of vortex", bagFull = true })
	local okB, msgB = Bot.presetGearFix(full, "dragoes")
	check(not okB and msgB:find("Sem espaço", 1, true) and full.bank == 100000, "mochila cheia: não cobra")
	local heavy = mage(1, 50, true)
	heavy.capOz = 5
	local okC, msgC = Bot.presetGearFix(heavy, "dragoes")
	check(not okC and msgC:find("capacidade", 1, true) and heavy.bank == 100000, "sem cap: não cobra: " .. tostring(msgC))
	local busy = mage(1, 50, true)
	busy.slots[CONST_SLOT_LEFT] = { getId = function() return 3412 end, getName = function() return "wooden shield" end }
	busy.slots[CONST_SLOT_RIGHT] = { getId = function() return 3264 end, getName = function() return "sword" end }
	local okH, msgH = Bot.presetGearFix(busy, "dragoes")
	check(not okH and msgH:find("mãos", 1, true) and busy.bank == 100000, "mãos ocupadas: não cobra")
	local fail = mage(1, 50, true, { addFails = true })
	local okA, msgA = Bot.presetGearFix(fail, "dragoes")
	check(not okA and fail.bank == 100000 and msgA:find("ouro voltou", 1, true), "falha ao equipar devolve o ouro: " .. tostring(msgA))

	-- já está na mochila: equipa sem cobrar
	local owner = mage(1, 50, true, { bag = best })
	local cko = gearCheck(owner, "dragoes")
	check(cko and cko.label:find("^Equipar") and cko.text:find("mochila", 1, true), "na mochila: botão Equipar: " .. tostring(cko and cko.label))
	local okO, msgO = Bot.presetGearFix(owner, "dragoes")
	check(okO and owner.bank == 100000 and owner.slots[CONST_SLOT_LEFT].name == best and owner:getItemCount(WANDS[best].id) == 0, "equipa a da mochila sem cobrar: " .. tostring(msgO))

	-- painel: preset_fix gear chama a compra e volta o preset e o aviso
	local sentMsgs, realSend, realState = {}, Hud.send, Hud.sendState
	Hud.send = function(_, m) sentMsgs[#sentMsgs + 1] = m; return true end
	Hud.sendState = function() return true end
	local viaHud = mage(1, 50, true)
	Hud.handle(viaHud, Gerivia.toJson({ a = "preset_fix", hunt = "dragoes", fix = "gear" }))
	local gotAlert, gotPreset = nil, nil
	for _, m in ipairs(sentMsgs) do
		if m.t == "alert" then gotAlert = m end
		if m.t == "preset" then gotPreset = m end
	end
	check(gotAlert and tostring(gotAlert.text):find("Comprou e equipou", 1, true), "painel: preset_fix gear compra e avisa: " .. tostring(gotAlert and gotAlert.text))
	check(gotPreset and gotPreset.hunt == "dragoes", "painel: manda o preset de novo")
	check(viaHud.slots[CONST_SLOT_LEFT] ~= nil, "painel: equipou")
	sentMsgs = {}
	Hud.handle(mage(1, 50, false), Gerivia.toJson({ a = "preset_fix", hunt = "dragoes", fix = "gear" }))
	local gotErr = false
	for _, m in ipairs(sentMsgs) do if m.t == "error" and tostring(m.text):find("VIP", 1, true) then gotErr = true end end
	check(gotErr, "painel: sem VIP volta erro")
	Hud.send, Hud.sendState = realSend, realState
	ItemType = baseItemType
	CONST_SLOT_LEFT, CONST_SLOT_RIGHT, WEAPON_WAND = nil, nil, nil
end

-- 7. todas as hunts x vocações montam um preset sem erro
local hunts = Bot.presetHunts()
check(#hunts >= 50, "lista de hunts com as hunts novas: " .. #hunts)
local lines = {}
for _, hh in ipairs(hunts) do
	local lvl = math.max(8, hh.minLevel + 20)
	for _, base in ipairs({ 1, 2, 3, 4, 9 }) do
		local ml = ({ [1] = 0.45, [2] = 0.45, [3] = 0.15, [4] = 0.05, [9] = 0.12 })[base] * lvl
		local c = newChar(base, lvl, math.floor(ml), true)
		local okP, p = pcall(Bot.preset, c, hh.id)
		check(okP and p, "preset " .. hh.id .. " voc " .. base .. ": " .. tostring(p))
		if okP and p then
			check(#p.heal.healRules >= 1, "preset " .. hh.id .. " voc " .. base .. " tem cura")
			lines[#lines + 1] = string.format("%-28s nv%-4d %-8s cura: %-16s ataque: %s | área: %s | runa: %s", hh.name, lvl, VOC[base][2],
				tostring(p.heal.healSpell), table.concat(p.attack.attackSpells, ", "), p.attack.areaSpell, p.attack.attackRune)
		end
	end
end
if #missing > 0 then
	print("Monstros sem arquivo (fator neutro): " .. table.concat(missing, ", "))
end
if showTable then
	for _, l in ipairs(lines) do
		print(l)
	end
end
print(string.format("%d/%d verificações dos presets passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
