-- Teste: luajit gerivia/tests/bot_admin_mock.lua (na pasta do gerivia-server)
-- Configuração do bot pela equipe (online_bot_admin.lua) com o banco, o KV e o jogo imitados.
local events = {}
function GlobalEvent(name) local g = { name = name } function g:interval() end function g:register() events[name] = self end return g end
function addEvent(fn, ms, ...) end
MESSAGE_EVENT_ADVANCE = 19
local logs = {}
logger = { info = function() end, error = function(...) logs[#logs + 1] = table.concat({ ... }, " ") end }

dofile("data/scripts/lib/gerivia_json.lua")

-- KV por personagem (o mesmo online e fora do jogo, como no Canary)
local KV = {}
local function kvOf(guid)
	KV[guid] = KV[guid] or {}
	local t = KV[guid]
	return { get = function(_, k) return t[k] end, set = function(_, k, v) t[k] = v end }
end

-- banco imitado
local players = {
	[10] = { name = "Ana", deletion = 0 },
	[11] = { name = "Bia", deletion = 0 },
	[12] = { name = "Caio", deletion = 1 },
	[20] = { name = "GOD Gerivia", deletion = 0, group_id = 6 },
	[21] = { name = "Tutor", deletion = 0, group_id = 2 },
}
local watching = {} -- gerivia_bot_admin_watch: player_id -> { until_at, data }
local requests, snapshots = {}, {}
local nextHandle, results = 0, {}
local function store(rows)
	if #rows == 0 then return false end
	nextHandle = nextHandle + 1
	results[nextHandle] = { rows = rows, i = 1 }
	return nextHandle
end
local function unq(s) return (s:gsub("''", "'")) end
db = {
	escapeString = function(s) return "'" .. tostring(s):gsub("'", "''") .. "'" end,
	storeQuery = function(sql)
		local id = tonumber(sql:match("FROM `players` WHERE `id` = (%d+)"))
		if id then return store(players[id] and { players[id] } or {}) end
		if sql:find("FROM `gerivia_bot_admin_watch`") then
			local t = tonumber(sql:match("`until_at` >= (%d+)"))
			local out = {}
			for pid, w in pairs(watching) do if w.until_at >= t then out[#out + 1] = { player_id = pid } end end
			table.sort(out, function(a, b) return a.player_id < b.player_id end)
			return store(out)
		end
		if sql:find("FROM `gerivia_bot_admin_requests`") then
			local out = {}
			for _, r in ipairs(requests) do if r.status == "pending" then out[#out + 1] = r end end
			return store(out)
		end
		error("query inesperada: " .. sql)
	end,
	query = function(sql)
		local pid, js = sql:match("INSERT INTO `gerivia_bot_settings_snapshot` .- VALUES %((%d+), %d+, '(.*)'%) ON DUPLICATE")
		if pid then snapshots[tonumber(pid)] = Gerivia.fromJson(unq(js)); return true end
		local st, msg, rest, rid = sql:match("UPDATE `gerivia_bot_admin_requests` SET `status` = '(%a+)', `message` = '(.-)', (.-), `done_at` = %d+ WHERE `id` = (%d+)")
		if rid then
			for _, r in ipairs(requests) do
				if r.id == tonumber(rid) and r.status == "pending" then
					r.status, r.message = st, unq(msg)
					r.before = rest:match("^`before_json` = '(.-)', `after_json`")
					r.after = rest:match("`after_json` = '(.*)'$")
				end
			end
			return true
		end
		if sql:find("SET `status` = 'failed', `message` = 'O servidor reiniciou") then return true end
		local wjs, wpid = sql:match("UPDATE `gerivia_bot_admin_watch` SET `updated_at` = %d+, `data` = '(.*)' WHERE `player_id` = (%d+)")
		if wpid then watching[tonumber(wpid)].data = Gerivia.fromJson(unq(wjs)); return true end
		error("query inesperada: " .. sql)
	end,
}
Result = {
	getNumber = function(h, k) local r = results[h]; return tonumber(r.rows[r.i][k]) or 0 end,
	getString = function(h, k) local r = results[h]; return tostring(r.rows[r.i][k] or "") end,
	next = function(h) local r = results[h]; r.i = r.i + 1; return r.rows[r.i] ~= nil end,
	free = function(h) results[h] = nil end,
}

-- jogo: Ana online (VIP), Bia fora do jogo (sem VIP)
local msgs = {}
local function mkPlayer(guid, vip, isOnline)
	local p = { guid = guid, vip = vip }
	function p:getGuid() return self.guid end
	function p:getId() return isOnline and (1000 + self.guid) or 0 end
	function p:kv() return { scoped = function() return kvOf(self.guid) end } end
	function p:isVip() return self.vip end
	function p:getLevel() return 50 end
	function p:getInstantSpells() return { { words = "exori" }, { words = "exura" }, { words = "exori gran" } } end
	function p:sendTextMessage(_, m) msgs[#msgs + 1] = self.guid .. ":" .. m end
	local function item(id, name, count, children)
		return { getId = function() return id end, getName = function() return name end, getCount = function() return count end,
			getItems = children and function(_, rec) assert(rec == true, "mochila inteira"); return children end or nil }
	end
	p.pos = { x = 100, y = 200, z = 7 }
	p.ghost = false
	function p:getName() return players[self.guid] and players[self.guid].name or "?" end
	function p:getPosition() return { x = self.pos.x, y = self.pos.y, z = self.pos.z } end
	function p:isInGhostMode() return self.ghost end
	function p:setGhostMode(v) self.ghost = v end
	function p:getClosestFreePosition(pos) return { x = pos.x + 1, y = pos.y, z = pos.z } end
	function p:teleportTo(pos) self.pos = { x = pos.x, y = pos.y, z = pos.z } end
	function p:isPlayer() return true end
	function p:isMonster() return false end
	function p:getHealth() return 300 end
	function p:getMaxHealth() return 400 end
	function p:getMana() return 50 end
	function p:getMaxMana() return 200 end
	function p:getTarget() return self.target end
	function p:getSlotItem(slot)
		if slot == 1 then return item(3351, "steel helmet", 1) end
		if slot == 3 then return item(2854, "backpack", 1, { item(236, "strong health potion", 40), item(236, "strong health potion", 25), item(3031, "gold coin", 100) }) end
		return nil
	end
	return p
end
local online = { [10] = mkPlayer(10, true, true) }

-- mapa imitado: parede na coluna x = 103, campo de fogo em (101, 200), nada abaixo de y = 204
CONST_PROP_BLOCKSOLID = 3
function Tile(x, y, z)
	if y > 204 then return nil end
	return {
		getGround = function() return true end,
		hasProperty = function(_, prop) return prop == CONST_PROP_BLOCKSOLID and x == 103 end,
		getFieldItem = function() return (x == 101 and y == 200) and { getName = function() return "fire field" end } or nil end,
	}
end
local function mkMonster(id, name, x, y, hp)
	return { getId = function() return id end, getName = function() return name end, isPlayer = function() return false end,
		isMonster = function() return true end, getPosition = function() return { x = x, y = y, z = 7 } end,
		getHealth = function() return hp end, getMaxHealth = function() return 100 end }
end
local spectators = {}
function Player(id) return online[id] end
local offlineLoads = 0
Game = { getSpectators = function() return spectators end, getOfflinePlayer = function(id) offlineLoads = offlineLoads + 1; return players[id] and not online[id] and mkPlayer(id, false, false) or nil end }
function Spell(words) return { group = function() return words:find("^exura") and 2 or 1 end } end

-- bot imitado: mesmas regras básicas do painel
local spells = { exori = 1, ["exori gran"] = 1, ["exori mas"] = 1, exura = 2, ["exura gran"] = 2 }
local potions = { ["health potion"] = true, ["strong health potion"] = true }
local manaPotions = { ["mana potion"] = true }
local Bot = { active = {}, settingsCache = {} }
local defaults = { healRules = "", healAt = 0, healPotion = "", manaAt = 0, manaPotion = "", healSpellAt = 0, healSpell = "",
	attackSpells = "", areaSpell = "", areaMinMonsters = 3, attackRune = "", targets = "", sellList = "", sellMode = "list", refillList = "" }
function Bot.getSettings(player)
	local s = {}
	for k, v in pairs(defaults) do
		local x = KV[player:getGuid()] and KV[player:getGuid()][k]
		if x == nil then x = v end
		s[k] = x
	end
	return s
end
function Bot.cast(player, words) return words ~= "falha" end
Bot.lastStop = {}
local forgot = 0
function Bot.forgetSettings(player) forgot = forgot + 1 end
function Bot.set(player, k, v) kvOf(player:getGuid()):set(k, v); Bot.forgetSettings(player) end
function Bot.split(s) local out = {} for x in (s or ""):gmatch("[^;]+") do out[#out + 1] = x end return out end
function Bot.refillTargets() return {} end
function Bot.sellMode(s) return s.sellMode end
function Bot.parseHealRules(enc)
	local out = {}
	for kind, name, pct, on in (enc or ""):gmatch("([%a]+)=([^=;:]+):(%d+):([01])") do out[#out + 1] = { kind = kind, name = name, pct = tonumber(pct), enabled = on == "1" } end
	return out
end
function Bot.validateHealRules(rules)
	if type(rules) ~= "table" or #rules > 8 then return nil end
	local out = {}
	for i, r in ipairs(rules) do
		if type(r) ~= "table" or type(r.pct) ~= "number" or r.pct < 1 or r.pct > 95 then return nil end
		if not ((r.kind == "spell" and spells[r.name] == 2) or (r.kind == "health" and potions[r.name])) then return nil end
		out[i] = string.format("%s=%s:%d:%d", r.kind, r.name, r.pct, r.enabled and 1 or 0)
	end
	return table.concat(out, ";")
end
local changed = {}
function Bot.onChange(p) changed[#changed + 1] = p:getGuid() end
local Hud = {}
function Hud.apply(player, key, value)
	if key == "healRules" then
		local enc = Bot.validateHealRules(value)
		if not enc then return false, "Regras de cura invalidas (ate 8 regras, 1 a 95%)." end
		Bot.set(player, key, enc)
	elseif key == "healPotion" then
		if value ~= "" and not potions[value] then return false, "Poção desconhecida." end
		Bot.set(player, key, value)
	elseif key == "manaPotion" then
		if value ~= "" and not manaPotions[value] then return false, "Poção desconhecida." end
		Bot.set(player, key, value)
	elseif key == "healAt" or key == "manaAt" or key == "healSpellAt" then
		Bot.set(player, key, math.max(0, math.min(95, math.floor(tonumber(value) or 0))))
	elseif key == "attackSpells" then
		if type(value) ~= "table" or #value > 3 then return false, "Máximo de 3 magias de ataque." end
		for _, w in ipairs(value) do if spells[w] ~= 1 then return false, "Você não consegue usar a magia " .. w .. "." end end
		Bot.set(player, key, table.concat(value, ";"))
	elseif key == "areaSpell" then
		if value ~= "" and spells[value] ~= 1 then return false, "Você não consegue usar essa magia." end
		Bot.set(player, key, value)
	elseif key == "areaMinMonsters" then
		Bot.set(player, key, math.max(1, math.min(8, math.floor(tonumber(value) or 1))))
	elseif key == "attackRune" then
		if value ~= "" and value ~= "sudden death rune" then return false, "Runa desconhecida." end
		Bot.set(player, key, value)
	else
		return false, "Configuração desconhecida."
	end
	return true
end

-- hunt dedicada imitada
local PH = {}
local hunts = { rotworms = { id = "rotworms", name = "Caverna dos Rotworms", minLevel = 8 }, dragons = { id = "dragons", name = "Dragões", minLevel = 100 } }
local diffs = { baixa = { id = "baixa", name = "Baixa" }, media = { id = "media", name = "Média" } }
function PH.chosenName(p) local h = hunts[kvOf(p:getGuid()):get("privateHunt") or ""]; return h and h.name or nil end
function PH.difficulty(p) return diffs[kvOf(p:getGuid()):get("privateDifficulty") or ""] or diffs.baixa end
function PH.setDifficulty(p, id)
	if not p:isVip() then return false, "Dificuldade da hunt dedicada exige VIP ativo." end
	if not diffs[id] then return false, "Dificuldade desconhecida." end
	kvOf(p:getGuid()):set("privateDifficulty", id); Bot.forgetSettings(p); return true
end
function PH.chooseWith(p, id, diff)
	if not p:isVip() then return false, "Hunt dedicada exige VIP ativo." end
	local h = id ~= "public" and hunts[id]
	if id ~= "public" and not h then return false, "Hunt desconhecida." end
	if h and p:getLevel() < h.minLevel then return false, "Voce precisa de nivel " .. h.minLevel .. " para esta hunt." end
	if diff and diff ~= "" and id ~= "public" then local ok, err = PH.setDifficulty(p, diff); if not ok then return false, err end end
	kvOf(p:getGuid()):set("privateHunt", h and h.id or ""); Bot.forgetSettings(p); return true
end

Gerivia.Config = { admin = { enabled = true, expireSeconds = 120, maxPerTick = 20 } }
Gerivia.Bot, Gerivia.BotHud, Gerivia.PrivateHunt = Bot, Hud, PH
Gerivia.BotConfig = { healthPotions = potions, manaPotions = manaPotions, attackRunes = { "sudden death rune" }, healRunes = {}, maxAttackSpells = 3 }
Gerivia.PrivateHuntConfig = { difficulties = { diffs.baixa, diffs.media } }
function Gerivia.privateHuntsForMenu() return { hunts.rotworms, hunts.dragons } end

dofile("data/scripts/gerivia/online_bot_admin.lua")
local E = Gerivia.BotAdmin
local n = 0
local function check(cond, msg) n = n + 1; assert(cond, msg) end
local nextId = 0
local function ask(pid, action, changes, created)
	nextId = nextId + 1
	local r = { id = nextId, player_id = pid, action = action, changes = changes and Gerivia.toJson(changes) or "", requested_by = "thiago", created_at = created or os.time(), status = "pending" }
	requests[#requests + 1] = r
	return r
end

-- 1. ler: grava o retrato e devolve antes = depois, com as listas para o site
KV[10] = { healRules = "spell=exura:70:1;health=health potion:40:1", attackSpells = "exori", privateHunt = "rotworms", privateDifficulty = "media" }
local r = ask(10, "read")
E.poll()
check(r.status == "done" and r.message:find("no jogo"), "ler online: " .. tostring(r.message))
local s = snapshots[10]
check(s and #s.healRules == 2 and s.healRules[1].name == "exura" and s.healRules[1].pct == 70, "retrato com as regras de cura")
check(s.privateHunt == "rotworms" and s.privateHuntName == "Caverna dos Rotworms" and s.privateDifficulty == "media", "retrato com hunt e dificuldade")
check(#s.options.attackSpells == 2 and s.options.healSpells[1] == "exura" and #s.options.hunts == 2, "retrato com as opções do personagem")
check(r.before == r.after, "ler: antes = depois")
check(s.items and s.items.equipment[2].slot == "backpack" and s.items.equipment[1].name == "steel helmet", "itens equipados com nome")
check(#s.items.backpack == 2 and s.items.backpack[2].name == "strong health potion" and s.items.backpack[2].count == 65, "mochila somada por item")

-- 2. editar online: aplica, avisa o jogador, atualiza o painel e o retrato; antes e depois no pedido
r = ask(10, "edit", { healRules = { { kind = "spell", name = "exura gran", pct = 80, enabled = true }, { kind = "spell", name = "exura", pct = 55, enabled = true }, { kind = "health", name = "strong health potion", pct = 35, enabled = true } },
	attackSpells = { "exori gran", "exori" }, areaSpell = "exori mas", areaMinMonsters = 4 })
E.poll()
check(r.status == "done", "editar online: " .. tostring(r.message))
check(KV[10].healRules == "spell=exura gran:80:1;spell=exura:55:1;health=strong health potion:35:1", "cura em camadas gravada: " .. tostring(KV[10].healRules))
check(KV[10].attackSpells == "exori gran;exori" and KV[10].areaSpell == "exori mas" and KV[10].areaMinMonsters == 4, "ataques e área gravados")
check(msgs[#msgs]:find("equipe ajustou"), "jogador online é avisado")
check(changed[#changed] == 10, "painel do bot do jogador atualizado")
check(#snapshots[10].healRules == 3 and snapshots[10].areaSpell == "exori mas", "retrato regravado depois")
local before, after = Gerivia.fromJson(r.before:gsub("''", "'")), Gerivia.fromJson(r.after:gsub("''", "'"))
check(#before.healRules == 2 and #after.healRules == 3, "pedido guarda antes e depois")

-- 3. tudo ou nada: uma opção recusada desfaz as que já tinham entrado
local saved = KV[10].healRules
r = ask(10, "edit", { healRules = { { kind = "spell", name = "exura", pct = 60, enabled = true } }, attackRune = "rune inventada" })
E.poll()
check(r.status == "failed" and r.message:find("attackRune") and r.message:find("Runa desconhecida"), "recusa com o motivo: " .. tostring(r.message))
check(KV[10].healRules == saved, "cura volta ao que era quando outra opção é recusada")
r = ask(10, "edit", { healRules = { { kind = "spell", name = "exura", pct = 99, enabled = true } } })
E.poll()
check(r.status == "failed" and r.message:find("1 a 95"), "mesma validação do painel (% de cura)")
r = ask(10, "edit", { soul = 200 })
E.poll()
check(r.status == "failed" and r.message:find("não muda"), "chave fora da lista é recusada")
r = ask(10, "edit", {})
E.poll()
check(r.status == "failed" and r.message:find("sem mudanças"), "pedido vazio")

-- erro no meio da aplicação (script quebrado) também desfaz
local realChoose = PH.chooseWith
PH.chooseWith = function() error("sala sem spawns") end
saved = KV[10].healRules
r = ask(10, "edit", { healRules = { { kind = "spell", name = "exura", pct = 50, enabled = true } }, privateHunt = "dragons" })
E.poll()
PH.chooseWith = realChoose
check(r.status == "failed" and r.message:find("Nada mudou") and KV[10].healRules == saved, "erro no meio desfaz: " .. tostring(r.message))
check(logs[#logs]:find("sala sem spawns"), "erro no meio vai para o log")

-- 4. hunt: com o bot ligado não troca (teleportaria); dificuldade troca
Bot.active[1010] = { guid = 10 }
r = ask(10, "edit", { privateHunt = "dragons" })
E.poll()
check(r.status == "failed" and r.message:find("bot está ligado"), "não troca de hunt com o bot ligado")
check(KV[10].privateHunt == "rotworms", "hunt continua a mesma")
r = ask(10, "edit", { privateHunt = "rotworms", privateDifficulty = "baixa" })
E.poll()
check(r.status == "done" and KV[10].privateDifficulty == "baixa", "mesma hunt + dificuldade passa com o bot ligado")
Bot.active[1010] = nil
r = ask(10, "edit", { privateHunt = "dragons" })
E.poll()
check(r.status == "failed" and r.message:find("nivel 100"), "nível mínimo da hunt: " .. tostring(r.message))
r = ask(10, "edit", { privateHunt = "public", healPotion = "health potion" })
E.poll()
check(r.status == "done" and KV[10].privateHunt == "" and KV[10].healPotion == "health potion", "volta ao mapa aberto")
r = ask(10, "edit", { healPotion = "", privateDifficulty = "nenhuma" })
E.poll()
check(r.status == "failed" and KV[10].healPotion == "health potion", "dificuldade recusada desfaz a poção")

-- 5. fora do jogo: carrega o personagem, aplica e não manda mensagem
local nmsgs = #msgs
r = ask(11, "edit", { manaPotion = "mana potion", manaAt = 40 })
E.poll()
check(r.status == "done" and r.message:find("fora do jogo"), "editar fora do jogo: " .. tostring(r.message))
check(KV[11].manaPotion == "mana potion" and KV[11].manaAt == 40, "KV do personagem fora do jogo")
check(#msgs == nmsgs, "ninguém é avisado fora do jogo")
check(snapshots[11] and snapshots[11].manaPotion == "mana potion" and snapshots[11].vip == false, "retrato de quem está fora do jogo")
r = ask(11, "edit", { privateDifficulty = "media" })
E.poll()
check(r.status == "failed" and r.message:find("VIP"), "sem VIP não escolhe dificuldade")

-- 6. apagado, inexistente, expirado, quebrado
r = ask(12, "read")
E.poll()
check(r.status == "failed" and r.message:find("não encontrado"), "personagem apagado")
r = ask(99, "read")
E.poll()
check(r.status == "failed", "personagem inexistente")
r = ask(10, "edit", { healAt = 50 }, os.time() - 500)
E.poll()
check(r.status == "failed" and r.message:find("demorou"), "pedido velho expira")
check(KV[10].healAt == nil, "pedido expirado não muda nada")
r = ask(10, "edit")
r.changes = "{quebrado"
E.poll()
check(r.status == "failed" and r.message:find("ilegíveis"), "JSON inválido")
local realHandle = E.handle
E.handle = function() error("boom") end
r = ask(10, "read")
E.poll()
E.handle = realHandle
check(r.status == "failed" and r.message:find("instantes") and #logs > 0, "erro no script vira recusa e log")

-- 7. retrato depois de qualquer mudança com o jogo ligado (painel, !bot, menu)
E.hook()
local wrapped = Bot.forgetSettings
E.hook()
check(Bot.forgetSettings == wrapped, "gancho entra uma vez só")
snapshots[10] = nil
Bot.set(online[10], "attackRune", "sudden death rune")
check(E.dirty[10], "mudança marca o personagem")
check(E.flushDirty() == 1 and snapshots[10].attackRune == "sudden death rune", "retrato regravado no próximo ciclo")
check(not E.dirty[10] and E.flushDirty() == 0, "sem mudança, sem gravação")
Bot.set(mkPlayer(11, false, false), "attackRune", "")
check(E.flushDirty() == 0, "fora do jogo não regrava no ciclo (o pedido já grava)")
local reloaded = function() end
Bot.forgetSettings = reloaded
E.hook()
check(Bot.forgetSettings ~= reloaded, "gancho volta depois de /reload")


-- 8. observar no jogo: GM invisível ao lado do jogador
r = ask(10, "observe", { gm = 20 })
E.poll()
check(r.status == "failed" and r.message:find("Entre com o GOD Gerivia"), "GM fora do jogo: " .. tostring(r.message))
online[20] = mkPlayer(20, true, true)
online[20].pos = { x = 500, y = 500, z = 6 }
r = ask(10, "observe", { gm = 21 })
E.poll()
check(r.status == "failed" and r.message:find("não é de GM"), "personagem sem grupo de GM é recusado")
r = ask(11, "observe", { gm = 20 })
E.poll()
check(r.status == "failed" and r.message:find("Bia não está no jogo"), "jogador fora do jogo: " .. tostring(r.message))
r = ask(10, "observe", { gm = 20 })
E.poll()
local gm = online[20]
check(r.status == "done" and gm.ghost and gm.pos.x == 101 and gm.pos.y == 200 and gm.pos.z == 7, "GM invisível ao lado: " .. tostring(r.message))
check(msgs[#msgs]:find("^20:.*Observando Ana"), "GM recebe o aviso")
r = ask(20, "observe", { gm = 20 })
E.poll()
check(r.status == "failed" and r.message:find("próprio GM"), "não observa a si mesmo")

-- 9. visão ao vivo: só de quem a equipe está olhando, com mapa, campos, monstros, alvo e bot
E.hookCast()
local wrappedCast = Bot.cast
E.hookCast()
check(Bot.cast == wrappedCast, "gancho da magia entra uma vez só")
Bot.cast(online[10], "exori gran")
Bot.cast(online[10], "falha")
check(E.lastSpell[1010] and E.lastSpell[1010].words == "exori gran", "guarda a última magia que deu certo")
check(E.watch() == 0, "ninguém olhando: não grava nada")
local m1, m2 = mkMonster(5001, "Rotworm", 102, 199, 40), mkMonster(5002, "Carrion Worm", 100, 203, 100)
spectators = { online[10], online[20], m1, m2, mkMonster(5003, "Andar de cima", 101, 201, 100) }
spectators[5].getPosition = function() return { x = 101, y = 201, z = 6 } end
online[10].target = m1
Bot.active[1010] = { mode = "attack" }
Bot.lastStop[1010] = "sem poção"
watching[10] = { until_at = os.time() + 60 }
watching[11] = { until_at = os.time() + 60 }
watching[12] = { until_at = os.time() - 5 }
check(E.watch() == 2, "grava só quem está sendo olhado e no prazo")
local v = watching[10].data
check(v and v.w == 15 and v.h == 11 and #v.tiles == 11 and #v.tiles[1] == 15, "mapinha 15x11")
check(v.tiles[6]:sub(8, 8) == "." and v.tiles[6]:sub(11, 11) == "#", "chão andável e parede")
check(v.tiles[11] == string.rep(" ", 15), "sem chão fica vazio")
check(#v.fields == 1 and v.fields[1].kind == "fire" and v.fields[1].x == 1 and v.fields[1].y == 0, "campo de fogo")
check(#v.creatures == 2 and v.creatures[1].name == "Rotworm" and v.creatures[1].hp == 40 and v.creatures[1].x == 2 and v.creatures[1].y == -1, "monstros com vida, sem o GM invisível nem outro andar")
check(v.target == 5001 and v.bot and v.mode == "attack" and v.hp == 75 and v.mana == 25, "alvo, modo do bot, vida e mana")
check(v.lastSpell == "exori gran" and v.lastStop == "sem poção", "última magia e último motivo de parada")
check(watching[11].data and watching[11].data.offline, "fora do jogo: marca offline")
check(not watching[12].data, "prazo vencido não grava")

print(string.format("bot_admin_mock: %d verificações ok", n))
