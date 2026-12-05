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
for _, dir in ipairs({ "attack", "healing", "support" }) do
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
	local p = io.popen("grep -rl 'createMonsterType(\"" .. name .. "\")' " .. datapack .. " 2>/dev/null | head -1")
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
	local mt = {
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
	function p:getMaxMana() return 1000 end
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
check(pr.heal.healSpell == "exura vita", "druid 120 cura com exura vita: " .. tostring(pr.heal.healSpell))
check(pr.attack.attackSpells[1] == "exori max frigo", "druid contra dragão: 1ª magia exori max frigo: " .. tostring(pr.attack.attackSpells[1]))
check(not has(pr.attack.attackSpells, "exori max tera") and not has(pr.attack.attackSpells, "exori flam"), "druid contra dragão sem terra nem fogo")
check(pr.attack.areaSpell == "exevo gran mas frigo", "área de gelo contra dragões: " .. tostring(pr.attack.areaSpell))
check(pr.heal.manaPotion ~= "ultimate mana potion" and pr.heal.manaPotion == "great mana potion", "druid 120 usa great mana potion")
check(pr.attack.attackRune == "sudden death rune", "druid ML 70 usa SD: " .. tostring(pr.attack.attackRune))

-- 2. knight: cura por magia + poção, sem runa, área com 2 monstros
local knight = newChar(4, 100, 9, true)
local pk = Bot.preset(knight, "minotauros")
check(pk.heal.healSpell == "exura gran ico", "knight 100 cura com exura gran ico")
check(pk.heal.healPotion == "great health potion", "knight 100 com great health potion: " .. tostring(pk.heal.healPotion))
check(pk.attack.attackRune == "", "knight sem runa")
check(pk.attack.areaMinMonsters == 2, "knight usa área com 2 monstros")
check(pk.heal.healRules[1].kind == "health" and pk.heal.healRules[2].kind == "spell", "poção de vida (mais baixa) antes da magia na lista de regras")

-- 3. hunt puxada: cura mais cedo e modo balanceado
local low = newChar(4, 40, 5, true)
local hard = Bot.preset(low, "ciclopes")
check(hard.hard and hard.attack.fightMode == "balanced", "hunt puxada = balanceado")
check(hard.heal.healSpellAt > pk.heal.healSpellAt or hard.heal.healSpellAt == 90, "hunt puxada cura mais cedo")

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
check(s.healRules ~= "" and s.healSpell == "exura vita", "cura gravada")
check(s.areaSpell == "exevo gran mas frigo" and s.fightMode ~= "", "área e modo gravados")
local ok2 = Bot.applyPreset(druid, "dragoes", "nada")
check(not ok2, "parte inválida recusada")
check(Bot.preset(druid, "nao-existe") ~= nil, "hunt desconhecida cai na sugerida")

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
