-- Gerivia: hunt idle offline.
--   !idle                 lista as áreas com estimativa para 8 h
--   !idle status          mostra a hunt ativa (não deveria existir com o char online)
--   !idle <área>, <horas> inicia a hunt e desloga o personagem
-- O resultado é calculado no próximo login (ver evento GeriviaIdleLogin abaixo).

-- janela só de leitura (lib/gerivia_text.lua manda em Latin-1 para o cliente não abrir "Editar texto")
local function showReadOnlyText(p, text)
	if Gerivia.Text and Gerivia.Text.show then
		return Gerivia.Text.show(p, 2160, text)
	end
	return p:showTextDialog(2160, text)
end
local function cfg()
	return Gerivia.Config.idle
end

-- Rate de XP do servidor (stages de data/stages.lua). O addExperience do Lua
-- não passa pelo onGainExperience, então o multiplicador entra no cálculo.
local function xpRate(player)
	if player and player.getFinalBaseRateExperience then
		return player:getFinalBaseRateExperience() or 1
	end
	return 1
end

local function activeHunt(guid)
	local resultId = db.storeQuery("SELECT * FROM `idle_hunts` WHERE `player_id` = " .. guid .. " AND `status` = 'active' LIMIT 1")
	if not resultId then
		return nil
	end
	local row = {
		id = Result.getNumber(resultId, "id"),
		areaId = Result.getString(resultId, "area_id"),
		startedAt = Result.getNumber(resultId, "started_at"),
		maxSeconds = Result.getNumber(resultId, "max_seconds"),
		suppliesCost = Result.getNumber(resultId, "supplies_cost"),
		seed = Result.getNumber(resultId, "rng_seed"),
		snapshot = Result.getString(resultId, "snapshot"),
	}
	Result.free(resultId)
	return row
end

-- Outras contas (fora a do personagem) com hunt idle ativa neste IP.
-- IP de rede interna (o Canary guarda o 1º byte no byte baixo). 11/12: todo jogador do navegador chega
-- pela ponte WebSocket (172.19.x.x no Docker), então o limite por IP valia para o servidor inteiro:
-- só 2 contas em hunt idle ao mesmo tempo. IP interno não conta; o limite por conta continua.
function Gerivia.isInternalIp(ip)
	ip = tonumber(ip) or 0
	local a, b = ip % 256, math.floor(ip / 256) % 256
	return a == 10 or a == 127 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)
end

local function countActiveByIp(ip, exceptAccountId)
	if ip == 0 or Gerivia.isInternalIp(ip) then
		return 0
	end
	local count = 0
	local resultId = db.storeQuery("SELECT COUNT(DISTINCT `account_id`) AS `c` FROM `idle_hunts` WHERE `ip` = " .. ip .. " AND `status` = 'active' AND `account_id` <> " .. (exceptAccountId or 0))
	if resultId then
		count = Result.getNumber(resultId, "c")
		Result.free(resultId)
	end
	return count
end

local function countActiveByAccount(accountId)
	local count = 0
	local resultId = db.storeQuery("SELECT COUNT(*) AS `c` FROM `idle_hunts` WHERE `account_id` = " .. accountId .. " AND `status` = 'active'")
	if resultId then
		count = Result.getNumber(resultId, "c")
		Result.free(resultId)
	end
	return count
end

-- Quantos personagens da conta podem estar em hunt idle ao mesmo tempo.
local function accountLimit(player)
	local c = cfg()
	if player:isVip() then
		return c.vipMaxActivePerAccount or c.maxActivePerAccount or 1 -- 0 = sem limite
	end
	return c.maxActivePerAccount or 1
end

local function snapshotOf(player)
	return {
		level = player:getLevel(),
		gear = Gerivia.gearScore(player),
		stamina = player:getStamina(),
		vip = player:isVip(),
		newbie = Gerivia.isNewbie(player),
		-- boost "Hunt idle turbinada" ativado no !menu > Boosts (0 = nenhum)
		boost = Gerivia.Boosts and Gerivia.Boosts.idlePending(player) or 0,
	}
end

-- Venda do loot na hunt idle (13/12, pedido do Thiago): VIP escolhe antes de começar, no passo
-- de loot do assistente, o que vende e o que vai para o DP. A escolha é a mesma do loot do bot
-- (vender tudo menos as exceções, ou só a lista). Quem não é VIP: tudo vai para o DP, como antes.
local function canSellIdle(player)
	local bc = Gerivia.BotConfig or {}
	local Bot = Gerivia.Bot
	return player:isVip() and (bc.vip or {}).autoSell and Bot and Bot.sellWants and Bot.sellPriceByName and true or false
end

-- { [nome] = preço } dos itens desta área que vão ser vendidos com a escolha de agora.
local function sellChoice(player, area)
	local out = {}
	if not canSellIdle(player) then
		return out
	end
	local Bot = Gerivia.Bot
	local s = Bot.getSettings(player)
	local wants = Bot.sellWants(s)
	for _, l in ipairs(area.loot or {}) do
		local name = tostring(l.name):lower()
		local price = Bot.sellPriceByName(name)
		if price and wants(name) then
			out[name] = price
		end
	end
	return out
end

local function listAreas(player)
	local snap = snapshotOf(player)
	local lines = { "Áreas de hunt idle (estimativa para 8 h):" }
	for _, area in ipairs(Gerivia.IdleAreas) do
		if player:getLevel() < area.minLevel then
			lines[#lines + 1] = string.format("- %s [%s]: bloqueada até o nível %d", area.name, area.id, area.minLevel)
		else
			local e = Gerivia.IdleCalc.estimate(area, snap, 8, Gerivia.Config, xpRate(player))
			lines[#lines + 1] = string.format("- %s [%s]: eficiência %d%%, ~%d XP, ~%d gp, supplies %d gp%s", area.name, area.id, math.floor(e.efficiency * 100), e.xp, e.gold, e.suppliesCost, e.risky and " (risco de recuo)" or "")
		end
	end
	lines[#lines + 1] = "Use: !idle <área>, <horas>   ex.: !idle bosque, 8"
	showReadOnlyText(player, table.concat(lines, "\n"))
end

-- Confere se o personagem pode partir agora. Retorna area, horas e custo, ou nil e o motivo.
-- opts.remote: pedido do site com o personagem fora do jogo (sem zona protegida; opts.ip = último IP).
local function checkStart(player, areaId, hours, opts)
	opts = opts or {}
	local c = cfg()
	local area = Gerivia.getIdleArea(areaId)
	if not area then
		return nil, "Área desconhecida. Veja as áreas no painel Gerivia, em Hunts idle."
	end
	if player:getLevel() < math.max(c.minLevel, area.minLevel) then
		return nil, "Você precisa de nível " .. math.max(c.minLevel, area.minLevel) .. " para esta área."
	end
	local maxHours = player:isVip() and c.vipMaxSessionHours or c.maxSessionHours
	hours = math.floor(tonumber(hours) or 0)
	if hours < 1 or hours > maxHours then
		return nil, "Escolha entre 1 e " .. maxHours .. " horas."
	end
	-- opts.auto: o celular saiu do app (connection_guard.lua). Vale fora da zona protegida, mas
	-- nunca em combate.
	if opts.auto and player:getCondition(CONDITION_INFIGHT, CONDITIONID_DEFAULT) then
		return nil, "Em combate."
	end
	if not opts.remote and not opts.auto and (not player:getTile():hasFlag(TILESTATE_PROTECTIONZONE) or player:isPzLocked()) then
		return nil, "Você precisa estar em zona protegida e sem combate recente."
	end
	if activeHunt(player:getGuid()) then
		return nil, "Este personagem já está em hunt idle."
	end
	local limit = accountLimit(player)
	if limit > 0 and countActiveByAccount(player:getAccountId()) >= limit then
		if limit == 1 then
			return nil, "Esta conta já tem um personagem em hunt idle."
		end
		return nil, "Esta conta já tem " .. limit .. " personagens em hunt idle."
	end
	if countActiveByIp(opts.ip or player:getIp(), player:getAccountId()) + 1 > c.maxActiveHuntsPerIp then
		return nil, "Limite de hunts idle simultâneas para esta conexão atingido."
	end
	if player:getStamina() < 60 then
		return nil, "Você precisa de pelo menos 1 hora de stamina."
	end
	local cost = area.suppliesPerHour * hours
	if player:getMoney() + player:getBankBalance() < cost then
		return nil, "Você precisa de " .. cost .. " gp (mochila ou banco) para os supplies."
	end
	return area, hours, cost
end

-- group (opcional): { id, xp, loot } da hunt em grupo.
-- opts.remote: pedido do site com o personagem fora do jogo (quem chama salva o personagem).
-- Devolve true, ou false e o motivo.
local function startHunt(player, areaId, hours, group, opts)
	opts = opts or {}
	local area, h, cost = checkStart(player, areaId, hours, opts)
	if not area then
		if not opts.remote then
			player:sendCancelMessage(h)
		end
		return false, h
	end
	hours = h
	if not player:removeMoneyBank(cost) then
		local why = "Você precisa de " .. cost .. " gp (mochila ou banco) para os supplies."
		if not opts.remote then
			player:sendCancelMessage(why)
		end
		return false, why
	end

	local snap = snapshotOf(player)
	-- o que vende fica gravado na saída (mudar a escolha depois não muda esta hunt)
	-- o snapshot é "chave=valor;..." plano: vai como "nome:preço|nome:preço"
	local sellParts = {}
	for name, price in pairs(sellChoice(player, area)) do
		sellParts[#sellParts + 1] = name:gsub("[|:;=]", "") .. ":" .. math.floor(price)
	end
	if #sellParts > 0 then
		table.sort(sellParts)
		snap.sell = table.concat(sellParts, "|")
	end
	if opts.auto then
		snap.auto = 1 -- entrou sozinho quando o celular saiu do app
	end
	if group then
		snap.groupId = group.id
		snap.groupXp = group.xp
		snap.groupLoot = group.loot
	end
	local seed = math.random(1, 2147483646)
	db.query(string.format("INSERT INTO `idle_hunts` (`player_id`, `account_id`, `area_id`, `started_at`, `max_seconds`, `supplies_cost`, `rng_seed`, `ip`, `snapshot`) VALUES (%d, %d, %s, %d, %d, %d, %d, %d, %s)", player:getGuid(), player:getAccountId(), db.escapeString(area.id), os.time(), hours * 3600, cost, seed, opts.ip or player:getIp(), db.escapeString(Gerivia.encodeSnapshot(snap))))
	logger.info("[GeriviaIdle] {} iniciou {} por {}h (custo {}){}{}", player:getName(), area.id, hours, cost, group and (" em grupo " .. group.id) or "", opts.remote and " pelo site" or "")
	if (snap.boost or 0) > 0 then
		Gerivia.Boosts.setIdlePending(player, 0) -- o boost vai junto com esta hunt
		if not opts.remote then
			player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Hunt idle turbinada: +%d%% de XP, ouro e itens nesta hunt.", snap.boost))
		end
	end
	if opts.remote then
		return true, string.format("%s partiu para %s por até %d h (supplies %d gp).", player:getName(), area.name, hours, cost)
	end

	if group then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Seu grupo parte para %s por até %d h, com +%d%% de XP e +%d%% de loot. Até logo!", area.name, hours, group.xp, group.loot))
	else
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Você parte para %s por até %d h. Até logo!", area.name, hours))
	end
	local pid = player:getId()
	-- saída de propósito: o cliente web não deve reconectar (senão cancela a hunt)
	if Gerivia.BotHud and Gerivia.BotHud.send then
		-- 09/12: e vai para o app do site, onde o jogador acompanha a hunt (sem o app: só não reconecta)
		local notice = Gerivia.Training and Gerivia.Training.leaveNotice and Gerivia.Training.leaveNotice(opts.auto and "idle_auto" or "idle") or { t = "noreconnect" }
		pcall(Gerivia.BotHud.send, player, notice)
	end
	addEvent(function()
		local p = Player(pid)
		if p then
			p:remove()
		end
	end, 1500)
	return true
end

Gerivia.Idle = {
	start = startHunt,
	check = checkStart,
	snapshot = snapshotOf,
	sellChoice = sellChoice,
	canSell = canSellIdle,
	activeHunt = activeHunt,
	listText = listAreas,
	xpRate = xpRate,
}

local talk = TalkAction("!idle")

function talk.onSay(player, words, param)
	if not cfg().enabled then
		return true
	end
	param = (param or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if param == "" then
		if Gerivia.Menu then
			Gerivia.Menu.idle(player)
		else
			listAreas(player)
		end
		return true
	end
	if param == "lista" then
		listAreas(player)
		return true
	end
	if param == "status" then
		local row = activeHunt(player:getGuid())
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, row and ("Hunt ativa em " .. row.areaId) or "Nenhuma hunt idle ativa.")
		return true
	end
	local areaId, hours = param:match("^([%w_]+)%s*,%s*(%d+)$")
	if not areaId then
		player:sendCancelMessage("Use: !idle <área>, <horas>")
		return true
	end
	startHunt(player, areaId, hours)
	return true
end

talk:separator(" ")
talk:groupType("normal")
talk:register()

-- Entrega -------------------------------------------------------------------

local function decodeSell(str)
	if type(str) ~= "string" or str == "" then
		return nil
	end
	local out = {}
	for name, price in str:gmatch("([^|:]+):(%d+)") do
		out[name] = tonumber(price)
	end
	return next(out) and out or nil
end

local function deliverItems(player, items, sell)
	local inbox = player:getInbox()
	local goldFromMissing = 0
	local delivered, list = {}, {}
	local sold = { count = 0, gold = 0 }
	for _, it in ipairs(items) do
		local price = sell and tonumber(sell[tostring(it.name):lower()])
		if price and price > 0 then
			-- VIP marcou para vender: vira ouro no banco pelo preço do NPC (o mesmo do bot)
			sold.count = sold.count + it.count
			sold.gold = sold.gold + it.count * price
			goto continue
		end
		-- áreas geradas guardam o id (nomes repetidos: ItemType(nome) pode dar o decorativo)
		local itemType = it.id and ItemType(it.id) or ItemType(it.name)
		local id = itemType and itemType:getId() or 0
		-- Item inexistente ou que não pode ser carregado (ex.: "wheat" do mapa) vira ouro.
		if id == 0 or not inbox or not itemType:isPickupable() then
			goldFromMissing = goldFromMissing + it.count * it.value
		else
			local left = it.count
			while left > 0 do
				local n = itemType:isStackable() and math.min(100, left) or 1
				if not inbox:addItem(id, n, INDEX_WHEREEVER, FLAG_NOLIMIT) then
					break
				end
				left = left - n
			end
			-- O que não coube/não entrou também é pago em ouro, nada se perde.
			goldFromMissing = goldFromMissing + left * it.value
			if left < it.count then
				delivered[#delivered + 1] = string.format("%dx %s", it.count - left, it.name)
				list[#list + 1] = { id = itemType.getClientId and itemType:getClientId() or id, name = it.name, count = it.count - left }
			end
		end
		::continue::
	end
	return goldFromMissing, delivered, list, sold
end

local function finish(row, status, result)
	db.query(string.format("UPDATE `idle_hunts` SET `status` = %s, `finished_at` = %d, `result` = %s WHERE `id` = %d", db.escapeString(status), os.time(), db.escapeString(Gerivia.toJson(result)), row.id))
end

-- Calcula e entrega o resultado da hunt ativa. Usado no login e no resgate pelo site.
-- opts.offline: personagem fora do jogo (stamina gravada direto; quem chama salva).
-- Devolve a lista de mensagens (a primeira é o resumo) e o status ('done' ou 'cancelled').
local function deliver(player, row, opts)
	opts = opts or {}
	local c = cfg()
	local area = Gerivia.getIdleArea(row.areaId)
	local elapsed = os.time() - row.startedAt
	local msgs = {}

	if not area or elapsed < c.minMinutes * 60 then
		player:setBankBalance(player:getBankBalance() + row.suppliesCost)
		finish(row, "cancelled", { reason = area and "too_short" or "unknown_area", refund = row.suppliesCost })
		msgs[1] = "Hunt idle cancelada (menos de " .. c.minMinutes .. " minutos). Supplies devolvidos ao banco."
		local boost = tonumber(Gerivia.decodeSnapshot(row.snapshot).boost) or 0
		if boost > 0 and Gerivia.Boosts then
			Gerivia.Boosts.setIdlePending(player, boost) -- devolve o boost para a próxima hunt
		end
		return msgs, "cancelled"
	end

	local snap = Gerivia.decodeSnapshot(row.snapshot)
	local windows = Gerivia.Events and Gerivia.Events.windowsBetween and Gerivia.Events.windowsBetween(row.startedAt, row.startedAt + math.min(elapsed, row.maxSeconds)) or nil
	local res = Gerivia.IdleCalc.simulate({
		startedAt = row.startedAt,
		eventWindows = windows,
		area = area,
		snapshot = snap,
		elapsed = elapsed,
		maxSeconds = row.maxSeconds,
		seed = row.seed,
		config = Gerivia.Config,
		xpRate = xpRate(player),
	})

	local goldFromMissing, delivered, itemList, sold = deliverItems(player, res.items, decodeSell(snap.sell))
	res.goldFromMissingItems = goldFromMissing
	res.soldItems, res.soldGold = sold.count, sold.gold
	goldFromMissing = goldFromMissing + sold.gold -- entra no ouro do banco e no resumo
	player:addExperience(res.xp, true)
	player:setBankBalance(player:getBankBalance() + res.gold + res.suppliesRefund + goldFromMissing)

	-- Stamina: sem regeneração offline durante a hunt.
	local finalStamina = math.max(0, (snap.stamina or 0) - res.staminaUsed)
	if opts.offline then
		player:setStamina(finalStamina)
	else
		-- Aplicado depois dos outros eventos de login (o RegenerateStamina do Canary também roda no login).
		local pid = player:getId()
		addEvent(function()
			local p = Player(pid)
			if p then
				p:setStamina(finalStamina)
			end
		end, 100)
	end

	finish(row, "done", res)

	local msg = string.format("Hunt idle em %s: %s caçando%s, %d criaturas, +%d XP, +%d gp no banco, %d gp de supplies devolvidos.", area.name, Gerivia.formatDuration(res.seconds), res.retreated and " (recuou cedo)" or "", res.kills, res.xp, res.gold + goldFromMissing, res.suppliesRefund)
	if (res.boost or 0) > 0 then
		msg = msg .. string.format(" Hunt turbinada: +%d%% incluído.", res.boost)
	end
	if (tonumber(snap.auto) or 0) > 0 then
		msg = "Seu celular saiu do jogo e o personagem foi para a hunt idle. " .. msg
	end
	msgs[1] = msg
	-- resumo para a janela da volta (ver loginEvent)
	local lines = {
		"Resumo da hunt idle",
		"",
		"Área: " .. area.name,
		"Tempo caçando: " .. Gerivia.formatDuration(res.seconds) .. (res.retreated and " (recuou cedo)" or ""),
		"Criaturas: " .. res.kills,
		"Experiência: +" .. res.xp,
		"Ouro no banco: +" .. (res.gold + goldFromMissing) .. " gp",
		"Supplies devolvidos: " .. res.suppliesRefund .. " gp",
	}
	if (res.boost or 0) > 0 then
		lines[#lines + 1] = string.format("Hunt turbinada: +%d%%", res.boost)
	end
	if sold.count > 0 then
		lines[#lines + 1] = string.format("Itens vendidos: %d por %d gp (já no ouro acima)", sold.count, sold.gold)
	end
	if #delivered > 0 then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Itens no inbox: " .. table.concat(delivered, ", ")
	end
	if (tonumber(snap.auto) or 0) > 0 then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "O personagem entrou sozinho na hunt idle porque o celular saiu do jogo."
	end
	msgs.summary = table.concat(lines, "\n")
	-- a mesma coisa em campos, para a janela de resumo do cliente ({"t":"summary"})
	local auto = (tonumber(snap.auto) or 0) > 0
	msgs.summaryData = {
		kind = "idle",
		title = "Resumo da hunt idle",
		area = area.name,
		areaId = area.id,
		seconds = res.seconds,
		minutes = math.floor(res.seconds / 60),
		xp = res.xp,
		gold = res.gold + goldFromMissing,
		creatures = res.kills,
		supplies = res.suppliesRefund,
		xpHour = res.seconds > 0 and math.floor(res.xp * 3600 / res.seconds) or 0,
		boost = (res.boost or 0) > 0 and res.boost or nil,
		retreated = res.retreated and true or nil,
		items = #itemList > 0 and itemList or nil,
		itemsWhere = #itemList > 0 and "Os itens estão no inbox do depot." or nil,
		sold = sold.count > 0 and { count = sold.count, gold = sold.gold } or nil,
		reason = auto and "O personagem entrou sozinho na hunt idle porque o celular saiu do jogo." or nil,
	}
	local extras = {}
	if (res.groupXpPercent or 0) > 0 then
		extras[#extras + 1] = string.format("grupo +%d%% XP e +%d%% loot", res.groupXpPercent, res.groupLootPercent or 0)
	end
	if (res.eventSeconds or 0) > 0 then
		extras[#extras + 1] = string.format("evento durante %s (média +%d%% XP, +%d%% loot)", Gerivia.formatDuration(res.eventSeconds), res.eventXpPercent, res.eventLootPercent)
	end
	if #extras > 0 then
		msgs[#msgs + 1] = "Bônus da hunt: " .. table.concat(extras, "; ") .. "."
	end
	if #delivered > 0 then
		msgs[#msgs + 1] = "Itens no inbox: " .. table.concat(delivered, ", ")
	end
	return msgs, "done"
end

Gerivia.Idle.deliver = deliver

local loginEvent = CreatureEvent("GeriviaIdleLogin")

function loginEvent.onLogin(player)
	local row = activeHunt(player:getGuid())
	if not row then
		return true
	end
	local msgs, status = deliver(player, row)
	-- a hunt já está "done" no banco: salva logo o personagem com a XP, o gold e os itens
	-- (se o servidor caísse antes do próximo save, o resultado da hunt se perdia)
	if status == "done" and player.save then
		player:save()
	end
	for _, m in ipairs(msgs) do
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, m)
	end
	-- janela com o resumo, depois que o cliente terminou de entrar
	if msgs.summary then
		if Gerivia.Summary and msgs.summaryData then
			Gerivia.Summary.show(player, msgs.summaryData, msgs.summary)
		else
			local pid, text = player:getId(), msgs.summary
			addEvent(function()
				local p = Player(pid)
				if p then
					showReadOnlyText(p, text)
				end
			end, 2500)
		end
	end
	return true
end

loginEvent:register()

-- 09/12: as hunts do bot viram áreas idle quando os monstros já carregaram
if GlobalEvent then
	local idleAreasStartup = GlobalEvent("GeriviaIdleAreasStartup")
	function idleAreasStartup.onStartup()
		Gerivia.ensureIdleAreas()
		return true
	end
	idleAreasStartup:register()
end
