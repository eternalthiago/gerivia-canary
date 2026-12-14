-- Gerivia: configuração do bot pela equipe (/admin/personagens no site).
--
-- As opções do bot ficam no KV do Canary, que guarda tudo em cache (até a chave ausente): gravar
-- `kv_store` direto no banco com o jogo ligado não é visto. Por isso o site não grava a configuração:
--   - grava um pedido em gerivia_bot_admin_requests (action 'edit' com as mudanças em JSON, ou
--     'read' para só ler) e este script aplica a cada admin.pollSeconds, com as MESMAS validações do
--     painel do bot (Gerivia.BotHud.apply, Bot.validateHealRules, PrivateHunt.chooseWith);
--   - vale com o personagem online (Player) ou fora do jogo (Game.getOfflinePlayer: o KV é o mesmo);
--   - é tudo ou nada: se uma opção for recusada, as que já tinham entrado voltam ao que eram;
--   - o pedido volta com status, mensagem, antes e depois (o site mostra e guarda no log da equipe).
-- O retrato da configuração (gerivia_bot_settings_snapshot) é regravado depois de cada pedido e, com
-- o personagem no jogo, até admin.snapshotSeconds depois de qualquer mudança (painel, !bot, menu).
-- Observar no jogo (action 'observe', changes = {"gm": guid}): liga o modo fantasma no GM (se ainda
-- não estiver) e o leva para o lado do jogador. Só com os dois no jogo.
-- Visão ao vivo (gerivia_bot_admin_watch): o site marca quem um admin está olhando (until_at, renovado
-- pela página) e a cada admin.watchSeconds este script grava o mapinha em volta só desses personagens.
-- Usa Gerivia.Bot, Gerivia.BotHud e Gerivia.PrivateHunt só na hora de rodar (ordem alfabética).

local function cfg()
	return Gerivia.Config and Gerivia.Config.admin or {}
end

local Edit = {}

-- Opções que a equipe pode mudar e o que o site manda em cada uma:
--   healRules        lista { kind = spell|health|mana|rune, name, pct (1-95), enabled }
--   healAt/manaAt/healSpellAt  número (0-95)    healPotion/manaPotion/healSpell/attackRune/areaSpell  texto ("" = nenhum)
--   attackSpells     lista de palavras          areaMinMonsters  número
--   privateHunt      id da hunt ou "public"     privateDifficulty  id da dificuldade
Edit.HUD_KEYS = {
	"healRules", "healPotion", "healAt", "manaPotion", "manaAt", "healSpell", "healSpellAt",
	"attackSpells", "areaSpell", "areaMinMonsters", "attackRune",
}
local HUD_SET = {}
for _, k in ipairs(Edit.HUD_KEYS) do
	HUD_SET[k] = true
end
local HUNT_SET = { privateHunt = true, privateDifficulty = true }

local function kv(player)
	return player:kv():scoped("gerivia-bot")
end

-- O que o personagem consegue usar (para as listas do site). Sem o jogo, listas vazias.
local function spellOptions(player, group)
	local out, seen = {}, {}
	local ok, learned = pcall(function()
		return player:getInstantSpells()
	end)
	for _, sp in ipairs(ok and type(learned) == "table" and learned or {}) do
		local words = sp.words
		local spell = words and Spell and Spell(words)
		if spell and spell:group() == group and not seen[words] then
			seen[words] = true
			out[#out + 1] = words
		end
	end
	table.sort(out)
	return out
end

local function sortedKeys(t)
	local out = {}
	for k in pairs(t or {}) do
		out[#out + 1] = k
	end
	table.sort(out)
	return out
end

-- Itens equipados (slot 1 a 10) e da mochila somados por item, para a equipe ver (só leitura).
local SLOT_NAMES = { "head", "necklace", "backpack", "armor", "right", "left", "legs", "feet", "ring", "ammo" }
function Edit.items(player)
	local equipment, backpack = {}, {}
	for slot = 1, #SLOT_NAMES do
		local it = player:getSlotItem(slot)
		if it then
			equipment[#equipment + 1] = { slot = SLOT_NAMES[slot], id = it:getId(), name = it:getName(), count = it:getCount() }
		end
	end
	local bp = player:getSlotItem(3)
	local list = bp and bp.getItems and bp:getItems(true) or {}
	local byId, order = {}, {}
	for i = 1, math.min(#list, 2000) do
		local it = list[i]
		local id = it:getId()
		local e = byId[id]
		if not e then
			if #order >= 150 then
				break
			end
			e = { id = id, name = it:getName(), count = 0 }
			byId[id] = e
			order[#order + 1] = e
		end
		e.count = e.count + it:getCount()
	end
	table.sort(order, function(a, b)
		return a.name < b.name
	end)
	return { equipment = equipment, backpack = order }
end

-- Retrato da configuração do bot de um personagem (online ou carregado fora do jogo).
function Edit.snapshot(player)
	local Bot = Gerivia.Bot
	local bc = Gerivia.BotConfig or {}
	local st = Bot.getSettings(player)
	local refill = {}
	for name, qty in pairs(Bot.refillTargets and Bot.refillTargets(st) or {}) do
		refill[#refill + 1] = { item = name, amount = qty }
	end
	table.sort(refill, function(a, b)
		return a.item < b.item
	end)
	local PH = Gerivia.PrivateHunt
	local store = kv(player)
	local hunts = {}
	for _, h in ipairs(Gerivia.privateHuntsForMenu and Gerivia.privateHuntsForMenu() or {}) do
		hunts[#hunts + 1] = { id = h.id, name = h.name, minLevel = h.minLevel }
	end
	local difficulties = {}
	for _, d in ipairs((Gerivia.PrivateHuntConfig or {}).difficulties or {}) do
		difficulties[#difficulties + 1] = { id = d.id, name = d.name }
	end
	local split = Bot.split
	return {
		healRules = Bot.parseHealRules(st.healRules),
		healAt = st.healAt, healPotion = st.healPotion,
		manaAt = st.manaAt, manaPotion = st.manaPotion,
		healSpellAt = st.healSpellAt, healSpell = st.healSpell,
		attackSpells = split(st.attackSpells),
		attackRune = st.attackRune,
		areaSpell = st.areaSpell, areaMinMonsters = st.areaMinMonsters,
		spellOpts = st.spellOpts, spellHp = st.spellHp,
		fightMode = st.fightMode, chaseMode = st.chaseMode, safeHp = st.safeHp,
		targets = split(st.targets),
		sellMode = Bot.sellMode and Bot.sellMode(st) or st.sellMode,
		sellList = split(st.sellList), sellExcept = split(st.sellExcept or ""),
		refillList = refill,
		privateHunt = store:get("privateHunt") or "",
		privateHuntName = PH and PH.chosenName and PH.chosenName(player) or nil,
		privateDifficulty = PH and PH.difficulty and (PH.difficulty(player) or {}).id or (store:get("privateDifficulty") or ""),
		vip = player:isVip() and true or false,
		items = (function()
			local ok, items = pcall(Edit.items, player)
			return ok and items or nil
		end)(),
		options = {
			healthPotions = sortedKeys(bc.healthPotions),
			manaPotions = sortedKeys(bc.manaPotions),
			attackRunes = bc.attackRunes or {},
			healRunes = bc.healRunes or {},
			attackSpells = spellOptions(player, 1),
			healSpells = spellOptions(player, 2),
			maxAttackSpells = bc.maxAttackSpells or 3,
			hunts = hunts,
			difficulties = difficulties,
		},
	}
end

function Edit.writeSnapshot(player, snap)
	local js = Gerivia.toJson(snap or Edit.snapshot(player))
	db.query(string.format("INSERT INTO `gerivia_bot_settings_snapshot` (`player_id`, `updated_at`, `data`) VALUES (%d, %d, %s) ON DUPLICATE KEY UPDATE `updated_at` = VALUES(`updated_at`), `data` = VALUES(`data`)", player:getGuid(), os.time(), db.escapeString(js)))
	return js
end

-- Valores crus do KV (para desfazer) das chaves que o pedido muda.
local function rawValues(player, changes)
	local st = Gerivia.Bot.getSettings(player)
	local store = kv(player)
	local out = {}
	for k in pairs(changes) do
		if HUNT_SET[k] then
			out[k] = store:get(k) or ""
		else
			out[k] = st[k]
		end
	end
	return out
end

local function restore(player, raw)
	local Bot = Gerivia.Bot
	for k, v in pairs(raw) do
		if HUNT_SET[k] then
			kv(player):set(k, v)
		else
			Bot.set(player, k, v)
		end
	end
	Bot.forgetSettings(player)
end

-- Confere o formato antes de mexer em qualquer coisa. Devolve nil ou o motivo.
local function checkShape(changes)
	if type(changes) ~= "table" then
		return "Pedido sem mudanças."
	end
	local n = 0
	for k in pairs(changes) do
		if type(k) ~= "string" or not (HUD_SET[k] or HUNT_SET[k]) then
			return "Opção que a equipe não muda por aqui: " .. tostring(k) .. "."
		end
		n = n + 1
	end
	if n == 0 then
		return "Pedido sem mudanças."
	end
	return nil
end

-- Aplica na ordem: opções do painel e depois hunt/dificuldade. Devolve true ou false, "motivo".
function Edit.applyChanges(player, changes, Hud, PH)
	for _, k in ipairs(Edit.HUD_KEYS) do
		if changes[k] ~= nil then
			local ok, err = Hud.apply(player, k, changes[k])
			if not ok then
				return false, string.format("%s: %s", k, err or "valor recusado")
			end
		end
	end
	if changes.privateHunt ~= nil or changes.privateDifficulty ~= nil then
		if not PH then
			return false, "Hunt dedicada desligada neste servidor."
		end
		local hunt, diff = changes.privateHunt, changes.privateDifficulty
		if type(hunt) ~= "nil" and type(hunt) ~= "string" or type(diff) ~= "nil" and type(diff) ~= "string" then
			return false, "Hunt ou dificuldade inválida."
		end
		local current = kv(player):get("privateHunt") or ""
		local ok, err = true, nil
		if hunt ~= nil and (hunt == "public" and "" or hunt) ~= current then
			ok, err = PH.chooseWith(player, hunt, diff)
			if ok and diff and diff ~= "" and hunt == "public" then
				ok, err = PH.setDifficulty(player, diff, true)
			end
		elseif diff ~= nil and diff ~= "" then
			ok, err = PH.setDifficulty(player, diff, true)
		end
		if not ok then
			return false, err or "Hunt recusada."
		end
	end
	return true
end

-- Aplica as mudanças num personagem. Devolve true ou false, "motivo".
function Edit.apply(player, changes, online)
	local Bot, Hud, PH = Gerivia.Bot, Gerivia.BotHud, Gerivia.PrivateHunt
	local why = checkShape(changes)
	if why then
		return false, why
	end
	local state = online and Bot.active[player:getId()]
	if state and state.defense then
		state = nil
	end
	if changes.privateHunt ~= nil then
		local current = kv(player):get("privateHunt") or ""
		local wanted = changes.privateHunt == "public" and "" or changes.privateHunt
		if wanted ~= current and state then
			return false, "O bot está ligado: a troca de hunt teleporta o personagem. Peça para desligar o bot antes."
		end
	end
	local raw = rawValues(player, changes)
	local function fail(msg)
		restore(player, raw)
		return false, msg
	end
	-- erro no meio (script quebrado) também desfaz o que já tinha entrado
	local okRun, ok, err = pcall(Edit.applyChanges, player, changes, Hud, PH)
	if not okRun then
		logger.error("[GeriviaBotAdmin] aplicar em {}: {}", player:getGuid(), tostring(ok))
		return fail("Não deu certo agora. Nada mudou.")
	end
	if not ok then
		return fail(err)
	end
	Bot.forgetSettings(player)
	return true
end

local function playerRow(pid)
	local r = db.storeQuery(string.format("SELECT `name`, `deletion` FROM `players` WHERE `id` = %d", pid))
	if not r then
		return nil
	end
	local row = { name = Result.getString(r, "name"), deletion = Result.getNumber(r, "deletion") }
	Result.free(r)
	return row
end

local GM_GROUP = 4 -- GROUP_TYPE_GAMEMASTER

local function gmRow(guid)
	local r = db.storeQuery(string.format("SELECT `name`, `group_id` FROM `players` WHERE `id` = %d", guid))
	if not r then
		return nil
	end
	local row = { name = Result.getString(r, "name"), group = Result.getNumber(r, "group_id") }
	Result.free(r)
	return row
end

-- Observar no jogo: GM invisível ao lado do jogador. Devolve status, mensagem.
function Edit.observe(req)
	local data = Gerivia.fromJson(req.changes or "") or {}
	local gmId = math.floor(tonumber(data.gm) or 0)
	local gmInfo = gmId > 0 and gmRow(gmId)
	if not gmInfo or gmInfo.group < GM_GROUP then
		return "failed", "Esse personagem não é de GM."
	end
	local gm = Player(gmId)
	if not gm then
		return "failed", "Entre com o " .. gmInfo.name .. " primeiro."
	end
	local row = playerRow(req.playerId)
	local target = row and Player(req.playerId)
	if not target then
		return "failed", (row and row.name or "O personagem") .. " não está no jogo."
	end
	if gm:getGuid() == target:getGuid() then
		return "failed", "Esse é o próprio GM."
	end
	if not gm:isInGhostMode() then
		gm:setGhostMode(true)
	end
	local pos = target:getPosition()
	local dest = gm:getClosestFreePosition(pos, 2)
	if not dest or dest.x == 0 then
		dest = pos
	end
	gm:teleportTo(dest)
	gm:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Equipe] Observando " .. row.name .. " (invisível).")
	return "done", string.format("%s está ao lado de %s, invisível.", gmInfo.name, row.name)
end

-- Atende um pedido. Devolve status, mensagem, antes (JSON) e depois (JSON).
function Edit.handle(req)
	if req.action == "observe" then
		return Edit.observe(req)
	end
	if not Gerivia.Bot or not Gerivia.BotHud then
		return "failed", "O bot está desligado neste servidor."
	end
	local row = playerRow(req.playerId)
	if not row or row.deletion ~= 0 then
		return "failed", "Personagem não encontrado."
	end
	local player = Player(req.playerId)
	local online = player ~= nil
	if not player then
		player = Game.getOfflinePlayer(req.playerId)
		if not player then
			return "failed", "Não deu para carregar " .. row.name .. " fora do jogo."
		end
	end
	local where = online and "no jogo" or "fora do jogo"
	local before = Edit.snapshot(player)
	if req.action == "read" then
		local js = Edit.writeSnapshot(player, before)
		return "done", string.format("Configuração de %s lida (%s).", row.name, where), js, js
	end
	if req.action ~= "edit" then
		return "failed", "Pedido desconhecido."
	end
	local changes, err = Gerivia.fromJson(req.changes or "")
	if changes == nil then
		return "failed", "Mudanças ilegíveis: " .. tostring(err)
	end
	local beforeJs = Gerivia.toJson(before)
	local ok, why = Edit.apply(player, changes, online)
	if not ok then
		Edit.writeSnapshot(player, before)
		return "failed", why, beforeJs, beforeJs
	end
	local afterJs = Edit.writeSnapshot(player)
	if online then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] A equipe ajustou a configuração do seu bot.")
		if Gerivia.Bot.onChange then
			pcall(Gerivia.Bot.onChange, player)
		end
	end
	return "done", string.format("Configuração de %s salva (%s).", row.name, where), beforeJs, afterJs
end

local function reply(id, status, message, before, after)
	local function txt(v)
		return v and db.escapeString(v) or "NULL"
	end
	db.query(string.format("UPDATE `gerivia_bot_admin_requests` SET `status` = %s, `message` = %s, `before_json` = %s, `after_json` = %s, `done_at` = %d WHERE `id` = %d AND `status` = 'pending'", db.escapeString(status), db.escapeString((message or ""):sub(1, 500)), txt(before), txt(after), os.time(), id))
end

function Edit.poll()
	local t = os.time()
	local reqs = {}
	local r = db.storeQuery(string.format("SELECT `id`, `player_id`, `action`, `changes`, `requested_by`, `created_at` FROM `gerivia_bot_admin_requests` WHERE `status` = 'pending' ORDER BY `id` LIMIT %d", cfg().maxPerTick or 20))
	if r then
		repeat
			reqs[#reqs + 1] = {
				id = Result.getNumber(r, "id"),
				playerId = Result.getNumber(r, "player_id"),
				action = Result.getString(r, "action"),
				changes = Result.getString(r, "changes"),
				by = Result.getString(r, "requested_by"),
				createdAt = Result.getNumber(r, "created_at"),
			}
		until not Result.next(r)
		Result.free(r)
	end
	for _, req in ipairs(reqs) do
		if t - req.createdAt > (cfg().expireSeconds or 120) then
			reply(req.id, "failed", "O pedido demorou demais. Tente de novo.")
		else
			local ok, status, msg, before, after = pcall(Edit.handle, req)
			if not ok then
				logger.error("[GeriviaBotAdmin] pedido {}: {}", req.id, tostring(status))
				reply(req.id, "failed", "Não deu certo agora. Tente de novo em instantes.")
			else
				reply(req.id, status, msg, before, after)
				logger.info("[GeriviaBotAdmin] pedido {} ({} de {} por {}): {}", req.id, req.action, req.playerId, req.by, status)
			end
		end
	end
	return #reqs
end

-- Retrato com o jogo ligado: qualquer mudança (painel, !bot, menu, hunt) passa por
-- Bot.forgetSettings; marca o personagem e regrava em até admin.snapshotSeconds.
Edit.dirty = Edit.dirty or {}
function Edit.hook()
	local Bot = Gerivia.Bot
	-- /reload recria Bot.forgetSettings: confere a função, não uma marca
	if not Bot or not Bot.forgetSettings or Bot.forgetSettings == Edit.wrapped then
		return
	end
	local original = Bot.forgetSettings
	Edit.wrapped = function(player, ...)
		local ok, guid = pcall(function()
			return player:getGuid()
		end)
		if ok and guid then
			Edit.dirty[guid] = true
		end
		return original(player, ...)
	end
	Bot.forgetSettings = Edit.wrapped
end

function Edit.flushDirty()
	local n = 0
	for guid in pairs(Edit.dirty) do
		Edit.dirty[guid] = nil
		local player = Player(guid)
		if player then
			local ok, err = pcall(Edit.writeSnapshot, player)
			if not ok then
				logger.error("[GeriviaBotAdmin] retrato de {}: {}", guid, tostring(err))
			end
			n = n + 1
		end
	end
	return n
end

-- Última magia que o bot lançou (para a visão ao vivo): gancho em Bot.cast, por onde passam todas.
Edit.lastSpell = Edit.lastSpell or {}
function Edit.hookCast()
	local Bot = Gerivia.Bot
	if not Bot or not Bot.cast or Bot.cast == Edit.wrappedCast then
		return
	end
	local original = Bot.cast
	Edit.wrappedCast = function(player, words, ...)
		local ok = original(player, words, ...)
		if ok then
			pcall(function()
				Edit.lastSpell[player:getId()] = { words = words, at = os.time() }
			end)
		end
		return ok
	end
	Bot.cast = Edit.wrappedCast
end

-- Visão ao vivo: 15x11 quadrados em volta do personagem.
local VIEW_X, VIEW_Y = 7, 5
local function fieldKind(item)
	local name = string.lower(item:getName() or "")
	for _, k in ipairs({ "fire", "poison", "energy" }) do
		if name:find(k, 1, true) then
			return k
		end
	end
	return "other"
end

function Edit.view(player)
	local c = player:getPosition()
	local tiles, fields = {}, {}
	for dy = -VIEW_Y, VIEW_Y do
		local line = {}
		for dx = -VIEW_X, VIEW_X do
			local tile = Tile(c.x + dx, c.y + dy, c.z)
			local ch = " "
			if tile and tile:getGround() then
				ch = tile:hasProperty(CONST_PROP_BLOCKSOLID) and "#" or "."
				local f = tile:getFieldItem()
				if f then
					fields[#fields + 1] = { x = dx, y = dy, kind = fieldKind(f) }
				end
			end
			line[#line + 1] = ch
		end
		tiles[#tiles + 1] = table.concat(line)
	end
	local Bot = Gerivia.Bot
	local creatures = {}
	for _, cr in ipairs(Game.getSpectators(c, false, false, VIEW_X, VIEW_X, VIEW_Y, VIEW_Y) or {}) do
		local isPlayer = cr:isPlayer()
		if cr:getId() ~= player:getId() and not (isPlayer and cr:isInGhostMode()) then
			local p = cr:getPosition()
			if p.z == c.z then
				creatures[#creatures + 1] = {
					id = cr:getId(), name = cr:getName(), x = p.x - c.x, y = p.y - c.y,
					kind = cr:isMonster() and "monster" or (isPlayer and "player" or "npc"),
					hp = math.floor(cr:getHealth() * 100 / math.max(1, cr:getMaxHealth()) + 0.5),
				}
			end
		end
	end
	local id = player:getId()
	local state = Bot and Bot.active and Bot.active[id]
	if state and state.defense then
		state = nil
	end
	local target = player:getTarget()
	local spell = Edit.lastSpell[id]
	return {
		at = os.time(), w = VIEW_X * 2 + 1, h = VIEW_Y * 2 + 1, pos = { x = c.x, y = c.y, z = c.z },
		tiles = tiles, fields = fields, creatures = creatures, target = target and target:getId() or nil,
		hp = math.floor(player:getHealth() * 100 / math.max(1, player:getMaxHealth()) + 0.5),
		mana = math.floor(player:getMana() * 100 / math.max(1, player:getMaxMana()) + 0.5),
		bot = state ~= nil, mode = state and state.mode or nil, paused = state and state.paused == true or nil,
		lastSpell = spell and spell.words or nil, lastSpellAt = spell and spell.at or nil,
		lastStop = Bot and Bot.lastStop and Bot.lastStop[id] or nil,
	}
end

-- Grava o mapinha de quem um admin está olhando (até admin.maxWatch por vez).
function Edit.watch()
	local t = os.time()
	local ids = {}
	local r = db.storeQuery(string.format("SELECT `player_id` FROM `gerivia_bot_admin_watch` WHERE `until_at` >= %d LIMIT %d", t, cfg().maxWatch or 10))
	if r then
		repeat
			ids[#ids + 1] = Result.getNumber(r, "player_id")
		until not Result.next(r)
		Result.free(r)
	end
	for _, pid in ipairs(ids) do
		local player = Player(pid)
		local ok, js = true, '{"offline":true}'
		if player then
			ok, js = pcall(function()
				return Gerivia.toJson(Edit.view(player))
			end)
		end
		if ok then
			db.query(string.format("UPDATE `gerivia_bot_admin_watch` SET `updated_at` = %d, `data` = %s WHERE `player_id` = %d", t, db.escapeString(js), pid))
		else
			logger.error("[GeriviaBotAdmin] visão de {}: {}", pid, tostring(js))
		end
	end
	return #ids
end

local poll = GlobalEvent("GeriviaBotAdminRequests")
function poll.onThink(interval)
	if cfg().enabled then
		Edit.hook()
		Edit.poll()
	end
	return true
end
poll:interval(math.max(1, cfg().pollSeconds or 5) * 1000)
poll:register()

local snap = GlobalEvent("GeriviaBotAdminSnapshot")
function snap.onThink(interval)
	if cfg().enabled then
		Edit.hook()
		Edit.hookCast()
		Edit.flushDirty()
		-- última magia de quem saiu do jogo
		for cid in pairs(Edit.lastSpell) do
			if not Player(cid) then
				Edit.lastSpell[cid] = nil
			end
		end
	end
	return true
end
snap:interval(math.max(5, cfg().snapshotSeconds or 30) * 1000)
snap:register()

local watch = GlobalEvent("GeriviaBotAdminWatch")
function watch.onThink(interval)
	if cfg().enabled then
		Edit.hookCast()
		Edit.watch()
	end
	return true
end
watch:interval(math.max(1, cfg().watchSeconds or 2) * 1000)
watch:register()

local startup = GlobalEvent("GeriviaBotAdminStartup")
function startup.onStartup()
	addEvent(function()
		Edit.hook()
		Edit.hookCast()
		db.query(string.format("UPDATE `gerivia_bot_admin_requests` SET `status` = 'failed', `message` = 'O servidor reiniciou. Tente de novo.', `done_at` = %d WHERE `status` = 'pending'", os.time()))
	end, 2000)
	return true
end
startup:register()

Gerivia.BotAdmin = Edit
