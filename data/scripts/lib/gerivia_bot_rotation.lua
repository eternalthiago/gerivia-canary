-- Gerivia: revezamento de personagens no bot (regras puras, sem API do Canary).
-- O motor fica em data/scripts/gerivia/bot_rotation.lua; o plano em gerivia/docs/revezamento-plano.md.
-- Testes: luajit gerivia/tests/rotation_test.lua data/scripts

Gerivia = Gerivia or {}
Gerivia.RotationRules = Gerivia.RotationRules or {}
local R = Gerivia.RotationRules

R.MAX_STAMINA = 2520 -- 42h
R.GREEN = 2340 -- 39h

-- Stamina de um personagem que está offline desde lastLogout, igual a
-- data/scripts/creaturescripts/player/regenerate_stamina.lua (aplicada no próximo login).
-- isVip: VIP recupera mais rápido (gerivia_stamina.lua, 16/12/2026).
function R.staminaAfterOffline(stamina, lastLogout, now, isVip)
	stamina = tonumber(stamina) or 0
	lastLogout = tonumber(lastLogout) or 0
	if lastLogout == 0 then
		return stamina
	end
	if Gerivia.Stamina and Gerivia.Stamina.regained then
		return math.floor(Gerivia.Stamina.regained(stamina, math.min(now - lastLogout, 86400 * 21), isVip))
	end
	local offline = math.min(now - lastLogout, 86400 * 21) - 600
	if offline < 180 then
		return stamina
	end
	local maxNormal = R.GREEN - math.min(R.GREEN, stamina)
	local regain = offline / 180
	if regain > maxNormal then
		local happy = (offline - maxNormal * 180) / 360
		return math.floor(math.min(R.MAX_STAMINA, math.max(R.GREEN, stamina) + happy))
	end
	return math.floor(stamina + regain)
end

-- Stamina em que a vez acaba: "spend" = gastar N minutos, "floor" = até chegar em N.
function R.turnTarget(slot, stamina)
	if slot.mode == "spend" then
		return math.max(0, stamina - slot.minutes)
	end
	return slot.minutes
end

-- Pode começar a vez? Precisa de pelo menos minAbove minutos acima do alvo.
function R.canTurn(slot, stamina, minAbove)
	return stamina - R.turnTarget(slot, stamina) >= (minAbove or 30)
end

-- Estados de cartão que tiram o personagem da fila até o jogador religar.
R.blockedStates = { dead = true, sold = true }

-- Próxima posição da fila depois de `fromPos` (nil = começar do primeiro).
-- staminaOf(slot) devolve a stamina atual (online ou estimada offline).
-- Devolve slot, nil ou nil, motivo.
function R.nextSlot(slots, fromPos, loop, staminaOf, minAbove, nameOf)
	local n = #slots
	if n == 0 then
		return nil, "fila vazia"
	end
	local startIndex = 1
	if fromPos then
		for i, s in ipairs(slots) do
			if s.position == fromPos then
				startIndex = i + 1
				break
			end
		end
	end
	local tries = loop and n or (n - startIndex + 1)
	for k = 0, tries - 1 do
		local i = startIndex + k
		if i > n then
			if not loop then
				break
			end
			i = ((i - 1) % n) + 1
		end
		local s = slots[i]
		if s.enabled and not R.blockedStates[s.state or ""] and s.ready ~= false then
			local st = staminaOf(s)
			if st and R.canTurn(s, st, minAbove) then
				return s
			end
		end
	end
	return nil, R.noneReason(slots, staminaOf, minAbove, nameOf)
end

local function joinNames(list)
	if #list <= 1 then
		return list[1] or ""
	end
	return table.concat(list, ", ", 1, #list - 1) .. " e " .. list[#list]
end

-- Por que ninguém da fila pode jogar (19/12: antes dizia sempre "sem stamina", mesmo quando os
-- outros estavam fora porque morreram). nameOf(slot) devolve o nome; sem ele, só o motivo geral.
function R.noneReason(slots, staminaOf, minAbove, nameOf)
	local dead, tired, notReady = {}, {}, {}
	for _, s in ipairs(slots) do
		if s.enabled and s.state ~= "sold" then
			local name = nameOf and nameOf(s) or nil
			local st = staminaOf(s)
			if s.state == "dead" then
				dead[#dead + 1] = name or "?"
			elseif s.ready == false then
				notReady[#notReady + 1] = name or "?"
			elseif not (st and R.canTurn(s, st, minAbove)) then
				tired[#tired + 1] = name or "?"
			end
		end
	end
	if not nameOf or (#dead == 0 and #notReady == 0) then
		return "ninguém da fila tem stamina para mais uma vez"
	end
	local parts = {}
	if #dead > 0 then
		parts[#parts + 1] = joinNames(dead) .. (#dead == 1 and " morreu e volta na próxima vez" or " morreram e voltam na próxima vez")
	end
	if #notReady > 0 then
		parts[#parts + 1] = joinNames(notReady) .. " sem cura configurada"
	end
	if #tired > 0 then
		parts[#parts + 1] = joinNames(tired) .. " sem stamina"
	end
	return "ninguém da fila pode jogar agora: " .. table.concat(parts, "; ")
end

-- Quem morreu fica fora só de uma vez (19/12): quando outro personagem começa a vez, os mortos
-- voltam para a fila. Antes ficavam fora até o jogador religar o cartão, e a fila acabava
-- "sem stamina" com eles cheios. Devolve os cartões mudados.
function R.reviveDead(slots, exceptId)
	local changed = {}
	for _, s in ipairs(slots) do
		if s.state == "dead" and s.id ~= exceptId then
			s.state, s.reason = "waiting", ""
			changed[#changed + 1] = s
		end
	end
	return changed
end

-- Motivo de parada do bot -> o que o revezamento faz.
--   "next"  : passa para o próximo (com o motivo no cartão)
--   "pause" : pausa (o jogador mexeu)
--   "stop"  : para tudo
--   "ignore": parada feita pelo próprio revezamento
function R.classifyStop(reason, onDeath)
	if reason == "vez terminou" or reason == "revezamento" then
		return "ignore"
	elseif reason == "morte" then
		return onDeath == "stop" and "stop" or "next", "dead"
	elseif reason == "desligado pelo jogador" or reason == "logout" then
		return "pause"
	elseif reason == "VIP encerrado" or reason == "suspenso pelo servidor" then
		return "stop"
	end
	return "next", "skipped"
end

local function isInt(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge and math.floor(v) == v
end

-- Valida a fila mandada pelo cliente (rot_set). ownChars: { [guid] = true } da conta.
-- validHunt(guid, id) -> true/false para ids de sala privada. Devolve slots ou nil, erro.
function R.validateSlots(list, ownChars, maxSlots, validHunt)
	if type(list) ~= "table" then
		return nil, "Fila inválida."
	end
	if #list > maxSlots then
		return nil, string.format("A fila tem no máximo %d personagens.", maxSlots)
	end
	local seen, out = {}, {}
	for i, e in ipairs(list) do
		if type(e) ~= "table" or not isInt(e.id) or not ownChars[e.id] then
			return nil, "Personagem não é desta conta."
		end
		if seen[e.id] then
			return nil, "Personagem repetido na fila."
		end
		seen[e.id] = true
		local mode = e.mode == nil and "floor" or e.mode
		if mode ~= "spend" and mode ~= "floor" then
			return nil, "Escolha \"Gastar\" ou \"Até\" na stamina."
		end
		local minutes = e.min == nil and (mode == "floor" and R.GREEN or 180) or e.min
		if not isInt(minutes) or minutes % 30 ~= 0 or minutes < 30 or minutes > R.MAX_STAMINA then
			return nil, "Stamina de 30 min a 42h, de 30 em 30 min."
		end
		local hunt = e.hunt == nil and "here" or e.hunt
		if type(hunt) ~= "string" or #hunt > 40 or (hunt ~= "here" and not validHunt(e.id, hunt)) then
			return nil, "Hunt desconhecida."
		end
		out[#out + 1] = { position = i, id = e.id, enabled = e.on ~= false, mode = mode, minutes = minutes, hunt = hunt }
	end
	return out
end

-- Quanto a fila dura, em segundos (estimativa para o painel). Simula as vezes com a
-- recuperação offline dos outros; para em 48 h (a fila com 4+ personagens não acaba).
function R.estimate(slots, staminaNow, loop, minAbove, isVip)
	local st, last = {}, {}
	local active = {}
	for _, s in ipairs(slots) do
		if s.enabled and not R.blockedStates[s.state or ""] and s.ready ~= false then
			active[#active + 1] = s
			st[s.position] = staminaNow[s.position] or 0
			last[s.position] = 0
		end
	end
	if #active == 0 then
		return 0
	end
	local t, limit = 0, 48 * 3600
	local i, idle = 1, 0
	while t < limit and idle < #active do
		local s = active[i]
		local stamina = R.staminaAfterOffline(st[s.position], last[s.position] > 0 and last[s.position] or nil, t, isVip)
		if R.canTurn(s, stamina, minAbove) then
			local target = R.turnTarget(s, stamina)
			t = t + (stamina - target) * 60
			st[s.position], last[s.position] = target, t
			idle = 0
		else
			st[s.position] = stamina
			idle = idle + 1
		end
		i = i + 1
		if i > #active then
			if not loop then
				break
			end
			i = 1
		end
	end
	return math.min(t, limit)
end

return R
