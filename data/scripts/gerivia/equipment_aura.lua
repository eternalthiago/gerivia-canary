-- Aura dourada de quem veste o set Gerivia completo (cabeça, corpo, pernas e pés).
-- O cliente web desenha o shader 'Outfit - Gerivia Aura' (game_gerivia_brilho); o cliente de PC ignora.
local E = Gerivia.Equipment

local function update(cid)
	local player = Player(cid)
	if player then E.updateAura(player) end
end

-- O callback roda também na checagem antes de equipar: confere os slots logo depois.
local inventory = EventCallback("GeriviaEquipmentAura")
function inventory.playerOnInventoryUpdate(player, item, slot, equip)
	if not item or not E.itemProduct(item:getId()) then return end
	addEvent(update, 0, player:getId())
end
inventory:register()

local login = CreatureEvent("GeriviaEquipmentAuraLogin")
function login.onLogin(player)
	addEvent(update, 1000, player:getId())
	return true
end
login:register()
