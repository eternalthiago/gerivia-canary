-- Natal: época, presentes no corpo, boost e hunt de época.
local root = arg[1] or "data/scripts"
local checks = 0
local function check(v, m) assert(v, "falhou: " .. m); checks = checks + 1 end
Gerivia = {}
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_private_hunt_config.lua")
local granted, msgs, effects = {}, {}, 0
Gerivia.Boosts = { grant = function(acc, prod, qty, src) granted[#granted + 1] = { acc, prod, qty, src }; return true end }
local players = {}
function Player(id) return players[id] end
MESSAGE_EVENT_ADVANCE, CONST_ME_GIFT_WRAPS = 1, 2
EventCallback = nil
dofile(root .. "/gerivia/natal.lua")
local N = Gerivia.Natal
local function at(m, d) return os.time({ year = 2026, month = m, day = d, hour = 12 }) end
check(N.active(at(12, 14)) and N.active(at(1, 6)) and N.active(at(12, 1)), "Natal de 01/12 a 06/01")
check(not N.active(at(1, 7)) and not N.active(at(11, 30)) and not N.active(at(7, 1)), "fora da época")
local p = { getAccountId = function() return 77 end, getGuid = function() return 9 end, sendTextMessage = function(_, _, t) msgs[#msgs + 1] = t end }
players[5] = p
local function corpse(owner) local c = { items = {} }; function c:getCorpseOwner() return owner end; function c:addItem(id) self.items[#self.items + 1] = id; return true end; return c end
local function monster(master) return { getMaster = function() return master end, getName = function() return "Yeti" end, getPosition = function() return { sendMagicEffect = function() effects = effects + 1 end } end } end
local function seq(list) local i = 0; return function() i = i + 1; return list[i] or 0.99 end end
N.now = at(12, 14)
-- sorteio: 0.001 < chance -> presente; 0.5 -> bundle do meio; 0.9 -> sem boost
local c1 = corpse(5)
check(N.onKill(monster(), c1, seq({ 0.001, 0.5, 0.9 })), "presente cai")
check(c1.items[1] == 6507 and #granted == 0 and msgs[1]:find("Presente de Natal") and not msgs[1]:find("boost"), "embrulho no corpo, sem boost")
local c2 = corpse(5)
check(N.onKill(monster(), c2, seq({ 0.001, 0.0, 0.05 })), "presente com boost")
check(c2.items[1] == 6506 and #granted == 1 and granted[1][1] == 77 and granted[1][2] == "xp_30", "boost xp_30 guardado na conta")
check(msgs[2]:find("boost de XP"), "avisa o boost")
check(not N.onKill(monster(), corpse(5), seq({ 0.5 })), "sem sorte, sem presente")
check(not N.onKill(monster({}), corpse(5), seq({ 0.001, 0.5, 0.9 })), "invocação não dá presente")
check(not N.onKill(monster(), corpse(0), seq({ 0.001, 0.5, 0.9 })), "sem jogador dono, nada")
N.now = at(2, 10)
check(not N.onKill(monster(), corpse(5), seq({ 0.001, 0.5, 0.9 })), "fora da época, nada")
-- frequência: com math.random de verdade fica perto da chance
N.now = at(12, 20)
math.randomseed(42)
local n = 0
for _ = 1, 50000 do if N.roll() then n = n + 1 end end
check(n > 200 and n < 420, "cerca de 1 a cada 170 abates (" .. n .. ")")
-- hunt de época
local yetis
for _, h in ipairs(Gerivia.PrivateHuntConfig.hunts) do if h.id == "natal_yetis" then yetis = h end end
check(yetis and Gerivia.privateHuntAvailable(yetis, at(12, 24)), "Vale dos Yetis aberto no Natal")
check(not Gerivia.privateHuntAvailable(yetis, at(3, 1)), "fechado fora da época")
Gerivia.privateHuntNow = at(3, 1)
for _, h in ipairs(Gerivia.privateHuntsForMenu()) do check(h.id ~= "natal_yetis", "fora da época não aparece no menu") end
Gerivia.privateHuntNow = at(12, 24)
local seen = false
for _, h in ipairs(Gerivia.privateHuntsForMenu()) do if h.id == "natal_yetis" then seen = true end end
check(seen, "no Natal aparece no menu")
print(checks .. " verificações do Natal passaram")
