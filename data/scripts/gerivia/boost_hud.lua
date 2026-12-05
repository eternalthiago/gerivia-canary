-- Gerivia: boosts e bônus ativos sempre na tela do cliente web (ícones no canto do mapa).
-- Manda ao cliente a lista do que está rendendo mais agora: boosts de XP/loot (o combo vira
-- os dois), hunt idle turbinada, horas extras de bot, evento de XP/loot e bônus de iniciante.
-- Canal JSON no extended opcode 204. Formato: gerivia/docs/boosts-hud-protocolo.md
-- O cliente conta o tempo sozinho; o servidor só manda de novo quando a lista muda.

Gerivia = Gerivia or {}
Gerivia.BoostHud = Gerivia.BoostHud or { clients = {}, last = {}, rate = {} }
local H = Gerivia.BoostHud

H.PROTOCOL_VERSION = 1
H.Config = H.Config or {
	enabled = true,
	opcode = 204,
	checkEveryMs = 3000, -- confere se algo mudou e manda só nesse caso
	maxMessagesPerSecond = 3,
}

local ONLINE_NOTE = "O tempo só corre com o personagem online."

local function nowSeconds()
	return os.time()
end

function H.send(player, msg)
	if not H.Config.enabled or not player.sendExtendedOpcode then
		return false
	end
	return player:sendExtendedOpcode(H.Config.opcode, Gerivia.toJson(msg))
end

local function durationText(seconds)
	if Gerivia.Boosts and Gerivia.Boosts.durationText then
		return Gerivia.Boosts.durationText(seconds)
	end
	return tostring(math.floor(seconds / 60)) .. " min"
end

-- Lista do que está ativo agora para este personagem.
-- Cada item: { kind, title, text, note, left?, frozen?, badge?, key }
-- key identifica o estado (muda quando o tempo é somado ou o bônus troca).
function H.items(player, now)
	now = now or nowSeconds()
	local list = {}
	local GB = Gerivia.Boosts
	if GB and GB.activeState then
		local state = GB.activeState(player)
		local xp = state.xp or { untilTs = 0, pct = 0 }
		if xp.untilTs > now then
			list[#list + 1] = {
				kind = "xp",
				title = string.format("Boost de XP +%d%%", xp.pct),
				text = string.format("+%d%% de XP na hunt e no bot.", xp.pct),
				note = ONLINE_NOTE,
				left = xp.untilTs - now,
				key = "xp:" .. xp.pct .. ":" .. xp.untilTs,
			}
		end
		local loot = state.loot or { untilTs = 0, pct = 0 }
		if loot.untilTs > now then
			list[#list + 1] = {
				kind = "loot",
				title = string.format("Boost de loot +%d%%", loot.pct),
				text = string.format("%d%% de chance de loot extra em cada criatura.", loot.pct),
				note = ONLINE_NOTE,
				left = loot.untilTs - now,
				key = "loot:" .. loot.pct .. ":" .. loot.untilTs,
			}
		end
		local idle = GB.idlePending and GB.idlePending(player) or 0
		if idle > 0 then
			list[#list + 1] = {
				kind = "idle",
				title = "Hunt idle turbinada",
				text = string.format("A próxima hunt idle rende +%d%% de XP, ouro e itens.", idle),
				note = "Vale na próxima hunt idle que você começar.",
				badge = "+" .. idle .. "%",
				key = "idle:" .. idle,
			}
		end
		local unlimited = Gerivia.BotConfig and Gerivia.BotConfig.unlimitedOnline
		local extra = GB.botExtraSeconds and GB.botExtraSeconds(player) or 0
		if not unlimited and extra >= 60 then
			list[#list + 1] = {
				kind = "bot",
				title = "Horas extras de bot",
				text = durationText(extra) .. " de bot além do limite diário.",
				note = "Só é gasto quando o limite do dia acaba. Não expira.",
				left = extra,
				frozen = true,
				key = "bot:" .. math.floor(extra / 60),
			}
		end
	end

	local E = Gerivia.Events
	local cur = E and E.current
	if cur and ((cur.xp or 0) > 0 or (cur.loot or 0) > 0) and cur.active and cur.active[1] then
		local endsAt = 0
		for _, w in ipairs(cur.active) do
			endsAt = math.max(endsAt, w.endsAt or 0)
		end
		if endsAt > now then
			local w = cur.active[1]
			list[#list + 1] = {
				kind = "event",
				title = "Evento " .. tostring(w.name or ""),
				text = (E.bonusText and E.bonusText(cur.xp, cur.loot) or "Bônus de evento") .. " para todos.",
				note = "Vale na hunt, no bot e na hunt idle.",
				left = endsAt - now,
				key = "event:" .. cur.xp .. ":" .. cur.loot .. ":" .. endsAt,
			}
		end
	end

	if Gerivia.isNewbie and Gerivia.Config and Gerivia.Config.newbie and Gerivia.isNewbie(player) then
		local cfg = Gerivia.Config.newbie
		local left = Gerivia.newbieSecondsLeft(player)
		if left > 0 then
			list[#list + 1] = {
				kind = "newbie",
				title = "Bônus de iniciante",
				text = string.format("+%d%% de XP e %d%% de chance de loot extra.", math.floor(cfg.xpBonus * 100), math.floor(cfg.lootBonus * 100)),
				note = string.format("Primeiros %d dias da conta.", cfg.days),
				left = left,
				key = "newbie:" .. (now + left),
			}
		end
	end
	return list
end

local function keyOf(list)
	local parts = {}
	for i, it in ipairs(list) do
		parts[i] = it.key
	end
	return table.concat(parts, "|")
end

function H.snapshot(player)
	local list = H.items(player)
	local out = {}
	for i, it in ipairs(list) do
		out[i] = { kind = it.kind, title = it.title, text = it.text, note = it.note, left = it.left, frozen = it.frozen, badge = it.badge }
	end
	return { t = "boosts", list = out }, keyOf(list)
end

-- Manda a lista se mudou desde o último envio (ou sempre, com force).
function H.refresh(player, force)
	local id = player:getId()
	if not H.clients[id] then
		return false
	end
	local msg, k = H.snapshot(player)
	if not force and H.last[id] == k then
		return false
	end
	H.last[id] = k
	return H.send(player, msg)
end

function H.tick()
	H.wrapUse()
	for id in pairs(H.clients) do
		local player = Player(id)
		if player then
			H.refresh(player)
		else
			H.forget(id)
		end
	end
end

function H.forget(id)
	H.clients[id] = nil
	H.last[id] = nil
	H.rate[id] = nil
end

local function allowed(player)
	local id = player:getId()
	local second = nowSeconds()
	local r = H.rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		H.rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= H.Config.maxMessagesPerSecond
end

function H.handle(player, buffer)
	if not H.Config.enabled or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return
	end
	if msg.a == "hello" or msg.a == "get" then
		H.clients[player:getId()] = true
		H.refresh(player, true)
	elseif msg.a == "bye" then
		H.forget(player:getId())
	end
end

-- Ao usar um boost, o ícone aparece na hora (sem esperar a próxima conferida).
-- boosts.lua carrega depois deste arquivo (ordem alfabética), então o embrulho é refeito
-- no tick também; e refaz se a lib dos boosts foi recarregada e trocou a função.
function H.wrapUse()
	local GB = Gerivia.Boosts
	if not GB or type(GB.use) ~= "function" or GB._hudWrapped == GB.use then
		return
	end
	local original = GB.use
	local wrapped = function(player, ...)
		local r1, r2, r3 = original(player, ...)
		if r1 and player then
			H.refresh(player)
		end
		return r1, r2, r3
	end
	GB._hudWrapped = wrapped
	GB.use = wrapped
end
H.wrapUse()

local opcodeEvent = CreatureEvent("GeriviaBoostHud")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == H.Config.opcode then
		H.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaBoostHudLogin")
function login.onLogin(player)
	player:registerEvent("GeriviaBoostHud")
	-- avisa o cliente que o servidor manda os boosts; o cliente responde com "hello"
	H.send(player, { t = "hello", v = H.PROTOCOL_VERSION })
	return true
end
login:register()

local logout = CreatureEvent("GeriviaBoostHudLogout")
function logout.onLogout(player)
	H.forget(player:getId())
	return true
end
logout:register()

local ticker = GlobalEvent("GeriviaBoostHudTick")
function ticker.onThink(interval)
	H.tick()
	return true
end
ticker:interval(H.Config.checkEveryMs)
ticker:register()
