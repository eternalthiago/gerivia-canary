-- Gerivia: stamina recuperada fora do jogo (16/12/2026, pedido do Thiago: VIP recupera 1 para 1).
-- A conta é a do Canary (regenerate_stamina.lua): os primeiros 10 min fora não contam; até 39 h
-- (2340 min) volta 1 min de stamina a cada `normal` segundos fora; a faixa verde (até 42 h) volta
-- na metade do ritmo. Sem VIP: 180 s (igual ao Tibia). VIP: Gerivia.Config.stamina.vipSeconds.
-- Usada no login (regenerate_stamina.lua) e quando o app mexe num personagem fora do jogo
-- (idle_remote.lua / app_remote.lua), para os dois contarem igual.

Gerivia = Gerivia or {}
Gerivia.Stamina = Gerivia.Stamina or {}
local S = Gerivia.Stamina

S.NORMAL_MAX = 2340
S.MAX = 2520
S.GRACE = 600

local function cfg()
	return (Gerivia.Config and Gerivia.Config.stamina) or {}
end

-- segundos fora do jogo para 1 min de stamina (até 39 h)
function S.secondsPerMinute(isVip)
	local c = cfg()
	if isVip then
		return tonumber(c.vipSeconds) or 180
	end
	return tonumber(c.normalSeconds) or 180
end

-- Regra pura (testada sem o Canary): stamina em minutos depois de `offlineSeconds` fora.
function S.regained(stamina, offlineSeconds, isVip)
	local offline = (offlineSeconds or 0) - S.GRACE
	local per = S.secondsPerMinute(isVip)
	if offline < per then
		return stamina
	end
	local maxNormal = S.NORMAL_MAX - math.min(S.NORMAL_MAX, stamina)
	local regain = offline / per
	if regain > maxNormal then
		local happy = (offline - maxNormal * per) / (per * 2)
		return math.min(S.MAX, math.max(S.NORMAL_MAX, stamina) + happy)
	end
	return stamina + regain
end

-- Aplica no personagem o tempo fora desde o último logout até nowTs.
function S.regenOffline(player, nowTs)
	if configManager and configKeys and not configManager.getBoolean(configKeys.STAMINA_SYSTEM) then
		return
	end
	local lastLogout = player:getLastLogout()
	local offline = lastLogout ~= 0 and math.min((nowTs or os.time()) - lastLogout, 86400 * 21) or 0
	local isVip = player.isVip and player:isVip() or false
	local before = player:getStamina()
	local after = math.floor(S.regained(before, offline, isVip))
	if after ~= before then
		player:setStamina(after)
	end
end
