-- Gerivia: regras puras da conexão segura (sem API do Canary; testadas em
-- gerivia/tests/connection_guard_test.lua). Quem aplica é gerivia/connection_guard.lua.
--
-- Celular em segundo plano: o navegador congela o jogo e o cliente para de responder ao ping
-- do servidor. Antes, em 10 s o Canary tirava o alvo (o bot não conseguia matar o monstro e
-- o personagem apanhava parado) e em 60 s fora de combate expulsava o personagem.
-- Agora, enquanto a conexão está caída:
--   * com bot ligado: o bot continua caçando até `botMinutes`;
--   * em combate sem bot: o modo defesa cura e revida no lugar, sem andar;
--   * fora de combate e sem bot: o personagem espera o cliente por `idleAfterSeconds` e então
--     entra sozinho na hunt idle (`autoIdle`), para seguir caçando sem o celular.
-- Se a hunt idle não puder começar (stamina, ouro, limite da conta), vale o antigo: espera até
-- `graceSeconds` e o Canary tira do jogo assim que a luta acabar.

Gerivia = Gerivia or {}
local R = {}
Gerivia.ConnectionRules = R

-- c: config; info: { lostMs, hasClient, inFight, botActive, defenseActive, lostAt, calmSince, idleFailed, hadBot }; t: agora (s)
-- Devolve { lost, lostAt, keep, stopBot, startDefense, stopDefense, calmSince, back, goIdle, giveUp }
function R.decide(c, info, t)
	local out = {}
	local lost = not info.hasClient or (info.lostMs or 0) >= c.lostAfterMs
	out.lost = lost
	if not lost then
		out.back = info.lostAt ~= nil
		out.stopDefense = info.defenseActive or nil
		out.keep = true -- segura desde já: os primeiros segundos sem resposta não tiram o alvo
		return out
	end
	local lostAt = info.lostAt or (t - math.floor((info.lostMs or 0) / 1000))
	out.lostAt = lostAt
	local lostFor = t - lostAt
	local bot = info.botActive and not info.defenseActive
	if bot and lostFor >= c.botMinutes * 60 then
		out.stopBot = true
		bot = false
	end
	local defense = info.defenseActive
	if not bot and not defense and info.inFight and c.defense then
		out.startDefense = true
		defense = true
	elseif defense and not info.inFight then
		out.calmSince = info.calmSince or t
		if t - out.calmSince >= c.calmSeconds then
			out.stopDefense = true
			defense = false
			out.calmSince = nil
		end
	end
	local autoIdle = c.autoIdle and not info.idleFailed
	if autoIdle and not bot and not defense and not info.inFight and lostFor >= (c.idleAfterSeconds or 120) then
		out.goIdle = true
	end
	out.keep = bot or defense or autoIdle or lostFor < c.graceSeconds
	-- 11/12 (Thiago): sem bot, ninguém fica segurado para sempre. Antes, quem caía em combate ficava
	-- no modo defesa enquanto a luta durasse (horas, contando como online). Passou de `noBotMinutes`
	-- (contados depois do bot, se ele estava ligado): desliga a defesa e solta para o Canary tirar.
	local hadBot = info.hadBot or (info.botActive and not info.defenseActive)
	local limit = ((hadBot and c.botMinutes or 0) + (c.noBotMinutes or 15)) * 60
	if not bot and lostFor >= limit then
		out.startDefense = nil
		out.goIdle = nil
		out.stopDefense = info.defenseActive or nil
		out.keep = false
		out.giveUp = true
	end
	return out
end

-- A hunt idle automática recusou só porque o personagem está em combate (idle_hunt.lua): isso
-- passa sozinho, então a conexão segura tenta de novo em vez de desistir e tirar do jogo.
function R.idleRetryLater(why)
	return type(why) == "string" and why:find("^Em combate") ~= nil
end

function R.duration(seconds)
	seconds = math.max(0, math.floor(seconds))
	if seconds < 60 then
		return seconds .. " s"
	end
	local m, s = math.floor(seconds / 60), seconds % 60
	if m < 60 then
		return s > 0 and string.format("%d min %d s", m, s) or (m .. " min")
	end
	return string.format("%d h %d min", math.floor(m / 60), m % 60)
end

-- Melhor poção da mochila que o personagem pode usar (a que mais cura).
-- list: cfg().healthPotions ou manaPotions; usable(name) -> true se tem e pode usar.
function R.bestPotion(list, usable)
	local best, bestAmount = "", -1
	for name, range in pairs(list or {}) do
		local amount = (range[1] + range[2]) / 2
		if amount > bestAmount and usable(name) then
			best, bestAmount = name, amount
		end
	end
	return best
end

return R
