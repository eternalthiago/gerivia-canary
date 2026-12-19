-- Gerivia: revezamento de personagens da mesma conta no bot (VIP).
-- O jogador monta a fila no painel do bot (aba "Revezar", opcode 201, ações rot_*): ordem,
-- stamina de cada um ("gastar X" ou "até Y") e hunt (sala privada ou "onde ele está").
-- Quando a vez de um acaba, o servidor tira ele do jogo e coloca o próximo sem cliente
-- (Game.loginBotCharacter), que liga o bot com a configuração dele. Com o cliente aberto,
-- o cliente recebe {"t":"rotate"} e entra junto no próximo personagem.
-- Plano: gerivia/docs/revezamento-plano.md. Regras puras: lib/gerivia_bot_rotation.lua.

Gerivia = Gerivia or {}
Gerivia.Rotation = Gerivia.Rotation or { accounts = {}, expectLogout = {} }
local Rot = Gerivia.Rotation
local R = Gerivia.RotationRules
local Bot = Gerivia.Bot

local function rc()
	return Gerivia.BotConfig.rotation or {}
end

-- o revezamento só roda em conta VIP (vipOnly): a stamina fora do jogo volta no ritmo do VIP
local function rotVip()
	return rc().vipOnly ~= false
end

local function now()
	return os.time()
end

local function q(v)
	return db.escapeString(tostring(v or ""))
end

-- Banco ------------------------------------------------------------------------

local function rowsOf(sql, fn)
	local id = db.storeQuery(sql)
	if not id then
		return
	end
	repeat
		fn(id)
	until not Result.next(id)
	Result.free(id)
end

-- Personagens da conta, com o que o painel mostra e o que a fila precisa.
function Rot.accountChars(accountId)
	local out = {}
	rowsOf(string.format("SELECT `id`, `name`, `level`, `vocation`, `stamina`, `lastlogout`, `account_id` FROM `players` WHERE `account_id` = %d AND `deletion` = 0 ORDER BY `level` DESC, `name`", accountId), function(r)
		out[#out + 1] = {
			id = Result.getNumber(r, "id"),
			name = Result.getString(r, "name"),
			level = Result.getNumber(r, "level"),
			vocation = Result.getNumber(r, "vocation"),
			stamina = Result.getNumber(r, "stamina"),
			lastLogout = Result.getNumber(r, "lastlogout"),
		}
	end)
	return out
end

function Rot.load(accountId)
	local acc = Rot.accounts[accountId]
	if acc then
		return acc
	end
	acc = { id = accountId, status = "off", current = nil, turnTarget = 0, turnStartedAt = 0, loop = true, onDeath = "skip", pauseReason = "", slots = {} }
	rowsOf(string.format("SELECT * FROM `gerivia_bot_rotation` WHERE `account_id` = %d", accountId), function(r)
		acc.status = Result.getString(r, "status")
		local cur = Result.getNumber(r, "current_player_id")
		acc.current = cur ~= 0 and cur or nil
		acc.turnTarget = Result.getNumber(r, "turn_target_stamina")
		acc.turnStartedAt = Result.getNumber(r, "turn_started_at")
		acc.loop = Result.getNumber(r, "loop") == 1
		acc.onDeath = Result.getString(r, "on_death")
		acc.pauseReason = Result.getString(r, "pause_reason")
	end)
	rowsOf(string.format("SELECT * FROM `gerivia_bot_rotation_slots` WHERE `account_id` = %d ORDER BY `position`", accountId), function(r)
		acc.slots[#acc.slots + 1] = {
			position = Result.getNumber(r, "position"),
			id = Result.getNumber(r, "player_id"),
			enabled = Result.getNumber(r, "enabled") == 1,
			mode = Result.getString(r, "stamina_mode"),
			minutes = Result.getNumber(r, "stamina_minutes"),
			hunt = Result.getString(r, "hunt"),
			state = Result.getString(r, "state"),
			reason = Result.getString(r, "state_reason"),
			lastTurnAt = Result.getNumber(r, "last_turn_at"),
		}
	end)
	Rot.accounts[accountId] = acc
	return acc
end

function Rot.saveRow(acc)
	acc.updatedAt = now()
	db.query(string.format(
		"INSERT INTO `gerivia_bot_rotation` (`account_id`, `status`, `current_player_id`, `turn_started_at`, `turn_target_stamina`, `loop`, `on_death`, `pause_reason`, `updated_at`) VALUES (%d, %s, %s, %d, %d, %d, %s, %s, %d) "
			.. "ON DUPLICATE KEY UPDATE `status` = VALUES(`status`), `current_player_id` = VALUES(`current_player_id`), `turn_started_at` = VALUES(`turn_started_at`), `turn_target_stamina` = VALUES(`turn_target_stamina`), `loop` = VALUES(`loop`), `on_death` = VALUES(`on_death`), `pause_reason` = VALUES(`pause_reason`), `updated_at` = VALUES(`updated_at`)",
		acc.id, q(acc.status), acc.current and tostring(acc.current) or "NULL", acc.turnStartedAt or 0, acc.turnTarget or 0, acc.loop and 1 or 0, q(acc.onDeath), q((acc.pauseReason or ""):sub(1, 100)), acc.updatedAt))
end

function Rot.saveSlot(acc, s)
	db.query(string.format("UPDATE `gerivia_bot_rotation_slots` SET `state` = %s, `state_reason` = %s, `last_turn_at` = %d WHERE `account_id` = %d AND `player_id` = %d", q(s.state or "waiting"), q((s.reason or ""):sub(1, 100)), s.lastTurnAt or 0, acc.id, s.id))
end

function Rot.saveSlots(acc)
	db.query(string.format("DELETE FROM `gerivia_bot_rotation_slots` WHERE `account_id` = %d", acc.id))
	for _, s in ipairs(acc.slots) do
		db.query(string.format(
			"INSERT INTO `gerivia_bot_rotation_slots` (`account_id`, `position`, `player_id`, `enabled`, `stamina_mode`, `stamina_minutes`, `hunt`, `state`, `state_reason`, `last_turn_at`) VALUES (%d, %d, %d, %d, %s, %d, %s, %s, %s, %d)",
			acc.id, s.position, s.id, s.enabled and 1 or 0, q(s.mode), s.minutes, q(s.hunt), q(s.state or "waiting"), q(s.reason or ""), s.lastTurnAt or 0))
	end
end

local function slotOf(acc, guid)
	for _, s in ipairs(acc.slots) do
		if s.id == guid then
			return s
		end
	end
end

-- Alerta para o site/app (gerivia_alerts) e, se o personagem estiver com o cliente, na tela.
function Rot.alert(acc, guid, text)
	local p = guid and Player(guid)
	if p and Bot.alert then
		Bot.alert(p, "rotation", "[Revezamento] " .. text, false)
		return
	end
	if guid then
		db.query(string.format("INSERT INTO `gerivia_alerts` (`player_id`, `created_at`, `kind`, `message`) VALUES (%d, %d, 'rotation', %s)", guid, now(), q("[Revezamento] " .. text)))
	end
end

-- Stamina e prontidão ------------------------------------------------------------

local function charRow(guid)
	local row
	rowsOf(string.format("SELECT `account_id`, `name`, `level`, `stamina`, `lastlogout` FROM `players` WHERE `id` = %d AND `deletion` = 0", guid), function(r)
		row = { account = Result.getNumber(r, "account_id"), name = Result.getString(r, "name"), level = Result.getNumber(r, "level"), stamina = Result.getNumber(r, "stamina"), lastLogout = Result.getNumber(r, "lastlogout") }
	end)
	return row
end

function Rot.staminaOf(guid)
	local p = Player(guid)
	if p then
		return p:getStamina()
	end
	local row = charRow(guid)
	return row and R.staminaAfterOffline(row.stamina, row.lastLogout, now(), rotVip()) or nil
end

-- O bot do personagem tem cura configurada? (o mesmo que o Bot.start exige)
function Rot.isReady(guid)
	local p = Player(guid)
	if p then
		local s = Bot.getSettings(p)
		return s.healPotion ~= "" or s.healSpell ~= "" or #Bot.parseHealRules(s.healRules)>0
	end
	local store = kv.scoped("player"):scoped(tostring(guid)):scoped("gerivia-bot")
	local potion, spell = store:get("healPotion"), store:get("healSpell")
	return (type(potion) == "string" and potion ~= "") or (type(spell) == "string" and spell ~= "") or #Bot.parseHealRules(store:get("healRules"))>0
end

local function huntById(id)
	local cfg = Gerivia.PrivateHuntConfig
	for _, h in ipairs(cfg and cfg.hunts or {}) do
		if h.id == id and #h.rooms > 0 then
			return h
		end
	end
end

-- Quem está online da conta (no máximo um, pela regra do Canary).
local function onlineOf(accountId)
	for _, p in ipairs(Game.getPlayers()) do
		if p:getAccountId() == accountId then
			return p
		end
	end
end

local function closing()
	return Game.getGameState and Game.getGameState() ~= GAME_STATE_NORMAL
end

-- Fila de trocas -------------------------------------------------------------------
-- Cada troca salva um personagem e carrega outro do banco (uns 70 ms no teste de carga). Muitas
-- no mesmo instante (fim de vez de várias contas juntas, retomada depois do Server Save) travavam
-- o servidor por segundos: 50 juntas = 3,6 s. Aqui sai no máximo uma a cada rotation.switchGapMs.

Rot.switchQueue = Rot.switchQueue or {}

local function runSwitchQueue()
	Rot.switchRunner = nil
	local q = Rot.switchQueue
	local nowMs = systemTime()
	local idx
	for i, e in ipairs(q) do
		if e.at <= nowMs then
			idx = i
			break
		end
	end
	if idx then
		local e = table.remove(q, idx)
		local ok, err = pcall(e.fn)
		if not ok then
			logger.error("[Gerivia] Revezamento: erro na troca: {}", tostring(err))
		end
	end
	if #q > 0 then
		Rot.switchRunner = addEvent(runSwitchQueue, idx and (rc().switchGapMs or 400) or 100)
	end
end

-- Agenda fn para daqui a pelo menos delayMs, respeitando o intervalo entre trocas.
function Rot.queueSwitch(delayMs, fn)
	table.insert(Rot.switchQueue, { at = systemTime() + (delayMs or 0), fn = fn })
	if not Rot.switchRunner then
		Rot.switchRunner = addEvent(runSwitchQueue, 100)
	end
end

-- Vez ----------------------------------------------------------------------------

local function removeQuietly(p)
	if not p then
		return
	end
	local guid = p:getGuid() -- p:remove() invalida o objeto
	Rot.expectLogout[guid] = true
	if Bot.active[p:getId()] then
		Bot.stop(p, "revezamento")
	end
	local T = Gerivia.Training
	local trained = T and T.markForRotation and T.markForRotation(p)
	if trained then
		Rot.alert(nil, guid, string.format("%s saiu para treinar %s offline até a próxima vez.", p:getName(), trained.label))
	end
	p:remove()
	Rot.expectLogout[guid] = nil
end

-- Próximo depois de `fromSlot` (nil = começar do primeiro). Atualiza os cartões "descansando".
local function pickNext(acc, fromSlot)
	for _, s in ipairs(acc.slots) do
		if s.enabled and not R.blockedStates[s.state or ""] then
			s.ready = Rot.isReady(s.id)
		end
	end
	return R.nextSlot(acc.slots, fromSlot and fromSlot.position or nil, acc.loop or fromSlot == nil, function(s)
		return Rot.staminaOf(s.id)
	end, rc().minAboveTarget, function(s)
		local row = charRow(s.id)
		return row and row.name or "?"
	end)
end

function Rot.finish(acc, text)
	local p = acc.current and Player(acc.current)
	acc.status, acc.pauseReason = "done", text or ""
	Rot.saveRow(acc)
	if p then
		if Bot.active[p:getId()] then
			Bot.stop(p, "revezamento")
		end
		p:setRotationCharacter(false)
		if p:getIp() == 0 then
			removeQuietly(p) -- ninguém assistindo: não deixa o personagem parado na hunt
		end
	end
	Rot.alert(acc, acc.current, "Terminou: " .. (text or "fim da fila") .. ".")
	Rot.push(acc)
end

-- Mensagem se a hunt do slot está bloqueada agora (personagem fora do jogo), ou nil.
function Rot.huntBlocked(slot)
	local PH = Gerivia.PrivateHunt
	if not (PH and PH.blockedSeconds and kv and kv.scoped) then
		return nil
	end
	local guid = slot.id
	local ok, msg = pcall(function()
		local store = kv.scoped("player"):scoped(tostring(guid))
		local fake = { kv = function() return store end, getGuid = function() return guid end }
		local h
		if slot.hunt == "here" then
			for _, x in ipairs(PH.lastHunts and PH.lastHunts(fake) or {}) do
				if not x.partyOnly then
					h = x
					break
				end
			end
		else
			h = huntById(slot.hunt)
		end
		if not h then
			return nil
		end
		local secs, kind = PH.blockedSeconds(fake, h.id)
		if secs and secs > 0 then
			return PH.blockedMessage and PH.blockedMessage(h, secs, kind) or "hunt bloqueada"
		end
	end)
	return ok and msg or nil
end

-- Continuar (app/site): quem está no jogo caçando, na fila e com stamina acima do mínimo dele segue
-- na vez; só vai para o próximo se estiver abaixo. 19/12 (Thiago: "clica no continuar revezamento,
-- ele não deveria já ir pro próximo, só se a stamina estivesse abaixo do mínimo"). Antes voltava
-- sempre para o personagem de quando pausou, tirando quem estava caçando.
function Rot.resumeSlot(acc)
	local p = onlineOf(acc.id)
	local s = p and slotOf(acc, p:getGuid())
	if s and s.enabled and not R.blockedStates[s.state] and p:getStamina() - R.turnTarget(s, p:getStamina()) >= 1 then
		if s.id == acc.current then
			return s, { resume = true }
		end
		return s, { adopt = true }
	end
	local cur = slotOf(acc, acc.current)
	return cur and cur.enabled and cur or nil, { resume = true }
end

-- Coloca `slot` na vez. Tira antes quem estiver online da conta (avisando o cliente).
function Rot.beginTurn(acc, slot, opts)
	opts = opts or {}
	local prevCurrent = acc.current
	acc.hops = (acc.hops or 0) + 1
	if acc.hops > #acc.slots + 1 then
		acc.hops = 0
		return Rot.finish(acc, "nenhum personagem conseguiu entrar")
	end
	local row = charRow(slot.id)
	if not row or row.account ~= acc.id then
		slot.state, slot.reason = "sold", "não é mais desta conta"
		Rot.saveSlot(acc, slot)
		return Rot.advance(acc, slot)
	end
	local p = Player(slot.id)
	if not p then
		-- confere a stamina (com a recuperação offline) antes de colocar no mundo
		local est = R.staminaAfterOffline(row.stamina, row.lastLogout, now(), rotVip())
		local short = opts.resume and acc.turnTarget and acc.turnTarget > 0 and est <= acc.turnTarget
		if short or (not opts.resume and not R.canTurn(slot, est, rc().minAboveTarget)) then
			slot.state, slot.reason = "resting", "sem stamina"
			Rot.saveSlot(acc, slot)
			return Rot.advance(acc, slot)
		end
		-- 19/12: hunt bloqueada (morte/fuga há pouco) conferida antes de avisar o cliente; antes o
		-- aviso saía com esse nome, o bot recusava, e o cliente entrava num personagem fora da vez
		local blockedMsg = Rot.huntBlocked(slot)
		if blockedMsg then
			slot.state, slot.reason = "skipped", blockedMsg
			Rot.saveSlot(acc, slot)
			Rot.alert(acc, slot.id, row.name .. " foi pulado: " .. blockedMsg)
			return Rot.advance(acc, slot)
		end
	end
	local other = onlineOf(acc.id)
	if other and other:getGuid() ~= slot.id then
		if other:getIp() ~= 0 and Gerivia.BotHud and not opts.noticed then
			-- quem está com o jogo aberto entra junto no próximo. 19/12 (Thiago: "cliquei pra continuar
			-- revezamento e ele desconectou"): tirar o personagem no mesmo instante cortava o aviso
			-- antes de sair, e o cliente tentava reconectar no antigo (o que pausava o revezamento de
			-- novo). Agora o aviso sai e a troca vem noticeMs depois, como no fim da vez (endTurn).
			Gerivia.BotHud.send(other, { t = "rotate", next = row.name, ["in"] = 0 })
			acc.hops = acc.hops - 1
			acc.switching = true
			Rot.push(acc)
			local accountId, guid, again = acc.id, slot.id, {}
			for k, v in pairs(opts) do
				again[k] = v
			end
			again.noticed = true
			Rot.queueSwitch(rc().noticeMs or 1000, function()
				local a = Rot.accounts[accountId]
				if not a or not a.switching then
					return -- parado ou pausado no meio tempo
				end
				a.switching = false
				local s = slotOf(a, guid)
				if s then
					Rot.beginTurn(a, s, again)
				end
			end)
			return true
		end
		removeQuietly(other)
	end
	if not p then
		local err
		p, err = Game.loginBotCharacter(slot.id)
		if not p then
			slot.state, slot.reason = "skipped", err or "não conseguiu entrar"
			Rot.saveSlot(acc, slot)
			Rot.alert(acc, slot.id, row.name .. " não entrou: " .. slot.reason .. ".")
			return Rot.advance(acc, slot)
		end
	end
	p:setRotationCharacter(true)
	acc.current = slot.id
	-- quem morreu antes volta para a fila agora que outro entrou na vez
	for _, s in ipairs(R.reviveDead(acc.slots, slot.id)) do
		Rot.saveSlot(acc, s)
	end
	local stamina = p:getStamina()
	if not (opts.resume and acc.turnTarget and acc.turnTarget > 0) then
		acc.turnTarget = R.turnTarget(slot, stamina)
		acc.turnStartedAt = now()
	end
	if stamina - acc.turnTarget < 1 or (not opts.resume and not opts.adopt and not R.canTurn(slot, stamina, rc().minAboveTarget)) then
		slot.state, slot.reason = "resting", "sem stamina"
		Rot.saveSlot(acc, slot)
		return Rot.advance(acc, slot)
	end
	-- continuar com quem já está caçando: não troca a hunt dele (19/12); quem estava na vez volta à fila
	local keepHunt = (opts.adopt or opts.resume) and Bot.active[p:getId()]
	if opts.adopt and prevCurrent and prevCurrent ~= slot.id then
		local prev = slotOf(acc, prevCurrent)
		if prev and prev.state == "turn" then
			prev.state, prev.reason = "waiting", ""
			Rot.saveSlot(acc, prev)
		end
	end
	local PH = not keepHunt and Gerivia.PrivateHunt
	if PH then
		-- "here" = última hunt (19/12, Thiago: "deveria caçar onde caçou pela última vez"); antes
		-- escolhia o mapa aberto, apagava a hunt do personagem e ele ficava parado no depot
		local ok, err = true, nil
		if slot.hunt == "here" then
			-- a mais recente que dê para escolher; nenhuma: segue sem trocar
			for _, h in ipairs(PH.lastHunts and PH.lastHunts(p) or {}) do
				if PH.choose(p, h.id) then
					break
				end
			end
		else
			ok, err = PH.choose(p, slot.hunt)
		end
		if not ok then
			slot.state, slot.reason = "skipped", err
			Rot.saveSlot(acc, slot)
			return Rot.advance(acc, slot)
		end
	end
	if not Bot.active[p:getId()] then
		local ok, err = Bot.start(p, { strictPrivate = slot.hunt ~= "here", rotation = true })
		if not ok then
			slot.state, slot.reason = "skipped", err
			Rot.saveSlot(acc, slot)
			Rot.alert(acc, slot.id, row.name .. " foi pulado: " .. tostring(err))
			return Rot.advance(acc, slot)
		end
	end
	Bot.active[p:getId()].rotation = true
	acc.hops = 0
	acc.status, acc.pauseReason = "running", ""
	slot.state, slot.reason, slot.lastTurnAt = "turn", "", now()
	Rot.saveSlot(acc, slot)
	Rot.saveRow(acc)
	if not opts.silent then
		Rot.alert(acc, slot.id, string.format("%s entrou na vez (até %s de stamina).", p:getName(), Rot.hours(acc.turnTarget)))
	end
	Rot.push(acc)
	return true
end

function Rot.hours(minutes)
	return string.format("%dh%02d", math.floor(minutes / 60), minutes % 60)
end

-- Passa a vez de quem está para o próximo. slotState/reason marcam o cartão de quem saiu.
function Rot.advance(acc, fromSlot)
	local nextSlot, why = pickNext(acc, fromSlot)
	if not nextSlot then
		return Rot.finish(acc, why)
	end
	return Rot.beginTurn(acc, nextSlot)
end

function Rot.endTurn(acc, slotState, reason)
	if acc.switching then
		return
	end
	local cur = acc.current and slotOf(acc, acc.current)
	if cur then
		cur.state, cur.reason = slotState or "waiting", reason or ""
		Rot.saveSlot(acc, cur)
	end
	local nextSlot, why = pickNext(acc, cur)
	if not nextSlot then
		return Rot.finish(acc, why)
	end
	local p = acc.current and Player(acc.current)
	local warn = (p and p:getIp() ~= 0) and (rc().warnSeconds or 10) or 0
	acc.switching = true
	local nextName = charRow(nextSlot.id)
	nextName = nextName and nextName.name or "?"
	if p and Gerivia.BotHud then
		Gerivia.BotHud.send(p, { t = "rotate", next = nextName, ["in"] = warn })
	end
	Rot.push(acc)
	local accountId, guid = acc.id, nextSlot.id
	Rot.queueSwitch(warn * 1000, function()
		local a = Rot.accounts[accountId]
		if not a then
			return
		end
		a.switching = false
		if a.status ~= "running" then
			return
		end
		local s = slotOf(a, guid)
		if s then
			Rot.beginTurn(a, s)
		end
	end)
end

function Rot.pause(acc, reason)
	acc.status, acc.pauseReason = "paused", reason or ""
	acc.switching = false
	Rot.saveRow(acc)
	Rot.alert(acc, acc.current, "Pausado: " .. (reason or "") .. ".")
	Rot.push(acc)
end

function Rot.stop(acc, reason)
	local p = acc.current and Player(acc.current)
	acc.status, acc.pauseReason, acc.switching = "off", reason or "", false
	Rot.saveRow(acc)
	if p then
		p:setRotationCharacter(false)
		if Bot.active[p:getId()] then
			Bot.stop(p, "revezamento")
		end
		if p:getIp() == 0 then
			removeQuietly(p)
		end
	end
	Rot.alert(acc, acc.current, "Parado: " .. (reason or "") .. ".")
	Rot.push(acc)
end

-- Ganchos do bot e do login -------------------------------------------------------

-- Chamado pelo Bot.stop (online_bot.lua) depois de desligar.
function Rot.onBotStop(player, reason)
	local acc = Rot.accounts[player:getAccountId()]
	if not acc or acc.status ~= "running" or acc.current ~= player:getGuid() or acc.switching then
		return
	end
	if Rot.expectLogout[player:getGuid()] or closing() then
		return
	end
	local action, slotState = R.classifyStop(reason, acc.onDeath)
	if action == "ignore" then
		return
	elseif action == "pause" then
		return Rot.pause(acc, reason == "logout" and "o personagem saiu do jogo" or "o bot foi desligado à mão")
	elseif action == "stop" then
		return Rot.stop(acc, reason)
	end
	-- morte: o Canary ainda está matando o personagem; troca logo depois
	addEvent(function(accountId, st, why)
		local a = Rot.accounts[accountId]
		if a and a.status == "running" then
			Rot.endTurn(a, st, why)
		end
	end, reason == "morte" and 3000 or 200, acc.id, slotState, reason)
	if reason == "morte" then
		Rot.alert(acc, acc.current, player:getName() .. " morreu. Indo para o próximo.")
	end
end

local login = CreatureEvent("GeriviaRotationLogin")
function login.onLogin(player)
	local accountId = player:getAccountId()
	local acc = Rot.accounts[accountId]
	if not acc or player:isRotationCharacter() then
		return true
	end
	-- o login de outro personagem tira o da vez antes (ProtocolGame::login), e essa saída já
	-- pausou com "o personagem saiu do jogo": troca o motivo pelo certo
	local justPaused = acc.status == "paused" and acc.pauseReason == "o personagem saiu do jogo" and now() - (acc.updatedAt or 0) <= 5
	if acc.status == "running" or justPaused then
		if acc.current ~= player:getGuid() then
			Rot.pause(acc, "você entrou com " .. player:getName())
		else
			player:setRotationCharacter(true) -- entrou à mão no personagem da vez
		end
	end
	return true
end
login:register()

-- Estado para o painel -------------------------------------------------------------

local function vocShort(vocId)
	local v = Vocation(vocId)
	local base = v and v.getBaseId and v:getBaseId() or vocId
	return ({ [0] = "NV", [1] = "MS", [2] = "ED", [3] = "RP", [4] = "EK", [9] = "MK" })[base] or "?"
end

function Rot.stateMsg(accountId, viewer)
	local acc = Rot.load(accountId)
	local chars = Rot.accountChars(accountId)
	local byId = {}
	local outChars = {}
	for _, c in ipairs(chars) do
		local p = Player(c.id)
		local stamina = p and p:getStamina() or R.staminaAfterOffline(c.stamina, c.lastLogout, now(), rotVip())
		local item = { id = c.id, name = c.name, level = p and p:getLevel() or c.level, voc = vocShort(c.vocation), stamina = stamina, ready = Rot.isReady(c.id), online = p ~= nil }
		byId[c.id] = item
		outChars[#outChars + 1] = item
	end
	local slots, staminaNow = {}, {}
	for _, s in ipairs(acc.slots) do
		local c = byId[s.id]
		if c then
			s.ready = c.ready
			staminaNow[s.position] = c.stamina
			local h = s.hunt ~= "here" and huntById(s.hunt) or nil
			local state = s.state
			if (state == "waiting" or state == "resting") and s.enabled then
				-- mostra o que vale agora: com a stamina de volta, deixa de descansar
				state = R.canTurn(s, c.stamina, rc().minAboveTarget) and "waiting" or "resting"
			end
			slots[#slots + 1] = { id = s.id, name = c.name, on = s.enabled, mode = s.mode, min = s.minutes, hunt = s.hunt, huntName = h and h.name or "Última hunt", state = state, why = s.reason ~= "" and s.reason or nil, ready = c.ready }
		end
	end
	local hunts = {}
	for _, h in ipairs(Gerivia.privateHuntsForMenu()) do
		if #h.rooms > 0 then
			hunts[#hunts + 1] = { id = h.id, name = h.name, minLevel = h.minLevel }
		end
	end
	local msg = {
		t = "rotation",
		vip = viewer and viewer:isVip() or false,
		enabled = rc().enabled == true,
		status = acc.status,
		current = acc.current,
		why = acc.pauseReason ~= "" and acc.pauseReason or nil,
		loop = acc.loop,
		onDeath = acc.onDeath,
		maxSlots = rc().maxSlots or 5,
		slots = slots,
		chars = outChars,
		hunts = hunts,
		estimate = R.estimate(acc.slots, staminaNow, acc.loop, rc().minAboveTarget, rotVip()),
		switching = acc.switching or nil,
	}
	if acc.status == "running" and acc.current then
		local st = Rot.staminaOf(acc.current)
		msg.turnLeft = st and math.max(0, (st - (acc.turnTarget or 0)) * 60) or nil
		local nextSlot = pickNext(acc, slotOf(acc, acc.current))
		msg.next = nextSlot and nextSlot.id or nil
	end
	return msg
end

-- Manda o estado para quem da conta estiver com o painel aberto.
function Rot.push(acc)
	local Hud = Gerivia.BotHud
	if not Hud then
		return
	end
	local p = onlineOf(acc.id)
	if p and Hud.clients[p:getId()] and Hud.rotationOpen and Hud.rotationOpen[p:getId()] then
		Hud.send(p, Rot.stateMsg(acc.id, p))
	end
end

-- Resumo para a barra do bot (status a cada 1 s).
function Rot.statusOf(player)
	local acc = Rot.accounts[player:getAccountId()]
	if not acc or acc.status ~= "running" or not acc.current then
		return nil -- 19/12: running sem personagem na vez (troca em andamento) dava erro no log
	end
	local st = Rot.staminaOf(acc.current)
	return { current = acc.current, turnLeft = st and math.max(0, (st - (acc.turnTarget or 0)) * 60) or 0, mine = acc.current == player:getGuid() }
end

-- Ações do painel (rot_*) ----------------------------------------------------------

local function validHuntFor(levels)
	return function(guid, id)
		local h = huntById(id)
		return h ~= nil and (levels[guid] or 0) >= (h.minLevel or 0)
	end
end

local function hasActiveIdle(accountId)
	local found = false
	rowsOf(string.format("SELECT 1 AS `x` FROM `idle_hunts` WHERE `account_id` = %d AND `status` = 'active' LIMIT 1", accountId), function()
		found = true
	end)
	return found
end

function Rot.handle(player, msg)
	local a = msg.a
	if not rc().enabled then
		return false, "O revezamento está desligado no servidor."
	end
	local accountId = player:getAccountId()
	local acc = Rot.load(accountId)
	if a == "rot_get" then
		return true
	end
	if rc().vipOnly and not player:isVip() and a ~= "rot_stop" then
		return false, "O revezamento é benefício VIP."
	end
	if a == "rot_set" then
		if acc.status == "running" and acc.switching then
			return false, "Espere a troca de personagem terminar."
		end
		local own, levels = {}, {}
		for _, c in ipairs(Rot.accountChars(accountId)) do
			own[c.id], levels[c.id] = true, c.level
		end
		local slots, err = R.validateSlots(msg.slots, own, rc().maxSlots or 5, validHuntFor(levels))
		if not slots then
			return false, err
		end
		if msg.onDeath ~= nil and msg.onDeath ~= "skip" and msg.onDeath ~= "stop" then
			return false, "Opção de morte inválida."
		end
		-- guarda o estado dos cartões que continuam na fila
		local old = {}
		for _, s in ipairs(acc.slots) do
			old[s.id] = s
		end
		for _, s in ipairs(slots) do
			local o = old[s.id]
			if o then
				s.state, s.reason, s.lastTurnAt = o.state, o.reason, o.lastTurnAt
				if not s.enabled or (o.enabled == false and s.enabled) then
					if R.blockedStates[s.state or ""] then
						s.state, s.reason = "waiting", "" -- religado pelo jogador
					end
				end
			else
				s.state, s.reason, s.lastTurnAt = "waiting", "", 0
			end
		end
		acc.slots = slots
		if msg.loop ~= nil then
			acc.loop = msg.loop == true
		end
		if msg.onDeath ~= nil then
			acc.onDeath = msg.onDeath
		end
		Rot.saveSlots(acc)
		Rot.saveRow(acc)
		return true
	elseif a == "rot_start" or a == "rot_resume" then
		if acc.switching then
			return false, "Espere a troca de personagem terminar."
		end
		if hasActiveIdle(accountId) then
			return false, "Termine a hunt idle offline antes de revezar."
		end
		if a == "rot_resume" and acc.status == "paused" and acc.current then
			local s, o = Rot.resumeSlot(acc)
			if s then
				Rot.beginTurn(acc, s, o)
				return true
			end
		end
		if acc.status == "running" then
			return false, "O revezamento já está rodando."
		end
		for _, s in ipairs(acc.slots) do
			if s.state ~= "sold" then -- 19/12: ligar de novo traz os mortos de volta
				s.state, s.reason = "waiting", ""
			end
		end
		local first, why = pickNext(acc, nil)
		if not first then
			return false, "Ninguém pode começar: " .. tostring(why) .. ". Ligue um personagem com a cura configurada e stamina."
		end
		Rot.saveSlots(acc)
		acc.current, acc.turnTarget = nil, 0
		acc.status = "running"
		Rot.beginTurn(acc, first)
		return true
	elseif a == "rot_pause" then
		if acc.status ~= "running" then
			return false, "O revezamento não está rodando."
		end
		acc.status, acc.pauseReason = "paused", "pausado pelo jogador: fica no personagem atual"
		Rot.saveRow(acc)
		return true
	elseif a == "rot_skip" then
		if acc.status ~= "running" then
			return false, "O revezamento não está rodando."
		end
		Rot.endTurn(acc, "waiting", "vez passada pelo jogador")
		return true
	elseif a == "rot_stop" then
		if acc.status == "off" or acc.status == "done" then
			acc.status = "off"
			Rot.saveRow(acc)
			return true
		end
		Rot.stop(acc, "parado pelo jogador")
		return true
	end
	return false, "Ação desconhecida."
end

-- Relógio: fim da vez pela stamina, VIP, pedidos do site -----------------------------

local function applyRequest(accountId, request)
	local acc = Rot.load(accountId)
	if request == "pause" and acc.status == "running" then
		acc.status, acc.pauseReason = "paused", "pausado pelo site"
		Rot.saveRow(acc)
	elseif request == "resume" and acc.status == "paused" and acc.current then
		local s, o = Rot.resumeSlot(acc)
		if s then
			Rot.beginTurn(acc, s, o)
		end
	elseif request == "skip" and acc.status == "running" then
		Rot.endTurn(acc, "waiting", "vez passada pelo site")
	elseif request == "stop" and acc.status ~= "off" then
		Rot.stop(acc, "parado pelo site")
	end
	Rot.push(acc)
end

local tick = GlobalEvent("GeriviaRotationTick")
function tick.onThink(interval)
	if not rc().enabled or closing() then
		return true
	end
	Rot.lastRequestPoll = Rot.lastRequestPoll or 0
	if now() - Rot.lastRequestPoll >= (rc().requestPollSeconds or 30) then
		Rot.lastRequestPoll = now()
		local reqs = {}
		rowsOf("SELECT `account_id`, `request` FROM `gerivia_bot_rotation` WHERE `request` <> ''", function(r)
			reqs[#reqs + 1] = { Result.getNumber(r, "account_id"), Result.getString(r, "request") }
		end)
		for _, e in ipairs(reqs) do
			db.query(string.format("UPDATE `gerivia_bot_rotation` SET `request` = '' WHERE `account_id` = %d", e[1]))
			applyRequest(e[1], e[2])
		end
	end
	for _, acc in pairs(Rot.accounts) do
		if acc.status == "running" and not acc.switching and acc.current then
			local p = Player(acc.current)
			if not p then
				-- sumiu sem passar pelo Bot.stop (ex.: kick): segue a fila
				acc.missingSince = acc.missingSince or now()
				if now() - acc.missingSince >= 30 then
					acc.missingSince = nil
					Rot.endTurn(acc, "skipped", "saiu do jogo")
				end
			else
				acc.missingSince = nil
				if rc().vipOnly and not p:isVip() then
					Rot.stop(acc, "VIP encerrado")
				elseif p:getStamina() <= (acc.turnTarget or 0) then
					Rot.endTurn(acc, "waiting", "")
				elseif not Bot.active[p:getId()] and p:getIp() == 0 and now() - (acc.turnStartedAt or 0) > 10 then
					-- personagem sem cliente e sem bot (não deveria acontecer): segue a fila
					Rot.endTurn(acc, "skipped", "o bot parou")
				end
			end
		end
	end
	return true
end
tick:interval(5000)
tick:register()

-- Depois do Server Save / publicação: volta a colocar quem estava na vez.
local startup = GlobalEvent("GeriviaRotationStartup")
function startup.onStartup()
	if not rc().enabled then
		return true
	end
	addEvent(function()
		local ids = {}
		rowsOf("SELECT `account_id` FROM `gerivia_bot_rotation` WHERE `status` = 'running'", function(r)
			ids[#ids + 1] = Result.getNumber(r, "account_id")
		end)
		for _, accountId in ipairs(ids) do
			Rot.queueSwitch(0, function()
				local acc = Rot.load(accountId)
				if acc.status ~= "running" then
					return
				end
				local s = acc.current and slotOf(acc, acc.current)
				if s and s.enabled then
					Rot.beginTurn(acc, s, { resume = true, silent = true })
				else
					Rot.advance(acc, s)
				end
			end)
		end
		if #ids > 0 then
			logger.info("[Gerivia] Revezamento: retomando {} conta(s)", #ids)
		end
	end, (rc().resumeDelaySeconds or 120) * 1000)
	return true
end
startup:register()
