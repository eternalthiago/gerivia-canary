-- Gerivia: boosts (produtos da loja e prêmios das conquistas).
-- Lista de produtos e regras puras (testáveis sem servidor). O que lê o banco,
-- ativa e aplica o efeito fica em data/scripts/gerivia/boosts.lua.
--
-- Cada boost comprado ou ganho vira uma linha em gerivia_boosts (por CONTA) e fica
-- guardado até o jogador usar num personagem pelo !menu > Boosts.
--
-- Tipos (kind):
--   xp       +pct% de XP na hunt ativa e no bot, por `seconds` de tempo ONLINE
--   loot     pct% de chance de uma rolagem extra de loot por criatura, por `seconds` online
--   combo    xp e loot juntos
--   idle     a próxima hunt idle rende +pct% de XP, ouro e itens
--   bot      +`minutes` de bot além do limite diário (não expira)
--   stamina  +`minutes` de stamina (até o máximo de 42 h)
-- O tempo de xp/loot só corre com o personagem online (o bot conta como online).
-- Ativar de novo o mesmo tipo soma o tempo.

Gerivia = Gerivia or {}
Gerivia.Boosts = Gerivia.Boosts or {}
local B = Gerivia.Boosts

B.Config = {
	enabled = true,
	maxStamina = 2520, -- 42 h em minutos (máximo do Canary)
	saveEverySeconds = 60, -- grava o tempo restante dos boosts ativos (para não perder se o servidor cair)
}

B.Products = {
	{ id = "xp_60", kind = "xp", pct = 50, seconds = 3600, name = "Boost de XP +50% (1 h)" },
	{ id = "xp_30", kind = "xp", pct = 50, seconds = 1800, name = "Boost de XP +50% (30 min)" },
	{ id = "xp_90", kind = "xp", pct = 50, seconds = 5400, name = "Boost de XP +50% (1h30)" },
	{ id = "xp_180", kind = "xp", pct = 50, seconds = 10800, name = "Boost de XP +50% (3 h)" },
	{ id = "loot_60", kind = "loot", pct = 30, seconds = 3600, name = "Boost de loot +30% (1 h)" },
	{ id = "loot_30", kind = "loot", pct = 30, seconds = 1800, name = "Boost de loot +30% (30 min)" },
	{ id = "loot_90", kind = "loot", pct = 30, seconds = 5400, name = "Boost de loot +30% (1h30)" },
	{ id = "loot_180", kind = "loot", pct = 30, seconds = 10800, name = "Boost de loot +30% (3 h)" },
	{ id = "combo_90", kind = "combo", pct = 50, lootPct = 30, seconds = 5400, name = "Combo XP +50% e loot +30% (1h30)" },
	{ id = "combo_120", kind = "combo", pct = 50, lootPct = 30, seconds = 7200, name = "Combo XP +50% e loot +30% (2 h)" },
	{ id = "combo_180", kind = "combo", pct = 50, lootPct = 30, seconds = 10800, name = "Combo XP +50% e loot +30% (3 h)" },
	{ id = "idle_25", kind = "idle", pct = 25, name = "Hunt idle turbinada (+25%)" },
	{ id = "bot_120", kind = "bot", minutes = 120, name = "Bot +2 h" },
	{ id = "stamina_120", kind = "stamina", minutes = 120, name = "Stamina +2 h" },
}

function B.product(id)
	for _, p in ipairs(B.Products) do
		if p.id == id then
			return p
		end
	end
	return nil
end

function B.describe(p)
	if p.kind == "xp" then
		return string.format("+%d%% de XP na hunt ativa e no bot por %s online.", p.pct, B.durationText(p.seconds))
	elseif p.kind == "loot" then
		return string.format("%d%% de chance de loot extra em cada criatura por %s online.", p.pct, B.durationText(p.seconds))
	elseif p.kind == "combo" then
		return string.format("+%d%% de XP e %d%% de chance de loot extra por %s online.", p.pct, p.lootPct, B.durationText(p.seconds))
	elseif p.kind == "idle" then
		return string.format("A próxima hunt idle rende +%d%% de XP, ouro e itens.", p.pct)
	elseif p.kind == "bot" then
		return string.format("+%s de bot além do limite diário. Não expira.", B.durationText(p.minutes * 60))
	elseif p.kind == "stamina" then
		return string.format("Recupera %s de stamina na hora.", B.durationText(p.minutes * 60))
	end
	return ""
end

function B.durationText(seconds)
	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	if h > 0 and m > 0 then
		return string.format("%dh%02d", h, m)
	elseif h > 0 then
		return string.format("%d h", h)
	end
	return string.format("%d min", m)
end

-- Efeitos com tempo (xp e loot). state = { xp = { untilTs, pct }, loot = { untilTs, pct } }
-- Ativar soma o tempo ao que ainda resta; o percentual fica o maior.
function B.applyTimed(state, kind, pct, seconds, now)
	local cur = state[kind] or { untilTs = 0, pct = 0 }
	local base = math.max(cur.untilTs, now)
	state[kind] = { untilTs = base + seconds, pct = math.max(cur.pct, pct) }
	return state[kind]
end

-- Quantos minutos de bot sobram, juntando o limite diário e as horas extras.
-- Devolve: minutos totais
function B.botMinutesLeft(dailyLimitMinutes, usedTodaySeconds, extraSeconds)
	return (math.max(0, dailyLimitMinutes * 60 - usedTodaySeconds) + math.max(0, extraSeconds)) / 60
end

-- Ao somar uso do bot: o que passar do limite diário sai das horas extras.
-- Devolve o novo saldo de horas extras (segundos).
function B.consumeBotExtra(dailyLimitMinutes, usedBefore, seconds, extraSeconds)
	local limit = dailyLimitMinutes * 60
	local over = math.max(0, usedBefore + seconds - math.max(usedBefore, limit))
	return math.max(0, extraSeconds - over)
end
