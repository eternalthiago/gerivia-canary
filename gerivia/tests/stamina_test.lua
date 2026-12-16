-- Teste da stamina fora do jogo (gerivia_stamina.lua). Uso:
--   luajit gerivia/tests/stamina_test.lua data/scripts
local root = arg[1] or "data/scripts"
dofile(root .. "/lib/gerivia_config.lua")
dofile(root .. "/lib/gerivia_stamina.lua")
local S = Gerivia.Stamina
local fails, n = 0, 0
local function eq(name, got, want)
	n = n + 1
	if math.abs(got - want) > 1e-6 then
		fails = fails + 1
		print(string.format("FALHOU %s: %s ~= %s", name, tostring(got), tostring(want)))
	end
end

local H = 3600
-- sem VIP: igual ao Canary/Tibia (1 para 3, 10 min de carência)
eq("normal 23h", S.regained(6, 23 * H, false), 6 + (23 * H - 600) / 180)
eq("normal <13min", S.regained(100, 600 + 179, false), 100)
eq("normal faixa verde", S.regained(2340, 600 + 360 * 10, false), 2350)
eq("normal teto", S.regained(0, 21 * 86400, false), 2520)
-- VIP: 1 para 1
eq("vip 23h", S.regained(6, 23 * H, true), 6 + (23 * H - 600) / 60)
eq("vip 1h", S.regained(1000, H, true), 1000 + 50)
eq("vip carência", S.regained(100, 600 + 59, true), 100)
eq("vip passa de 39h para a verde", S.regained(2300, 600 + 40 * 60 + 120 * 10, true), 2350)
eq("vip teto", S.regained(0, 3 * 86400, true), 2520)
eq("vip já cheio", S.regained(2520, 10 * H, true), 2520)

-- regenOffline no personagem (sem configManager no teste)
local stamina = 6
local fake = {
	getLastLogout = function() return 1000 end,
	isVip = function() return true end,
	getStamina = function() return stamina end,
	setStamina = function(_, v) stamina = v end,
}
S.regenOffline(fake, 1000 + 2 * H)
eq("regenOffline vip 2h", stamina, 6 + 110)
fake.isVip = function() return false end
stamina = 6
S.regenOffline(fake, 1000 + 2 * H)
eq("regenOffline normal 2h", stamina, 6 + 36)
fake.getLastLogout = function() return 0 end
stamina = 6
S.regenOffline(fake, 1000 + 2 * H)
eq("regenOffline sem logout", stamina, 6)

-- revezamento do bot: a estimativa usa a mesma regra
dofile(root .. "/lib/gerivia_bot_rotation.lua")
local R = Gerivia.RotationRules
eq("revezamento vip 2h", R.staminaAfterOffline(100, 1000, 1000 + 2 * H, true), 210)
eq("revezamento normal 2h", R.staminaAfterOffline(100, 1000, 1000 + 2 * H, false), 136)
eq("revezamento sem logout", R.staminaAfterOffline(100, 0, 1000 + 2 * H, true), 100)

print(string.format("stamina_test: %d/%d ok", n - fails, n))
os.exit(fails == 0 and 0 or 1)
