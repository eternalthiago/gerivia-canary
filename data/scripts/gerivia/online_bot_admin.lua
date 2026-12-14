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

-- Atende um pedido. Devolve status, mensagem, antes (JSON) e depois (JSON).
function Edit.handle(req)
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
		Edit.flushDirty()
	end
	return true
end
snap:interval(math.max(5, cfg().snapshotSeconds or 30) * 1000)
snap:register()

local startup = GlobalEvent("GeriviaBotAdminStartup")
function startup.onStartup()
	addEvent(function()
		Edit.hook()
		db.query(string.format("UPDATE `gerivia_bot_admin_requests` SET `status` = 'failed', `message` = 'O servidor reiniciou. Tente de novo.', `done_at` = %d WHERE `status` = 'pending'", os.time()))
	end, 2000)
	return true
end
startup:register()

Gerivia.BotAdmin = Edit
