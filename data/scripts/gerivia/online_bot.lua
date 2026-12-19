-- Gerivia: bot oficial do servidor (idle online).
-- O personagem continua logado e caça sozinho: escolhe alvo, ataca, usa magias,
-- se cura com poções ou magia, anda por uma rota (cavebot) e avisa por alertas.
-- VIP: vende o loot escolhido e repõe poções sem sair da hunt.
--
-- Comandos (todos em !bot):
--   !bot                         status e ajuda
--   !bot on | off                liga / desliga
--   !bot cura <vida%> <poção>    ex.: !bot cura 60 great health potion
--   !bot mana <mana%> <poção>    ex.: !bot mana 40 great mana potion
--   !bot curamagia <vida%> <palavras>   ex.: !bot curamagia 70 exura med ico
--   !bot magia <palavras>        adiciona magia de ataque (até 3); !bot magia limpar
--   !bot alvo todos | add <nome> | limpar
--   !bot rota add | limpar       grava a posição atual como ponto da rota
--   !bot vender add <item> | limpar      (VIP) vende o item automaticamente
--   !bot repor <quantidade>      (VIP) mantém essa quantidade de cada poção configurada

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
-- janela só de leitura (lib/gerivia_text.lua manda em Latin-1 para o cliente não abrir "Editar texto")
local function showReadOnlyText(p, text)
	if Gerivia.Text and Gerivia.Text.show then
		return Gerivia.Text.show(p, 2160, text)
	end
	return p:showTextDialog(2160, text)
end
local Bot = Gerivia.Bot

local function cfg()
	return Gerivia.BotConfig
end

local function kv(player)
	return player:kv():scoped("gerivia-bot")
end

local function now()
	return os.time()
end

local function nowMs()
	return systemTime()
end

-- Configuração do jogador --------------------------------------------------

local defaults = {
	mercs = 0, -- VIP: leva a party de mercenários na hunt dedicada (mercenaries.lua)
	walkEnabled = 1,
	attackEnabled = 1,
	healEnabled = 1,
	manaEnabled = 1,
	healAt = 0,
	healPotion = "",
	manaAt = 0,
	manaPotion = "",
	healSpellAt = 0,
	healSpell = "",
	healRules = "", -- ordered kind=name:percent:on; empty retains legacy healing
	attackSpells = "", -- separadas por ;
	eatEnabled = 1, -- come sozinho a comida da mochila
	attackRune = "", -- runa usada no alvo (vazio = nenhuma)
	targets = "", -- vazio = todos; nomes separados por ;
	route = "", -- "x,y,z;x,y,z"
	sellList = "", -- itens separados por ; (modo list: só esses)
	sellMode = "list", -- list (vende só sellList) | all (vende todo item com preço, menos sellExcept e supplies)
	sellExcept = "", -- itens separados por ; que o modo all nunca vende
	lootSkip = "", -- itens separados por ; que o loot automático deixa no corpo (online_bot_loot.lua)
	lootDepot = "", -- VIP: itens separados por ; que o bot manda direto para o depot (inbox)
	lootLowCap = 1, -- com a cap abaixo da reserva, só lootear o que vale a pena por oz
	refillAmount = 0, -- formato antigo: mesma quantidade para as poções de cura e mana
	refillList = "", -- "nome=quantidade;nome=quantidade" (VIP)
	walkMode = "auto", -- auto (rota se tiver, senão explorar) | route | explore | stay
	exploreRadius = 0, -- 0 = padrão da config (exploreRadius)
	fightMode = "", -- "" (não muda) | offensive | balanced | defensive
	chaseMode = "auto", -- auto (pela vocação) | chase (persegue) | stand (parado) | distance (mantém distância e recua)
	keepDistance = 0, -- sqm do modo distance; 0 = padrão da vocação (combat.defaultDistance)
	-- alvo com vida até essa % (monstros como dragon fogem com vida baixa): no modo distância o bot
	-- passa a perseguir de perto até o alvo morrer ou trocar. 0 = desligado.
	chaseLowHp = 30,
	safeHp = 50, -- modo seguro (como no ElfBot): com a vida abaixo disso não ataca com magia/runa, só cura (0 = desligado)
	areaSpell = "", -- magia de área (palavras), usada só com areaMinMonsters criaturas perto
	areaMinMonsters = 3,
	-- Por magia ou runa de área: "palavras=mínimo:evitar;nome da runa=mínimo:evitar".
	-- mínimo = monstros dentro da área que ela acerta; evitar = 1 não usa com jogador na área.
	-- Sem entrada: magia com área usa areaMinMonsters (mínimo 2); runa e magia sem área, 1. Evitar = combat.avoidPlayers.
	spellOpts = "",
	-- Por magia ou runa: vida do alvo para usar. "palavras=le30" = só com o alvo até 30% (finalizar);
	-- "palavras=ge60" = só com o alvo a partir de 60% (abrir). Sem entrada = sempre.
	spellHp = "",
	targetMode = "nearest", -- nearest (o mais perto) | lowest (o com menor % de vida)
	-- Posição no combate: off (livre) | beam (fora da área de quem solta beam/onda, na diagonal)
	-- | always (nunca na mesma linha ou coluna do alvo, mesmo que ele não solte beam)
	lineMode = "off",
	trainSpell = "", -- treino de mana: magia usada quando a mana passar de trainManaAt
	trainManaAt = 0, -- 0 = desligado
	trainManaUnit = "percent", -- percent | points
	-- Guerra (PvP), para todos: ver online_bot_war.lua
	warEnabled = 0,
	friends = "", -- nomes separados por ; (party, guild e líder já contam como amigos)
	enemies = "", -- nomes separados por ;
	enemyGuilds = "", -- guilds inimigas separadas por ;
	enemyMode = "list", -- off (não ataca jogadores) | list (lista e guilds inimigas) | all (todo jogador que não é amigo)
	leader = "", -- nome do líder
	followLeader = 0, -- sem alvo, segue o líder
	combo = 0, -- ataca o alvo do líder (runa e magias juntas)
	healFriendAt = 0, -- cura amigo abaixo dessa % de vida (0 = desligado)
	healFriendSpell = "", -- ex.: exura sio
	healFriendRune = "", -- ex.: ultimate healing rune
	paralyzeRune = "", -- paralyse rune no inimigo atacado
	enemyAlert = 1, -- aviso de inimigo na tela
	fleeAt = 0, -- com inimigo perto e vida abaixo dessa %, recua (0 = desligado)
	-- Suporte automático (online_bot_support.lua)
	hasteSpell = "", -- magia de haste mantida fora da zona protegida (vazio = nenhuma)
	manaShieldAt = 0, -- utamo vita: 0 = nunca, 100 = sempre, X = com vida abaixo de X%
	antiParalyze = 1, -- paralisado: usa a magia de cura (tira o paralyze)
	cureConditions = 1, -- veneno, fogo, eletrificado, sangramento, maldição: usa a exana certa
	healWhenOff = 1, -- 09/12: bot desligado continua curando e tirando paralyze/condições (Bot.startGuard)
	buffSpells = "", -- buffs mantidos com monstro perto (separados por ;)
	ringNormal = "", -- anel usado normalmente
	ringLow = "", -- anel de emergência
	ringLowAt = 0, -- vida abaixo de X% troca para o de emergência (0 = desligado)
	amuletNormal = "",
	amuletLow = "",
	amuletLowAt = 0,
	-- Regras por monstro (online_bot_targeting.lua): "nome=prioridade;nome=prioridade" (0 = não atacar, 1 a 5)
	monsterRules = "",
	smartElement = 1, -- escolhe entre as magias da lista a de melhor elemento contra o alvo
	-- Alarmes (online_bot_alarms.lua)
	playerNearAction = "none", -- none (só avisa) | pause (pausa o ataque) | stop (desliga o bot)
	alarmKinds = "death;stop;low-health;low-supply;enemy;player-near", -- avisos que tocam/vibram/notificam
	alarmSound = 1,
	alarmVibrate = 1,
	alarmNotify = 0, -- notificação do navegador/celular com o jogo em segundo plano
	-- Guerra, extras: magic wall / wild growth entre você e o inimigo ao fugir; voltar ao lugar se empurrado
	wallRune = "", -- "" | magic wall rune | wild growth rune
	antiPush = 0,
	runeBlankAuto = 1, -- runemaker: faz a runa em branco (adori blank) quando acabar
}

-- O KV do Canary não guarda em cache chave inexistente: cada opção nunca configurada virava
-- uma consulta ao banco no thread do jogo a cada tick. As opções ficam em memória por
-- personagem e só são relidas depois de uma mudança (setSetting) ou de um novo login.
Bot.settingsCache = Bot.settingsCache or {}

local function loadSettings(player)
	local store = kv(player)
	local s = {}
	for k, v in pairs(defaults) do
		local value = store:get(k)
		if value == nil then
			value = v
		end
		s[k] = value
	end
	return s
end

function Bot.getSettings(player)
	local guid = player:getGuid()
	local cached = Bot.settingsCache[guid]
	if not cached then
		cached = loadSettings(player)
		Bot.settingsCache[guid] = cached
	end
	local s = {}
	for k, v in pairs(cached) do
		s[k] = v
	end
	return s
end

function Bot.forgetSettings(player)
	Bot.settingsCache[player:getGuid()] = nil
end

local function setSetting(player, key, value)
	local previousWalkEnabled = key == "walkEnabled" and Bot.getSettings(player).walkEnabled or nil
	kv(player):set(key, value)
	Bot.forgetSettings(player)
	local state = Bot.active[player:getId()]
	if state and key == "walkEnabled" and value == 0 and previousWalkEnabled ~= 0 then
		Bot.stopWalking(player)
		player:setFollowCreature(nil)
		state.followId=nil
		state.manualUntil=nil
		if player.setChaseMode then player:setChaseMode(false) end
	end
	if state and (key == "route" or key == "walkEnabled") then
		state.waypoint, state.routeBlocked, state.stuckTicks = nil, nil, 0
	end
end
Bot.set = setSetting

local function split(str)
	local out = {}
	for part in string.gmatch(str or "", "[^;]+") do
		out[#out + 1] = part
	end
	return out
end

-- O bot divide as mesmas listas (alvos, magias) a cada tick: guarda o resultado por texto.
-- Quem recebe a lista não pode alterá-la.
local splitCache, splitCacheSize = {}, 0
local function splitCached(str)
	str = str or ""
	local cached = splitCache[str]
	if cached then
		return cached
	end
	if splitCacheSize >= 2000 then
		splitCache, splitCacheSize = {}, 0
	end
	cached = split(str)
	splitCache[str] = cached
	splitCacheSize = splitCacheSize + 1
	return cached
end

local parseRoute
Bot.healthPercent = function(c)
	return c:getHealth() * 100 / math.max(1, c:getMaxHealth())
end
Bot.supplyCount = function(player, name)
	if name == "" then
		return nil
	end
	local itemType = ItemType(name)
	local id = itemType and itemType:getId() or 0
	return id ~= 0 and player:getItemCount(id) or 0
end

function Bot.split(str)
	return split(str)
end

function parseRoute(str)
	local route = {}
	for x, y, z in string.gmatch(str or "", "(%d+),(%d+),(%d+)") do
		route[#route + 1] = Position(tonumber(x), tonumber(y), tonumber(z))
	end
	return route
end
Bot.parseRoute = parseRoute

-- Objeto da magia por palavras (07/12, teste de carga): Spell("exura") procura em todas as magias do
-- jogo, por palavras e por nome; chamado várias vezes por passo de cada bot, era ~18% do núcleo principal
-- com 400 bots. As magias não mudam com o jogo rodando; o cache esvazia a cada 10 min por segurança.
local spellObjects, spellObjectsAt = {}, 0
function Bot.spell(words)
	if type(words) ~= "string" or words == "" then
		return nil
	end
	local t = os.time()
	if t - spellObjectsAt > 600 then
		spellObjects, spellObjectsAt = {}, t
	end
	local v = spellObjects[words]
	if v == nil then
		v = Spell(words) or false
		spellObjects[words] = v
	end
	return v or nil
end

-- Magias aprendidas por personagem (07/12, teste de carga): player:getInstantSpells() percorre todas as
-- magias do jogo e monta uma tabela nova; chamado várias vezes por passo de cada bot, era ~30% do núcleo
-- principal do jogo com 100 bots. Guarda as palavras por SPELL_CACHE_SECONDS ou até o nível mudar;
-- Bot.forgetSpells(player) limpa na hora (auto_spells chama ao ensinar).
local SPELL_CACHE_SECONDS = 30
local spellCache, spellCachePruned = {}, 0

local reserveCache
function Bot.forgetSpells(player)
	if player and player.getId then
		spellCache[player:getId()] = nil
		if reserveCache then
			reserveCache[player:getId()] = nil
		end
	end
end

function Bot.knownSpellWords(player)
	local t = os.time()
	if t - spellCachePruned > 600 then
		spellCache, spellCachePruned = {}, t -- quem saiu do jogo não fica para sempre
	end
	local id, level = player:getId(), player:getLevel()
	local e = spellCache[id]
	if not e or e.level ~= level or t - e.t >= SPELL_CACHE_SECONDS then
		local set = {}
		for _, sp in ipairs(player:getInstantSpells() or {}) do
			if sp.words then
				set[sp.words] = true
			end
		end
		e = { t = t, level = level, set = set }
		spellCache[id] = e
	end
	return e.set
end

-- Magia que o jogador consegue lançar: aprendida, da vocação dele e, se for
-- premium, só com conta premium/VIP (senão o bot tentaria e falharia sempre).
function Bot.canUseSpell(player, words, knownWords)
	local known = (knownWords or Bot.knownSpellWords(player))[words] or false
	local spell = known and Bot.spell(words)
	if not spell then
		return false
	end
	if spell:isPremium() and not player:isPremium() then
		return false
	end
	-- Magias são liberadas por nível (auto_spells.lua); depois de perder nível
	-- por morte o bot não deve escolher uma que o personagem não consegue lançar.
	if (spell:level() or 0) > player:getLevel() or (spell:magicLevel() or 0) > player:getMagicLevel() then
		return false
	end
	local vocations = spell:vocation()
	if type(vocations) ~= "table" or next(vocations) == nil then
		return true
	end
	local mine = player:getVocation():getName():lower()
	for _, name in pairs(vocations) do
		if type(name) == "string" and name:lower() == mine then
			return true
		end
	end
	return false
end

-- Magia pronta para lançar agora (07/12): mesmas checagens do servidor antes do cast
-- (recarga da magia, do grupo principal e do secundário) e mana suficiente. Sem isso o bot
-- tentava a cada segundo e o jogador via "You are exhausted." / "not enough mana" sem parar.
function Bot.spellReady(player, words)
	local base = tostring(words or ""):match('^([^"]-)%s*"') or tostring(words or "")
	local spell = base ~= "" and Bot.spell(base)
	if not spell then
		return true -- desconhecida: deixa o servidor decidir
	end
	local has = player.hasCondition and function(t, sub) return player:hasCondition(t, sub) end
	if has and CONDITION_SPELLCOOLDOWN and spell.id then
		local ok, id = pcall(function() return spell:id() end)
		if ok and id and has(CONDITION_SPELLCOOLDOWN, id) then
			return false
		end
	end
	if has and CONDITION_SPELLGROUPCOOLDOWN and spell.group then
		local ok, g1, g2 = pcall(function() return spell:group() end)
		if ok then
			if tonumber(g1) and tonumber(g1) > 0 and has(CONDITION_SPELLGROUPCOOLDOWN, tonumber(g1)) then
				return false
			end
			if tonumber(g2) and tonumber(g2) > 0 and has(CONDITION_SPELLGROUPCOOLDOWN, tonumber(g2)) then
				return false
			end
		end
	end
	if spell.mana and player.getMana then
		local ok, cost = pcall(function() return spell:mana() end)
		if ok and tonumber(cost) and player:getMana() < tonumber(cost) then
			return false
		end
	end
	return true
end

-- Lança só se estiver pronta (ver Bot.spellReady).
function Bot.cast(player, words)
	if not Bot.spellReady(player, words) then
		return false
	end
	return player:castSpellByWords(words)
end

-- Modo seguro (07/12): vida abaixo de safeHp% = só cura, nada de magia/runa de ataque.
function Bot.safeHold(player, s)
	local pct = tonumber(s.safeHp) or 0
	return pct > 0 and Bot.healthPercent(player) < pct
end

-- Mana que a cura precisa: o custo da magia de cura mais cara que o personagem usa.
-- Guardada por 5 s por personagem enquanto a configuração de cura, o nível e a mana máxima não mudam
-- (07/12: era chamada a cada magia de ataque e relia as regras e o custo de cada cura).
reserveCache = {}
local reservePruned = 0
function Bot.healManaReserve(player, s)
	if (tonumber(s.healEnabled) or 1) == 0 then
		return 0
	end
	local id = player.getId and player:getId()
	local key = table.concat({ tostring(s.healRules or ""), tostring(s.healSpell or ""), tostring(player.getMaxMana and player:getMaxMana() or ""), tostring(player:getLevel()) }, "|")
	local t = os.time()
	local e = id and reserveCache[id]
	if e and e.key == key and t - e.t < 5 then
		return e.reserve
	end
	local reserve = Bot.computeHealManaReserve(player, s)
	if id then
		if t - reservePruned > 600 then
			reserveCache, reservePruned = {}, t -- quem saiu do jogo não fica para sempre
		end
		reserveCache[id] = { key = key, t = t, reserve = reserve }
	end
	return reserve
end

function Bot.computeHealManaReserve(player, s)
	local reserve = 0
	local function add(words)
		local spell = words and words ~= "" and Bot.spell(words)
		local ok, cost = pcall(function() return spell and spell.mana and spell:mana() or 0 end)
		-- cura que custa mais que a mana máxima nunca sai: não segura o ataque por ela
		local maxMana = player.getMaxMana and player:getMaxMana() or math.huge
		if ok and tonumber(cost) and tonumber(cost) > reserve and tonumber(cost) <= maxMana and Bot.canUseSpell(player, words) then
			reserve = tonumber(cost)
		end
	end
	if (tonumber(s.healEnabled) or 1) == 0 then
		return 0
	end
	local rules = Bot.parseHealRules(s.healRules)
	if #rules > 0 then
		for _, r in ipairs(rules) do
			if r.enabled and r.kind == "spell" then add(r.name) end
		end
	else
		add(s.healSpell)
	end
	return reserve
end

-- Magia de ataque que deixaria o personagem sem mana para curar: não lança.
function Bot.attackKeepsHealMana(player, s, words)
	local spell = Bot.spell(words)
	local ok, cost = pcall(function() return spell and spell.mana and spell:mana() or 0 end)
	cost = ok and tonumber(cost) or 0
	if cost <= 0 or not player.getMana then return true end
	return player:getMana() - cost >= Bot.healManaReserve(player, s)
end

-- Configuration accepts existing catalog entries even when unusable now.
-- Execution still checks the character's actual spell/item requirements.
function Bot.configurableSpell(words, group)
    if type(words) ~= "string" or #words > 100 then return false end
    local spell = Bot.spell(words)
    return spell and (group==nil or spell:group() == group) or false
end

function Bot.parseHealRules(encoded)
    local out = {}
    for kind, name, pct, enabled in (encoded or ""):gmatch("([%a]+)=([^=;:]+):(%d+):([01])") do
        out[#out+1] = {kind=kind, name=name, pct=tonumber(pct), enabled=enabled=='1'}
        if #out == 8 then break end
    end
    return out
end

-- Runa de cura nas regras (09/12, Thiago: "ou runa"): UH/IH no próprio personagem.
function Bot.isHealRune(name)
	for _, r in ipairs(cfg().healRunes or {}) do
		if r == name then
			return true
		end
	end
	return false
end

local healRuneIds = {}
function Bot.useHealRune(player, state, name)
	if nowMs() < (state.nextHealSpell or 0) or not player.useRuneOnCreature then
		return false
	end
	local id = healRuneIds[name]
	if not id then
		local itemType = ItemType(name)
		id = itemType and itemType:getId() or 0
		healRuneIds[name] = id
	end
	if id == 0 or player:getItemCount(id) < 1 then
		return false
	end
	local problem = Bot.supplyProblem and Bot.supplyProblem(player, name)
	if problem then
		Bot.alert(player, "rune-rule", problem, state)
		return false
	end
	-- a runa de cura usa a recarga do grupo de cura (como exura)
	if CONDITION_SPELLGROUPCOOLDOWN and player.hasCondition and player:hasCondition(CONDITION_SPELLGROUPCOOLDOWN, 2) then
		return false
	end
	state.nextHealSpell = nowMs() + cfg().spellAttemptMs
	if player:useRuneOnCreature(id, player) then
		state.runesUsed = (state.runesUsed or 0) + 1
		state.supplyCost = (state.supplyCost or 0) + (Bot.supplyPrice and Bot.supplyPrice(name) or 0)
		return true
	end
	return false
end

function Bot.validateHealRules(rules)
    if type(rules) ~= 'table' or #rules > 8 then return nil end
    local out = {}
    for i,rule in ipairs(rules) do
        if type(rule) ~= 'table' or type(rule.name) ~= 'string' or #rule.name > 100
            or rule.name:find('[=;:]') or type(rule.pct) ~= 'number'
            or rule.pct ~= rule.pct or rule.pct < 1 or rule.pct > 95 or rule.pct % 1 ~= 0
            or type(rule.enabled) ~= 'boolean' then return nil end
        local kind, name = rule.kind, rule.name:lower()
        if not ((kind=='spell' and Bot.configurableSpell(name,2))
            or (kind=='health' and cfg().healthPotions[name])
            or (kind=='mana' and cfg().manaPotions[name])
            or (kind=='rune' and Bot.isHealRune(name))) then return nil end
        out[i] = string.format('%s=%s:%d:%d',kind,name,rule.pct,rule.enabled and 1 or 0)
    end
    for k in pairs(rules) do if type(k)~='number' or k%1~=0 or k<1 or k>#rules then return nil end end
    return table.concat(out,';')
end

-- Alertas ------------------------------------------------------------------

-- state = nil: usa a sessão ativa para não repetir o alerta; false: sempre envia.
function Bot.alert(player, kind, text, state)
	local a = cfg().alerts
	if state == nil then
		state = Bot.active[player:getId()]
	end
	if state then
		local last = state.lastAlert[kind] or 0
		if now() - last < a.repeatSeconds then
			return
		end
		state.lastAlert[kind] = now()
	end
	player:sendTextMessage(MESSAGE_GAME_HIGHLIGHT, "[Bot] " .. text)
	if Bot.onAlert then
		Bot.onAlert(player, kind, text)
	end
	if a.saveToDatabase and state and (a.saveRepeatSeconds or 0) > 0 then
		-- no banco, o mesmo aviso só é gravado de tempos em tempos (com 500 bots, "player-near"
		-- a cada 30 s davam ~20 INSERT/s). Morte e parada (state == false) sempre são gravadas.
		state.lastAlertSaved = state.lastAlertSaved or {}
		local lastSaved = state.lastAlertSaved[kind] or 0
		if now() - lastSaved < a.saveRepeatSeconds then
			return
		end
		state.lastAlertSaved[kind] = now()
	end
	if a.saveToDatabase then
		db.query(string.format("INSERT INTO `gerivia_alerts` (`player_id`, `created_at`, `kind`, `message`) VALUES (%d, %d, %s, %s)", player:getGuid(), now(), db.escapeString(kind), db.escapeString(text)))
	end
end

-- Limite diário ------------------------------------------------------------

local function today()
	return os.date("%Y-%m-%d", now())
end

function Bot.isUnlimited()
	return cfg().unlimitedOnline == true
end

function Bot.timeLeftText(player)
	return Bot.isUnlimited() and "Online sem limite de tempo" or string.format("Tempo restante hoje: %d min", math.floor(Bot.minutesLeftToday(player)))
end

function Bot.minutesLeftToday(player)
	if Bot.isUnlimited() then return 0 end -- unlimited is explicit in HUD messages
	local store = kv(player)
	local used = 0
	if store:get("day") == today() then
		used = store:get("usedSeconds") or 0
	end
	local limit = player:isVip() and cfg().vipDailyMinutes or cfg().dailyMinutes
	local extra = Gerivia.Boosts and Gerivia.Boosts.botExtraSeconds(player) or 0
	return math.max(0, limit * 60 - used) / 60 + extra / 60
end

local function addUsage(player, seconds)
	local store = kv(player)
	if store:get("day") ~= today() then
		store:set("day", today())
		store:set("usedSeconds", 0)
	end
	local used = store:get("usedSeconds") or 0
	-- O que passar do limite diário sai das horas extras de bot (boost "Bot +2 h").
	local GB = Gerivia.Boosts
	if not Bot.isUnlimited() and GB and GB.botExtraSeconds(player) > 0 then
		local limit = player:isVip() and cfg().vipDailyMinutes or cfg().dailyMinutes
		GB.setBotExtraSeconds(player, GB.consumeBotExtra(limit, used, seconds, GB.botExtraSeconds(player)))
	end
	store:set("usedSeconds", used + seconds)
end

-- Cura ---------------------------------------------------------------------

local function potionAmount(name, list)
	local range = list[name]
	if not range then
		return nil
	end
	return math.random(range[1], range[2])
end

-- Poção de mana sem desperdício (11/12, Thiago: "prever pra não encher 100%"): só bebe quando
-- falta pelo menos a média que a poção recupera. Poção maior que manaWasteMaxPct% da mana
-- (personagem com pouca mana) fica sem a regra: a mana para curar vem antes.
-- Devolve a mana que precisa faltar (0 = sem regra).
function Bot.manaPotionNeed(player, name)
	local range = cfg().manaPotions[name or ""]
	if not range then
		return 0
	end
	local avg = (range[1] + range[2]) / 2
	local maxPct = (cfg().economy or {}).manaWasteMaxPct or 50
	if avg * 100 > math.max(1, player:getMaxMana()) * maxPct then
		return 0
	end
	return avg
end

-- O maior % de mana em que a poção ainda não enche a mana (para o gatilho sugerido).
function Bot.manaNoWastePct(player, name)
	local maxMana = math.max(1, player:getMaxMana())
	return math.floor(100 - 100 * Bot.manaPotionNeed(player, name) / maxMana)
end

-- Motivo para o personagem não poder beber a poção (nível/vocação), ou nil.
function Bot.potionProblem(player, name)
	local rule = (cfg().potionRules or {})[name]
	if not rule then
		return nil
	end
	if rule.level and player:getLevel() < rule.level then
		return string.format("%s exige nível %d.", name, rule.level)
	end
	if rule.vocations and #rule.vocations > 0 then
		local voc = player:getVocation()
		local base = voc and voc.getBaseId and voc:getBaseId() or 0
		for _, id in ipairs(rule.vocations) do
			if id == base then
				return nil
			end
		end
		return string.format("%s não é para a sua vocação.", name)
	end
	return nil
end

-- A poção configurada acabou: usa a próxima MENOR do mesmo tipo que esteja na mochila e sirva para a
-- vocação; sem nenhuma menor, a maior que tiver. Antes o druida da party ficava sem mana com 100 mana
-- potions na mochila porque só bebia a strong (14/12, Thiago: "se acabar a poção, use outra menor").
local function potionAvg(amount)
	return type(amount) == "table" and ((amount[1] or 0) + (amount[2] or 0)) / 2 or (tonumber(amount) or 0)
end

-- est� numa hunt em party (as regras s� da party: mana m�nima de 70%, voltar ao lugar...)
function Bot.inPartyHunt(player)
	local st = Bot.active and player and player.getId and Bot.active[player:getId()]
	return st and st.party ~= nil or false
end

-- 16/12 (Thiago: "temos bastante poção das hunts de level mais baixo, vamos usar elas primeiro"):
-- sobrou poção MENOR do mesmo tipo na mochila? Bebe ela antes da configurada, para não carregar
-- peso à toa. Vida só fora do aperto (combat.leftoverMinHp): no aperto vai a configurada.
function Bot.leftoverPotion(player, name, list)
	local ref = list and list[name] and potionAvg(list[name])
	if not ref then
		return nil
	end
	local isHealth = (cfg().healthPotions or {})[name] ~= nil or (Gerivia.BotConfig and (Gerivia.BotConfig.healthPotions or {})[name] ~= nil)
	if isHealth and Bot.healthPercent(player) < (cfg().leftoverMinHp or 60) then
		return nil
	end
	-- mana: a menor só com a mana fora do aperto (Thiago: "só se a mana não estiver muito baixa")
	if not isHealth and player:getMana() * 100 / math.max(1, player:getMaxMana()) < (cfg().leftoverMinMana or 40) then
		return nil
	end
	local best, bestAvg
	for other, amount in pairs(list) do
		local avg = potionAvg(amount)
		local ot = other ~= name and avg < ref and ItemType(other)
		local id = ot and ot:getId() or 0
		if id > 0 and player:getItemCount(id) > 0 and not Bot.potionProblem(player, other)
			and (not bestAvg or avg > bestAvg) then
			best, bestAvg = other, avg
		end
	end
	return best
end

function Bot.potionOrFallback(player, name, list)
	local leftover = name ~= "" and Bot.leftoverPotion(player, name, list)
	if leftover then
		return leftover
	end
	local it = name ~= "" and ItemType(name)
	if it and it:getId() > 0 and player:getItemCount(it:getId()) > 0 and not Bot.potionProblem(player, name) then
		return name
	end
	local ref = list and list[name] and potionAvg(list[name])
	local below, belowAvg, above, aboveAvg
	for other, amount in pairs(list or {}) do
		local ot = ItemType(other)
		local id = ot and ot:getId() or 0
		local avg = potionAvg(amount)
		if id > 0 and other ~= name and player:getItemCount(id) > 0 and not Bot.potionProblem(player, other) then
			if not ref or avg <= ref then
				if not belowAvg or avg > belowAvg then below, belowAvg = other, avg end
			elseif not aboveAvg or avg > aboveAvg then
				above, aboveAvg = other, avg
			end
		end
	end
	return below or above or name
end

local function usePotion(player, state, name, isMana)
	if name == "" or nowMs() < state.nextPotion then
		return false
	end
	-- antes o bot deixava qualquer personagem beber qualquer poção (ex.: nível 8 com ultimate health potion)
	local problem = Bot.potionProblem(player, name)
	if problem then
		Bot.alert(player, "potion-rule", problem .. " Escolha outra poção no painel do bot.", state)
		return false
	end
	local itemType = ItemType(name)
	local id = itemType and itemType:getId() or 0
	if id == 0 or player:getItemCount(id) < 1 then
		return false
	end
	-- spirit potions estão nas duas listas e curam vida e mana, como na mão
	local hpAmount = potionAmount(name, cfg().healthPotions)
	local mpAmount = potionAmount(name, cfg().manaPotions)
	if not (isMana and mpAmount or (not isMana and hpAmount)) then
		return false
	end
	if isMana and player:getMaxMana() - player:getMana() < Bot.manaPotionNeed(player, name) then
		return false -- encheria a mana e jogaria parte da poção fora
	end
	player:removeItem(id, 1)
	if hpAmount then
		player:addHealth(hpAmount)
	end
	if mpAmount then
		player:addMana(mpAmount)
	end
	player:getPosition():sendMagicEffect(CONST_ME_MAGIC_BLUE)
	state.nextPotion = nowMs() + cfg().potionCooldownMs
	state.potionsUsed = state.potionsUsed + 1
	state.supplyCost = (state.supplyCost or 0) + (Bot.supplyPrice and Bot.supplyPrice(name) or 0)
	return true
end

local function healthPercent(c)
	return c:getHealth() * 100 / math.max(1, c:getMaxHealth())
end

local function economyCfg()
	return cfg().economy or {}
end

local function manaPercent(p)
	return p:getMana() * 100 / math.max(1, p:getMaxMana())
end

-- Comer --------------------------------------------------------------------

-- Segundos de regeneração (comida) que ainda faltam.
function Bot.foodSecondsLeft(player)
	if not player.getCondition then
		return 0
	end
	local condition = player:getCondition(CONDITION_REGENERATION, CONDITIONID_DEFAULT)
	return condition and math.floor(condition:getTicks() / 1000) or 0
end

-- Mantém o estômago cheio como um jogador faria: come um item da mochila sempre que a próxima
-- comida couber (mesmo tempo de cada comida e o mesmo teto de "You are full."), com o mesmo
-- "Munch." e som de quando se come na mão. Come um por vez, um pouco depois do outro.
local function eat(player, state, s)
	local e = cfg().eat
	if not e or not e.enabled or s.eatEnabled == 0 or nowMs() < (state.nextEat or 0) or not player.feed then
		return false
	end
	state.nextEat = nowMs() + e.checkEveryMs
	local left = Bot.foodSecondsLeft(player)
	if left >= e.eatBelowSeconds then
		return false
	end
	local hasFood = false
	for _, f in ipairs(e.foods) do
		if player:getItemCount(f.id) > 0 then
			hasFood = true
			if left + f.seconds <= e.maxSeconds then
				if not player:removeItem(f.id, 1) then
					return false
				end
				if player.updateFood then
					player:updateFood(f.id, f.seconds)
				end
				player:feed(f.seconds)
				if player.say and TALKTYPE_MONSTER_SAY then
					player:say(f.say or "Munch.", TALKTYPE_MONSTER_SAY)
				end
				local pos = player:getPosition()
				if pos and pos.sendSingleSoundEffect and SOUND_EFFECT_TYPE_ACTION_EAT then
					pos:sendSingleSoundEffect(SOUND_EFFECT_TYPE_ACTION_EAT, player:isInGhostMode() and nil or player)
				end
				state.foodEaten = (state.foodEaten or 0) + 1
				state.nextEat = nowMs() + (e.eatAgainMs or e.checkEveryMs)
				return true
			end
		end
	end
	-- tem comida, mas nenhuma cabe agora: está satisfeito
	if hasFood or left >= (e.alertBelowSeconds or 300) then
		return false
	end
	local refilling = false
	if player:isVip() then
		for name, qty in pairs(Bot.refillTargets(s)) do
			local entry = Bot.catalogEntry and Bot.catalogEntry(name)
			refilling = refilling or (qty > 0 and entry and entry.category == "food")
		end
	end
	Bot.alert(player, "no-food", refilling and "Acabou a comida. O bot compra mais na próxima reposição." or "Acabou a comida: sem ela a vida e a mana não se regeneram. Ponha comida na mochila (VIP: compra automática).", state)
	return false
end
Bot.eat = eat

-- Poupar poção: com a vida acima do limite de emergência, a magia de cura (que só gasta mana)
-- vem antes da poção de vida. Antes a regra da poção vinha primeiro e o bot bebia poção
-- mesmo podendo curar com magia (82 gp por ciclope nos dados de produção).
local function healSpellFirst(player, state, rules, hp)
	local e = economyCfg()
	if hp < (e.potionEmergencyPct or 35) or nowMs() < state.nextHealSpell or not player.castSpellByWords then
		return false
	end
	for _, rule in ipairs(rules) do
		if rule.kind == "spell" and rule.enabled and hp < rule.pct and Bot.canUseSpell(player, rule.name) then
			state.nextHealSpell = nowMs() + cfg().spellAttemptMs
			return Bot.cast(player, rule.name) and true or false
		end
	end
	return false
end

-- Poção de mana fora de luta: sem monstro por perto a mana volta sozinha; só bebe bem mais baixo.
local function manaLimit(player, state, pct)
	-- hunt em party: m�nimo de 70% tamb�m nas regras salvas do assistente (a po��o s� entra quando
	-- falta a m�dia dela, ent�o n�o passa de 100%) (14/12, Thiago)
	local partyCfg = state and state.party and Gerivia.Config and Gerivia.Config.party
	local partyMin = partyCfg and (partyCfg.partyManaAt or 70) or (state and state.party and 70)
	if partyMin and Gerivia.partyManaAt and player and player.getVocation then
		local voc = player:getVocation()
		local base = voc and voc.getBaseId and voc:getBaseId() or 0
		partyMin = Gerivia.partyManaAt(base) -- 15/12: druida e feiticeiro 85%
	end
	if partyMin and (tonumber(pct) or 0) < partyMin then
		pct = partyMin
	end
	if Bot.inFight and not Bot.inFight(player, state) then
		return math.max(5, pct - (economyCfg().idleManaDrop or 20))
	end
	return pct
end
Bot.manaLimit = manaLimit

-- Mago (sorcerer/druid) cura com magia: a poção de vida fica só para quando falta mana
-- para todas as magias de cura configuradas que ele consegue lançar.
local function spellHealVocation(player)
	local voc = player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	return (economyCfg().spellHealVocations or {})[base] == true
end
Bot.spellHealVocation = spellHealVocation

function Bot.hasManaForHealSpell(player, words)
	local list = type(words) == "table" and words or { words }
	for _, w in ipairs(list) do
		if w ~= "" and Bot.canUseSpell(player, w) then
			local spell = Bot.spell(w)
			local cost = spell and spell.mana and spell:mana() or 0
			if player:getMana() >= (tonumber(cost) or 0) then
				return true
			end
		end
	end
	return false
end

-- 19/12 (Thiago: "demora muito a recuperar a vida e a mana, 1 segundo ou mais"): magia de cura e
-- po��o t�m recargas separadas no jogo. Depois de curar com magia, a po��o de mana (e a de vida, s�
-- na emerg�ncia) sai no mesmo ciclo em vez de esperar o pr�ximo.
local function potionAfterSpell(player, state, s, rules)
	local hp = healthPercent(player)
	for _, rule in ipairs(rules) do
		if rule.enabled and rule.kind == "mana" and s.manaEnabled ~= 0 and manaPercent(player) < manaLimit(player, state, rule.pct) then
			if usePotion(player, state, Bot.potionOrFallback(player, rule.name, cfg().manaPotions), true) then
				return true
			end
		elseif rule.enabled and rule.kind == "health" and s.healEnabled ~= 0 and hp < rule.pct
			and hp < (economyCfg().potionEmergencyPct or 35) and not spellHealVocation(player) then
			local pot = Bot.potionOrFallback(player, rule.name, cfg().healthPotions)
			if not Bot.potionProblem(player, pot) and usePotion(player, state, pot, false) then
				return true
			end
		end
	end
	return false
end

local function heal(player, state, s)
    local hp = healthPercent(player)
    local rules = Bot.parseHealRules(s.healRules)
    if #rules > 0 then
        if healSpellFirst(player, state, rules, hp) then
            potionAfterSpell(player, state, s, rules)
            return
        end
        local skipHealthPotion = false
        if spellHealVocation(player) then
            local words = {}
            for _, rule in ipairs(rules) do
                if rule.kind == 'spell' and rule.enabled then words[#words + 1] = rule.name end
            end
            skipHealthPotion = Bot.hasManaForHealSpell(player, words)
            -- 14/12 (druida da party morreu com 0% de mana): sem mana para a magia de cura e com a vida
            -- fora do crítico, a poção de mana vem antes da de vida; senão a vez da poção sempre ia para
            -- a de vida e a mana nunca voltava
            if not skipHealthPotion and #words > 0 and s.manaEnabled ~= 0 and hp >= (cfg().manaFirstAboveHp or 30) then
                for _, rule in ipairs(rules) do
                    if rule.enabled and rule.kind == 'mana' and manaPercent(player) < manaLimit(player, state, rule.pct) then
                        if usePotion(player, state, Bot.potionOrFallback(player, rule.name, cfg().manaPotions), true) then return end
                        break
                    end
                end
            end
        end
        for _, rule in ipairs(rules) do
            local mana = rule.kind == 'mana'
            if rule.enabled and not (rule.kind == 'health' and skipHealthPotion) and (mana and s.manaEnabled ~= 0 or not mana and s.healEnabled ~= 0)
                and (mana and manaPercent(player) or hp) < (mana and manaLimit(player, state, rule.pct) or rule.pct) then
                if rule.kind == 'spell' then
                    if nowMs() >= state.nextHealSpell and player.castSpellByWords
                        and Bot.canUseSpell(player,rule.name) then
                        if Bot.cast(player, rule.name) then
                            state.nextHealSpell=nowMs()+cfg().spellAttemptMs
                            potionAfterSpell(player, state, s, rules)
                            return
                        end
                    end
                elseif rule.kind == 'rune' then
                    if Bot.useHealRune(player, state, rule.name) then return end
                else
                    -- acabou ou não serve: a próxima menor da mochila (Bot.potionOrFallback)
                    local pot = Bot.potionOrFallback(player, rule.name, mana and cfg().manaPotions or cfg().healthPotions)
                    if not Bot.potionProblem(player, pot) and usePotion(player, state, pot, mana) then return end
                end
            end
        end
        return
    end
	if s.healEnabled ~= 0 and s.healSpell ~= "" and hp < s.healSpellAt and nowMs() >= state.nextHealSpell and player.castSpellByWords and Bot.canUseSpell(player,s.healSpell) then
		state.nextHealSpell = nowMs() + cfg().spellAttemptMs
		-- poção de vida junto só com mana sobrando: senão gasta a vez da poção de mana e a mana acaba
		local withPotion = (tonumber(s.potionWithSpell) or 0) ~= 0 and manaPercent(player) >= (cfg().potionWithSpellMana or 50)
		if Bot.cast(player, s.healSpell) and not (withPotion and hp < s.healAt) then
			return -- com potionWithSpell e vida abaixo do healAt, a poção vai no mesmo ciclo
		end
	end
	local noSpellMana = spellHealVocation(player) and s.healSpell ~= "" and not Bot.hasManaForHealSpell(player, s.healSpell)
	if noSpellMana and s.manaEnabled ~= 0 and hp >= (cfg().manaFirstAboveHp or 30) and manaPercent(player) < manaLimit(player, state, s.manaAt)
		and usePotion(player, state, Bot.potionOrFallback(player, s.manaPotion, cfg().manaPotions), true) then
		return -- 14/12: sem mana para curar, a mana vem antes (ver acima)
	end
	if s.healEnabled ~= 0 and hp < s.healAt
		and (((tonumber(s.potionWithSpell) or 0) ~= 0 and manaPercent(player) >= (cfg().potionWithSpellMana or 50)) or not (spellHealVocation(player) and Bot.hasManaForHealSpell(player, s.healSpell))) then
		usePotion(player, state, Bot.potionOrFallback(player, s.healPotion, cfg().healthPotions), false)
	elseif s.manaEnabled ~= 0 and manaPercent(player) < manaLimit(player, state, s.manaAt) then
		usePotion(player, state, Bot.potionOrFallback(player, s.manaPotion, cfg().manaPotions), true)
	end
end

Bot.heal = heal

-- Alvos --------------------------------------------------------------------

local function isWanted(monster, targets)
	if Bot.monsterPriority and Bot.monsterPriority(monster:getName()) == 0 then
		return false -- regra do monstro: não atacar
	end
	if #targets == 0 then
		return true
	end
	local name = monster:getName():lower()
	for _, t in ipairs(targets) do
		if t == name or t:lower() == name then
			return true
		end
	end
	return false
end

-- Primeiro jogador de `others` (lista de otherPlayers, raio +2) dentro do raio de alvo.
local function otherPlayerNear(player, others)
	local pos = player:getPosition()
	local rx, ry = cfg().targetRangeX, cfg().targetRangeY
	for _, spec in ipairs(others) do
		local sp = spec:getPosition()
		if sp.z == pos.z and math.abs(sp.x - pos.x) <= rx and math.abs(sp.y - pos.y) <= ry then
			return spec
		end
	end
	return nil
end

-- Respawn dividido: não "rouba" criatura que está brigando com outro jogador
-- nem a que está mais perto de outro jogador do que de nós.
function Bot.isTakenByOther(player, monster, others)
	local mTarget = monster:getTarget()
	if mTarget and mTarget:getId() == player:getId() then
		return false -- a criatura está atacando o bot: ele revida
	end
	-- hunt em party: o monstro no companheiro (o tanque segurando) é de todos
	local PHunt = Gerivia.PartyHunt
	local function mate(c)
		return PHunt and PHunt.sameHunt and PHunt.sameHunt(player, c) or false
	end
	if mTarget and mTarget:isPlayer() then
		return not mate(mTarget)
	end
	local mPos = monster:getPosition()
	local myDist = player:getPosition():getDistance(mPos)
	for _, other in ipairs(others) do
		if mate(other) then
			goto continue
		end
		if other:getTarget() and other:getTarget():getId() == monster:getId() then
			return true
		end
		if other:getPosition():getDistance(mPos) < myDist then
			return true
		end
		::continue::
	end
	return false
end

local function otherPlayers(player)
	local out = {}
	local party = player:getParty()
	for _, spec in ipairs(Game.getSpectators(player:getPosition(), false, true, cfg().targetRangeX + 2, cfg().targetRangeX + 2, cfg().targetRangeY + 2, cfg().targetRangeY + 2)) do
		if spec:getId() ~= player:getId() and not spec:isInGhostMode() then
			local sameParty = party and spec:getParty() and spec:getParty() == party
			if not sameParty then
				out[#out + 1] = spec
			end
		end
	end
	return out
end

-- Modo "mais perto": distância + vida (100% vale combat.nearestHpWeight quadrados). Entre monstros a
-- distâncias parecidas fica o de menor vida (07/12, pedido do Thiago).
local function nearScore(pos, c)
	local weight = (cfg().combat or {}).nearestHpWeight or 1.5
	return pos:getDistance(c:getPosition()) + weight * healthPercent(c) / 100
end
Bot.nearScore = nearScore

-- Criatura mais perto que dá para alcançar. Ordena e só calcula o caminho
-- até achar a primeira alcançável (antes calculava para quase todas as candidatas).
local pickTarget

-- Manter dist�ncia: o alvo est� longe (al�m da dist�ncia + kiteSwitchExtra) e outro monstro da lista
-- est� perto (at� a dist�ncia + 1, o que faz o bot recuar): devolve esse outro, sen�o nil.
function Bot.kiteSwitchTarget(player, settings, pos, current, wanted, others)
	-- 16/12: vale tamb�m no modo autom�tico (mago e paladino recuam por padr�o); antes s� com
	-- "manter dist�ncia" escolhido � m�o e o bug continuava
	local mode = Bot.chaseModeNow and Bot.chaseModeNow(player, settings) or settings.chaseMode
	if mode ~= "distance" or not Bot.keepDistanceNow then
		return nil
	end
	local want = Bot.keepDistanceNow(player, settings)
	local far = pos:getDistance(current:getPosition())
	-- alvo ainda a 1 sqm da dist�ncia de recuo: d� para atacar, n�o troca; alvo fugindo: fica nele
	if far <= want + 1 or (Bot.isFleeing and Bot.isFleeing(current, settings)) then
		return nil
	end
	-- outro monstro j� perto (dentro da dist�ncia de recuo) e o alvo bem mais longe: ataca o de perto
	local near = pickTarget(player, wanted, others, nil)
	if near and near ~= current then
		local d = pos:getDistance(near:getPosition())
		if d <= want + 1 and d + ((cfg().combat or {}).kiteSwitchExtra or 2) <= far then
			return near
		end
	end
	return nil
end

pickTarget = function(player, targets, others, mode)
	local pos = player:getPosition()
	local candidates = {}
	others = others or {}
	for _, spec in ipairs(Game.getSpectators(pos, false, false, cfg().targetRangeX, cfg().targetRangeX, cfg().targetRangeY, cfg().targetRangeY)) do
		local sp = spec:getPosition()
		if spec:isMonster() and sp.z == pos.z and math.abs(sp.x - pos.x) <= cfg().targetRangeX
			and math.abs(sp.y - pos.y) <= cfg().targetRangeY and not spec:getMaster() and spec:getHealth() > 0 and isWanted(spec, targets) and not Bot.isTakenByOther(player, spec, others) then
			candidates[#candidates + 1] = { spec = spec, d = mode == "lowest" and pos:getDistance(spec:getPosition()) or nearScore(pos, spec), hp = mode == "lowest" and math.floor(healthPercent(spec)) or 0, i = #candidates,
				prio = Bot.monsterPriority and Bot.monsterPriority(spec:getName()) or 1 }
		end
	end
	local lowest = mode == "lowest"
	table.sort(candidates, function(a, b)
		if a.prio ~= b.prio then
			return a.prio > b.prio -- regra por monstro: prioridade maior primeiro
		end
		if lowest and a.hp ~= b.hp then
			return a.hp < b.hp
		end
		if a.d ~= b.d then
			return a.d < b.d
		end
		return a.i < b.i
	end)
	-- 17/12 (Warlocks): mago e paladino atacam de longe; o monstro a vista e no alcance da runa vale
	-- mesmo sem caminho a pe (as invocacoes fechavam o caminho e o druida ficava parado sem alvo)
	local voc = player.getVocation and player:getVocation()
	local base = voc and voc.getBaseId and voc:getBaseId() or 0
	local ranged = base == 1 or base == 2 or base == 3
	local reach = cfg().combat and cfg().combat.rangedReach or 7
	for _, c in ipairs(candidates) do
		local cp = c.spec:getPosition()
		if (ranged and pos.isSightClear and pos:getDistance(cp) <= reach and pos:isSightClear(cp)) or player:getPathTo(cp, 0, 1, true, true, 12) then
			return c.spec
		end
	end
	return Bot.blockingSummon(player, pos)
end

-- Invocação de monstro (war wolf do brutetamer, ghoul do necromancer...) é monstro de monstro.
function Bot.isMonsterSummon(c)
	local master = c and c.getMaster and c:getMaster()
	return master ~= nil and master ~= false and master.isMonster and master:isMonster() or false
end

-- 14/12 (teste das hunts): as invocações cercavam o personagem e o bot ficava parado sem alvo,
-- apanhando, porque só ataca monstro sem dono e os da lista estavam atrás delas (barbaros,
-- necromantes: 60 s "parado sem alvo" com 9 vivos). Sem alvo alcançável, ataca a invocação
-- alcançável mais perto (a colada primeiro) para abrir caminho.
function Bot.blockingSummon(player, pos)
	pos = pos or player:getPosition()
	local best, bestD
	for _, spec in ipairs(Game.getSpectators(pos, false, false, cfg().targetRangeX, cfg().targetRangeX, cfg().targetRangeY, cfg().targetRangeY)) do
		local sp = spec:getPosition()
		if spec:isMonster() and sp.z == pos.z and spec:getHealth() > 0 and Bot.isMonsterSummon(spec)
			and not (Bot.monsterPriority and Bot.monsterPriority(spec:getName()) == 0) then
			local d = pos:getDistance(sp)
			if (not bestD or d < bestD) and (d <= 1 or player:getPathTo(sp, 0, 1, true, true, 12)) then
				best, bestD = spec, d
			end
		end
	end
	return best
end

-- Alvo fugindo para finalizar: com "Perseguir com vida abaixo de" ligado (chaseLowHp > 0),
-- vale só para monstro que foge com a vida baixa (runHealth > 0; dragon: 300 de 1000),
-- quando a vida está abaixo desse % ou do ponto de fuga. Monstro que não foge (cyclops)
-- nunca conta: o paladino não sai da distância para encostar nele.
function Bot.isFleeing(target, s)
	local lowHp = tonumber(s and s.chaseLowHp) or 0
	if lowHp <= 0 or not target or not target.isMonster or not target:isMonster() then
		return false
	end
	local ok, run = pcall(function()
		local mt = target.getType and target:getType()
		return mt and mt.runHealth and mt:runHealth() or 0
	end)
	run = ok and tonumber(run) or 0
	if run <= 0 then
		return false
	end
	-- 15/12 (Thiago, frost dragons: "o paladin e magos est�o se aproximando antes deles correrem;
	-- com muitos monstros apanha de todos"): s� conta quando o monstro j� foge de verdade (vida no
	-- ponto de fuga dele). Antes valia tamb�m abaixo de chaseLowHp % e o bot ia para cima antes.
	return target:getHealth() <= run
end

-- Revalida perseguições; manter um alvo vivo não garante que continue acessível.
function Bot.selectCombatTarget(player, state, settings, others)
	if settings.attackEnabled == 0 then return nil end
	if Bot.useMonsterRules then
		Bot.useMonsterRules(settings) -- regras por monstro deste personagem valem neste tick
	end
	local current = player:getTarget()
	local pos, wanted = player:getPosition(), splitCached(settings.targets)
	-- hunt em party: primeiro o monstro que está num companheiro (fora o tanque), depois o mais
	-- perto de paladino/magos (o que mais pode virar), depois o de pouca vida (todos focam); o alvo fugindo termina antes (14/12, Thiago: "tem q matar primeiro esse
	-- monstro no paladin doq do kina")
	if state.party and Gerivia.PartyHunt and Gerivia.PartyHunt.peelTarget
		and not (current and current:isMonster() and current:getHealth() > 0 and Bot.isFleeing(current, settings)) then
		local PHunt = Gerivia.PartyHunt
		local ranged = state.party.role ~= "tank" and state.party.role ~= "melee"
		local grp = PHunt.groups and PHunt.groups[state.party.leaderGuid]
		-- monge na forma��o: fica no lugar dele ao lado do tanque e s� bate no que est� colado nele;
		-- correndo atr�s dos monstros ele sa�a do bloco e morria (14/12, Thiago)
		local holdMelee = state.party.role == "melee" and grp and grp.formation and not grp.barrier
		local function canHit(m)
			local mp = m and m:getPosition()
			if not mp or mp.z ~= pos.z then
				return false
			end
			if holdMelee then
				return pos:getDistance(mp) <= 1
			end
			if ranged then -- distância: basta ver e alcançar (runa/flecha), sem caminho a pé
				return pos:getDistance(mp) <= (cfg().combat and cfg().combat.rangedReach or 7) and pos:isSightClear(mp)
			end
			return pos:getDistance(mp) <= 1 or player:getPathTo(mp, 0, 1, true, true, 12)
		end
		local rescue = PHunt.mageRescueTarget and PHunt.mageRescueTarget(player, state)
		if rescue then
			return rescue -- monstro num mago: paladino e monge v�o at� ele (14/12, Thiago)
		end
		local peel = PHunt.peelTarget(player, state)
		if peel and canHit(peel) then
			return peel
		end
		local threat = PHunt.threatTarget and PHunt.threatTarget(player, state)
		if threat and canHit(threat) then
			return threat
		end
		local focus = PHunt.focusTarget and PHunt.focusTarget(player, state)
		if focus and canHit(focus) then
			return focus
		end
		if holdMelee then
			local best, bestHp
			for _, spec in ipairs(Game.getSpectators(pos, false, false, 1, 1, 1, 1)) do
				if spec:isMonster() and not (spec.getMaster and spec:getMaster()) and spec:getHealth() > 0 and canHit(spec) then
					local hp = spec:getHealth() * 100 / math.max(1, spec:getMaxHealth())
					if not bestHp or hp < bestHp then
						best, bestHp = spec, hp
					end
				end
			end
			return best -- nada colado: fica sem alvo, parado no lugar
		end
	end
	-- hunt com mercenários: defende a druida e o arqueiro, depois o tanque (16/12, Thiago)
	if not state.party and Gerivia.Mercs and Gerivia.Mercs.protectTarget
		and not (current and current:isMonster() and current:getHealth() > 0 and Bot.isFleeing(current, settings)) then
		local reach = cfg().combat and cfg().combat.rangedReach or 7
		local guard = Gerivia.Mercs.protectTarget(player, function(m)
			local mp = m:getPosition()
			if mp.z ~= pos.z then
				return false
			end
			if pos:getDistance(mp) <= 1 then
				return true
			end
			local voc = player:getVocation()
			local base = voc and voc.getBaseId and voc:getBaseId() or 0
			if base == 1 or base == 2 or base == 3 then -- sorcerer, druid, paladin: à distância
				return pos:getDistance(mp) <= reach and pos:isSightClear(mp)
			end
			return player:getPathTo(mp, 0, 1, true, true, 12)
		end)
		if guard then
			return guard
		end
	end
	local fleeing = current and Bot.isFleeing(current, settings)
	if current then
		local cp = current:getPosition()
		local extra = fleeing and ((cfg().combat or {}).fleeExtraRange or 3) or 0
		local summon = Bot.isMonsterSummon(current) and state.summonTarget == current:getId()
		if not current:isMonster() or (current:getMaster() and not summon) or current:getHealth() <= 0
			or cp.z ~= pos.z or math.abs(cp.x - pos.x) > cfg().targetRangeX + extra
			or math.abs(cp.y - pos.y) > cfg().targetRangeY + extra or (not summon and not isWanted(current, wanted))
			or (cfg().shareRespawn and Bot.isTakenByOther(player, current, others)) then
			current = nil
		end
	end
	if not current or nowMs() >= (state.nextTargetReview or 0) then
		state.nextTargetReview = nowMs() + 1000
		local lowest = settings.targetMode == "lowest"
		local best = pickTarget(player, wanted, others, lowest and "lowest" or nil)
		if current then
			-- o caminho falha por um instante (outro monstro no meio): largar e pegar de novo no
			-- tick seguinte fazia o quadrado do alvo piscar. Só larga após 3 revisões seguidas sem
			-- caminho, e nunca o monstro colado.
			if pos:getDistance(current:getPosition()) <= 1 or player:getPathTo(current:getPosition(), 0, 1, true, true, 12)
				or (fleeing and Bot.fieldPath(player, pos, current:getPosition(), (cfg().combat or {}).fieldMaxDist or 10)) then
				state.targetNoPath = 0
			else
				state.targetNoPath = (state.targetNoPath or 0) + 1
				if state.targetNoPath >= 3 then
					current, state.targetNoPath = nil, 0
				end
			end
		end
		local prioOf = Bot.monsterPriority or function() return 1 end
		if current and best and best ~= current and Bot.isMonsterSummon(current) and not Bot.isMonsterSummon(best) then
			current = best -- abriu caminho até um monstro da lista: volta para ele
		elseif current and best and best ~= current and prioOf(best:getName()) > prioOf(current:getName()) then
			current = best -- apareceu um monstro de prioridade maior
		elseif current and Bot.kiteSwitchTarget(player, settings, pos, current, wanted, others) then
			-- 15/12 (Thiago, paladino nos frost dragons): recuando de um monstro perto com o alvo longe,
			-- ataca o de perto (antes o alvo sa�a da tela e n�o atacava ningu�m)
			current = Bot.kiteSwitchTarget(player, settings, pos, current, wanted, others)
		elseif current and fleeing and not (best and best ~= current and Bot.isFleeing(best, settings)) then
			-- alvo fugindo: fica nele até matar (antes trocava pelo mais perto e o monstro escapava)
		elseif lowest then
			-- menor vida: só troca se o outro estiver bem mais fraco (combat.lowestHpGap pontos de %),
			-- para não ficar pulando de alvo a cada golpe
			local gap = (cfg().combat or {}).lowestHpGap or 25
			if not current or (best and best ~= current and healthPercent(best) + gap <= healthPercent(current)) then
				current = best
			end
		elseif not current then
			current = best
		elseif best and best ~= current then
			-- mais perto, contando a vida: troca se o outro ganhar com folga; com o alvo colado,
			-- só troca por outro também colado (não sai andando no meio da luta)
			local margin = (cfg().combat or {}).nearestSwitchMargin or 0.75
			local adjacent = pos:getDistance(current:getPosition()) <= 1
			if (not adjacent or pos:getDistance(best:getPosition()) <= 1)
				and nearScore(pos, best) + margin <= nearScore(pos, current) then
				current = best
			end
		end
	end
	state.summonTarget = current and Bot.isMonsterSummon(current) and current:getId() or nil
	return current
end

-- Runas de ataque que o personagem consegue usar agora (na ordem da config).
function Bot.isAttackRune(name)
	for _, n in ipairs(cfg().attackRunes or {}) do
		if n == name then
			return true
		end
	end
	return false
end

function Bot.usableAttackRunes(player)
	local out = {}
	for _, name in ipairs(cfg().attackRunes or {}) do
		if not (Bot.supplyProblem and Bot.supplyProblem(player, name)) then
			out[#out + 1] = name
		end
	end
	return out
end

-- Jogador na área de uma magia/runa: não usa e avisa (o aviso se repete de tempos em tempos).
local function blockedByPlayer(player, state, what, blocker)
	state.areaBlocked = blocker:getName()
	Bot.alert(player, "area-player", string.format("%s na área: o bot não usou %s para não acertar.", blocker:getName(), what), state)
end

local runeIds = {}
-- Usa a runa escolhida no alvo (C++ player:useRuneOnCreature). Devolve true se usou.
local function useAttackRune(player, state, s, target, others)
	local name = s.attackRune or ""
	if name == "" or not target or not player.useRuneOnCreature then
		return false
	end
	local id = runeIds[name]
	if not id then
		local itemType = ItemType(name)
		id = itemType and itemType:getId() or 0
		runeIds[name] = id
	end
	if id == 0 then
		return false
	end
	if player:getItemCount(id) < 1 then
		local refilling = player:isVip() and (Bot.refillTargets(s)[name] or 0) > 0
		Bot.alert(player, "no-rune", string.format("Acabaram as %s.%s", name, refilling and " O bot compra mais na próxima reposição." or " Compre mais ou use a compra automática (VIP)."), state)
		return false
	end
	local problem = Bot.supplyProblem and Bot.supplyProblem(player, name)
	if problem then
		Bot.alert(player, "rune-rule", problem, state)
		return false
	end
	if not Bot.hpAllows(s, name, target) then
		return false -- a runa está guardada para outra vida do alvo (ex.: finalizar)
	end
	-- runa sem área (SD...): só com X+ bichos na tela (regra do painel; sem regra = sempre)
	if not Bot.hasAreaShape(name) then
		local rule = Bot.parseSpellOpts(s.spellOpts)[name]
		if rule and (rule.min or 1) > 1 and Bot.screenMonsters(player) < rule.min then
			return false
		end
	end
	-- runa de área (GFB, avalanche...): mínimo de monstros e nenhum jogador na área do alvo
	local need, avoid = Bot.spellRule(s, name)
	local aimed, _, blocker = Bot.aimAttackRune(player, name, target, others, need, avoid)
	-- 16/12: sem o m�nimo em volta do alvo, mira no monstro do meio do bolo (tanque segurando)
	if not aimed and need > 1 and Bot.bestRuneTarget then
		local alt = Bot.bestRuneTarget(player, name, target, others, need, avoid)
		if alt then
			target, aimed, blocker = alt, true, nil
		end
	end
	if blocker then
		blockedByPlayer(player, state, name, blocker)
		return false
	end
	if not aimed then
		return false
	end
	-- runa usa a recarga do grupo de ataque: com ela ativa o servidor responderia "exhausted"
	if CONDITION_SPELLGROUPCOOLDOWN and player.hasCondition and player:hasCondition(CONDITION_SPELLGROUPCOOLDOWN, 1) then
		return false, "cooldown"
	end
	if player:useRuneOnCreature(id, target) then
		state.runesUsed = (state.runesUsed or 0) + 1
		state.supplyCost = (state.supplyCost or 0) + (Bot.supplyPrice and Bot.supplyPrice(name) or 0)
		return true
	end
	return false
end

-- Combate por vocação --------------------------------------------------------

-- Deslocamento de cada direção (DIRECTION_NORTH = 0 ... DIRECTION_NORTHEAST = 7).
local DIR_OFFSET = {
	[0] = { 0, -1 },
	[1] = { 1, 0 },
	[2] = { 0, 1 },
	[3] = { -1, 0 },
	[4] = { -1, 1 },
	[5] = { 1, 1 },
	[6] = { -1, -1 },
	[7] = { 1, -1 },
}


local function combatCfg()
	return cfg().combat or {}
end

Bot.FIGHT_MODES = { offensive = 1, balanced = 2, defensive = 3 }
Bot.CHASE_MODES = { "auto", "chase", "stand", "distance" }

local function vocationBase(player)
	local voc = player:getVocation()
	return voc and voc.getBaseId and voc:getBaseId() or 0
end

-- auto: vocações com distância padrão (magos e paladinos) kitam; as outras perseguem.
function Bot.chaseModeNow(player, s)
	if s.walkEnabled == 0 then return "stand" end
	local m = s.chaseMode
	if m == "chase" or m == "stand" or m == "distance" then
		return m
	end
	return (combatCfg().defaultDistance or {})[vocationBase(player)] and "distance" or "chase"
end

function Bot.keepDistanceNow(player, s)
	local c = combatCfg()
	local d = tonumber(s.keepDistance) or 0
	if d <= 0 then
		d = (c.defaultDistance or {})[vocationBase(player)] or 3
	end
	-- não se afasta além do alcance das magias de alvo (exori vis: 3); senão fica turnos sem
	-- atacar (14/12, Thiago)
	local reach = Bot.targetSpellReach(s)
	if reach and d > reach then
		d = reach
	end
	return math.max(c.minDistance or 2, math.min(c.maxDistance or 5, math.floor(d)))
end

-- Menor alcance das magias de ataque de alvo configuradas (nil = nenhuma). 19/12 (Thiago: "fica
-- muito longe pra soltar a magia, 2 ou 3 ataques s� da wand"): com o maior (exori amp vis, 4) o mago
-- ficava a 4 sqm e o exori gran vis/frigo (3) n�o sa�am.
function Bot.targetSpellReach(s)
	local reach
	for _, words in ipairs(splitCached(s.attackSpells or "")) do
		local spell = Bot.spell and Bot.spell(words)
		local ok, need, range = pcall(function()
			return spell and ((spell.needTarget and spell:needTarget()) or (spell.needCasterTargetOrDirection and spell:needCasterTargetOrDirection())), spell and spell.range and spell:range()
		end)
		range = ok and need and tonumber(range) or nil
		if range and range > 0 and (not reach or range < reach) then
			reach = range
		end
	end
	return reach
end

-- Põe o modo de ataque (ofensivo/balanceado/defensivo) escolhido; "" deixa o do jogador.
function Bot.applyFightMode(player, s)
	local mode = Bot.FIGHT_MODES[s.fightMode or ""]
	if mode and player.setFightMode and player.getFightMode and player:getFightMode() ~= mode then
		player:setFightMode(mode)
	end
end

-- Volta os botões de ataque/perseguir como estavam antes de ligar o bot.
function Bot.restoreModes(player, state)
	if state.prevFightMode and player.setFightMode and player.getFightMode and player:getFightMode() ~= state.prevFightMode then
		player:setFightMode(state.prevFightMode)
	end
	if state.prevChaseMode ~= nil and player.setChaseMode and player.hasChaseMode and player:hasChaseMode() ~= state.prevChaseMode then
		player:setChaseMode(state.prevChaseMode)
	end
end

local RETURN_OK = RETURNVALUE_NOERROR or 0

-- Dá para pisar ali? (sem buraco/escada, sem zona protegida, sem parede nem criatura)
function Bot.canStepOn(player, pos)
	if not Tile then
		return true
	end
	local tile = Tile(pos)
	if not tile or Bot.isUnsafeTile(pos) or tile:hasFlag(TILESTATE_PROTECTIONZONE) then
		return false
	end
	if tile.queryAdd then
		return tile:queryAdd(player) == RETURN_OK
	end
	return (not tile.getGround or tile:getGround() ~= nil) and not (tile.getTopCreature and tile:getTopCreature())
end

-- Recuo inteligente (como o ElfBot): olha TODOS os monstros por perto, não só o alvo.
-- Nota cada quadrado vizinho (e ficar parado) por: distância ao monstro mais perto (o mais
-- importante), soma das distâncias aos demais, saída livre (evita beco e canto), visão e alcance
-- do alvo, linha de beam/onda e passo na diagonal (demora mais). Nunca encosta em outro monstro
-- para fugir de um, nem corre na direção de outro. nil = ficar é o melhor.
-- Desempenho (07/12): a fuga nota 9 quadrados e, para cada um, mais 8 à frente; antes cada conta
-- pedia a posição de cada monstro ao jogo e consultava o mesmo chão várias vezes (~6% do Lua com
-- 100 bots). O ctx guarda as posições dos monstros (x, y, z) e o resultado de canStepOn por quadrado.
local function retreatCtx(player, monsters)
	local mp = {}
	for i, m in ipairs(monsters) do
		local q = m:getPosition()
		mp[i] = { q.x, q.y, q.z }
	end
	return { player = player, mp = mp, step = {} }
end

local function ctxStep(ctx, x, y, z)
	local k = (z * 65536 + x) * 65536 + y
	local v = ctx.step[k]
	if v == nil then
		v = Bot.canStepOn(ctx.player, Position(x, y, z)) and true or false
		ctx.step[k] = v
	end
	return v
end

-- getDistance do jogo: o maior entre |dx|, |dy| e |dz|
local function dist3(ax, ay, az, b)
	local dx, dy, dz = math.abs(ax - b[1]), math.abs(ay - b[2]), math.abs(az - b[3])
	return math.max(dx, dy, dz)
end

local function freeAround(ctx, np)
	local n = 0
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local qx, qy = np.x + o[1], np.y + o[2]
		local blocked = false
		for _, m in ipairs(ctx.mp) do
			if m[1] == qx and m[2] == qy then
				blocked = true
				break
			end
		end
		if not blocked and ctxStep(ctx, qx, qy, np.z) then
			n = n + 1
		end
	end
	return n
end

function Bot.retreatScore(player, target, monsters, threats, np, want, ctx)
	ctx = ctx or retreatCtx(player, monsters)
	local t = target:getPosition()
	local tp = { t.x, t.y, t.z }
	local minD, sum = 99, 0
	for _, m in ipairs(ctx.mp) do
		local d = dist3(np.x, np.y, np.z, m)
		minD = math.min(minD, d)
		sum = sum + math.min(d, want + 2)
	end
	if #ctx.mp == 0 then
		minD = dist3(np.x, np.y, np.z, tp)
	end
	local score = math.min(minD, want + 1) * 20 + sum * 2
	-- olha um passo à frente: daqui dá para continuar fugindo?
	local future = 0
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local qx, qy = np.x + o[1], np.y + o[2]
		if ctxStep(ctx, qx, qy, np.z) then
			local m2 = 99
			for _, m in ipairs(ctx.mp) do
				m2 = math.min(m2, dist3(qx, qy, np.z, m))
			end
			if #ctx.mp == 0 then
				m2 = dist3(qx, qy, np.z, tp)
			end
			future = math.max(future, math.min(m2, want + 1))
		end
	end
	score = score + future * 8
	local free = freeAround(ctx, np)
	score = score + math.min(free, 5) * 3
	if free <= 2 then
		score = score - 15 -- beco ou canto: fica preso na próxima volta
	end
	local dt = dist3(np.x, np.y, np.z, tp)
	if dt > want + 2 then
		score = score - 10 * (dt - want - 2) -- não sai do alcance do alvo
	end
	if np.isSightClear and not np:isSightClear(t) then
		score = score - 6
	end
	-- 15/12 (Thiago: "corre de mais de um monstro que d� beam e n�o sai da reta"): conta cada monstro
	-- que pega o quadrado (antes 14 fixos, menos que um quadrado de dist�ncia: ficava na reta)
	if threats and #threats > 0 then
		score = score - (combatCfg().kiteLinePenalty or 30) * Bot.lineCount(threats, np)
	end
	return score, minD
end

function Bot.retreatDirection(player, target, monsters, threats, want)
	local p = player:getPosition()
	want = want or 3
	monsters = monsters or {}
	local hasTarget = false
	for _, m in ipairs(monsters) do
		if m == target or (m.getId and target.getId and m:getId() == target:getId()) then
			hasTarget = true
			break
		end
	end
	if not hasTarget then
		monsters = { target, unpack and unpack(monsters) or table.unpack(monsters) }
	end
	local ctx = retreatCtx(player, monsters)
	local stay, stayMin = Bot.retreatScore(player, target, monsters, threats, p, want, ctx)
	-- ficar parado com o monstro perseguindo = ele chega mais perto no próximo passo: andar de lado
	-- (mesma distância, ex.: ao longo da parede) vale mais que esperar (combat.kiteStayPenalty, 10/12)
	local best, bestScore = nil, stay - (combatCfg().kiteStayPenalty or 10)
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local np = Position(p.x + o[1], p.y + o[2], p.z)
		if ctxStep(ctx, np.x, np.y, np.z) then
			local score, minD = Bot.retreatScore(player, target, monsters, threats, np, want, ctx)
			if minD >= stayMin then -- nunca fica mais perto de um monstro do que já está
				if dir >= 4 then
					-- passo na diagonal demora 3x no Canary (WALK_DIAGONAL_EXTRA_COST): o monstro alcança.
					-- Só vale se ganhar distância que nenhum passo reto ganha (10/12).
					score = score - (combatCfg().kiteDiagonalPenalty or 12)
				end
				if score > bestScore then
					best, bestScore = dir, score
				end
			end
		end
	end
	return best
end

local function stepDirections(player, dirs)
	if player.autoWalk then
		player:autoWalk(dirs)
	else
		player:move(dirs[1])
	end
end

local function nearbyMonsters(player, radius)
	local out = {}
	for _, spec in ipairs(Game.getSpectators(player:getPosition(), false, false, radius, radius, radius, radius)) do
		if spec:isMonster() and not spec:getMaster() and spec:getHealth() > 0 then
			out[#out + 1] = spec
		end
	end
	return out
end
Bot.nearbyMonsters = nearbyMonsters

-- Monstros na tela (mesmo andar, área de alvo do bot), sem invocações.
function Bot.screenMonsters(player)
	local pos, rx, ry = player:getPosition(), cfg().targetRangeX, cfg().targetRangeY
	local n = 0
	for _, spec in ipairs(Game.getSpectators(pos, false, false, rx, rx, ry, ry)) do
		local sp = spec:getPosition()
		if spec:isMonster() and sp.z == pos.z and not spec:getMaster() and spec:getHealth() > 0 then
			n = n + 1
		end
	end
	return n
end

-- Em luta: com alvo ou monstro por perto (usado para não beber poção de mana à toa).
function Bot.inFight(player, state)
	if player:getTarget() then
		return true
	end
	return #nearbyMonsters(player, (cfg().economy or {}).fightRadius or 7) > 0
end

-- Posição no combate: fora da linha de quem solta beam/onda -----------------------------
-- Gerivia.BotLineMonsters (lib/gerivia_bot_line_monsters.lua, gerado do datapack) traz os
-- ataques com length/spread. No Canary a área começa um sqm à frente do monstro, na direção
-- em que ele olha (N/L/S/O, virado para o alvo); a meia-largura a d sqm é
-- floor(L/s) - floor((L-d)/s) (0 no beam). A diagonal escapa do beam e das ondas comuns.
local ALWAYS_LINE = { { 8, 0 } } -- modo "sempre": trata o alvo como se soltasse beam de 8 sqm

function Bot.lineShapes(monster, s, target)
	local mode = s.lineMode or "off"
	if mode == "off" then
		return nil
	end
	local shapes = (Gerivia.BotLineMonsters or {})[monster:getName():lower()]
	if mode == "always" and target and monster:getId() == target:getId() then
		return shapes or ALWAYS_LINE
	end
	return shapes
end

-- A área de um monstro em mpos, virado para pos, pega pos?
function Bot.lineHits(mpos, shapes, pos)
	local dx, dy = pos.x - mpos.x, pos.y - mpos.y
	if dx == 0 and dy == 0 then
		return false
	end
	local function hit(along, perp)
		for _, sh in ipairs(shapes) do
			local len, spread = sh[1], sh[2]
			if along >= 1 and along <= len then
				local half = spread > 0 and (math.floor(len / spread) - math.floor((len - along) / spread)) or 0
				if math.abs(perp) <= half then
					return true
				end
			end
		end
		return false
	end
	local ax, ay = math.abs(dx), math.abs(dy)
	-- quem está exatamente na diagonal pode ser olhado pelos dois lados: confere os dois
	return (ax >= ay and hit(ax, dy)) or (ay >= ax and hit(ay, dx))
end

-- Monstros que soltam linha perto (com a forma de cada um).
function Bot.lineThreats(player, s, target)
	local out = {}
	if (s.lineMode or "off") == "off" then
		return out
	end
	local z = player:getPosition().z
	for _, m in ipairs(nearbyMonsters(player, 8)) do
		local shapes = m:getPosition().z == z and Bot.lineShapes(m, s, target)
		if shapes then
			-- fake: só o modo "sempre" (o alvo não solta beam de verdade)
			out[#out + 1] = { pos = m:getPosition(), shapes = shapes, fake = shapes == ALWAYS_LINE or nil }
		end
	end
	return out
end

function Bot.lineCount(threats, pos)
	local n = 0
	for _, t in ipairs(threats) do
		if Bot.lineHits(t.pos, t.shapes, pos) then
			n = n + 1
		end
	end
	return n
end

function Bot.inLine(threats, pos)
	for _, t in ipairs(threats) do
		if Bot.lineHits(t.pos, t.shapes, pos) then
			return true
		end
	end
	return false
end

-- Um passo para fora da linha, sem perder o alvo: no perseguir fica colado no alvo (na
-- diagonal); no manter distância fica a +-1 sqm da distância escolhida e com visão.
-- Um passo por vez, com intervalo (combat.lineStepMs), para não ficar andando sem parar.
function Bot.lineStep(player, target, threats, mode, want)
	local p, t = player:getPosition(), target:getPosition()
	if not Bot.inLine(threats, p) then
		return nil
	end
	local best, bestScore
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local np = Position(p.x + o[1], p.y + o[2], p.z)
		local d = np:getDistance(t)
		local ok = not Bot.inLine(threats, np) and Bot.canStepOn(player, np)
		if ok and mode == "chase" then
			ok = d == 1
		elseif ok then
			ok = d >= 2 and math.abs(d - want) <= 1 and (not np.isSightClear or np:isSightClear(t))
		end
		if ok then
			local score = -math.abs(d - (mode == "chase" and 1 or want)) * 5
			if math.abs(np.x - t.x) == math.abs(np.y - t.y) then
				score = score + 3 -- diagonal exata do alvo
			end
			if dir >= 4 then
				score = score - 1 -- passo na diagonal demora mais
			end
			if not bestScore or score > bestScore then
				best, bestScore = dir, score
			end
		end
	end
	return best
end

-- Só as linhas de verdade (beam/onda do monstro); tira a diagonal do modo "sempre".
function Bot.realLineThreats(threats)
	local out = {}
	for _, t in ipairs(threats) do
		if not t.fake then
			out[#out + 1] = t
		end
	end
	return out
end

-- Beam do mago (16/12, Thiago: "os magos devem usar magias de beam também, se posicionar e
-- atacar"). O beam é uma reta de 1 sqm: só pega 2+ monstros com eles enfileirados com o alvo.
-- Primeira magia de beam configurada (área ou lista de ataque) pronta agora (recarga, grupo,
-- mana e a mana guardada para curar) e permitida na vida do alvo.
function Bot.readyBeam(player, s, target)
	local list = { s.areaSpell or "" }
	for _, w in ipairs(splitCached(s.attackSpells or "")) do
		list[#list + 1] = w
	end
	for _, words in ipairs(list) do
		if words ~= "" and Bot.isBeamSpell and Bot.isBeamSpell(words) and Bot.canUseSpell(player, words)
			and Bot.spellReady(player, words) and Bot.attackKeepsHealMana(player, s, words) and Bot.hpAllows(s, words, target) then
			return words
		end
	end
	return nil
end

-- Um passo para enfileirar os monstros na reta do beam. Conservador: só no manter distância,
-- só com o beam pronto, um passo (combat.beamStepMs entre um e outro) e só para um quadrado
-- livre que continua a want+ sqm de todo monstro hostil, a até want+1 do alvo e com visão,
-- fora da linha de beam/onda de monstro e sem jogador na reta. Já alinhado: fica (a mira vira).
-- Devolve a direção do passo ou nil.
function Bot.beamStep(player, state, s, target, want, threats, others)
	local c = combatCfg()
	if c.beamStep == false or nowMs() < (state.nextBeamStep or 0) then
		return nil
	end
	local words = Bot.readyBeam(player, s, target)
	if not words then
		return nil
	end
	local need, avoid = Bot.spellRule(s, words)
	need = math.max(2, need)
	local p = player:getPosition()
	local here, blocker = Bot.spellHitsFrom(player, words, target, p, others)
	if here and here >= need and not (avoid and blocker) then
		return nil -- já pega: só falta lançar
	end
	local around = {}
	for _, m in ipairs(nearbyMonsters(player, want + 3)) do
		if Bot.kiteThreat(m, target) then
			around[#around + 1] = m:getPosition()
		end
	end
	-- poucos monstros por perto: nem procura
	if #around < need then
		return nil
	end
	local real = Bot.realLineThreats(threats or {})
	local tp = target:getPosition()
	local best, bestScore
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local np = Position(p.x + o[1], p.y + o[2], p.z)
		local d = np:getDistance(tp)
		-- o beam tem 1 sqm de largura: o alvo precisa ficar na mesma coluna ou linha (corta as contas)
		local ok = (np.x == tp.x or np.y == tp.y) and d >= 2 and d <= want + 1 and not Bot.inLine(real, np)
		if ok then
			for _, mp in ipairs(around) do
				if np:getDistance(mp) < want then
					ok = false
					break
				end
			end
		end
		local hits, blk
		if ok then
			hits, blk = Bot.spellHitsFrom(player, words, target, np, others)
			ok = hits and hits >= need and not (avoid and blk) and Bot.canStepOn(player, np)
		end
		if ok then
			local score = hits * 10 - (dir >= 4 and 1 or 0) -- passo na diagonal demora mais
			if not bestScore or score > bestScore then
				best, bestScore = dir, score
			end
		end
	end
	if best then
		state.nextBeamStep = nowMs() + (c.beamStepMs or 2500)
		-- segura a reta até o beam sair (o modo "sempre" tiraria o mago da linha do alvo)
		state.beamHoldUntil = nowMs() + (c.beamHoldMs or 2000)
	else
		state.nextBeamStep = nowMs() + (c.beamRetryMs or 1000) -- nenhum quadrado bom: não reconta a cada passo
	end
	return best
end

-- UE do mago (19/12, Thiago: "se tiver mais de dois deve se posicionar pra pegar em mais"): com
-- a magia de �rea (n�o beam) pronta e 2+ monstros por perto, um passo para o quadrado vizinho
-- onde ela pega mais monstros (pelo menos o m�nimo da �rea). S� com a vida acima do modo seguro
-- (e de combat.areaStepMinHp); segura o recuo at� a magia sair. Devolve a dire��o ou nil.
function Bot.areaStep(player, state, s, target, others)
	local c = combatCfg()
	local words = s.areaSpell or ""
	if c.areaStep == false or words == "" or nowMs() < (state.nextAreaStep or 0) or not target then
		return nil
	end
	if Bot.isBeamSpell and Bot.isBeamSpell(words) then
		return nil -- beam tem o passo dele (Bot.beamStep)
	end
	if not (Bot.canUseSpell(player, words) and Bot.spellReady(player, words) and Bot.attackKeepsHealMana(player, s, words)
		and Bot.hpAllows(s, words, target)) then
		return nil
	end
	if Bot.healthPercent(player) < math.max(tonumber(s.safeHp) or 0, c.areaStepMinHp or 60) then
		return nil
	end
	local need, avoid = Bot.spellRule(s, words)
	need = math.max(2, need)
	local p = player:getPosition()
	local here, blocker = Bot.spellHitsFrom(player, words, target, p, others)
	here = (here and not (avoid and blocker)) and here or 0
	local nearby = 0
	for _, m in ipairs(nearbyMonsters(player, 5)) do
		if Bot.kiteThreat(m, target) then
			nearby = nearby + 1
		end
	end
	if nearby < need or nearby <= here then
		return nil -- poucos monstros, ou a �rea j� pega todos que est�o perto
	end
	local best, bestScore
	for dir = 0, 7 do
		local o = DIR_OFFSET[dir]
		local np = Position(p.x + o[1], p.y + o[2], p.z)
		local hits, blk = Bot.spellHitsFrom(player, words, target, np, others)
		if hits and hits >= need and hits > here and not (avoid and blk) and Bot.canStepOn(player, np) then
			local score = hits * 10 - (dir >= 4 and 1 or 0) -- passo na diagonal demora mais
			if not bestScore or score > bestScore then
				best, bestScore = dir, score
			end
		end
	end
	if best then
		state.nextAreaStep = nowMs() + (c.areaStepMs or 2500)
		state.areaHoldUntil = nowMs() + (c.areaHoldMs or 1500) -- n�o recua antes da UE sair
	else
		state.nextAreaStep = nowMs() + (c.areaRetryMs or 1000)
	end
	return best
end

-- Monstro do qual vale recuar: o alvo e os hostis (rabbit, deer e outros bichos passivos não
-- atacam; contar com eles travava o recuo num campo cheio deles).
function Bot.kiteThreat(m, target)
	if m == target or (target and m.getId and m:getId() == target:getId()) then
		return true
	end
	local ok, hostile = pcall(function()
		local mt = m.getType and m:getType()
		if mt and mt.isHostile then
			return mt:isHostile()
		end
		return true
	end)
	return not ok or hostile ~= false
end

-- Recuo do "manter distância" (10/12: o mago andava e parava e o dragão chegava a 1-2 sqm).
-- Antes só recuava com o monstro a menos que a distância (closest < want) e parava assim que
-- chegava nela: o monstro dava mais um passo, o bot esperava o próximo tick (500 ms; sem cliente
-- 1 s) e o passo seguinte, muitas vezes na diagonal (3x mais lento no Canary). Agora:
-- * começa a recuar com o alvo OU qualquer outro monstro mais perto que a distância (< want) e,
--   já recuando (monstro perseguindo), continua andando com ele na distância escolhida (<= want):
--   fica entre want e want+1 sem parar a cada passo. Monstro parado a want sqm não faz andar
--   (strike de mago tem alcance 3: o padrão de druid e sorcerer é 3);
-- * um passo por ordem (o Canary dá o passo assim que o anterior termina; ordem de vários passos
--   espera um passo inteiro antes de sair) e uma conferência extra entre um tick e outro
--   (combat.kiteFollowMs), para o próximo passo já estar na fila quando o anterior acabar;
-- * com monstro a até want+1 (state.kiteAlert) não usa o tick leve (sem cliente: 1x por segundo).
-- true = está recuando (ou encurralado): não se aproxima neste tick.
function Bot.kiteStep(player, state, s, target, want, threats, followUp)
	local p = player:getPosition()
	local around = {}
	for _, m in ipairs(nearbyMonsters(player, want + 3)) do
		if Bot.kiteThreat(m, target) then
			around[#around + 1] = m
		end
	end
	local closest = p:getDistance(target:getPosition())
	for _, m in ipairs(around) do
		closest = math.min(closest, p:getDistance(m:getPosition()))
	end
	local id = target:getId()
	if closest > want + 1 then
		state.kiteTarget, state.kiteAlert = nil, nil
		return false
	end
	-- monstro a até want+1: confere de novo antes do próximo tick e não usa o tick leve
	state.kiteAlert = id
	local every = tonumber(combatCfg().kiteFollowMs) or 0
	if not followUp and every > 0 and not state.kiteFollowPending and player.getId then
		state.kiteFollowPending = true
		addEvent(Bot.kiteFollow, every, player:getId(), state.session, id)
	end
	local kiting = state.kiteTarget == id
	if closest > want or (closest == want and not kiting) then
		return false -- longe o bastante, ou parado na distância certa: fica e ataca
	end
	local dir = Bot.retreatDirection(player, target, around, threats, want)
	if not dir then
		return closest < want -- encurralado perto demais: fica e ataca, sem se aproximar
	end
	stepDirections(player, { dir })
	state.phase = "retreating"
	state.kiteTarget = id
	return true
end

-- Conferência do recuo entre dois ticks (só o movimento; alvo, cura e ataque ficam no tick).
function Bot.kiteFollow(playerId, session, targetId)
	local state = Bot.active[playerId]
	if not state then
		return
	end
	state.kiteFollowPending = nil
	if state.session ~= session or state.kiteAlert ~= targetId then
		return
	end
	local player = Player(playerId)
	local target = player and player:getTarget()
	if not target or target:getId() ~= targetId or (state.guid and player:getGuid() ~= state.guid) then
		return
	end
	local s = Bot.getSettings(player)
	if s.walkEnabled == 0 or Bot.chaseModeNow(player, s) ~= "distance" or Bot.isFleeing(target, s) then
		return
	end
	Bot.kiteStep(player, state, s, target, Bot.keepDistanceNow(player, s), Bot.lineThreats(player, s, target), true)
end

-- Monstro que fica de longe (targetDistance > 1 no tipo dele, ex.: Orc Spearman 4, arqueiros).
function Bot.targetKeepsDistance(target)
	local ok, dist = pcall(function()
		local mt = target.getType and target:getType()
		return mt and mt.targetDistance and mt:targetDistance()
	end)
	return ok and (tonumber(dist) or 1) > 1
end

-- Caminho curto que aceita pisar em campo (fogo, energia, veneno) (13/12, pedido do Thiago).
-- O seguir nativo do Canary e o getPathTo tratam campo como bloqueio (como um clique no mapa):
-- com o chão em chamas entre o bot e o dragon fugindo, não havia caminho e o alvo escapava.
-- Busca no mesmo andar, até maxDist quadrados, até ficar colado no alvo. Campo custa mais que
-- chão limpo (prefere desviar quando dá); buraco, escada e teleporte nunca entram.
-- Devolve as direções na ordem natural (1º passo primeiro) ou nil.
function Bot.fieldPath(player, from, to, maxDist)
	if not Tile or from.z ~= to.z then
		return nil
	end
	maxDist = maxDist or 10
	if math.max(math.abs(to.x - from.x), math.abs(to.y - from.y)) > maxDist then
		return nil
	end
	local fieldCost = (combatCfg().fieldStepCost or 4)
	local okRet = RETURNVALUE_NOERROR or 0
	local function key(x, y) return x * 65536 + y end
	local cache = {}
	-- nil = não dá para pisar; 1 = chão; fieldCost = campo
	local function stepCost(x, y)
		local k = key(x, y)
		local c = cache[k]
		if c == nil then
			c = false
			local pos = Position(x, y, from.z)
			local tile = Tile(pos)
			if tile and tile.queryAdd and not Bot.isUnsafeTile(pos) and tile:queryAdd(player, 0) == okRet then
				c = (tile.getFieldItem and tile:getFieldItem()) and fieldCost or 1
			end
			cache[k] = c
		end
		return c or nil
	end
	local start = key(from.x, from.y)
	local dist, prev, prevDir = { [start] = 0 }, {}, {}
	local buckets, done = { [0] = { { from.x, from.y } } }, {}
	local limit = maxDist * 2 * fieldCost
	for cost = 0, limit do
		local list = buckets[cost]
		local i = 1
		while list and list[i] do
			local x, y = list[i][1], list[i][2]
			i = i + 1
			local k = key(x, y)
			if not done[k] and dist[k] == cost then
				done[k] = true
				if math.max(math.abs(to.x - x), math.abs(to.y - y)) <= 1 and k ~= start then
					local dirs, cur = {}, k
					while cur ~= start do
						table.insert(dirs, 1, prevDir[cur])
						cur = prev[cur]
					end
					return dirs
				end
				for dir = 0, 7 do
					local o = DIR_OFFSET[dir]
					local nx, ny = x + o[1], y + o[2]
					if math.abs(nx - from.x) <= maxDist and math.abs(ny - from.y) <= maxDist
						and not (nx == to.x and ny == to.y) then
						local step = stepCost(nx, ny)
						local nk = key(nx, ny)
						-- diagonal custa um pouco mais: prefere andar reto quando empata
						local nc = step and (cost + step + ((dir >= 4) and 1 or 0))
						if nc and nc <= limit and (dist[nk] == nil or nc < dist[nk]) then
							dist[nk], prev[nk], prevDir[nk] = nc, k, dir
							buckets[nc] = buckets[nc] or {}
							local b = buckets[nc]
							b[#b + 1] = { nx, ny }
						end
					end
				end
			end
		end
	end
	return nil
end

-- Alvo fugindo atrás de fogo: o seguir nativo não acha caminho. Com a vida acima do modo seguro
-- (e de combat.fieldWalkMinHp), anda alguns passos pelo caminho que aceita campo. true = andou.
function Bot.fieldChaseStep(player, state, s, target)
	if not player.autoWalk then
		return false
	end
	local now = nowMs()
	if now < (state.nextFieldCheck or 0) then
		return false
	end
	state.nextFieldCheck = now + (combatCfg().fieldCheckMs or 600)
	local p, tp = player:getPosition(), target:getPosition()
	if p:getDistance(tp) <= 1 then
		return false
	end
	local minHp = math.max(tonumber(s.safeHp) or 0, combatCfg().fieldWalkMinHp or 50)
	if Bot.healthPercent(player) <= minHp then
		return false
	end
	if player:getPathTo(tp, 0, 1, true, true, 12) then
		return false -- o seguir nativo dá conta
	end
	local path = Bot.fieldPath(player, p, tp, combatCfg().fieldMaxDist or 10)
	if not path or not path[1] then
		return false
	end
	local steps = {}
	for i = 1, math.min(#path, combatCfg().fieldSteps or 3) do
		steps[i] = path[i]
	end
	player:setFollowCreature(nil)
	state.followId = nil
	if player.setChaseMode then
		player:setChaseMode(false)
	end
	stepDirections(player, steps)
	state.fieldWalk = target:getId()
	state.phase = "chasing-field"
	return true
end

-- Movimento com alvo: persegue, fica parado ou mantém distância (recua se chegar perto,
-- aproxima se ficar longe ou sem visão). Devolve o modo usado.
function Bot.combatMove(player, state, s, target, others)
	-- Support never cancels/replaces the player's own walking queue.
	if s.walkEnabled == 0 then
		if state.followId then player:setFollowCreature(nil);state.followId=nil end
		state.kiteTarget, state.kiteAlert = nil, nil
		if player.setChaseMode then player:setChaseMode(false) end
		return "stand"
	end
	local mode = Bot.chaseModeNow(player, s)
	if mode == "distance" and Bot.isFleeing(target, s) then
		mode = "chase" -- alvo fugindo: corre atrás de perto para finalizar
	end
	if mode ~= "distance" then
		state.kiteTarget, state.kiteAlert = nil, nil
	end
	-- andando pelo fogo atrás do alvo: o seguir nativo fica desligado até terminar os passos
	local fieldWalking = mode == "chase" and state.fieldWalk == target:getId()
		and player.getAutoWalkSize and player:getAutoWalkSize() > 0
	if not fieldWalking then
		state.fieldWalk = nil
	end
	local threats = mode ~= "stand" and Bot.lineThreats(player, s, target) or {}
	-- perseguir com posição: colado no alvo e fora da linha, segura o lugar (não volta a seguir)
	local hold = mode == "chase" and #threats > 0 and player:getPosition():getDistance(target:getPosition()) == 1
		and state.lineHold == target:getId()
	if not hold then
		state.lineHold = nil
	end
	local chaseOn = mode == "chase" and not hold and not fieldWalking
	if player.setChaseMode and player.hasChaseMode and player:hasChaseMode() ~= chaseOn then
		player:setChaseMode(chaseOn)
	end
	-- alinhado para o beam (Bot.beamStep): até ele sair, só as linhas de verdade tiram da reta
	local lineThreats = threats
	if nowMs() < (state.beamHoldUntil or 0) then
		lineThreats = Bot.realLineThreats(threats)
	end
	if #lineThreats > 0 and nowMs() >= (state.nextLineStep or 0) and not (player.getAutoWalkSize and player:getAutoWalkSize() > 0) then
		local dir = Bot.lineStep(player, target, lineThreats, mode, Bot.keepDistanceNow(player, s))
		if dir then
			state.nextLineStep = nowMs() + (combatCfg().lineStepMs or 1200)
			if mode == "chase" then
				player:setFollowCreature(nil)
				state.followId = nil
				state.lineHold = target:getId()
				if player.setChaseMode then
					player:setChaseMode(false)
				end
			end
			stepDirections(player, { dir })
			state.phase = "sidestep"
			return mode
		end
	end
	if mode == "chase" then
		if state.lineHold == target:getId() then
			return mode -- já está do lado certo do alvo
		end
		if fieldWalking then
			return mode
		end
		if Bot.isFleeing(target, s) and Bot.fieldChaseStep(player, state, s, target) then
			return mode
		end
		if state.followId ~= target:getId() then
			player:setFollowCreature(target)
			state.followId = target:getId()
		end
		return mode
	end
	if state.followId then
		player:setFollowCreature(nil)
		state.followId = nil
	end
	if mode == "stand" then
		-- hunt em party: parado = não persegue nem recua do alvo, mas não corta o passo de volta
		-- para o lugar na formação nem a passagem pelo tanque (o paladino ficava fora do lugar)
		if not state.party then
			Bot.stopWalking(player)
		end
		return mode
	end
	local want = Bot.keepDistanceNow(player, s)
	if nowMs() >= (state.areaHoldUntil or 0) and Bot.kiteStep(player, state, s, target, want, threats) then
		return mode
	end
	if player.getAutoWalkSize and player:getAutoWalkSize() > 0 then
		return mode -- ainda dando o passo anterior
	end
	local areaDir = Bot.areaStep(player, state, s, target, others)
	if areaDir then
		stepDirections(player, { areaDir })
		state.phase = "areastep"
		return mode
	end
	local beamDir = Bot.beamStep(player, state, s, target, want, threats, others)
	if beamDir then
		stepDirections(player, { beamDir })
		state.phase = "beamstep"
		return mode
	end
	local p, tp = player:getPosition(), target:getPosition()
	local d = p:getDistance(tp)
	local sight = not p.isSightClear or p:isSightClear(tp)
	-- 11/12: monstro que também mantém distância (Orc Spearman fica a 4) nunca vem até want; com a folga
	-- de want+1 o druid ficava a 4 sqm e os strikes (alcance 3) não chegavam. Esse aproxima até want.
	if d > want + 1 or not sight or (d > want and Bot.targetKeepsDistance(target)) then
		local path = player:getPathTo(tp, want, want, true, true, 12) or player:getPathTo(tp, 1, want, true, true, 12)
		if path and path[1] then
			local steps = Bot.safeSteps(p, Bot.forwardPath(path), combatCfg().approachSteps or 2)
			if steps[1] then
				stepDirections(player, steps)
				state.phase = "approaching"
			end
		end
	end
	return mode
end

Bot.FIGHT_LABELS = { [""] = "o do jogador", offensive = "ofensivo", balanced = "balanceado", defensive = "defensivo" }
Bot.CHASE_LABELS = { auto = "automático (pela vocação)", chase = "perseguir o alvo", stand = "ficar parado", distance = "manter distância e recuar" }

function Bot.combatText(player, s)
	local mode = Bot.chaseModeNow(player, s)
	local txt = "ataque " .. (Bot.FIGHT_LABELS[s.fightMode or ""] or "o do jogador") .. ", " .. (mode == "distance" and ("distância " .. Bot.keepDistanceNow(player, s) .. " sqm") or Bot.CHASE_LABELS[mode])
	if (s.areaSpell or "") ~= "" then
		txt = txt .. ", área " .. s.areaSpell .. " com " .. s.areaMinMonsters .. "+"
	end
	return txt
end

function Bot.trainText(s)
	if (s.trainSpell or "") == "" or (tonumber(s.trainManaAt) or 0) <= 0 then
		return "desligado"
	end
	return string.format("%s com mana acima de %d%s", s.trainSpell, s.trainManaAt, s.trainManaUnit == "points" and "" or "%")
end

-- Magia de área só com criaturas suficientes em volta.
function Bot.areaRadius(words)
	local c = combatCfg()
	return (c.areaRadius or {})[words] or c.defaultAreaRadius or 3
end

-- Regras por magia/runa (spellOpts): mínimo de monstros na área e não usar com jogador nela.
local spellOptsCache = {}
function Bot.parseSpellOpts(str)
	str = str or ""
	local cached = spellOptsCache[str]
	if cached then
		return cached
	end
	cached = {}
	for part in string.gmatch(str, "[^;]+") do
		local key, minimum, avoid = part:match("^%s*(.-)%s*=%s*(%d+)%s*:%s*(%d)%s*$")
		if key and key ~= "" then
			cached[key:lower()] = { min = tonumber(minimum), avoid = avoid ~= "0" }
		end
	end
	spellOptsCache[str] = cached
	return cached
end

function Bot.encodeSpellOpts(map)
	local keys = {}
	for k in pairs(map) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	local out = {}
	for _, k in ipairs(keys) do
		out[#out + 1] = string.format("%s=%d:%d", k, map[k].min, map[k].avoid and 1 or 0)
	end
	return table.concat(out, ";")
end

-- Devolve mínimo e evitar jogadores para a magia/runa. A magia de área (areaSpell) usa areaMinMonsters.
-- Vida do alvo por magia/runa (spellHp): "le30" = até 30%, "ge60" = a partir de 60%.
local spellHpCache = {}
function Bot.parseSpellHp(str)
	str = str or ""
	local cached = spellHpCache[str]
	if cached then
		return cached
	end
	cached = {}
	for part in string.gmatch(str, "[^;]+") do
		local key, op, n = part:match("^%s*(.-)%s*=%s*([lg]e)(%d+)%s*$")
		if key and key ~= "" then
			cached[key:lower()] = op .. n
		end
	end
	spellHpCache[str] = cached
	return cached
end

function Bot.encodeSpellHp(map)
	local keys = {}
	for k, v in pairs(map) do
		if v and v ~= "" then
			keys[#keys + 1] = k
		end
	end
	table.sort(keys)
	local out = {}
	for _, k in ipairs(keys) do
		out[#out + 1] = k .. "=" .. map[k]
	end
	return table.concat(out, ";")
end

-- A magia/runa pode ser usada com o alvo nessa vida? Sem regra (ou sem alvo) pode.
function Bot.hpAllows(s, key, target)
	local rule = Bot.parseSpellHp(s.spellHp)[key or ""]
	if not rule or not target or not target.getMaxHealth then
		return true
	end
	local op, n = rule:sub(1, 2), tonumber(rule:sub(3)) or 0
	local pct = healthPercent(target)
	if op == "le" then
		return pct <= n
	end
	return pct >= n
end

function Bot.spellRule(s, key)
	local rule = Bot.parseSpellOpts(s.spellOpts)[key or ""] or {}
	local minimum = rule.min
	if key ~= "" and key == (s.areaSpell or "") then
		minimum = tonumber(s.areaMinMonsters) or 3
	elseif minimum == nil and key ~= "" and not key:find("rune", 1, true) and Bot.hasAreaShape and Bot.hasAreaShape(key) then
		-- magia de área na lista de ataque sem regra própria: não usa com um monstro só
		-- (antes era mínimo 1 e a UE saía o tempo todo)
		minimum = math.max(2, tonumber(s.areaMinMonsters) or 3)
	end
	local avoid = rule.avoid
	if avoid == nil then
		avoid = combatCfg().avoidPlayers ~= false
	end
	return math.max(1, math.min(combatCfg().maxAreaMinMonsters or 8, tonumber(minimum) or 1)), avoid
end

local function castArea(player, state, s, others, target)
	local words = s.areaSpell or ""
	if words == "" or not player.castSpellByWords or not Bot.canUseSpell(player, words) or not Bot.hpAllows(s, words, target) then
		return false
	end
	local need, avoid = Bot.spellRule(s, words)
	local aimed, hits, blocker = Bot.aimAttackSpell(player, words, target, others, need, avoid)
	if blocker then
		state.areaCount = hits
		blockedByPlayer(player, state, words, blocker)
		return false
	end
	if hits ~= nil then
		state.areaCount = hits
		return aimed and Bot.attackKeepsHealMana(player, s, words) and Bot.cast(player, words) or false
	end
	-- magia sem formato conhecido: conta em volta do personagem no raio da config
	local count = 0
	local wanted = splitCached(s.targets)
	local radius = Bot.areaRadius(words)
	for _, c in ipairs(Game.getSpectators(player:getPosition(), false, false, radius, radius, radius, radius)) do
		local who = avoid and Bot.areaBlocker(player, s, c, target)
		if who and who:getPosition().z == player:getPosition().z then
			state.areaCount = count
			blockedByPlayer(player, state, words, who)
			return false
		elseif c:isMonster() and not c:getMaster() and c:getHealth() > 0 and isWanted(c, wanted)
			and not Bot.isTakenByOther(player, c, others or {}) then
			count = count + 1
		end
	end
	state.areaCount = count
	return count >= need and aimed and Bot.attackKeepsHealMana(player, s, words) and Bot.cast(player, words) or false
end

-- Treino de mana: com a mana acima do valor (pontos ou %), usa a magia escolhida.
function Bot.trainManaReady(player, s)
	local at = tonumber(s.trainManaAt) or 0
	if (s.trainSpell or "") == "" or at <= 0 then
		return false
	end
	if s.trainManaUnit == "points" then
		return player:getMana() >= at
	end
	return manaPercent(player) >= at
end

local function trainMana(player, state, s)
	if not player.castSpellByWords or nowMs() < (state.nextTrain or 0) or not Bot.trainManaReady(player, s) or not Bot.canUseSpell(player,s.trainSpell) then
		return
	end
	state.nextTrain = nowMs() + ((cfg().manaTraining or {}).checkEveryMs or 1000)
	-- runemaker: magia de fazer runa precisa de runa em branco e alma (online_bot_runemaker.lua)
	local words = s.trainSpell
	if Bot.runeMakerWords then
		words = Bot.runeMakerWords(player, state, s)
		if not words then
			return
		end
	end
	if Bot.cast(player, words) then
		state.trainCasts = (state.trainCasts or 0) + 1
	end
end
Bot.trainMana = trainMana

-- Beam pegando 2+ monstros na reta (16/12): vem antes da runa quando pega pelo menos tantos
-- quanto ela (runa e magia dividem a recarga de ataque; sem isso a GFB tomava toda vez a vez do
-- beam). Com menos, segue a ordem de sempre (runa, depois a lista de ataque).
local function castBeam(player, state, s, target, others)
	local words = Bot.readyBeam(player, s, target)
	if not words or words == (s.areaSpell or "") or not player.castSpellByWords then
		return false -- a área principal já foi tentada em castArea
	end
	local need, avoid = Bot.spellRule(s, words)
	need = math.max(2, need)
	local hits, blocker = Bot.spellHitsFrom(player, words, target, player:getPosition(), others)
	if not hits or hits < need or (avoid and blocker) then
		return false
	end
	local rune = s.attackRune or ""
	if rune ~= "" then
		local _, runeHits = Bot.aimAttackRune(player, rune, target, others, 1, avoid)
		if hits < (runeHits or 1) then
			return false
		end
	end
	local aimed = Bot.aimAttackSpell(player, words, target, others, need, avoid)
	return aimed and Bot.cast(player, words) or false
end
Bot.castBeam = castBeam

local function castAttack(player, state, s, target, others)
	if nowMs() < state.nextAttackSpell then
		return
	end
	state.nextAttackSpell = nowMs() + cfg().spellAttemptMs
	state.areaBlocked = nil
	-- modo seguro: vida baixa = só cura (a cura tem prioridade sobre o ataque)
	if Bot.safeHold(player, s) then
		state.safeHold = true
		return
	end
	state.safeHold = nil
	-- com criaturas suficientes juntas a magia de área vem antes de tudo
	if castArea(player, state, s, others, target) then
		return
	end
	if castBeam(player, state, s, target, others) then
		return
	end
	-- a runa vem primeiro: quem escolheu uma runa quer usá-la; as magias
	-- entram quando ela não pode ser usada (cooldown, acabou, fora de alcance)
	-- 19/12 (Thiago: "ele com a vida baixa e continua atacando"): runa de ataque e runa de cura
	-- dividem a recarga; perto da vida da runa de cura a de ataque espera (a GFB atrasava a UH)
	local runeWaits = Bot.holdRuneForHeal(player, s)
	if not runeWaits then
		local used, why = useAttackRune(player, state, s, target, others)
		if used then
			return
		end
		runeWaits = why == "cooldown"
	end
	if not player.castSpellByWords then
		return
	end
	local spells = splitCached(s.attackSpells)
	if Bot.orderByElement and (tonumber(s.smartElement) or 0) ~= 0 and target:isMonster() then
		spells = Bot.orderByElement(spells, target) -- melhor elemento contra este monstro primeiro
	end
	-- knight, paladin e monk: magia de ataque de alvo único não gasta a mana guardada para curar
	-- (senão a mana acaba no ataque e o bot compra/bebe poção de mana para bater)
	-- (o gatilho efetivo: acima do "não encher" a poção espera faltar a média dela)
	local keep = (economyCfg().keepManaVocations or {})[vocationBase(player)]
	local manaAt = math.min(tonumber(s.manaAt) or 0, Bot.manaNoWastePct(player, s.manaPotion))
	if keep and manaAt > 0 and manaPercent(player) < manaAt + keep then
		return
	end
	-- 19/12 (Thiago: "dar ue se tiver mana e depois runas at� recuperar a mana"): com magia de
	-- �rea configurada, as de alvo �nico s� gastam a mana que sobra acima da UE; at� a mana
	-- voltar o bot fica na runa (que j� veio antes). Sem runa, segue como antes.
	-- 19/12: s� guarda quando a runa est� sendo usada (esperando a recarga). Sem o m�nimo de monstros
	-- para ela (avalanche 3+ com 1 dragon), guardar deixava o mago s� na wand.
	local saveForArea = runeWaits and Bot.areaManaReserve(player, state, s) or 0
	for _, words in ipairs(spells) do
		local need, avoid = Bot.spellRule(s, words)
		local aimed, hits, blocker = false, nil, nil
		if saveForArea <= 0 or words == (s.areaSpell or "") or Bot.leavesMana(player, words, saveForArea) then
		if Bot.hpAllows(s, words, target) then
			aimed, hits, blocker = Bot.aimAttackSpell(player, words, target, others, need, avoid)
		end
		if blocker then
			blockedByPlayer(player, state, words, blocker)
		elseif aimed and Bot.canUseSpell(player, words) and Bot.attackKeepsHealMana(player, s, words) and Bot.cast(player, words) then
			return
		end
		end
	end
	-- 19/12: nada saiu (fora de alcance, recarga): tenta de novo no pr�ximo ciclo, n�o 1 s depois
	state.nextAttackSpell = 0
end

-- Vida perto (combat.runeHealMargin, padr�o 10) da regra de runa de cura ligada: n�o joga runa
-- de ataque, para a runa de cura n�o esperar a recarga das runas.
function Bot.holdRuneForHeal(player, s)
	if (tonumber(s.healEnabled) or 1) == 0 then
		return false
	end
	local margin = combatCfg().runeHealMargin or 10
	local hp = Bot.healthPercent(player)
	for _, r in ipairs(Bot.parseHealRules(s.healRules)) do
		if r.enabled and r.kind == "rune" and hp <= (r.pct or 0) + margin then
			return true
		end
	end
	return false
end

-- Mana a guardar para a magia de �rea (UE) al�m da cura: o custo dela, quando o personagem a
-- usa e tem runa de ataque para bater enquanto a mana volta. 0 = n�o guarda.
function Bot.areaManaReserve(player, state, s)
	local words = s.areaSpell or ""
	local rune = s.attackRune or ""
	if words == "" or rune == "" or not player.getMana or not Bot.canUseSpell(player, words) then
		return 0
	end
	local id = runeIds[rune]
	if id == nil then
		local it = ItemType(rune)
		id = it and it:getId() or 0
		runeIds[rune] = id
	end
	if id == 0 or player:getItemCount(id) < 1 then
		return 0
	end
	local spell = Bot.spell(words)
	local ok, cost = pcall(function() return spell and spell.mana and spell:mana() or 0 end)
	cost = ok and tonumber(cost) or 0
	if cost <= 0 or cost > (player.getMaxMana and player:getMaxMana() or 0) then
		return 0
	end
	return cost + Bot.healManaReserve(player, s)
end

-- A magia deixa pelo menos `reserve` de mana?
function Bot.leavesMana(player, words, reserve)
	local spell = Bot.spell(words)
	local ok, cost = pcall(function() return spell and spell.mana and spell:mana() or 0 end)
	cost = ok and tonumber(cost) or 0
	return player:getMana() - cost >= reserve
end

-- Andar (rota e explorar) ---------------------------------------------------
-- Com player:autoWalk (C++ do Gerivia) o boneco anda como num clique no mapa:
-- na velocidade normal dele, e o cliente mostra a caminhada suave. Sem o C++,
-- cai no modo antigo (um passo por ciclo).


-- Buraco, escada, rampa ou teleporte: o bot nunca pisa (mudaria de andar ou de lugar).
function Bot.isUnsafeTile(pos)
	if not Tile then
		return false
	end
	local tile = Tile(pos)
	if not tile then
		return false
	end
	return tile:hasFlag(TILESTATE_FLOORCHANGE) or (TILESTATE_TELEPORT and tile:hasFlag(TILESTATE_TELEPORT)) or false
end

-- getPathTo devolve os passos na ordem em que o C++ os consome (o 1º passo fica no
-- FIM da lista). Aqui fica na ordem natural: path[1] = primeiro passo.
function Bot.forwardPath(path)
	local out, n = {}, #path
	for i = 1, n do
		out[i] = path[n - i + 1]
	end
	return out
end

-- O caminho do Canary passa por cima de buracos e escadas: corta o trecho antes deles.
function Bot.safeSteps(from, path, max)
	local out = {}
	local x, y = from.x, from.y
	for i = 1, math.min(#path, max) do
		local o = DIR_OFFSET[path[i]]
		if not o then
			break
		end
		x, y = x + o[1], y + o[2]
		if Bot.isUnsafeTile(Position(x, y, from.z)) then
			break
		end
		out[#out + 1] = path[i]
	end
	return out
end

-- 16/12: chão em chamas sem monstro por perto travava a rota ("Rota bloqueada"): o getPathTo
-- trata campo como bloqueio. Com a vida acima do modo seguro, anda pelo caminho que aceita campo.
function Bot.fieldRoutePath(player, from, to)
	local s = Bot.getSettings(player)
	local minHp = math.max(tonumber(s.safeHp) or 0, combatCfg().fieldWalkMinHp or 50)
	if Bot.healthPercent(player) <= minHp then
		return nil
	end
	return Bot.fieldPath(player, from, to, combatCfg().fieldRouteDist or 20)
end

-- Dá para chegar perto de pos (caminho normal ou, se não, pisando em campo)?
function Bot.canReach(player, pos, maxDist)
	if player:getPathTo(pos, 0, 1, true, false, maxDist) then
		return true
	end
	local path = Bot.fieldRoutePath(player, player:getPosition(), pos)
	return path ~= nil and path[1] ~= nil
end

local function walkTowards(player, state, pos)
	if player.getAutoWalkSize and player:getAutoWalkSize() > 0 then
		return true -- ainda andando o trecho anterior
	end
	if pos.z ~= player:getPosition().z then
		return false -- o bot não troca de andar
	end
	local path = player:getPathTo(pos, 0, 1, true, false, cfg().walk.maxSearchDist)
	if path and path[1] then
		path = Bot.forwardPath(path)
	else
		path = Bot.fieldRoutePath(player, player:getPosition(), pos)
		if not path or not path[1] then
			return false
		end
	end
	path = Bot.safeSteps(player:getPosition(), path, cfg().walk.stepsPerOrder)
	if not path[1] then
		return false -- o caminho começa num buraco/escada: escolhe outro destino
	end
	if player.autoWalk then
		player:autoWalk(path)
	else
		player:move(path[1])
	end
	return true
end

Bot.walkTowards = walkTowards

function Bot.stopWalking(player)
	if player.autoWalk and player.getAutoWalkSize and player:getAutoWalkSize() > 0 then
		player:autoWalk({})
	end
end

-- Detecta boneco parado (porta fechada, criatura no caminho): troca o destino.
local function stuck(player, state)
	local p = player:getPosition()
	local key = p.x .. "," .. p.y .. "," .. p.z
	if state.lastPosKey ~= key then
		state.lastPosKey = key
		state.lastMoveAt = nowMs()
		return false
	end
	return nowMs() - (state.lastMoveAt or nowMs()) >= cfg().walk.stuckMs
end

-- Never skip endlessly through blocked points. Keep protection running and
-- report a blocked route until the player explicitly resumes/re-records it.
local function walkRoute(player, state, route)
	if #route == 0 then
		state.phase = "waiting"
		return
	end
	if state.routeBlocked then
		-- 16/12 (Maly parado sem monstro na sala privada): na sala do Gerivia a rota é nossa e não há
		-- o que o jogador desobstruir; um bloqueio de passagem (fogo, monstro na porta) deixava o bot
		-- parado para sempre. Na sala privada tenta de novo sozinho depois de walk.blockedRetryMs.
		local now = nowMs()
		state.blockedAt = state.blockedAt or now
		if not (state.privateRoom and now - state.blockedAt >= (cfg().walk.blockedRetryMs or 8000)) then
			state.phase = "blocked"
			return
		end
		state.routeBlocked, state.blockedAt, state.stuckTicks, state.waypoint = nil, nil, 0, nil
	end
	state.blockedAt = nil
	local pos = player:getPosition()
	if not state.waypoint then
		local best, distance
		for i, point in ipairs(route) do
			local d = pos:getDistance(point)
			if point.z == pos.z and d <= 40 and (not distance or d < distance)
				and Bot.canReach(player, point, 40) then
				best, distance = i, d
			end
		end
		if not best then
			state.routeBlocked, state.phase = true, "blocked"
			return
		end
		state.waypoint = best
	end
	local point = route[state.waypoint]
	if not point or point.z ~= pos.z then
		state.routeBlocked, state.phase = true, "blocked"
		return
	end
	if pos:getDistance(point) <= 1 then
		state.waypoint = state.waypoint % #route + 1
		state.stuckTicks, state.lastWalkPos = 0, nil
		state.phase = "walking"
		return
	end
	local last = state.lastWalkPos
	if last and last.x == pos.x and last.y == pos.y and last.z == pos.z then
		state.stuckTicks = (state.stuckTicks or 0) + 1
	else
		state.stuckTicks = 0
	end
	state.lastWalkPos = { x = pos.x, y = pos.y, z = pos.z }
	local path = Bot.canReach(player, point, 40)
	if not path then
		state.stuckTicks = (state.stuckTicks or 0) + 1
	end
	if state.stuckTicks >= 12 then
		state.routeBlocked, state.phase = true, "blocked"
		Bot.alert(player, "route-blocked", "Rota bloqueada. Desobstrua o caminho e retome pelo HUD.", state)
	elseif path then
		state.phase = "walking"
		walkTowards(player, state, point)
	end
	return true
end

function Bot.exploreRadius(s)
	local r = tonumber(s.exploreRadius) or 0
	if r <= 0 then
		r = cfg().walk.exploreRadius
	end
	return math.max(3, math.min(cfg().walk.maxExploreRadius, r))
end

-- Explorar: anda por pontos sorteados em volta de onde o bot foi ligado,
-- procurando criaturas. Não sai do andar nem do raio escolhido.
local function explore(player, state, s)
	local home = state.home
	if not home then
		return false
	end
	local pos = player:getPosition()
	local goal = state.exploreGoal
	if goal and (pos:getDistance(goal) <= 1 or stuck(player, state)) then
		goal = nil
	end
	local tries = 0
	while not goal and tries < 6 do
		tries = tries + 1
		local r = Bot.exploreRadius(s)
		local cand = Position(home.x + math.random(-r, r), home.y + math.random(-r, r), home.z)
		if pos:getDistance(cand) >= 3 and not Bot.isUnsafeTile(cand) and player:getPathTo(cand, 0, 0, true, false, cfg().walk.maxSearchDist) then
			goal = cand
			state.lastMoveAt = nowMs()
		end
	end
	state.exploreGoal = goal
	if goal and not walkTowards(player, state, goal) then
		state.exploreGoal = nil
	end
	return goal ~= nil
end

-- Qual modo de andar vale agora: route, explore ou stay.
function Bot.walkModeNow(s, routeSize)
	local m = s.walkMode
	if m == "cave" then
		return "cave"
	end
	if m == "route" or m == "explore" or m == "stay" then
		if m == "route" and routeSize == 0 then
			return "stay"
		end
		return m
	end
	return routeSize > 0 and "route" or "explore"
end
Bot.walkRoute = walkRoute

function Bot.manualInput(player)
	local state=Bot.active[player:getId()]
	if not state or state.guid~=player:getGuid() then return false end
	if Bot.getSettings(player).walkEnabled == 0 then return true end
	local t=nowMs()
	if t >= (state.manualUntil or 0) then
		Bot.stopWalking(player)
		player:setFollowCreature(nil)
		state.followId=nil
		if player.setChaseMode then player:setChaseMode(false) end
	end
	state.manualUntil=t+1500
	return true
end

function Bot.support(player)
	for _, key in ipairs({"attackEnabled", "healEnabled", "manaEnabled"}) do Bot.set(player,key,1) end
	Bot.set(player,"walkEnabled",0)
	return true
end

function Bot.pause(player, paused)
	local state = Bot.active[player:getId()]
	if not state then return false end
	Bot.stopWalking(player)
	state.paused = paused == true
	state.phase = state.paused and "paused" or "waiting"
	state.routeBlocked, state.stuckTicks, state.waypoint = nil, 0, nil
	player:setTarget(nil)
	player:setFollowCreature(nil)
	return true
end

-- VIP: vender e repor -------------------------------------------------------

-- Preços de venda: Gerivia.BotSellPrices (gerado dos NPCs por
-- gerivia/tools/gerar_precos_venda.py, por id do item) + vip.sellOverrides (à mão,
-- por nome: número troca o preço, false bloqueia). Nunca paga mais do que o bot
-- cobra pelo mesmo item na compra automática.
local sellIndex, sellNames

local function sellOverride(name)
	local o = (cfg().vip.sellOverrides or {})[name]
	if o == false then
		return false
	end
	return tonumber(o)
end

local function capBySupply(name, price)
	local supply = cfg().vip.supplyPrices[name]
	if supply and price > supply then
		return supply
	end
	return price
end

function Bot.sellIndex()
	if sellIndex then
		return sellIndex, sellNames
	end
	local byName = {}
	for _, e in pairs(Gerivia.BotSellPrices or {}) do
		local name, price = e[1], e[2]
		if not byName[name] or price > byName[name] then
			byName[name] = price
		end
	end
	for name, o in pairs(cfg().vip.sellOverrides or {}) do
		byName[name] = tonumber(o) or nil
	end
	sellIndex, sellNames = {}, {}
	for name, price in pairs(byName) do
		price = capBySupply(name, price)
		if price > 0 then
			sellIndex[name] = price
			sellNames[#sellNames + 1] = name
		end
	end
	table.sort(sellNames)
	return sellIndex, sellNames
end

-- Para testes/recarga: esquece o índice montado.
function Bot.resetSellIndex()
	sellIndex, sellNames = nil, nil
end

-- Preço de um nome (para listas e validação); nil = o bot não vende.
function Bot.sellPriceByName(name)
	return (Bot.sellIndex())[name]
end

-- Preço de um item de verdade: pelo id (dois itens com o mesmo nome podem valer
-- diferente), com o ajuste por nome por cima. nil = não vende esse item.
function Bot.sellPriceOf(item)
	local name = item:getName():lower()
	local o = sellOverride(name)
	if o == false then
		return nil
	end
	local price = o
	if not price then
		local e = (Gerivia.BotSellPrices or {})[item:getId()]
		price = e and e[2]
	end
	if not price or price <= 0 then
		return nil
	end
	return capBySupply(name, price)
end

-- Busca por parte do nome (minúsculas; começa com q primeiro). Devolve { {item, price} }, temMais.
function Bot.searchSellable(query, limit)
	local q = tostring(query or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	local index, names = Bot.sellIndex()
	local starts, contains = {}, {}
	for _, name in ipairs(names) do
		local at = name:find(q, 1, true)
		if at == 1 then
			starts[#starts + 1] = name
		elseif at then
			contains[#contains + 1] = name
		end
	end
	local out = {}
	for _, list in ipairs({ starts, contains }) do
		for _, name in ipairs(list) do
			if #out >= limit then
				return out, true
			end
			out[#out + 1] = { item = name, price = index[name] }
		end
	end
	return out, false
end

-- Item que o bot nunca vende, mesmo com preço: recipientes (iriam junto com o que
-- tem dentro), itens com tier, de quest (action/unique id) ou usados como supply.
-- 17/12 (Thiago: "o bot est� sugerindo vender rope e shovel e o personagem fica sem"): corda e p�
-- (e as ferramentas multiuso) o cavebot usa para subir e descer. Nunca s�o vendidas nem sugeridas
-- para venda, nem se estiverem na lista do jogador; v�rias iguais tamb�m ficam (s�o leves).
Bot.TOOL_IDS = { [3003] = true, [646] = true, [3457] = true, [5710] = true, [3456] = true, [9594] = true, [9596] = true, [9598] = true }
local toolNames
function Bot.isToolName(name)
	if not toolNames then
		toolNames = { rope = true, shovel = true, pick = true, ["elvenhair rope"] = true, ["light shovel"] = true }
		for id in pairs(Bot.TOOL_IDS) do
			local it = ItemType(id)
			local n = it and it.getName and it:getName() or ""
			if n ~= "" then
				toolNames[n:lower()] = true
			end
		end
	end
	return toolNames[tostring(name or ""):lower()] == true
end

local function keepItem(item)
	if item.isContainer and item:isContainer() then
		return true
	end
	if item.getTier and (item:getTier() or 0) > 0 then
		return true
	end
	if item.getActionId and (item:getActionId() or 0) > 0 then
		return true
	end
	-- getUniqueId() devolve o uid de execução de qualquer item; o de quest é atributo
	if item.hasAttribute and ITEM_ATTRIBUTE_UNIQUEID and item:hasAttribute(ITEM_ATTRIBUTE_UNIQUEID) then
		return true
	end
	return false
end

-- Supplies do personagem: o modo "tudo" nunca vende isso.
local function suppliesOf(s)
	local keep = {}
	-- 16/12 (Thiago: flechas sendo guardadas numa hunt que não usa): munição do catálogo só fica
	-- guardada se está na reposição do personagem; a que ele não usa vai para a venda
	local ammo = {}
	for _, e in ipairs(cfg().vip.supplyCatalog or {}) do
		if e.category == "ammo" then
			ammo[e.item] = true
		end
	end
	for name in pairs(cfg().vip.supplyPrices) do
		if not ammo[name] then
			keep[name] = true
		end
	end
	for name in pairs(Bot.refillTargets(s)) do
		keep[name] = true
	end
	for _, k in ipairs({ "healPotion", "manaPotion", "attackRune", "healFriendRune", "paralyzeRune" }) do
		if s[k] and s[k] ~= "" then
			keep[s[k]] = true
		end
	end
	for _,rule in ipairs(Bot.parseHealRules(s.healRules)) do
		if rule.kind ~= "spell" then keep[rule.name]=true end
	end
	Bot.isToolName("")
	for n in pairs(toolNames) do
		keep[n] = true
	end
	return keep
end

Bot.sellKeeps = suppliesOf

function Bot.sellMode(s)
	return s.sellMode == "all" and "all" or "list"
end

function Bot.sellEnabled(s)
	if Bot.sellMode(s) == "all" then
		return true
	end
	return (s.sellList or "") ~= ""
end

-- O que o bot vende agora: { [item] = preço } decidido item a item.
local function sellDecider(s)
	if Bot.sellMode(s) == "all" then
		local except, keep = {}, suppliesOf(s)
		for _, name in ipairs(split(s.sellExcept or "")) do
			except[name] = true
		end
		return function(name)
			return not except[name] and not keep[name] and not Bot.isToolName(name)
		end
	end
	local wanted = {}
	for _, name in ipairs(split(s.sellList)) do
		wanted[name:lower()] = true
	end
	return function(name)
		return wanted[name] == true and not Bot.isToolName(name)
	end
end

-- 13/12: a hunt idle usa a mesma escolha (o que o VIP marcou para vender no loot do bot).
Bot.sellWants = sellDecider

-- Itens da mochila que têm preço: { {item, price, count} }, mais valiosos primeiro.
function Bot.sellableInBackpack(player, max)
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not backpack or not backpack:isContainer() then
		return {}
	end
	local byName, order = {}, {}
	for _, item in ipairs(backpack:getItems(true)) do
		local price = not keepItem(item) and not Bot.TOOL_IDS[item:getId()] and Bot.sellPriceOf(item)
		if price then
			local name = item:getName():lower()
			local e = byName[name]
			if not e then
				e = { item = name, price = price, count = 0, id = item:getId() }
				byName[name] = e
				order[#order + 1] = e
			end
			e.count = e.count + item:getCount()
			e.price = math.max(e.price, price)
		end
	end
	table.sort(order, function(a, b)
		if a.price * a.count ~= b.price * b.count then
			return a.price * a.count > b.price * b.count
		end
		return a.item < b.item
	end)
	while max and #order > max do
		order[#order] = nil
	end
	return order
end

-- 16/12 (Thiago): etapa "Vender" do assistente de entrar na hunt. O que dá para vender na mochila,
-- menos os supplies do personagem: { {item, id, count, price} }, mais valiosos primeiro.
function Bot.wizardSellable(player)
	local s = Bot.getSettings(player)
	local keep = suppliesOf(s)
	for _, name in ipairs(split(s.sellExcept or "")) do
		keep[name:lower()] = true
	end
	local out = {}
	for _, e in ipairs(Bot.sellableInBackpack(player)) do
		if not keep[e.item] and #out < 60 then
			out[#out + 1] = e
		end
	end
	return out
end

-- Vende só o que o jogador deixou marcado (chosen = { [nome] = true }) e que está na lista do
-- assistente (sem supplies, sem os "nunca vender" da configuração, até 60 itens).
function Bot.sellNow(player, chosen)
	local s = Bot.getSettings(player)
	local keep = suppliesOf(s)
	for _, name in ipairs(split(s.sellExcept or "")) do
		keep[name:lower()] = true
	end
	local shown = {}
	for _, e in ipairs(Bot.wizardSellable(player)) do
		shown[e.item] = true
	end
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not backpack or not backpack:isContainer() then
		return 0, 0
	end
	local earned, sold = 0, 0
	for _, item in ipairs(backpack:getItems(true)) do
		local name = item:getName():lower()
		local price = chosen[name] and shown[name] and not keep[name] and not keepItem(item) and Bot.sellPriceOf(item)
		if price then
			local count = item:getCount()
			if item:remove() then
				earned = earned + price * count
				sold = sold + count
			end
		end
	end
	if earned > 0 then
		player:setBankBalance(player:getBankBalance() + earned)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Vendeu %d itens por %d gp (banco).", sold, earned))
	end
	return earned, sold
end

function Bot.sellLoot(player, s)
	local wants = sellDecider(s)
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not backpack or not backpack:isContainer() then
		return 0
	end
	local earned, sold = 0, 0
	for _, item in ipairs(backpack:getItems(true)) do
		local name = item:getName():lower()
		local price = wants(name) and not keepItem(item) and not Bot.TOOL_IDS[item:getId()] and Bot.sellPriceOf(item)
		if price then
			local count = item:getCount()
			if item:remove() then
				earned = earned + price * count
				sold = sold + count
			end
		end
	end
	if earned > 0 then
		player:setBankBalance(player:getBankBalance() + earned)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Vendeu %d itens por %d gp (banco).", sold, earned))
	end
	return earned
end

-- VIP: manda para o depot (inbox) os itens da mochila marcados "DP" no loot. Devolve quantos.
function Bot.depotLoot(player, s)
	if not player:isVip() or (s.lootDepot or "") == "" then
		return 0
	end
	local inbox = player.getInbox and player:getInbox()
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not inbox or not backpack or not backpack:isContainer() then
		return 0
	end
	local want = {}
	for _, name in ipairs(split(s.lootDepot)) do
		want[name] = true
	end
	local moved = 0
	for _, item in ipairs(backpack:getItems(true)) do
		if want[item:getName():lower()] and not keepItem(item) then
			local count = item:getCount()
			if item:moveTo(inbox) then
				moved = moved + count
			end
		end
	end
	if moved > 0 then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Guardou %d itens no depot (inbox).", moved))
	end
	return moved
end

-- Lista de reposição: { [nome] = quantidade }. Usa refillList; se vazia, o formato antigo.
function Bot.refillTargets(s)
	local targets = {}
	for name, qty in string.gmatch(s.refillList or "", "([^;=]+)=(%d+)") do
		targets[name] = math.min(tonumber(qty), cfg().vip.maxRefillPerItem)
	end
	if next(targets) == nil and (s.refillAmount or 0) > 0 then
		for _, name in ipairs({ s.healPotion, s.manaPotion }) do
			if name ~= "" then
				targets[name] = math.min(s.refillAmount, cfg().vip.maxRefillPerItem)
			end
		end
	end
	return targets
end

function Bot.encodeRefill(targets)
	local names = {}
	for name, qty in pairs(targets) do
		if qty > 0 then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	local out = {}
	for _, name in ipairs(names) do
		out[#out + 1] = name .. "=" .. targets[name]
	end
	return table.concat(out, ";")
end

-- Compra automática (VIP) -----------------------------------------------------

local function catalogEntry(name)
	for _, e in ipairs(cfg().vip.supplyCatalog or {}) do
		if e.item == name then
			return e
		end
	end
	return nil
end
Bot.catalogEntry = catalogEntry

-- Motivo para o personagem não poder usar o item da compra automática, ou nil.
function Bot.supplyProblem(player, name)
	local e = catalogEntry(name)
	if not e then
		return name .. " não está à venda no bot."
	end
	if e.category == "potion" then
		return Bot.potionProblem(player, name)
	end
	if e.level and player:getLevel() < e.level then
		return string.format("%s exige nível %d.", name, e.level)
	end
	if e.magLevel and player:getMagicLevel() < e.magLevel then
		return string.format("%s exige magic level %d.", name, e.magLevel)
	end
	if e.vocations and #e.vocations > 0 then
		local voc = player:getVocation()
		local base = voc and voc.getBaseId and voc:getBaseId() or 0
		for _, id in ipairs(e.vocations) do
			if id == base then
				return nil
			end
		end
		return string.format("%s não é para a sua vocação.", name)
	end
	return nil
end

-- Itens do catálogo que o personagem consegue usar agora (na ordem do menu).
-- category opcional: "potion", "rune" ou "ammo".
function Bot.usableSupplies(player, category)
	local out = {}
	for _, e in ipairs(cfg().vip.supplyCatalog or {}) do
		if (not category or e.category == category) and not Bot.supplyProblem(player, e.item) then
			out[#out + 1] = e
		end
	end
	return out
end

-- Munição (07/12): arma de distância na mão que pede munição (arco: flecha, besta: bolt).
-- Devolve o tipo de munição (0 = nenhuma: arremesso, como spear e estrela) e o nome da arma.
function Bot.ammoWeapon(player)
	for _, slot in ipairs({ CONST_SLOT_LEFT, CONST_SLOT_RIGHT }) do
		local item = player:getSlotItem(slot)
		local t = item and ItemType(item:getId())
		local at = t and t.getAmmoType and tonumber(t:getAmmoType()) or 0
		if at ~= 0 and t:getWeaponType() == WEAPON_DISTANCE then
			return at, t:getName():lower()
		end
	end
	return 0, nil
end

-- name serve para a arma? ammoType = Bot.ammoWeapon (0 = arremesso).
function Bot.ammoFits(name, ammoType)
	local t = ItemType(name)
	if not t or t:getId() == 0 or not t.getAmmoType then
		return false
	end
	local at = tonumber(t:getAmmoType()) or 0
	if (ammoType or 0) ~= 0 then
		return at == ammoType
	end
	-- arremesso: no items.xml a spear/estrela tem weaponType "distance", mas o "missile" do script
	-- da arma sobrescreve (item_parse.cpp), então o ItemType real dá WEAPON_MISSILE.
	local wt = t:getWeaponType()
	return at == 0 and (wt == WEAPON_MISSILE or wt == WEAPON_DISTANCE)
end

-- Põe count unidades na mochila (ou na pilha do slot de munição) sem jogar no
-- chão; devolve quantas couberam.
local function giveSupply(player, itemType, count)
	local id = itemType:getId()
	if not (Game and Game.createItem and player.addItemEx) then
		player:addItem(id, count)
		return count
	end
	local stack = itemType.getStackSize and itemType:getStackSize() or 100
	if stack < 1 then
		stack = 1
	end
	local given = 0
	while given < count do
		local n = math.min(stack, count - given)
		local item = Game.createItem(id, n)
		if not item or player:addItemEx(item, false) ~= RETURNVALUE_NOERROR then
			break
		end
		given = given + n
	end
	return given
end

function Bot.refill(player, s, state)
	local targets = Bot.refillTargets(s)
	local spent, bought, skipped, short, shortCap = 0, {}, {}, {}, false
	for _, e in ipairs(cfg().vip.supplyCatalog or {}) do
		local name, target = e.item, targets[e.item] or 0
		local itemType = target > 0 and ItemType(name)
		local id = itemType and itemType:getId() or 0
		if id ~= 0 then
			local missing = target - player:getItemCount(id)
			local problem = missing > 0 and Bot.supplyProblem(player, name)
			if problem then
				skipped[#skipped + 1] = problem
			elseif missing > 0 then
				local byGold = math.floor(player:getBankBalance() / e.price)
				local affordable = math.min(missing, byGold)
				local weight = itemType:getWeight() / 100
				local byCap = math.huge
				if weight > 0 then
					byCap = math.max(0, math.floor((player:getFreeCapacity() / 100 - cfg().stop.minCapacity) / weight))
					affordable = math.min(affordable, byCap)
				end
				if affordable < missing then
					if byCap < missing and byCap <= byGold then
						short[#short + 1] = string.format("%s (cabem %d, faltam %d; capacidade livre %d oz)", name,
							byCap, missing, math.floor(player:getFreeCapacity() / 100))
						shortCap = true
					else
						short[#short + 1] = string.format("%s (o banco paga %d de %d)", name, byGold, missing)
					end
				end
				if affordable > 0 then
					-- cobra só o que entrou de fato (mochila cheia não perde dinheiro)
					local given = giveSupply(player, itemType, affordable)
					if given > 0 then
						player:setBankBalance(player:getBankBalance() - given * e.price)
						spent = spent + given * e.price
						bought[#bought + 1] = string.format("%d %s", given, name)
					end
				end
			end
		end
	end
	if spent > 0 then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Comprou %s por %d gp (banco).", table.concat(bought, ", "), spent))
	end
	if #skipped > 0 then
		Bot.alert(player, "supply-rule", "Não comprou: " .. table.concat(skipped, " "), state)
	end
	if #short > 0 then
		Bot.alert(player, "refill-short", "Reposição incompleta: " .. table.concat(short, "; ") .. "." ..
			(shortCap and " Libere capacidade: venda o loot pesado (aba VIP > Vender) ou guarde no depot." or
				" Falta gold no banco."), state)
	end
	return spent
end

-- Espa�o na mochila (15/12, Thiago): o loot cai no ch�o quando acaba o espa�o. Conta os espa�os livres
-- da mochila e das bolsas dentro dela. S� trata falta de ESPA�O: com pouca capacidade (oz) uma
-- backpack a mais s� piora, e o aviso de capacidade j� existe.
function Bot.freeSlots(player)
	local bp = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not bp or not bp:isContainer() then
		return 0
	end
	if not bp.getEmptySlots then
		return math.huge -- n�o d� para contar: n�o age
	end
	local function slots(c)
		local n = tonumber(c:getEmptySlots()) or 0
		return (n < 0 or n > 1000) and 0 or n -- valor fora do normal (bolsa acima do limite): 0
	end
	local free = slots(bp)
	for _, item in ipairs(bp:getItems(true)) do
		if item.isContainer and item:isContainer() and item.getEmptySlots then
			free = free + slots(item)
		end
	end
	return free
end

-- 17/12 (Thiago: "o invent�rio est� ficando com muito lixo e acaba n�o pegando mais loot"): com a
-- mochila quase cheia, o VIP guarda no depot (inbox) o que o bot n�o usa (po��es antigas, itens de
-- evento, cartas, muni��o de outra voca��o, loot marcado para guardar) antes de comprar backpack.
-- Fica na mochila: bolsas, itens especiais (keepItem), moedas, comida do bot, runas, o que est� na
-- configura��o (cura, mana, reposi��o, an�is, amuletos) e o que est� marcado para vender.
-- 18/12 (Thiago: "o bot n�o vendeu as coisas que n�o usa", personagem entrou cheio de presentes): roda
-- tamb�m a cada servi�o de venda/reposi��o (why = "service"), n�o s� com a mochila quase cheia.
function Bot.depotUnused(player, s, why)
	if not player:isVip() then
		return 0
	end
	local inbox = player.getInbox and player:getInbox()
	local backpack = player:getSlotItem(CONST_SLOT_BACKPACK)
	if not inbox or not backpack or not backpack:isContainer() then
		return 0
	end
	local use = {}
	for name in pairs(Bot.refillTargets(s)) do
		use[name] = true
	end
	for _, k in ipairs({ "healPotion", "manaPotion", "attackRune", "healFriendRune", "paralyzeRune", "wallRune", "ringNormal", "ringLow", "amuletNormal", "amuletLow" }) do
		if s[k] and s[k] ~= "" then
			use[s[k]] = true
		end
	end
	for _, rule in ipairs(Bot.parseHealRules(s.healRules)) do
		if rule.kind ~= "spell" then
			use[rule.name] = true
		end
	end
	for _, name in ipairs(split(s.sellList or "")) do
		use[name] = true -- vai ser vendido
	end
	-- corda, p� e ferramentas multiuso (cavebot) e runa em branco (runemaker)
	local food = { [3147] = true }
	for id in pairs(Bot.TOOL_IDS) do
		food[id] = true
	end
	for _, f in ipairs((cfg().eat or {}).foods or {}) do
		food[f.id] = true
	end
	local moved = 0
	for _, item in ipairs(backpack:getItems(true)) do
		local name = item:getName():lower()
		local it = ItemType(item:getId())
		local keep = keepItem(item) or use[name] or food[item:getId()] -- comida e ferramentas
			or (Bot.isPaidGear and Bot.isPaidGear(item:getId())) -- equipamento VIP/Gerivia comprado
			or name == "gold coin" or name == "platinum coin" or name == "crystal coin"
			or (it and it.isRune and it:isRune()) or (Bot.sellMode(s) == "all" and Bot.lootStatus and Bot.lootStatus(s, name) == "sell")
		if not keep then
			local count = item:getCount()
			if item:moveTo(inbox) then
				moved = moved + count
			end
		end
	end
	if moved > 0 then
		local lang = Gerivia.playerLang and Gerivia.playerLang(player) or "pt"
		local text = (why == "service" and {
			pt = "[Bot] Guardou no depot (inbox) %d itens que o bot n�o usa nem vende.",
			en = "[Bot] Stored %d items the bot neither uses nor sells in the depot (inbox).",
			es = "[Bot] Guard� en el dep�sito (inbox) %d objetos que el bot no usa ni vende.",
		} or {
			pt = "[Bot] A mochila estava quase cheia: guardou no depot (inbox) %d itens que o bot n�o usa.",
			en = "[Bot] Your backpack was almost full: stored %d items the bot does not use in the depot (inbox).",
			es = "[Bot] La mochila estaba casi llena: guard� en el dep�sito (inbox) %d objetos que el bot no usa.",
		})[lang]
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format(text or "", moved))
	end
	return moved
end

-- VIP compra uma backpack pelo banco antes de lotar (no m�ximo bagMaxPerSession por sess�o);
-- sem VIP recebe o aviso (no jogo e no app). Devolve "bought", "warned" ou nil.
function Bot.bagCheck(player, state, s)
	local c = cfg().bag or {}
	if c.enabled == false then
		return nil
	end
	local t = nowMs()
	if t < (state.nextBagCheck or 0) then
		return nil
	end
	state.nextBagCheck = t + (c.checkMs or 10000)
	local free = Bot.freeSlots(player)
	if free > (c.minFreeSlots or 3) then
		return nil
	end
	if s and player:isVip() and Bot.depotUnused(player, s) > 0 and Bot.freeSlots(player) > (c.minFreeSlots or 3) then
		return "depot" -- tamb�m libera peso
	end
	local itemType = ItemType(c.itemId or 2854)
	local weight = itemType and itemType:getWeight() / 100 or 18
	if player:getFreeCapacity() / 100 < cfg().stop.minCapacity + weight + (c.capMargin or 50) then
		return nil -- o problema � peso, n�o espa�o
	end
	if player:isVip() and (state.bagsBought or 0) < (c.maxPerSession or 3) then
		local price = c.price or 20
		if player:getBankBalance() >= price and giveSupply(player, itemType, 1) == 1 then
			player:setBankBalance(player:getBankBalance() - price)
			state.bagsBought = (state.bagsBought or 0) + 1
			state.suppliesSpent = (state.suppliesSpent or 0) + price
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] A mochila estava quase sem espa�o: comprou uma backpack por %d gp (banco).", price))
			return "bought"
		end
	end
	if not player:isVip() then
		Bot.alert(player, "bag-full", string.format("A mochila est� quase sem espa�o (%d livres). Leve uma backpack vazia: o loot que n�o couber fica no ch�o.", free), state)
		return "warned"
	end
	return nil
end

-- Algum item da reposição abaixo de refillLowPercent do alvo? (para repor antes do ciclo normal)
function Bot.refillRunningLow(player, s)
	local pct = (cfg().vip.refillLowPercent or 0) / 100
	if pct <= 0 then
		return false
	end
	for name, target in pairs(Bot.refillTargets(s)) do
		if target > 0 then
			local itemType = ItemType(name)
			local id = itemType and itemType:getId() or 0
			if id ~= 0 and player:getItemCount(id) < math.max(1, math.ceil(target * pct)) then
				return true
			end
		end
	end
	return false
end

-- Sessões no banco (gerivia_bot_sessions) para o site --------------------------

local function settingsJson(player)
	local st = Bot.getSettings(player)
	local refill = {}
	for name, qty in pairs(Bot.refillTargets(st)) do
		refill[#refill + 1] = { item = name, amount = qty }
	end
	table.sort(refill, function(a, b)
		return a.item < b.item
	end)
	return Gerivia.toJson({
		healAt = st.healAt,
		healPotion = st.healPotion,
		manaAt = st.manaAt,
		manaPotion = st.manaPotion,
		healSpellAt = st.healSpellAt,
		healSpell = st.healSpell,
		attackSpells = split(st.attackSpells),
		attackRune = st.attackRune,
		fightMode = st.fightMode,
		chaseMode = st.chaseMode,
		keepDistance = Bot.keepDistanceNow(player, st),
		areaSpell = st.areaSpell,
		areaMinMonsters = st.areaMinMonsters,
		trainSpell = st.trainSpell,
		trainManaAt = st.trainManaAt,
		trainManaUnit = st.trainManaUnit,
		targets = split(st.targets),
		sellList = split(st.sellList),
		sellMode = Bot.sellMode(st),
		sellExcept = split(st.sellExcept or ""),
		refillList = refill,
		waypoints = #parseRoute(st.route),
		privateHunt = Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosenName(player) or nil,
	})
end

-- Hunt privada e dificuldade da sessão (MCP hunts_problemas). Só grava enquanto está numa sala.
local function huntColumns(player, state)
	local room = state.privateRoom
	if not room or not room.huntId then
		return ""
	end
	local d = Gerivia.PrivateHunt and Gerivia.PrivateHunt.difficulty and Gerivia.PrivateHunt.difficulty(player)
	return string.format(", `private_hunt` = %s, `difficulty` = %s", db.escapeString(room.huntId), db.escapeString(d and d.id or ""))
end

function Bot.dbStart(player, state)
	state.savedSettingsJson = settingsJson(player)
	db.query(string.format("INSERT INTO `gerivia_bot_sessions` (`player_id`, `started_at`, `updated_at`, `private_room`, `rotation`, `settings`) VALUES (%d, %d, %d, %d, %d, %s)", player:getGuid(), state.startedAt, state.startedAt, state.privateRoom and 1 or 0, state.rotation and 1 or 0, db.escapeString(state.savedSettingsJson)))
	local resultId = db.storeQuery(string.format("SELECT MAX(`id`) AS `id` FROM `gerivia_bot_sessions` WHERE `player_id` = %d AND `started_at` = %d", player:getGuid(), state.startedAt))
	if resultId then
		state.dbId = Result.getNumber(resultId, "id")
		Result.free(resultId)
	end
	local hunt = huntColumns(player, state)
	if hunt ~= "" and state.dbId then
		db.query(string.format("UPDATE `gerivia_bot_sessions` SET %s WHERE `id` = %d", hunt:sub(3), state.dbId))
	end
end

-- stop_reason é varchar(64): motivo maior fazia o UPDATE falhar ("Data too long") e a sessão ficava
-- aberta (ex.: "vida caiu rápido ao entrar em Ninho dos Dragões: voltou ao templo"). Corta em 64 letras.
function Bot.shortReason(text)
	text = tostring(text or "")
	local out, n = {}, 0
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		n = n + 1
		if n > 64 then
			break
		end
		out[n] = ch
	end
	return table.concat(out)
end

function Bot.dbUpdate(player, state, stopReason)
	if not state.dbId or state.dbId == 0 then
		return
	end
	local final = ""
	if stopReason then
		final = string.format(", `status` = 'stopped', `ended_at` = %d, `stop_reason` = %s", now(), db.escapeString(Bot.shortReason(stopReason)))
	end
	-- as configurações só são regravadas quando mudam (antes iam inteiras a cada minuto)
	local settings = ""
	local js = settingsJson(player)
	if js ~= state.savedSettingsJson then
		settings = ", `settings` = " .. db.escapeString(js)
		state.savedSettingsJson = js
	end
	db.query(
		string.format("UPDATE `gerivia_bot_sessions` SET `updated_at` = %d, `xp` = %d, `potions_used` = %d, `kills` = %d, `loot_value` = %d, `supplies_spent` = %d%s%s%s WHERE `id` = %d", now(), math.max(0, player:getExperience() - state.startXp), state.potionsUsed, state.kills or 0, state.lootValue or 0, state.suppliesSpent or 0, settings, huntColumns(player, state), final, state.dbId)
	)
end

-- Ciclo principal ------------------------------------------------------------

-- 16/12 (Thiago: "mostrar esse resumo qnd o player logar"): resumo de quando o bot parou sozinho.
-- Com o jogo aberto sai na hora; morte ou sem cliente (app fechado), fica guardado e sai no login.
-- Só paradas automáticas que o jogador precisa entender. Party, idle, conexão caída e revezamento
-- já têm o resumo deles (ou não interessam ao jogador).
Bot.STOP_SUMMARY = { "poç", "^morte$", "limite diário", "VIP encerrado", "mudou de andar", "jogador por perto", "vida caiu rápido", "sem pocoes", "suspenso pelo servidor" }
function Bot.wantsStopSummary(state, reason)
	if state.party or state.defense then
		return false
	end
	for _, pat in ipairs(Bot.STOP_SUMMARY) do
		if tostring(reason):find(pat) then
			return true
		end
	end
	return false
end

function Bot.stopSummary(player, state, reason, xp)
	if not Bot.wantsStopSummary(state, reason) or not (Gerivia.Summary and Gerivia.Summary.show) then
		return
	end
	local secs = math.max(0, now() - (state.startedAt or now()))
	local data = {
		kind = "bot",
		title = "Resumo do bot",
		area = state.privateRoom and state.privateRoom.name or nil,
		seconds = secs,
		minutes = math.floor(secs / 60),
		xp = math.max(0, xp or 0),
		gold = state.lootDropped or 0,
		creatures = state.kills or 0,
		deaths = reason == "morte" and 1 or nil,
		reason = "Bot desligado: " .. reason .. ".",
	}
	local text = string.format("Resumo do bot\nBot desligado: %s.\nSessão: %s, +%d XP, %d criaturas.", reason,
		Gerivia.formatDuration(secs), data.xp, data.creatures)
	local Hud = Bot.Hud or Gerivia.BotHud
	local online = Hud and Hud.clients and Hud.clients[player:getId()]
	if online and player.getConnectionState then
		local _, hasClient = player:getConnectionState()
		online = hasClient and true or false -- app em 2º plano/queda sem "bye": guarda para a volta
	end
	if reason ~= "morte" and online then
		Gerivia.Summary.show(player, data, text)
	else
		kv(player):set("stopSummary", Gerivia.toJson({ data = data, text = text, at = os.time() }))
	end
end

-- No login: resumo guardado (até 2 dias) sai depois que o HUD conecta.
function Bot.showSavedSummary(player)
	local raw = kv(player):get("stopSummary")
	if not raw or raw == "" then
		return false
	end
	kv(player):set("stopSummary", "")
	local ok, saved = pcall(Gerivia.fromJson, raw)
	if not ok or type(saved) ~= "table" or type(saved.data) ~= "table" or os.time() - (tonumber(saved.at) or 0) > 2 * 86400 then
		return false
	end
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p then
			Gerivia.Summary.show(p, saved.data, tostring(saved.text or ""))
		end
	end, 2000)
	return true
end

function Bot.stop(player, reason)
	local state = Bot.active[player:getId()]
	if not state then
		return
	end
	Bot.active[player:getId()] = nil
	if state.defense then
		player:setTarget(nil)
		player:setFollowCreature(nil)
		Bot.stopWalking(player)
		Bot.restoreModes(player, state)
		if Bot.onChange then
			Bot.onChange(player)
		end
		return
	end
	local subscriber = Bot.Hud and Bot.Hud.sessions[player:getId()]
	if subscriber then subscriber.budgetAt, subscriber.message = nil, "Bot desligado: " .. reason end
	addUsage(player, now() - state.lastUsage)
	player:setTarget(nil)
	player:setFollowCreature(nil)
	Bot.stopWalking(player)
	Bot.restoreModes(player, state)
	Bot.lastStop = Bot.lastStop or {}
	Bot.lastStop[player:getId()] = reason
	if Bot.recordSession then
		Bot.recordSession(player, state, reason)
	end
	-- mercenários somem; na hunt solo cobram a parte do ouro (na party, entra na divisão)
	if Gerivia.Mercs and not state.party then
		Gerivia.Mercs.dismiss(player, true, state)
	end
	-- membro da hunt em party (não o líder): só sai, a sala continua com a party
	local partyMember = state.party and Gerivia.PartyHunt and Gerivia.PartyHunt.onBotStop(player, state, reason)
	if state.privateRoom and Gerivia.PrivateHunt and not partyMember then
		if reason == "morte" and Gerivia.PrivateHunt.noteDanger then
			Gerivia.PrivateHunt.noteDanger(player, state.privateRoom.huntId, "death")
		end
		Gerivia.PrivateHunt.leave(player, state.privateRoom, reason ~= "morte")
	end
	Bot.dbUpdate(player, state, reason)
	if Gerivia.Achievements and Gerivia.Achievements.check then
		Gerivia.Achievements.check(player)
	end
	local xp = player:getExperience() - state.startXp
	Bot.alert(player, "stop", string.format("Bot desligado: %s. Sessão: %s, +%d XP, %d poções usadas.", reason, Gerivia.formatDuration(now() - state.startedAt), xp, state.potionsUsed), false)
	Bot.stopSummary(player, state, reason, xp)
	if Bot.onChange then
		Bot.onChange(player)
	end
	if Gerivia.Rotation and Gerivia.Rotation.onBotStop then
		Gerivia.Rotation.onBotStop(player, reason)
	end
	if not Bot.GUARD_SKIP[reason] then
		Bot.startGuard(player)
	end
end

-- Cura com o bot desligado (09/12, Thiago: "quando for desligado o bot [...] mantém a parte de
-- recuperar a vida [...] a parte de suporte habilitada"). Ciclo à parte, fora de Bot.active (o HUD,
-- o app e a queda de conexão continuam vendo o bot desligado): só cura com as regras do bot e tira
-- paralyze e condições. Não anda, não ataca, não come, não conta no limite do dia. Termina quando o
-- bot ou o modo defesa ligam, no logout, na morte ou com healWhenOff = 0.
Bot.guarding = Bot.guarding or {}
Bot.GUARD_SKIP = { ["morte"] = true, ["logout"] = true, ["suspenso pelo servidor"] = true }

function Bot.guardSettings(s)
	-- do suporte, só paralyze e condições (sem mana shield, haste e buffs, que gastam mana à toa)
	s.manaShieldAt, s.hasteSpell, s.buffSpells = 0, "", ""
	return s
end

function Bot.guardTick(playerId, session)
	local g = Bot.guarding[playerId]
	if not g or g.session ~= session then
		return
	end
	local player = Player(playerId)
	if not player or player:getGuid() ~= g.guid or Bot.active[playerId] or not cfg().enabled then
		Bot.guarding[playerId] = nil
		return
	end
	local s = Bot.getSettings(player)
	if (tonumber(s.healWhenOff) or 1) == 0 then
		Bot.guarding[playerId] = nil
		if Bot.onChange then
			Bot.onChange(player)
		end
		return
	end
	heal(player, g, Bot.guardSettings(s))
	if Bot.supportTick then
		Bot.supportTick(player, g, s)
	end
	addEvent(Bot.guardTick, cfg().tickMs, playerId, session)
end

function Bot.startGuard(player)
	if not player or Bot.active[player:getId()] or not cfg().enabled then
		return false
	end
	local s = Bot.getSettings(player)
	if (tonumber(s.healWhenOff) or 1) == 0 then
		return false
	end
	if s.healPotion == "" and s.healSpell == "" and #Bot.parseHealRules(s.healRules) == 0 then
		return false
	end
	Bot.sessionCounter = (Bot.sessionCounter or 0) + 1
	Bot.guarding[player:getId()] = {
		session = Bot.sessionCounter,
		guid = player:getGuid(),
		guard = true,
		startedAt = now(),
		potionsUsed = 0,
		nextPotion = 0,
		nextHealSpell = 0,
		nextAttackSpell = 0,
		lastAlert = {},
	}
	addEvent(Bot.guardTick, cfg().tickMs, player:getId(), Bot.sessionCounter)
	if Bot.onChange then
		Bot.onChange(player)
	end
	return true
end

local supplyIds = {}
local function supplyCount(player, name)
	if name == "" then
		return nil
	end
	local id = supplyIds[name]
	if not id then
		local itemType = ItemType(name)
		id = itemType and itemType:getId() or 0
		supplyIds[name] = id
	end
	return id ~= 0 and player:getItemCount(id) or 0
end
Bot.supplyCount = supplyCount

-- 10/12: sala privada forte demais. Logo depois de entrar, se a vida despencar, o bot tira o
-- personagem da sala (templo) e desliga, em vez de deixá-lo morrer em segundos.
-- Poções que o bot usa por papel: { health = true, mana = true } (cura simples ou regras).
-- Poções que o bot usa por papel: { health = true, mana = true } (cura simples ou regras) e se
-- há magia de cura ligada nas regras.
function Bot.potionRoles(s)
	local roles, spellHeal = {}, false
	if (s.healRules or "") == "" then
		if (s.healPotion or "") ~= "" and s.healEnabled ~= 0 then roles.health = true end
		if (s.manaPotion or "") ~= "" and s.manaEnabled ~= 0 then roles.mana = true end
		return roles, false
	end
	for _, rule in ipairs(Bot.parseHealRules(s.healRules)) do
		if rule.enabled and rule.kind == "spell" and s.healEnabled ~= 0 then
			spellHeal = true
		elseif rule.enabled and (rule.kind == "health" or rule.kind == "mana") then
			if (rule.kind == "health" and s.healEnabled ~= 0) or (rule.kind == "mana" and s.manaEnabled ~= 0) then
				roles[rule.kind] = true
			end
		end
	end
	return roles, spellHeal
end

-- Motivo para parar por falta de poção, ou nil. Conta todas as poções do papel que o personagem pode
-- beber (a menor também serve, Bot.potionOrFallback). Zerou: só segue se a reposição VIP pode
-- comprar ao menos uma (alvo na reposição e gold no banco). Quem cura com magia (druida, sorc) só
-- para pela vida quando também acaba a mana. Knight segue sem mana.
function Bot.outOfSupplies(player, s)
	local c = cfg()
	local targets = Bot.refillTargets(s)
	local prices = (c.vip and c.vip.supplyPrices) or {}
	local canRefill = player:isVip() and c.vip and c.vip.autoRefill
	local voc = player:getVocation()
	local knight = voc and voc.getBaseId and voc:getBaseId() == 4
	local roles, spellHeal = Bot.potionRoles(s)
	local empty = {}
	for role in pairs(roles) do
		local list = role == "health" and c.healthPotions or c.manaPotions
		local have, buyable, inRefill, noCap = 0, false, false, false
		for name in pairs(list or {}) do
			if not Bot.potionProblem(player, name) then
				have = have + (supplyCount(player, name) or 0)
				local price = prices[name]
				if canRefill and (targets[name] or 0) > 0 and price and not Bot.supplyProblem(player, name) then
					inRefill = true
					local it = ItemType(name)
					local weight = it and it:getWeight() / 100 or 0
					local fits = weight <= 0 or player:getFreeCapacity() / 100 - (c.stop.minCapacity or 0) >= weight
					if not fits then
						noCap = true
					elseif player:getBankBalance() >= price then
						buyable = true
					end
				end
			end
		end
		if have == 0 and not buyable then
			local tail = ""
			if canRefill then
				tail = not inRefill and " e não estão na reposição" or (noCap and " e não há capacidade para repor" or " e o banco não paga a reposição")
			end
			empty[role] = tail
		end
	end
	if empty.mana and not knight then
		return "acabaram as poções de mana" .. empty.mana
	end
	if empty.health and not (spellHeal and roles.mana and not knight) then
		return "acabaram as poções de vida" .. empty.health
	end
	return nil
end

function Bot.escapeRoom(player, state, hp, c)
	local stop = c.stop or {}
	local room = state.privateRoom
	if state.defense or not room or not room.enteredAt then
		return false
	end
	-- na hunt em party o tanque apanha ao entrar e o curandeiro segura: só sai com a vida bem mais baixa
	local limit = stop.escapeHealthPercent or 40
	if state.party then
		limit = (Gerivia.Config.party or {}).escapeHealthPercent or 20
	end
	if os.time() - room.enteredAt > (stop.escapeWindowSeconds or 60) or hp >= limit then
		return false
	end
	if Gerivia.PrivateHunt and Gerivia.PrivateHunt.noteDanger then
		Gerivia.PrivateHunt.noteDanger(player, room.huntId, "escape")
	end
	Bot.stop(player, "vida caiu rápido ao entrar em " .. (room.name or "sala privada") .. ": voltou ao templo")
	return true
end

function Bot.tick(playerId, session)
	local player = Player(playerId)
	local state = Bot.active[playerId]
	if not state or state.session ~= session then
		return -- sessão antiga (desligou e religou): este ciclo termina
	end
	if not player or (state.guid and player:getGuid() ~= state.guid) then
		Bot.active[playerId] = nil
		return
	end
	-- hunt em party tamb�m: todos precisam ser VIP (a reposi��o autom�tica � VIP) (15/12)
	if state.privateRoom and not player:isVip() then
		Bot.stop(player, "VIP encerrado")
		return
	end
	local c = cfg()
	if not c.enabled then
		Bot.stop(player, "suspenso pelo servidor")
		return
	end
	local s = Bot.getSettings(player)
	if state.defense then
		s = Bot.defenseSettings(player, s)
	end
	-- hunt em party (party_hunt.lua): funções de grupo por cima da configuração do jogador
	local partyHunt = state.party and Gerivia.PartyHunt
	if partyHunt then
		s = partyHunt.overlay(player, state, s)
	end
	local previousPhase = state.phase
	state.phase = "waiting"

	if player.resetIdleTime then
		player:resetIdleTime()
	end

	-- limite diário (o modo defesa não conta)
	if not state.defense and now() - state.lastUsage >= 60 then
		addUsage(player, now() - state.lastUsage)
		state.lastUsage = now()
		Bot.dbUpdate(player, state)
		local ach = Gerivia.Achievements
		if ach and ach.check and now() - (state.lastAchievementCheck or state.startedAt) >= ach.Config.botCheckMinutes * 60 then
			state.lastAchievementCheck = now()
			ach.check(player)
		end
		if not Bot.isUnlimited() and Bot.minutesLeftToday(player) <= 0 then
			Bot.stop(player, "limite diário atingido")
			return
		end
	end

	heal(player, state, s)
	if Bot.supportTick then
		Bot.supportTick(player, state, s)
	end
	eat(player, state, s)
	trainMana(player, state, s)
	Bot.applyFightMode(player, s)
	if s.walkEnabled == 0 and player.setChaseMode then player:setChaseMode(false) end
	if Bot.lightTick(player, state, s, c) then
		state.phase = previousPhase -- o app mostra o que o bot está fazendo, não "esperando"
		addEvent(Bot.tick, c.tickMs, playerId, session)
		return
	end

	-- alertas e paradas de segurança
	local hp = healthPercent(player)
	if Bot.escapeRoom(player, state, hp, c) then
		return
	end
	if hp < c.alerts.lowHealthPercent then
		Bot.alert(player, "low-health", string.format("Vida baixa: %d%%.", math.floor(hp)), state)
	end
	local potions = (s.healRules or "") == "" and supplyCount(player, s.healPotion) or nil
	if potions and potions < c.alerts.lowSupplyCount then
		Bot.alert(player, "low-supply", string.format("Restam %d %s.", potions, s.healPotion), state)
	end
	-- 16/12 (Maly morreu: o dinheiro acabou, a reposição parou e o bot seguiu caçando sem poção).
	-- Antes só parava na cura simples e nunca com VIP. Agora para com qualquer cura quando acabam as
	-- poções do papel (vida ou mana) e a reposição não consegue comprar (sem VIP ou sem gold).
	if not state.defense and not state.party then
		local why = Bot.outOfSupplies(player, s)
		if why then
			Bot.stop(player, why)
			return
		end
	end
	local cap = player:getFreeCapacity() / 100
	if cap < c.alerts.lowCapacity then
		Bot.alert(player, "low-capacity", string.format("Capacidade baixa: %d oz. O bot continua ativo.", math.floor(cap)), state)
	end

	if Bot.lootTick and not state.defense then
		Bot.lootTick(player, state, s)
	end
	-- serviço VIP (vender/repor)
	local runningLow = false
	local vipService = player:isVip() and not state.defense
	if vipService and c.vip.autoRefill and nowMs() >= (state.nextRefillCheck or 0) then
		state.nextRefillCheck = nowMs() + (c.vip.refillCheckMs or 5000)
		runningLow = Bot.refillRunningLow(player, s)
	end
	if vipService and runningLow and nowMs() < state.nextService then
		-- acabando antes do ciclo: só repõe (vender continua no ciclo normal)
		state.suppliesSpent = (state.suppliesSpent or 0) + Bot.refill(player, s, state)
	end
	if vipService and (nowMs() >= state.nextService or (potions == 0 and hp < c.stop.noSupplyAndHealthPercent)) then
		state.nextService = nowMs() + c.vip.serviceEveryMs
		if c.vip.autoSell and Bot.sellEnabled(s) then
			state.lootValue = (state.lootValue or 0) + Bot.sellLoot(player, s)
		end
		if Bot.depotLoot then
			Bot.depotLoot(player, s)
		end
		-- depois de vender: o resto que o bot n�o usa vai para o depot (presentes, po��es antigas...)
		Bot.depotUnused(player, s, "service")
		if c.vip.autoRefill then
			state.suppliesSpent = (state.suppliesSpent or 0) + Bot.refill(player, s, state)
		end
	end
	if not state.defense and Bot.bagCheck then
		Bot.bagCheck(player, state, s)
	end
	-- Full capacity is an inventory warning, never a reason to abandon combat
	-- or healing. Native loot/capacity checks still reject items that do not fit.

	if s.walkEnabled ~= 0 and s.walkMode ~= "cave" and state.home and player:getPosition().z ~= state.home.z then
		Bot.stop(player, "o personagem mudou de andar")
		return
	end
	if not state.defense and potions == 0 and hp < c.stop.noSupplyAndHealthPercent and supplyCount(player, s.healPotion) == 0 then
		Bot.stop(player, "sem pocoes de vida e sem reposicao disponivel")
		return
	end
	if nowMs() < (state.manualUntil or 0) then
		state.phase,state.mode="manual","manual"
		if Bot.onTick then Bot.onTick(player,state) end
		addEvent(Bot.tick,c.tickMs,playerId,session)
		return
	end
	if state.paused then
		state.phase, state.mode = "paused", "paused"
		if Bot.onTick then Bot.onTick(player, state) end
		addEvent(Bot.tick, c.idleTickMs or c.tickMs, playerId, session)
		return
	end

	-- não ataca em zona protegida
	if player:getTile():hasFlag(TILESTATE_PROTECTIONZONE) then
		state.mode, state.phase = "protection-zone", "protected"
		-- cavebot: na cidade (zona protegida) continua o trajeto até o NPC e de volta
		if s.walkEnabled ~= 0 and s.walkMode == "cave" and Bot.caveTick then
			player:setTarget(nil)
			Bot.caveTick(player, state, s)
			state.mode = "cave"
			if Bot.onTick then
				Bot.onTick(player, state)
			end
			addEvent(Bot.tick, c.tickMs, playerId, session)
			return
		end
		if Bot.onTick then
			Bot.onTick(player, state)
		end
		state.phase = "protected"
		addEvent(Bot.tick, c.idleTickMs or c.tickMs, playerId, session) -- nada ataca na zona protegida
		return
	end

	-- jogadores por perto: uma busca só por tick (antes eram até 3)
	local nearAction = s.playerNearAction or "none"
	local others = (c.pauseWhenPlayerNear or c.shareRespawn or nearAction ~= "none") and otherPlayers(player) or {}

	if (c.pauseWhenPlayerNear or nearAction ~= "none") and not state.defense and not (Bot.War and Bot.War.enabled(s)) then
		local other = otherPlayerNear(player, others)
		if other and nearAction == "stop" then
			Bot.alert(player, "player-near", "Jogador por perto (" .. other:getName() .. "). Bot desligado, como você escolheu.", state)
			Bot.stop(player, "jogador por perto")
			return
		end
		if other then
			player:setTarget(nil)
			player:setFollowCreature(nil)
			state.phase = "player-near"
			Bot.alert(player, "player-near", "Jogador por perto (" .. other:getName() .. "). Ataque pausado.", state)
			state.mode = "paused"
			if Bot.onTick then
				Bot.onTick(player, state)
			end
			addEvent(Bot.tick, c.tickMs, playerId, session)
			return
		end
	end

	if not c.shareRespawn then
		others = {}
	end
	if c.shareRespawn and not state.privateRoom and #others > 0 then
		Bot.alert(player, "player-near", "Outro jogador no respawn. O bot divide as criaturas com ele.", state)
	end

	local war = Bot.War and Bot.War.tick(player, state, s)
	if partyHunt then
		partyHunt.tick(player, state, s)
		if Bot.active[playerId] ~= state then
			return -- a party terminou neste ciclo (ex.: druida sem po��o): o bot j� desligou
		end
	end
	if Gerivia.Mercs and Gerivia.Mercs.byOwner[player:getId()] then
		Gerivia.Mercs.tick(player, state)
		-- 19/12 (Thiago: "a Maly ficou correndo como se estivesse ca�ando sozinha"): sozinho com
		-- mercen�rios (revezamento), lutando, fica entre o Mercen�rio Tanque e os magos, parado; sem
		-- alvo segue a rota e os mercen�rios v�o atr�s
		local PHunt = Gerivia.PartyHunt
		if not partyHunt and s.walkEnabled ~= 0 and PHunt and PHunt.soloMercGuard and PHunt.soloMercGuard(player, state) then
			s = setmetatable({ chaseMode = "stand" }, { __index = s })
		end
	end
	if war and war.flee and s.walkEnabled ~= 0 then
		if state.followId then
			player:setFollowCreature(nil)
			state.followId = nil
		end
		Bot.War.flee(player, state, war.flee, war.enemyList)
		state.mode = "flee"
		if player:getTarget() then
			castAttack(player, state, s, player:getTarget(), others)
		end
		if Bot.onTick then
			Bot.onTick(player, state)
		end
		addEvent(Bot.tick, c.tickMs, playerId, session)
		return
	end

	local target = s.attackEnabled ~= 0 and player:getTarget() or nil
	if war and war.target then
		if target ~= war.target then
			if s.walkEnabled ~= 0 then Bot.stopWalking(player) end
			player:setTarget(war.target)
		end
		target = war.target
	end
	if target and target:isMonster() and c.shareRespawn and not (war and war.reason == "combo") and Bot.isTakenByOther(player, target, others) then
		player:setTarget(nil)
		target = nil
	end
	local luring = not (war and war.target) and s.walkEnabled ~= 0 and Bot.caveLuring and Bot.caveLuring(player, state, s)
	if luring then
		-- lure do cavebot: junta os monstros sem parar para atacar
		if player:getTarget() then
			player:setTarget(nil)
		end
		target = nil
	elseif not (war and war.target) then
		local previousTarget = player:getTarget()
		target = Bot.selectCombatTarget(player, state, s, others)
		-- 17/12: monstro invisivel (Warlock). O personagem nao o ve e o alvo cairia a cada passo
		-- ("Target lost."); o bot segue com ele sem marcar o alvo e a runa vai nele (useRuneOnCreature).
		local hidden = target and player.canSeeCreature and not player:canSeeCreature(target)
		if hidden and state.hiddenTargetId == target:getId() then
			previousTarget = target
		end
		state.hiddenTargetId = hidden and target:getId() or nil
		if target ~= previousTarget then
			-- party: voltando para o lugar na forma��o, trocar de alvo n�o corta o passo
			local slotWalk = state.party and nowMs() - (state.slotWalkAt or 0) < 1500
			if s.walkEnabled ~= 0 and not slotWalk then Bot.stopWalking(player) end
			player:setFollowCreature(nil)
			state.followId = nil
			player:setTarget(not hidden and target or nil)
		end
	end

	if not target then
		state.kiteTarget, state.kiteAlert = nil, nil
	end
	if target then
		state.mode = "attack"
		state.exploreGoal = nil
		state.phase = "fighting"
		state.lastWalkPos, state.stuckTicks = nil, 0
		state.combatMode = Bot.combatMove(player, state, s, target, others)
		if war then
			state.mode = war.reason == "combo" and "combo" or (target:isPlayer() and "war" or "attack")
			Bot.War.paralyze(player, state, s, target)
		end
		castAttack(player, state, s, target, others)
	elseif s.walkEnabled ~= 0 and war and Bot.War.followLeader(player, state, s, war.leader) then
		state.mode = "follow"
	elseif s.walkEnabled ~= 0 and state.party and Gerivia.PartyHunt and Gerivia.PartyHunt.regroup(player, state) then
		state.mode = "follow" -- hunt em party: o líder saiu da tela, anda até ele
	elseif war and Bot.War.antiPush and (s.walkEnabled == 0 or Bot.walkModeNow(s, #(state.privateRoom and state.privateRoom.route or parseRoute(s.route))) == "stay")
		and Bot.War.antiPush(player, state, s) then
		state.mode = "anti-push"
	elseif s.walkEnabled ~= 0 then
		player:setFollowCreature(nil)
		state.followId = nil
		local route = state.privateRoom and state.privateRoom.route or parseRoute(s.route)
		local mode = Bot.walkModeNow(s, #route)
		if mode == "cave" and Bot.caveTick then
			Bot.caveTick(player, state, s)
		elseif mode == "route" then
			walkRoute(player, state, route)
		elseif mode == "explore" then
			if not explore(player, state, s) then
				mode = "stay"
			end
		end
		state.mode = mode
		if mode == "explore" then state.phase = "walking" end
	end

	if Bot.onTick then
		Bot.onTick(player, state)
	end
	addEvent(Bot.tick, Bot.nextTickMs(player, state, target, c), playerId, session)
end

-- Sem cliente (ninguém vendo a tela), o passo caro (alvo, ataque, movimento, loot) roda a cada
-- noClientFullMs; entre eles o passo só cura, toma poção e come (já feito antes desta chamada).
-- Vida perto do limite de cura, Guerra ou modo defesa: passo completo sempre.
function Bot.hasClient(player)
	if not player.getConnectionState then
		return true
	end
	local _, hasClient = player:getConnectionState()
	return hasClient ~= false
end

function Bot.safeForLightTick(player, s)
	local limit = tonumber(s.healAt) or 0
	for _, r in ipairs(Bot.parseHealRules(s.healRules)) do
		if r.enabled and (r.pct or 0) > limit then
			limit = r.pct
		end
	end
	return healthPercent(player) > limit + 10
end

function Bot.lightTick(player, state, s, c)
	local every = tonumber(c.noClientFullMs) or 0
	-- recuando de um monstro (kite): o passo completo roda sempre, senão o bot só anda 1x por segundo
	if every <= (c.tickMs or 0) or state.defense or state.kiteAlert or (Bot.War and Bot.War.enabled(s)) then
		return false
	end
	local t = nowMs()
	if t < (state.nextFullTick or 0) and not Bot.hasClient(player) and Bot.safeForLightTick(player, s) then
		state.lightTicks = (state.lightTicks or 0) + 1
		return true
	end
	state.nextFullTick = t + every - (c.tickMs or 0) / 2
	return false
end

-- Parado sem alvo, sem criatura por perto e com a vida acima da cura, o bot pensa mais devagar
-- (idleTickMs). Qualquer alvo, caminhada ou vida baixa volta ao ritmo normal (tickMs).
function Bot.nextTickMs(player, state, target, c)
	c = c or cfg()
	if not c.idleTickMs or c.idleTickMs <= c.tickMs or target or state.mode ~= "stay" then
		return c.tickMs
	end
	local s = Bot.getSettings(player)
	if healthPercent(player) <= (s.healAt or 0) + 10 then
		return c.tickMs
	end
	for _, spec in ipairs(Game.getSpectators(player:getPosition(), false, false, c.targetRangeX, c.targetRangeX, c.targetRangeY, c.targetRangeY)) do
		if spec:isMonster() then
			return c.tickMs
		end
	end
	return c.idleTickMs
end

function Bot.start(player, options)
	if not cfg().enabled then return false, "Bot indisponivel." end
	if Bot.active[player:getId()] then
		return false, "O bot já está ligado."
	end
	if options and options.defense then
		return Bot.startDefense(player)
	end
	if not Bot.isUnlimited() and Bot.minutesLeftToday(player) <= 0 then
		return false, "Você já usou todo o tempo de bot de hoje."
	end
	local s = Bot.getSettings(player)
	if s.healPotion == "" and s.healSpell == "" and #Bot.parseHealRules(s.healRules) == 0 then
		return false, "Configure a cura antes: escolha a poção de vida ou a magia de cura no painel do bot."
	end
	local potionProblem = s.healRules == "" and s.healPotion ~= "" and Bot.potionProblem(player, s.healPotion)
	if potionProblem and s.healSpell == "" then
		return false, potionProblem .. " Escolha outra poção de vida antes de ligar o bot."
	end
	if options and options.strictPrivate and s.walkEnabled ~= 0
		and s.walkMode == "route" and #parseRoute(s.route) < 2 and not (Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosen(player)) then
		return false, "Grave ao menos dois pontos de rota ou escolha uma hunt VIP."
	end
	-- 16/12 (Thiago): sozinho com os mercenários numa hunt dedicada = modo hunt em party de verdade
	-- (party_hunt.lua chama o Bot.start de novo com options.party). Não deu: segue a hunt solo.
	-- 19/12: personagem da vez do revezamento ligado � m�o (app, painel) continua no revezamento;
	-- o modo party com mercen�rios reiniciava o bot e o revezamento pulava o personagem
	if not (options and options.party) and player.isRotationCharacter and player:isRotationCharacter() then
		options = options or {}
		options.rotation = true
	end
	local PartyHunt = Gerivia.PartyHunt
	if not (options and (options.party or options.rotation)) and PartyHunt and PartyHunt.startSoloWithMercs
		and PartyHunt.startSoloWithMercs(player) then
		return true
	end
	Bot.sessionCounter = (Bot.sessionCounter or 0) + 1
	Bot.active[player:getId()] = {
		session = Bot.sessionCounter,
		guid = player:getGuid(),
		startedAt = now(),
		lastUsage = now(),
		startXp = player:getExperience(),
		potionsUsed = 0,
		nextPotion = 0,
		nextHealSpell = 0,
		nextAttackSpell = 0,
		nextService = 0,
		phase = "waiting",
		stuckTicks = 0,
		lastAlert = {},
		home = player:getPosition(),
		mode = "starting",
		prevFightMode = player.getFightMode and player:getFightMode() or nil,
		rotation = options and options.rotation or nil,
	}
	if player.hasChaseMode then
		Bot.active[player:getId()].prevChaseMode = player:hasChaseMode()
	end
	local state = Bot.active[player:getId()]
	if options and options.strictPrivate and not player:isVip() and Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosen(player) then
		Bot.active[player:getId()] = nil
		return false, "A hunt escolhida exige VIP ativo."
	end
	if options and options.party then
		-- hunt em party: a sala já foi aberta pelo líder (party_hunt.lua)
		state.party = options.party
		state.privateRoom = options.party.room
	elseif player:isVip() and Gerivia.PrivateHunt and Gerivia.PrivateHunt.chosen(player) then
		local room, err, why = Gerivia.PrivateHunt.enter(player, nil, state.rotation ~= nil)
		if room then
			state.privateRoom = room
		else
			-- morreu ou fugiu há pouco nessa hunt: não liga (nem no mapa aberto, longe da sala escolhida)
			if why == "blocked" or (options and options.strictPrivate) then
				Bot.active[player:getId()] = nil
				return false, err
			end
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] " .. err .. " O bot vai caçar no mapa normal.")
		end
	end
	state.kills, state.lootValue, state.suppliesSpent = 0, 0, 0
	if state.privateRoom then
		state.home = player:getPosition() -- explora dentro da sala
		-- mercenários na hunt solo (na party quem chama é party_hunt.lua, com os papéis de todos)
		local Mercs = Gerivia.Mercs
		if not state.party and Mercs and Mercs.wants(player) then
			-- 18/12: completam as 4 voca��es; a sala ganha monstros como numa party desse tamanho
			local e = Mercs.summon(player, { [Mercs.vocRole(player)] = true })
			local PH = Gerivia.PrivateHunt
			if e and PH and PH.setGroupSize and state.privateRoom then
				PH.setGroupSize(PH.rooms[state.privateRoom.key], 1 + Mercs.count(e))
			end
		end
	end
	if Bot.dropEquipStart then
		Bot.dropEquipStart(player, state) -- itens da hunt que valem trocar (online_bot_loot.lua)
	end
	Bot.dbStart(player, state)
	addEvent(Bot.tick, cfg().tickMs, player:getId(), Bot.sessionCounter)
	if Bot.onChange then
		Bot.onChange(player)
	end
	return true
end

-- Modo defesa ---------------------------------------------------------------
-- Conexão caída em combate e sem bot (connection_guard.lua): cura e revida no lugar, sem
-- andar, sem contar no limite diário e sem pausar por jogador perto. Sem cura configurada no
-- bot, usa a melhor poção da mochila que o personagem pode beber.

function Bot.defenseSettings(player, s)
	local c = cfg().connection or {}
	s.walkEnabled = 0
	s.walkMode = "stay"
	s.attackEnabled = 1
	s.healEnabled = 1
	s.manaEnabled = 1
	s.targets = ""
	s.followLeader = 0
	s.trainManaAt = 0
	if s.healRules == "" and s.healPotion == "" and s.healSpell == "" then
		local R = Gerivia.ConnectionRules
		local function usable(name)
			local it = ItemType(name)
			return it and it:getId() ~= 0 and player:getItemCount(it:getId()) > 0 and not Bot.potionProblem(player, name)
		end
		s.healPotion = R.bestPotion(cfg().healthPotions, usable)
		s.healAt = c.defenseHealAt or 60
		if s.manaPotion == "" then
			s.manaPotion = R.bestPotion(cfg().manaPotions, usable)
			s.manaAt = c.defenseManaAt or 30
		end
	end
	return s
end

function Bot.startDefense(player)
	Bot.sessionCounter = (Bot.sessionCounter or 0) + 1
	Bot.active[player:getId()] = {
		session = Bot.sessionCounter,
		guid = player:getGuid(),
		defense = true,
		startedAt = now(),
		lastUsage = now(),
		startXp = player:getExperience(),
		potionsUsed = 0,
		nextPotion = 0,
		nextHealSpell = 0,
		nextAttackSpell = 0,
		nextService = 0, -- o modo defesa não vende nem repõe (vipService no tick)
		phase = "waiting",
		stuckTicks = 0,
		lastAlert = {},
		home = player:getPosition(),
		mode = "defense",
		prevFightMode = player.getFightMode and player:getFightMode() or nil,
		kills = 0,
		lootValue = 0,
		suppliesSpent = 0,
	}
	if player.hasChaseMode then
		Bot.active[player:getId()].prevChaseMode = player:hasChaseMode()
	end
	addEvent(Bot.tick, cfg().tickMs, player:getId(), Bot.sessionCounter)
	if Bot.onChange then
		Bot.onChange(player)
	end
	return true
end

-- Comandos -----------------------------------------------------------------

local function status(player)
	local s = Bot.getSettings(player)
	local lines = {
		"Bot Gerivia: " .. (Bot.active[player:getId()] and "LIGADO" or "desligado"),
		Bot.timeLeftText(player),
		string.format("Cura: %s abaixo de %d%% | Magia de cura: %s abaixo de %d%%", s.healPotion ~= "" and s.healPotion or "-", s.healAt, s.healSpell ~= "" and s.healSpell or "-", s.healSpellAt),
		string.format("Mana: %s abaixo de %d%%", s.manaPotion ~= "" and s.manaPotion or "-", s.manaAt),
		"Magias de ataque: " .. (s.attackSpells ~= "" and s.attackSpells:gsub(";", ", ") or "-"),
		"Runa de ataque: " .. (s.attackRune ~= "" and s.attackRune or "-"),
		"Combate: " .. Bot.combatText(player, s),
		"Treino de mana: " .. Bot.trainText(s),
		"Alvos: " .. (s.targets ~= "" and s.targets:gsub(";", ", ") or "todos"),
		"Rota: " .. #parseRoute(s.route) .. " pontos",
		"Vender (VIP): " .. (Bot.sellMode(s) == "all" and ("tudo menos " .. (s.sellExcept ~= "" and s.sellExcept:gsub(";", ", ") or "-")) or (s.sellList ~= "" and s.sellList:gsub(";", ", ") or "-")),
		"Repor (VIP): " .. (Bot.encodeRefill(Bot.refillTargets(s)) ~= "" and Bot.encodeRefill(Bot.refillTargets(s)):gsub(";", ", ") or "-"),
		"",
		"Comandos: !bot on/off | cura <%> <poção> | mana <%> <poção> | curamagia <%> <palavras> | magia <palavras>/limpar | ataque ofensivo/balanceado/defensivo | distancia <2-5>/auto/perseguir/parado | treino <mana ou %> <palavras>/off | guerra on/off | lider <nome> | amigo/inimigo/guildinimiga add <nome> | alvo todos/add <nome>/limpar | rota add/limpar | vender add/exceto <item>/tudo/lista/limpar | repor <qtd>",
	}
	showReadOnlyText(player, table.concat(lines, "\n"))
end

local function appendList(current, value, max)
	return Bot.appendList(current, value, max)
end

function Bot.appendList(current, value, max)
	local list = split(current)
	for _, v in ipairs(list) do
		if v:lower() == value:lower() then
			return current, true
		end
	end
	if max and #list >= max then
		return current, false
	end
	list[#list + 1] = value
	return table.concat(list, ";"), true
end

local talk = TalkAction("!bot")

function talk.onSay(player, words, param)
	if not cfg().enabled then
		return true
	end
	param = (param or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local cmd, rest = param:match("^(%S+)%s*(.*)$")
	cmd = cmd and cmd:lower() or ""
	local s = Bot.getSettings(player)

	if cmd == "" and Gerivia.Menu then
		Gerivia.Menu.bot(player)
	elseif cmd == "" or cmd == "status" then
		status(player)
	elseif cmd == "on" then
		local ok, err = Bot.start(player)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, ok and ("[Bot] Ligado. " .. Bot.timeLeftText(player) .. ".") or ("[Bot] " .. err))
	elseif cmd == "off" then
		if Bot.active[player:getId()] then
			Bot.stop(player, "desligado pelo jogador")
		end
	elseif cmd == "cura" or cmd == "mana" then
		local pct, potion = rest:match("^(%d+)%s+(.+)$")
		local list = cmd == "cura" and cfg().healthPotions or cfg().manaPotions
		if not pct or not list[potion:lower()] then
			player:sendCancelMessage("Use: !bot " .. cmd .. " <porcentagem> <nome da poção>")
			return true
		end
		local problem = Bot.potionProblem(player, potion:lower())
		if problem then
			player:sendCancelMessage(problem)
			return true
		end
		setSetting(player, cmd == "cura" and "healAt" or "manaAt", math.min(95, tonumber(pct)))
		setSetting(player, cmd == "cura" and "healPotion" or "manaPotion", potion:lower())
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Usará %s abaixo de %s%%.", potion:lower(), pct))
	elseif cmd == "curamagia" then
		local pct, spell = rest:match("^(%d+)%s+(.+)$")
		if not pct then
			player:sendCancelMessage("Use: !bot curamagia <porcentagem> <palavras da magia>")
			return true
		end
		if not Bot.canUseSpell(player, spell:lower()) then
			player:sendCancelMessage("Você não consegue usar essa magia (precisa ter o nível dela, ser da sua vocação ou ter VIP).")
			return true
		end
		setSetting(player, "healSpellAt", math.min(95, tonumber(pct)))
		setSetting(player, "healSpell", spell:lower())
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Usará %s abaixo de %s%%.", spell:lower(), pct))
	elseif cmd == "guerra" then
		local v = rest:lower()
		if v ~= "on" and v ~= "off" then
			player:sendCancelMessage("Use: !bot guerra on | off")
			return true
		end
		setSetting(player, "warEnabled", v == "on" and 1 or 0)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Guerra " .. (v == "on" and "ligada." or "desligada."))
	elseif cmd == "lider" or cmd == "líder" then
		local name = rest:gsub('[;"]', "")
		if name:lower() == "limpar" then
			name = ""
		end
		if #name > 30 then
			player:sendCancelMessage("Nome muito longo.")
			return true
		end
		setSetting(player, "leader", name)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, name ~= "" and ("[Bot] Líder: " .. name .. ".") or "[Bot] Sem líder.")
	elseif cmd == "amigo" or cmd == "inimigo" or cmd == "guildinimiga" then
		local key = cmd == "amigo" and "friends" or (cmd == "inimigo" and "enemies" or "enemyGuilds")
		local action, name = rest:match("^(%S+)%s*(.*)$")
		action = action and action:lower() or ""
		name = (name or ""):lower():gsub('[;"]', "")
		local list = split(s[key])
		if action == "limpar" then
			list = {}
		elseif (action == "add" or action == "del") and name ~= "" then
			for i = #list, 1, -1 do
				if list[i] == name then
					table.remove(list, i)
				end
			end
			if action == "add" then
				if #list >= ((cfg().war or {}).maxNames or 50) then
					player:sendCancelMessage("Lista cheia.")
					return true
				end
				list[#list + 1] = name
			end
		else
			player:sendCancelMessage("Use: !bot " .. cmd .. " add <nome> | del <nome> | limpar")
			return true
		end
		setSetting(player, key, table.concat(list, ";"))
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] %s: %s", cmd, #list > 0 and table.concat(list, ", ") or "vazia"))
	elseif cmd == "treino" then
		if rest:lower() == "off" or rest:lower() == "limpar" then
			setSetting(player, "trainManaAt", 0)
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Treino de mana desligado.")
			return true
		end
		local value, pct, spell = rest:match("^(%d+)(%%?)%s+(.+)$")
		if not value then
			player:sendCancelMessage("Use: !bot treino <mana> <palavras> | !bot treino <porcentagem>% <palavras> | !bot treino off")
			return true
		end
		spell = spell:lower()
		if not Bot.canUseSpell(player, spell) then
			player:sendCancelMessage("Você não consegue usar essa magia (precisa ter o nível dela, ser da sua vocação ou ter VIP).")
			return true
		end
		local n = tonumber(value)
		if pct == "%" then
			n = math.min(100, n)
		end
		setSetting(player, "trainSpell", spell)
		setSetting(player, "trainManaUnit", pct == "%" and "percent" or "points")
		setSetting(player, "trainManaAt", n)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Usará %s com mana acima de %d%s.", spell, n, pct == "%" and "%" or " pontos"))
	elseif cmd == "distancia" or cmd == "distância" then
		local d = tonumber(rest)
		if rest:lower() == "auto" then
			setSetting(player, "chaseMode", "auto")
			setSetting(player, "keepDistance", 0)
		elseif rest:lower() == "perseguir" then
			setSetting(player, "chaseMode", "chase")
		elseif rest:lower() == "parado" then
			setSetting(player, "chaseMode", "stand")
		elseif d then
			local c = cfg().combat or {}
			setSetting(player, "chaseMode", "distance")
			setSetting(player, "keepDistance", math.max(c.minDistance or 2, math.min(c.maxDistance or 5, math.floor(d))))
		else
			player:sendCancelMessage("Use: !bot distancia <2-5> | auto | perseguir | parado")
			return true
		end
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Combate: " .. Bot.combatText(player, Bot.getSettings(player)) .. ".")
	elseif cmd == "ataque" then
		local map = { ofensivo = "offensive", balanceado = "balanced", defensivo = "defensive", jogador = "" }
		local m = map[rest:lower()]
		if not m then
			player:sendCancelMessage("Use: !bot ataque ofensivo | balanceado | defensivo | jogador")
			return true
		end
		setSetting(player, "fightMode", m)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Combate: " .. Bot.combatText(player, Bot.getSettings(player)) .. ".")
	elseif cmd == "magia" then
		if rest:lower() == "limpar" then
			setSetting(player, "attackSpells", "")
		elseif rest ~= "" then
			if not Bot.canUseSpell(player, rest:lower()) then
				player:sendCancelMessage("Você não consegue usar essa magia (precisa ter o nível dela, ser da sua vocação ou ter VIP).")
				return true
			end
			local list, ok = appendList(s.attackSpells, rest:lower(), cfg().maxAttackSpells)
			if not ok then
				player:sendCancelMessage("Máximo de " .. cfg().maxAttackSpells .. " magias de ataque.")
				return true
			end
			setSetting(player, "attackSpells", list)
		end
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Magias de ataque: " .. (Bot.getSettings(player).attackSpells:gsub(";", ", ")))
	elseif cmd == "alvo" then
		local sub, name = rest:match("^(%S+)%s*(.*)$")
		sub = sub and sub:lower() or ""
		if sub == "todos" or sub == "limpar" then
			setSetting(player, "targets", "")
		elseif sub == "add" and name ~= "" then
			setSetting(player, "targets", (appendList(s.targets, name:lower())))
		else
			player:sendCancelMessage("Use: !bot alvo todos | add <nome> | limpar")
			return true
		end
		local t = Bot.getSettings(player).targets
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Alvos: " .. (t ~= "" and t:gsub(";", ", ") or "todos"))
	elseif cmd == "rota" then
		if rest:lower() == "limpar" then
			setSetting(player, "route", "")
		elseif rest:lower() == "add" then
			local route = parseRoute(s.route)
			if #route >= cfg().maxWaypoints then
				player:sendCancelMessage("Máximo de " .. cfg().maxWaypoints .. " pontos na rota.")
				return true
			end
			local p = player:getPosition()
			setSetting(player, "route", (s.route ~= "" and (s.route .. ";") or "") .. string.format("%d,%d,%d", p.x, p.y, p.z))
		else
			player:sendCancelMessage("Use: !bot rota add | limpar")
			return true
		end
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Rota com " .. #parseRoute(Bot.getSettings(player).route) .. " pontos.")
	elseif cmd == "vender" or cmd == "repor" then
		if not player:isVip() then
			player:sendCancelMessage("Vender loot e repor supplies na hunt é benefício VIP.")
			return true
		end
		if cmd == "repor" then
			local n = tonumber(rest)
			if not n then
				player:sendCancelMessage("Use: !bot repor <quantidade de cada poção>")
				return true
			end
			setSetting(player, "refillAmount", math.max(0, math.min(cfg().vip.maxRefillPerItem, math.floor(n))))
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("[Bot] Vai manter %d de cada poção configurada.", Bot.getSettings(player).refillAmount))
		else
			local sub, name = rest:match("^(%S+)%s*(.*)$")
			sub = sub and sub:lower() or ""
			name = (name or ""):lower():gsub("%s+$", ""):gsub(";", "")
			local max = cfg().vip.maxSellList
			if sub == "limpar" then
				setSetting(player, "sellList", "")
				setSetting(player, "sellExcept", "")
			elseif sub == "tudo" or sub == "lista" then
				setSetting(player, "sellMode", sub == "tudo" and "all" or "list")
			elseif (sub == "add" or sub == "exceto") and Bot.sellPriceByName(name) then
				local key = sub == "add" and "sellList" or "sellExcept"
				setSetting(player, key, (appendList(s[key] or "", name, max)))
			else
				player:sendCancelMessage("Use: !bot vender add <item> | exceto <item> | tudo | lista | limpar. Só itens que algum NPC compra.")
				return true
			end
			local st = Bot.getSettings(player)
			if Bot.sellMode(st) == "all" then
				local l = st.sellExcept or ""
				player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Vai vender todo loot com preço, menos: " .. (l ~= "" and l:gsub(";", ", ") or "nada") .. " (e os supplies).")
			else
				local l = st.sellList
				player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Vai vender: " .. (l ~= "" and l:gsub(";", ", ") or "nada"))
			end
		end
	else
		status(player)
	end
	return true
end

talk:separator(" ")
talk:groupType("normal")
talk:register()

-- Desliga ao sair ou morrer ---------------------------------------------------

-- Reinício do servidor (publicação, manutenção): quem estava com o bot ligado fica marcado e,
-- ao entrar de novo em até resumeAfterRestartMinutes, o bot religa sozinho (e volta para a
-- hunt privada escolhida, se for VIP: o Bot.start reserva a sala de novo).
local function shuttingDown()
	return Game and Game.getGameState and GAME_STATE_SHUTDOWN ~= nil and Game.getGameState() == GAME_STATE_SHUTDOWN
end

function Bot.markResume(player)
	if Bot.active[player:getId()] then
		kv(player):set("resumeAt", now())
	end
end

function Bot.markAllResume()
	for _, player in ipairs(Game.getPlayers()) do
		Bot.markResume(player)
	end
end

function Bot.resumeAfterRestart(player)
	local store = kv(player)
	local at = tonumber(store:get("resumeAt")) or 0
	if at <= 0 then
		return false
	end
	store:set("resumeAt", 0)
	local window = (tonumber(cfg().resumeAfterRestartMinutes) or 0) * 60
	if window <= 0 or now() - at > window then
		return false
	end
	local id = player:getId()
	addEvent(function()
		local p = Player(id)
		if not p or Bot.active[id] then
			return
		end
		-- conta com revezamento rodando: quem retoma é o bot_rotation.lua (onStartup)
		local Rot = Gerivia.Rotation
		if Rot and Rot.load and (cfg().rotation or {}).enabled then
			local loaded, acc = pcall(function() return Rot.load(p:getAccountId()) end)
			if loaded and acc and acc.status == "running" then
				return
			end
		end
		local ok, err = Bot.start(p)
		if ok then
			Bot.alert(p, "resume", "O servidor reiniciou: o bot voltou a ligar sozinho" .. (Bot.active[id].privateRoom and ", na sua hunt privada." or "."), false)
		else
			Bot.alert(p, "resume", "O servidor reiniciou e o bot não conseguiu religar: " .. tostring(err), false)
		end
	end, cfg().resumeDelayMs or 3000)
	return true
end

if GlobalEvent then
	local shutdown = GlobalEvent("GeriviaBotResumeMark")
	function shutdown.onShutdown()
		Bot.markAllResume()
		return true
	end
	shutdown:register()
end

local logout = CreatureEvent("GeriviaBotLogout")
function logout.onLogout(player)
	if Bot.active[player:getId()] then
		if shuttingDown() then
			Bot.markResume(player)
		end
		Bot.stop(player, "logout")
	end
	Bot.forgetSettings(player)
	if Bot.Hud then Bot.Hud.close(player:getId()) end
	return true
end
logout:register()

local death = CreatureEvent("GeriviaBotDeath")
function death.onDeath(player)
	if Bot.active[player:getId()] then
		Bot.alert(player, "death", "Seu personagem morreu durante o bot.", false)
		Bot.stop(player, "morte")
	end
	return true
end
death:register()

-- Abates do bot: conta pelo dono do corpo (quem fez mais dano), no callback de loot.
-- O onKill do Canary é obsoleto e grava um aviso no log a cada abate.
local kill = EventCallback("GeriviaBotKill")
function kill.monsterPostDropLoot(monster, corpse)
	if not corpse then
		return
	end
	local owner = corpse:getCorpseOwner()
	if not owner or owner == 0 then
		return
	end
	local state = Bot.active[owner]
	if state then
		state.kills = (state.kills or 0) + 1
		if Bot.corpseValue then
			state.lootDropped = (state.lootDropped or 0) + Bot.corpseValue(corpse)
		end
	end
end
kill:register()

-- 19/12: cura na hora do dano. O bot pensa a cada 0,5 s; um golpe logo depois do ciclo esperava
-- at� o pr�ximo (e com a vez gasta em outra coisa passava de 1 s). Ao perder vida com o bot ligado,
-- a cura roda de novo logo em seguida (no m�ximo a cada quickHealMs).
function Bot.quickHeal(playerId)
	local state = Bot.active[playerId]
	local player = Player(playerId)
	if not state or not player then
		return
	end
	state.quickHealQueued = nil
	local s = Bot.getSettings(player)
	if state.defense then
		s = Bot.defenseSettings(player, s)
	end
	local partyHunt = state.party and Gerivia.PartyHunt
	if partyHunt then
		s = partyHunt.overlay(player, state, s)
	end
	heal(player, state, s)
end

local hurt = CreatureEvent("GeriviaBotHurt")
function hurt.onHealthChange(creature, attacker, primaryDamage, primaryType, secondaryDamage, secondaryType, origin)
	local state = creature and Bot.active[creature:getId()]
	if state and not state.quickHealQueued and nowMs() >= (state.nextQuickHeal or 0)
		and primaryType ~= COMBAT_HEALING then
		state.quickHealQueued = true
		state.nextQuickHeal = nowMs() + (cfg().quickHealMs or 100)
		addEvent(Bot.quickHeal, 0, creature:getId())
	end
	return primaryDamage, primaryType, secondaryDamage, secondaryType
end
hurt:register()

local login = CreatureEvent("GeriviaBotLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaBotDeath")
	player:registerEvent("GeriviaBotHurt")
	Bot.forgetSettings(player)
	player:registerEvent("GeriviaBotHudLateral")
	Bot.resumeAfterRestart(player)
	return true
end
login:register()
