-- Gerivia: premiações (melhores do dia, da semana e marcos a cada 100 níveis).
-- Categorias, prêmios e regras de classificação (lógica pura, testável sem servidor).
-- O que lê o banco, fecha os períodos e entrega fica em data/scripts/gerivia/awards.lua.
--
-- Como apura:
--   À 00:00 de Brasília (Gerivia.Missions.Config.dayUtcOffsetMinutes) o servidor tira uma foto
--   de nível, XP e skills de todos os personagens (gerivia_award_snapshots). Ganho do dia = foto
--   de hoje menos a de ontem; ganho da semana = foto da segunda seguinte menos a primeira da semana.
--   Abates, tasks, lucro e horas de hunt vêm das tabelas que já existem (missões, tasks, bot, idle).
--   O bot conta. Equipe (group_id > maxPublicGroupId) e contas em gerivia_award_excluded ficam fora.
--
-- Prêmios: boosts guardados na conta (sem gold, para não inflar a economia) e título por um tempo.

Gerivia = Gerivia or {}
Gerivia.Awards = Gerivia.Awards or {}
local W = Gerivia.Awards

W.Config = {
	enabled = true,
	maxPublicGroupId = 1, -- GMs e tutores ficam fora
	-- Contas fora da apuração (personagens de teste). Produção: conta 3 (Teste Gerivia, Sorcerer Gerivia).
	-- Também dá para incluir uma conta sem deploy: INSERT INTO gerivia_award_excluded (account_id) VALUES (...).
	excludedAccountIds = { 3 },
	places = 3, -- guarda o pódio (o prêmio vai só para o 1º)
	dailyTitleSeconds = 24 * 3600,
	weeklyTitleSeconds = 7 * 24 * 3600,
	survivorMinSeconds = 3600, -- sobrevivente: pelo menos 1 h de hunt no dia
	rookieDays = 7, -- novato: personagem visto pela primeira vez nos últimos N dias
	keepSnapshotDays = 15,
	checkSeconds = 60, -- de quanto em quanto tempo confere se o dia virou
	-- Caçador do dia: um vencedor por faixa de nível (nível no começo do dia).
	hunterBands = {
		{ id = "1", min = 1, max = 99, name = "nível 1-99" },
		{ id = "100", min = 100, max = 199, name = "nível 100-199" },
		{ id = "200", min = 200, max = 299, name = "nível 200-299" },
		{ id = "300", min = 300, max = nil, name = "nível 300+" },
	},
}

-- Categorias. metric: campo do quadro de ganhos (W.emptyGains). prize: boost guardado.
W.Daily = {
	{ id = "hunter", title = "Caçador do dia", metric = "xp", unit = "XP", prize = "xp_60", banded = true, description = "Mais XP no dia." },
	{ id = "profit", title = "Mais lucro do dia", metric = "profit", unit = "gp", prize = "loot_60", description = "Loot menos supplies (bot e hunt idle; mercado não conta)." },
	{ id = "killer", title = "Matador do dia", metric = "kills", unit = "abates", prize = "xp_60", description = "Mais monstros derrotados." },
	{ id = "tasks", title = "Task master", metric = "tasks", unit = "tasks", prize = "loot_60", description = "Mais tasks de caça resgatadas." },
	{ id = "survivor", title = "Sobrevivente", metric = "huntSeconds", unit = "h", prize = "xp_60", description = "Mais horas de hunt sem morrer.", needsNoDeath = true },
	{ id = "rookie", title = "Novato do dia", metric = "xp", unit = "XP", prize = "xp_60", description = "Mais XP entre os personagens criados na semana.", rookieOnly = true },
}

W.Weekly = {
	{ id = "level", title = "Top level da semana", metric = "levels", tiebreak = "xp", unit = "níveis", prize = "combo_180" },
	{ id = "magic", title = "Top magic level", metric = "magic", unit = "níveis", prize = "combo_180" },
	{ id = "sword", title = "Top espada", metric = "sword", unit = "níveis", prize = "combo_180" },
	{ id = "axe", title = "Top machado", metric = "axe", unit = "níveis", prize = "combo_180" },
	{ id = "club", title = "Top clava", metric = "club", unit = "níveis", prize = "combo_180" },
	{ id = "distance", title = "Top distância", metric = "distance", unit = "níveis", prize = "combo_180" },
	{ id = "shielding", title = "Top defesa", metric = "shielding", unit = "níveis", prize = "combo_180" },
	{ id = "fist", title = "Top punho", metric = "fist", unit = "níveis", prize = "combo_180" },
}

-- Marcos a cada 100 níveis: baú no inbox, boost, conquista com título e anúncio.
W.Milestone = {
	every = 100,
	boost = "combo_120",
	-- Supplies do baú por marco (o último vale para os seguintes).
	supplies = {
		[100] = { { "strong health potion", 50 }, { "strong mana potion", 50 } },
		[200] = { { "great health potion", 50 }, { "great mana potion", 50 } },
		[300] = { { "ultimate health potion", 50 }, { "ultimate mana potion", 50 }, { "great spirit potion", 25 } },
	},
	-- caixa de presente (container de 5). Pelo id: há 4 itens chamados "present" e o 906 não é container.
	chestItemId = 2856,
	-- Outfit/addon exclusivo por marco (opcional): [nível] = { male = looktype, female = looktype, addons = 0..3, name = "..." }
	outfits = {},
}

function W.milestoneTitle(level)
	local titles = Gerivia.Achievements and Gerivia.Achievements.LevelTitles or {}
	return titles[level] or string.format("Marco %d", level)
end

-- Marcos cruzados ao passar de oldLevel para newLevel (ex.: 99 -> 201 = { 100, 200 }).
function W.milestonesCrossed(oldLevel, newLevel)
	local out, every = {}, W.Milestone.every
	if not oldLevel or not newLevel or newLevel <= oldLevel then
		return out
	end
	local m = (math.floor(oldLevel / every) + 1) * every
	while m <= newLevel do
		out[#out + 1] = m
		m = m + every
	end
	return out
end

function W.milestoneSupplies(level)
	local best, bestAt = nil, -1
	for at, list in pairs(W.Milestone.supplies) do
		if at <= level and at > bestAt then
			best, bestAt = list, at
		end
	end
	return best or {}
end

function W.category(scope, id)
	for _, c in ipairs(scope == "daily" and W.Daily or W.Weekly) do
		if c.id == id then
			return c
		end
	end
	return nil
end

-- Ids das contas da config, já validados (inteiros positivos), para usar no SQL.
function W.configExcludedIds()
	local out = {}
	for _, id in ipairs(W.Config.excludedAccountIds or {}) do
		if type(id) == "number" and id > 0 and id == math.floor(id) then
			out[#out + 1] = id
		end
	end
	return out
end

function W.bandFor(level)
	for _, b in ipairs(W.Config.hunterBands) do
		if level >= b.min and (not b.max or level <= b.max) then
			return b
		end
	end
	return nil
end

function W.bandById(id)
	for _, b in ipairs(W.Config.hunterBands) do
		if b.id == id then
			return b
		end
	end
	return nil
end

function W.emptyGains()
	return { xp = 0, levels = 0, magic = 0, sword = 0, axe = 0, club = 0, distance = 0, shielding = 0, fist = 0, profit = 0, kills = 0, tasks = 0, huntSeconds = 0, deaths = 0 }
end

-- Campos da foto -> métrica de ganho.
W.SnapshotFields = {
	{ col = "level", metric = "levels" },
	{ col = "experience", metric = "xp" },
	{ col = "maglevel", metric = "magic" },
	{ col = "skill_fist", metric = "fist" },
	{ col = "skill_club", metric = "club" },
	{ col = "skill_sword", metric = "sword" },
	{ col = "skill_axe", metric = "axe" },
	{ col = "skill_dist", metric = "distance" },
	{ col = "skill_shielding", metric = "shielding" },
}

-- Ganho entre duas fotos (tabelas col -> valor). Perdas (morte) viram 0.
function W.snapshotGains(from, to)
	local g = W.emptyGains()
	if not from or not to then
		return g
	end
	for _, f in ipairs(W.SnapshotFields) do
		g[f.metric] = math.max(0, (to[f.col] or 0) - (from[f.col] or 0))
	end
	return g
end

-- Classifica candidatos { playerId, value, tiebreak?, ... } numa categoria.
-- Ordem: valor, desempate (maior), menor playerId. Valor <= 0 fica fora. Devolve até `places`.
function W.rank(candidates, places)
	local list = {}
	for _, c in ipairs(candidates) do
		if (c.value or 0) > 0 then
			list[#list + 1] = c
		end
	end
	table.sort(list, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		if (a.tiebreak or 0) ~= (b.tiebreak or 0) then
			return (a.tiebreak or 0) > (b.tiebreak or 0)
		end
		return a.playerId < b.playerId
	end)
	local out = {}
	for i = 1, math.min(places or W.Config.places, #list) do
		list[i].place = i
		out[i] = list[i]
	end
	return out
end

-- Monta o pódio de cada categoria diária.
-- rows: { { playerId, name, accountId, startLevel, rookie, gains = W.emptyGains() } }
-- Devolve { { category, band (id ou ""), podium = { ... } } }
function W.dailyPodiums(rows)
	local cfg = W.Config
	local out = {}
	for _, c in ipairs(W.Daily) do
		local groups = { { band = "", filter = nil } }
		if c.banded then
			groups = {}
			for _, b in ipairs(cfg.hunterBands) do
				groups[#groups + 1] = { band = b.id, filter = b }
			end
		end
		for _, grp in ipairs(groups) do
			local cand = {}
			for _, r in ipairs(rows) do
				local ok = true
				if grp.filter then
					local b = W.bandFor(r.startLevel or 1)
					ok = b ~= nil and b.id == grp.band
				end
				if c.rookieOnly and not r.rookie then
					ok = false
				end
				if c.needsNoDeath and ((r.gains.deaths or 0) > 0 or (r.gains.huntSeconds or 0) < cfg.survivorMinSeconds) then
					ok = false
				end
				if ok then
					cand[#cand + 1] = { playerId = r.playerId, name = r.name, accountId = r.accountId, value = r.gains[c.metric] or 0, tiebreak = c.tiebreak and r.gains[c.tiebreak] or 0 }
				end
			end
			out[#out + 1] = { category = c, band = grp.band, podium = W.rank(cand, cfg.places) }
		end
	end
	return out
end

function W.weeklyPodiums(rows)
	local out = {}
	for _, c in ipairs(W.Weekly) do
		local cand = {}
		for _, r in ipairs(rows) do
			cand[#cand + 1] = { playerId = r.playerId, name = r.name, accountId = r.accountId, value = r.gains[c.metric] or 0, tiebreak = c.tiebreak and r.gains[c.tiebreak] or (r.current and r.current[c.metric] or 0) }
		end
		out[#out + 1] = { category = c, band = "", podium = W.rank(cand, W.Config.places) }
	end
	return out
end

-- Título mostrado: "Caçador do dia (nível 100-199)".
function W.titleText(scope, categoryId, band)
	local c = W.category(scope, categoryId)
	if not c then
		return categoryId
	end
	local b = band and band ~= "" and W.bandById(band)
	return b and string.format("%s (%s)", c.title, b.name) or c.title
end

-- Valor formatado para mensagens e menus.
function W.valueText(c, value)
	if c.unit == "h" then
		local h = math.floor(value / 3600)
		local m = math.floor((value % 3600) / 60)
		return m > 0 and string.format("%dh%02d", h, m) or string.format("%d h", h)
	end
	local v = math.floor(value or 0)
	local s = tostring(math.abs(v)):reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", "")
	if v < 0 then
		s = "-" .. s
	end
	return s .. " " .. c.unit
end
