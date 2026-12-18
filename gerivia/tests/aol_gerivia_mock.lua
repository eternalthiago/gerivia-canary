-- Run from repository root: luajit gerivia/tests/aol_gerivia_mock.lua
-- AoL VIP (60034) e AoL Gerivia (60035): protegem tudo na morte como o AoL; com red/black skull perde tudo.
local checks = 0
local function check(v, msg) checks = checks + 1; if not v then error("FALHOU: " .. msg, 2) end end

ITEM_AMULETOFLOSS, ITEM_BAG = 3057, 2853
SKULL_NONE, SKULL_WHITE, SKULL_RED, SKULL_BLACK = 0, 1, 4, 5
CONST_SLOT_HEAD, CONST_SLOT_NECKLACE, CONST_SLOT_BACKPACK, CONST_SLOT_AMMO = 1, 2, 3, 10
logger = { debug = function() end }
configKeys = setmetatable({}, { __index = function(_, k) return k end })
Player = {}
IsRetroPVP = function() return false end
configManager = { getNumber = function() return 0 end, getBoolean = function() return false end }
table.contains = function(t, v) for _, x in ipairs(t) do if x == v then return true end end return false end
dofile("data/libs/systems/blessing.lua")

local function newPlayer(amulet, skull, blessings)
	local slots = { [CONST_SLOT_HEAD] = 3351, [CONST_SLOT_NECKLACE] = amulet, [CONST_SLOT_BACKPACK] = 2854 }
	local p = { slots = slots, dropped = {} }
	local function item(slot)
		local id = slots[slot]
		if not id then return nil end
		return { getId = function() return id end, getName = function() return tostring(id) end,
			isContainer = function() return id == 2854 end,
			moveTo = function() p.dropped[#p.dropped + 1] = id; slots[slot] = nil end }
	end
	function p:getSlotItem(slot) return item(slot) end
	function p:getSkull() return skull or SKULL_NONE end
	function p:getBlessings() return blessings or {} end
	function p:addItem() end
	function p:getStoreInbox() return nil end
	return p
end

for _, id in ipairs({ 60034, 60035, ITEM_AMULETOFLOSS }) do
	for _ = 1, 20 do
		local p = newPlayer(id, SKULL_NONE, {})
		Blessings.PlayerDeath(p, {}, nil)
		check(#p.dropped == 0, id .. " sem bless: não perde nada")
		p = newPlayer(id, SKULL_WHITE, {})
		Blessings.PlayerDeath(p, {}, nil)
		check(#p.dropped == 0, id .. " com white skull: não perde nada")
	end
	local p = newPlayer(id, SKULL_RED, {})
	Blessings.PlayerDeath(p, {}, nil)
	check(#p.dropped == 3 and table.contains(p.dropped, id), id .. " com red skull perde tudo, inclusive o amuleto")
	p = newPlayer(id, SKULL_BLACK, { 1, 2, 3, 4, 5 })
	Blessings.PlayerDeath(p, {}, nil)
	check(#p.dropped == 3 and table.contains(p.dropped, id), id .. " com black skull perde tudo mesmo com bless")
end

-- sem AoL e sem bless: a mochila cai (100%)
local p = newPlayer(3013, SKULL_NONE, {})
Blessings.PlayerDeath(p, {}, nil)
check(table.contains(p.dropped, 2854), "golden amulet não protege: mochila cai")

print("aol_gerivia_mock: " .. checks .. " verificações OK")
