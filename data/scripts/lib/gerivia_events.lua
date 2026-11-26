-- Gerivia: eventos de hunt (XP e loot em dobro em horários marcados).
-- Lógica pura, testável sem servidor. O que lê o banco, anuncia e aplica os bônus fica em
-- data/scripts/gerivia/events.lua.
--
-- Dois tipos de evento, todos na tabela `gerivia_events`:
--   * semanais: a lista `Weekly` abaixo; o servidor grava as próximas ocorrências no banco
--     ao iniciar e a cada hora, para o site mostrar a agenda.
--   * avulsos: criados pela equipe no painel do site (/admin/eventos).
-- Eventos ao mesmo tempo não somam: vale o maior bônus de XP e o maior bônus de loot.
--
-- xpPercent / lootPercent: bônus em %. 100 = em dobro.
-- No jogo (hunt ativa e bot), o loot extra é uma rolagem a mais de loot por criatura
-- (com 100%, sempre; com 50%, metade das vezes). Na hunt idle, a XP e a chance de loot são
-- multiplicadas pela média do bônus no tempo da hunt que coincidiu com o evento.

Gerivia = Gerivia or {}
Gerivia.Events = Gerivia.Events or {}
local E = Gerivia.Events

E.Config = {
	enabled = true,
	utcOffsetMinutes = -180, -- horários abaixo em Brasília
	warnMinutes = 15, -- aviso no jogo N minutos antes de começar
	scheduleDays = 14, -- quantos dias de eventos semanais ficam gravados à frente (para o site)
	maxBonusPercent = 300, -- teto de segurança para eventos criados no site
	checkSeconds = 60,
}

-- day: 0 = domingo, 1 = segunda ... 6 = sábado. start: "HH:MM" no fuso acima.
-- id: fixo (fica no banco; não renomear depois de publicar).
E.Weekly = {
	{ id = "qua_dobro", name = "Quarta em dobro", day = 3, start = "20:00", hours = 2, xpPercent = 100, lootPercent = 100 },
	{ id = "sab_xp", name = "Sábado de XP em dobro", day = 6, start = "19:00", hours = 4, xpPercent = 100, lootPercent = 0 },
	{ id = "dom_loot", name = "Domingo de loot em dobro", day = 0, start = "14:00", hours = 4, xpPercent = 0, lootPercent = 100 },
}

local DAY = 86400

local function parseStart(s)
	local h, m = tostring(s):match("^(%d+):(%d+)$")
	return (tonumber(h) or 0) * 3600 + (tonumber(m) or 0) * 60
end

-- Ocorrências dos eventos semanais que terminam depois de `from` e começam antes de `to`.
-- Cada uma: { key, name, startsAt, endsAt, xpPercent, lootPercent, source = "weekly" }
function E.weeklyWindows(from, to, list)
	list = list or E.Weekly
	local off = E.Config.utcOffsetMinutes * 60
	local out = {}
	local firstDay = math.floor((from + off) / DAY) - 7
	local lastDay = math.floor((to + off) / DAY)
	for d = firstDay, lastDay do
		local localMidnight = d * DAY -- meia-noite local, contada como se fosse UTC
		local weekday = tonumber(os.date("!%w", localMidnight))
		for _, ev in ipairs(list) do
			if ev.day == weekday then
				local startsAt = localMidnight + parseStart(ev.start) - off
				local endsAt = startsAt + math.floor(ev.hours * 3600)
				if endsAt > from and startsAt < to then
					out[#out + 1] = {
						key = ev.id,
						name = ev.name,
						startsAt = startsAt,
						endsAt = endsAt,
						xpPercent = ev.xpPercent or 0,
						lootPercent = ev.lootPercent or 0,
						source = "weekly",
					}
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return a.startsAt < b.startsAt
	end)
	return out
end

local function clamp(p)
	return math.max(0, math.min(E.Config.maxBonusPercent, math.floor(tonumber(p) or 0)))
end

-- Bônus valendo no instante t: maior XP e maior loot entre os eventos ativos.
function E.activeBonus(windows, t)
	local xp, loot, active = 0, 0, {}
	for _, w in ipairs(windows) do
		if w.startsAt <= t and t < w.endsAt then
			xp = math.max(xp, clamp(w.xpPercent))
			loot = math.max(loot, clamp(w.lootPercent))
			active[#active + 1] = w
		end
	end
	return xp, loot, active
end

-- Média dos bônus no intervalo [from, to): cada trecho vale o maior bônus ativo nele.
-- Retorna xpPercent, lootPercent (com casas decimais) e os segundos com algum evento.
function E.overlapBonus(windows, from, to)
	if not windows or to <= from then
		return 0, 0, 0
	end
	local cuts = { from, to }
	for _, w in ipairs(windows) do
		if w.endsAt > from and w.startsAt < to then
			cuts[#cuts + 1] = math.max(from, w.startsAt)
			cuts[#cuts + 1] = math.min(to, w.endsAt)
		end
	end
	table.sort(cuts)
	local xpSum, lootSum, covered = 0, 0, 0
	for i = 1, #cuts - 1 do
		local a, b = cuts[i], cuts[i + 1]
		if b > a then
			local xp, loot = E.activeBonus(windows, a)
			xpSum = xpSum + xp * (b - a)
			lootSum = lootSum + loot * (b - a)
			if xp > 0 or loot > 0 then
				covered = covered + (b - a)
			end
		end
	end
	local total = to - from
	return xpSum / total, lootSum / total, covered
end

-- Rolagens extras de loot para um bônus em %: 100 -> 1, 150 -> 1 e mais 1 com 50%.
function E.extraLootRolls(lootPercent, random)
	random = random or math.random
	local extra = clamp(lootPercent) / 100
	local rolls = math.floor(extra)
	if random() < extra - rolls then
		rolls = rolls + 1
	end
	return rolls
end

-- Texto curto do bônus: "XP e loot em dobro", "+50% de XP" ...
function E.bonusText(xp, loot)
	local function one(p, what)
		if p == 100 then
			return what .. " em dobro"
		end
		return string.format("+%d%% de %s", p, what)
	end
	xp, loot = math.floor(xp or 0), math.floor(loot or 0)
	if xp > 0 and xp == loot then
		return xp == 100 and "XP e loot em dobro" or string.format("+%d%% de XP e loot", xp)
	end
	local parts = {}
	if xp > 0 then
		parts[#parts + 1] = one(xp, "XP")
	end
	if loot > 0 then
		parts[#parts + 1] = one(loot, "loot")
	end
	return table.concat(parts, " e ")
end

-- "qua 20:00" no fuso configurado.
local WEEKDAYS = { "dom", "seg", "ter", "qua", "qui", "sex", "sáb" }
function E.localTime(t, withDay)
	local lt = t + E.Config.utcOffsetMinutes * 60
	local hm = os.date("!%H:%M", lt)
	if withDay then
		return WEEKDAYS[tonumber(os.date("!%w", lt)) + 1] .. " " .. os.date("!%d/%m", lt) .. " " .. hm
	end
	return hm
end

return E
