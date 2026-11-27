-- Teste das magias liberadas por nível (auto_spells.lua).
-- Uso: luajit gerivia/tests/auto_spells_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
MESSAGE_EVENT_ADVANCE, SKILL_LEVEL = 1, 8
local events = {}
function CreatureEvent(n)
	local e = { n = n }
	function e:register()
		events[self.n] = self
	end
	return e
end
local SPELLS = {
	["Light Healing"] = { level = 8, voc = { "Sorcerer", "Master Sorcerer", "Druid", "Elder Druid", "Knight", "Elite Knight" } },
	["Energy Strike"] = { level = 12, voc = { "Sorcerer", "Master Sorcerer", "Druid", "Elder Druid" } },
	["Brutal Strike"] = { level = 16, voc = { "Knight", "Elite Knight" } },
	["Intense Healing"] = { level = 20, voc = { "Sorcerer", "Master Sorcerer", "Knight", "Elite Knight" } },
	["Avatar of Steel"] = { level = 300, voc = { "Knight", "Elite Knight" }, needLearn = true },
	["Fierce Berserk"] = { level = 90, voc = { "Knight", "Elite Knight" } },
}
function Spell(name)
	local d = SPELLS[name]
	if not d then
		return nil
	end
	return {
		level = function()
			return d.level
		end,
		needLearn = function()
			return d.needLearn == true
		end,
		vocation = function()
			local t = {}
			for i, v in ipairs(d.voc) do
				t[tostring(i)] = v
			end
			return t
		end,
	}
end
local function newPlayer(voc, level)
	local p = { learned = {}, msgs = {}, level = level }
	function p:getLevel()
		return self.level
	end
	function p:getVocation()
		return { getName = function()
			return voc
		end }
	end
	function p:learnSpell(n)
		self.learned[n] = true
	end
	function p:hasLearnedSpell(n)
		return self.learned[n] == true
	end
	function p:sendTextMessage(_, m)
		self.msgs[#self.msgs + 1] = m
	end
	function p:registerEvent() end
	return p
end
local fails = 0
local function check(c, msg)
	print((c and "ok   " or "FALHA") .. " " .. msg)
	if not c then
		fails = fails + 1
	end
end

dofile(root .. "/gerivia/auto_spells.lua")
local A = Gerivia.AutoSpells
check(#A.names > 100, "lista de magias carregada (" .. #A.names .. ")")
for _, n in ipairs({ "Light Healing", "Brutal Strike", "Energy Strike", "Intense Healing" }) do
	local found = false
	for _, m in ipairs(A.names) do
		found = found or m == n
	end
	check(found, "lista contém " .. n)
end

local k = newPlayer("Elite Knight", 15)
events.GeriviaAutoSpellsLogin.onLogin(k)
check(k.learned["Light Healing"], "knight nível 15 aprende Light Healing ao logar")
check(not k.learned["Brutal Strike"], "knight nível 15 ainda não tem Brutal Strike (16)")
check(not k.learned["Energy Strike"], "knight não aprende magia de sorcerer")
check(#k.msgs == 1, "avisa o jogador no login")
k.level = 20
events.GeriviaAutoSpellsAdvance.onAdvance(k, SKILL_LEVEL, 15, 20)
check(k.learned["Brutal Strike"] and k.learned["Intense Healing"], "ao subir para 20 libera Brutal Strike e Intense Healing")
check(k.msgs[2] and k.msgs[2]:find("Brutal Strike"), "avisa quais magias foram liberadas")
events.GeriviaAutoSpellsAdvance.onAdvance(k, 1, 10, 11)
check(#k.msgs == 2, "skill que não é nível não ensina nem avisa")
k.level = 400
A.teach(k)
check(k.learned["Fierce Berserk"], "nível alto libera Fierce Berserk")
check(not k.learned["Avatar of Steel"], "magia da Wheel (needLearn) não é liberada")
local before = #k.msgs
events.GeriviaAutoSpellsLogin.onLogin(k)
check(#k.msgs == before, "login sem magia nova não manda aviso")

print(fails == 0 and "TUDO OK" or (fails .. " falha(s)"))
os.exit(fails == 0 and 0 or 1)
