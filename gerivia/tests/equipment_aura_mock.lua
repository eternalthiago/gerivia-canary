-- Aura do set Gerivia: liga só com cabeça, corpo, pernas e pés Gerivia; não apaga shader de outro sistema.
local root = arg[1] or 'data/scripts'
CONST_SLOT_HEAD, CONST_SLOT_ARMOR, CONST_SLOT_LEGS, CONST_SLOT_FEET = 1, 4, 7, 8
dofile(root .. '/lib/gerivia_equipment_catalog.lua')
dofile(root .. '/lib/gerivia_equipment.lua')
local E = Gerivia.Equipment
local checks = 0
local function check(v, m) assert(v, m); checks = checks + 1 end

local function player(slots, shader)
	local p = {slots = slots, shader = shader or '', sent = 0}
	function p:getSlotItem(s) local id = self.slots[s]; return id and {getId = function() return id end} or nil end
	function p:getShader() return self.shader end
	function p:setShader(n) self.shader = n; self.sent = self.sent + 1 end
	return p
end

-- set de knight Gerivia: elmo 60025, armadura 60005, calça 60027, botas 60001
local full = {[1] = 60025, [4] = 60005, [7] = 60027, [8] = 60001}
local p = player(full)
check(E.hasFullGeriviaSet(p), 'set completo Gerivia')
check(E.updateAura(p) and p.shader == E.auraShader, 'liga a aura')
E.updateAura(p)
check(p.sent == 1, 'não reenvia se já está ligada')

-- tirar as botas desliga
p.slots[8] = nil
check(not E.updateAura(p) and p.shader == '', 'desliga sem as botas')

-- peça VIP no lugar não conta
p.slots[8] = 60000
check(not E.hasFullGeriviaSet(p), 'bota VIP não completa o set')

-- mago: chapéu 60029, manto 60021, saia 60031, botas 60001
check(E.hasFullGeriviaSet(player({[1] = 60029, [4] = 60021, [7] = 60031, [8] = 60001})), 'set de mago')
-- monk: elmo 60025, oyoroi 60023, calça 60027, botas 60001
check(E.hasFullGeriviaSet(player({[1] = 60025, [4] = 60023, [7] = 60027, [8] = 60001})), 'set de monk')

-- shader de outro sistema fica
local other = player({}, 'Outfit - Rainbow')
E.updateAura(other)
check(other.shader == 'Outfit - Rainbow' and other.sent == 0, 'não apaga outro shader')

-- todos os itens Gerivia (ímpares) são da linha Gerivia; os VIP (pares) não
for id = 60000, 60031 do
	check(E.isGeriviaTier(id) == (id % 2 == 1), 'linha do item ' .. id)
end
print(('equipment_aura_mock: %d/%d'):format(checks, checks))
