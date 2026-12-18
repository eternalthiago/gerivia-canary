-- Gerivia: menus (janelas do cliente) para a hunt idle e o bot.
-- !menu abre o menu principal; !idle e !bot sem parâmetros abrem o menu de cada um.
-- Usa o ModalWindow de data/libs/functions/modal_window_helper.lua.

Gerivia = Gerivia or {}
Gerivia.Menu = Gerivia.Menu or {}
local Menu = Gerivia.Menu

local SPELLGROUP_ATTACK, SPELLGROUP_HEALING = 1, 2
local PERCENTS = { 90, 80, 70, 60, 50, 40, 30 }
local REFILL_AMOUNTS = { 0, 25, 50, 100, 200, 500 }

local function fmt(n)
	n = math.floor(n or 0)
	local s = tostring(n)
	local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
	return (out:gsub("^%.", ""))
end

-- Janela com escolhas; onPick(choiceIndex) roda quando o jogador confirma.
-- buttons: lista de { name, fn(choiceIndex) }; o primeiro é o Enter e o último o Esc.
local function window(player, title, message, choices, buttons)
	local w = ModalWindow({ title = title, message = message })
	for _, text in ipairs(choices or {}) do
		w:addChoice(text)
	end
	for _, b in ipairs(buttons) do
		w:addButton(b[1], function(p, button, choice)
			return b[2](p, choice and choice.id)
		end)
	end
	w:setDefaultEnterButton(1)
	w:setDefaultEscapeButton(#buttons)
	w:sendToPlayer(player)
	return w
end

local function close() end

Menu.window = window
Menu.fmt = fmt

-- Menu principal ---------------------------------------------------------------

function Menu.main(player)
	local Tu = Gerivia.Tutorial
	if Tu and Tu.mark then
		Tu.mark(player, "menu")
	end
	local items = {
		{ "Hunts idle (offline)", Menu.idle },
		{ "Bot de hunt (online)", Menu.bot },
		{
			"Mercado (itens e personagens)",
			function(p)
				Menu.market(p)
			end,
		},
	}
	if Gerivia.Missions and Gerivia.Missions.Config.enabled then
		items[#items + 1] = { "Missões diárias e semanais", Menu.missions }
	end
	if Gerivia.Tasks and Gerivia.Tasks.Config.enabled then
		items[#items + 1] = { "Tasks de caça do dia", Menu.tasks }
	end
	if Gerivia.Boosts and Gerivia.Boosts.Config.enabled then
		items[#items + 1] = { "Boosts (XP, loot, idle, bot)", Menu.boosts }
	end
	if Gerivia.Events and Gerivia.Events.Config.enabled then
		items[#items + 1] = { "Eventos de hunt (XP e loot em dobro)", Menu.events }
	end
	if Gerivia.Achievements and Gerivia.Achievements.Config.enabled then
		items[#items + 1] = { "Conquistas", Menu.achievements }
		items[#items + 1] = { "Ranking de hunts", Menu.ranking }
		items[#items + 1] = { "Torneio de guildas (ranking da semana)", Menu.guildRanking }
	end
	if Gerivia.Awards and Gerivia.Awards.Config.enabled and Gerivia.Awards.lastResults then
		items[#items + 1] = { "Premiações (melhores do dia e da semana)", Menu.awards }
	end
	if Tu and Tu.isActive and Tu.isActive(player) then
		table.insert(items, 1, { "Primeiros passos (tutorial " .. Tu.progressText(Tu.doneMap(player)) .. ")", Tu.show })
	end
	local choices = {}
	for i, it in ipairs(items) do
		choices[i] = it[1]
	end
	local lines = { "Bem-vindo ao Gerivia." }
	if player:isVip() then
		lines[#lines + 1] = "VIP ativo."
	end
	if Gerivia.isNewbie and Gerivia.isNewbie(player) then
		lines[#lines + 1] = "Bônus de iniciante ativo por mais " .. Gerivia.formatDuration(Gerivia.newbieSecondsLeft(player)) .. "."
	end
	local ev = Gerivia.Events and Gerivia.Events.current
	if ev and (ev.xp > 0 or ev.loot > 0) and ev.active[1] then
		lines[#lines + 1] = string.format("Evento agora: %s até %s.", Gerivia.Events.bonusText(ev.xp, ev.loot), Gerivia.Events.localTime(ev.active[1].endsAt))
	end
	window(player, "Gerivia", table.concat(lines, "\n"), choices, {
		{
			"Abrir",
			function(p, idx)
				if items[idx] then
					items[idx][2](p)
				end
			end,
		},
		{ "Fechar", close },
	})
end

-- Hunt idle ----------------------------------------------------------------------

local function areaLocked(player, area)
	return player:getLevel() < math.max(Gerivia.Config.idle.minLevel, area.minLevel)
end

function Menu.idle(player)
	local snap = Gerivia.Idle.snapshot(player)
	local choices = {}
	for i, area in ipairs(Gerivia.IdleAreas) do
		if areaLocked(player, area) then
			choices[i] = string.format("%s (nível %d+)", area.name, area.minLevel)
		else
			local e = Gerivia.IdleCalc.estimate(area, snap, 8, Gerivia.Config, Gerivia.Idle.xpRate(player))
			choices[i] = string.format("%s: ~%s XP, ~%s gp em 8 h", area.name, fmt(e.xp), fmt(e.gold + e.itemsValue))
		end
	end
	local msg = "Escolha uma hunt para ver os detalhes.\nO personagem sai do jogo e o resultado chega no próximo login.\nPrecisa estar em zona protegida."
	window(player, "Hunts idle", msg, choices, {
		{
			"Ver",
			function(p, idx)
				local area = Gerivia.IdleAreas[idx]
				if area then
					Menu.idleArea(p, area)
				end
			end,
		},
		{
			"Voltar",
			function(p)
				Menu.main(p)
			end,
		},
	})
end

function Menu.idleArea(player, area)
	local c = Gerivia.Config.idle
	local lines = {
		"Criaturas: " .. table.concat(area.creatures, ", "),
		string.format("Nível recomendado: %d (mínimo %d)", area.recLevel, math.max(c.minLevel, area.minLevel)),
	}
	if areaLocked(player, area) then
		lines[#lines + 1] = ""
		lines[#lines + 1] = "Você ainda não tem nível para esta hunt."
		window(player, area.name, table.concat(lines, "\n"), {}, {
			{
				"Voltar",
				function(p)
					Menu.idle(p)
				end,
			},
		})
		return
	end

	local e = Gerivia.IdleCalc.estimate(area, Gerivia.Idle.snapshot(player), 1, Gerivia.Config, Gerivia.Idle.xpRate(player))
	lines[#lines + 1] = string.format("Sua eficiência: %d%%%s", math.floor(e.efficiency * 100), e.risky and " (risco de recuar cedo)" or "")
	lines[#lines + 1] = string.format("Por hora: ~%s XP, ~%s gp em ouro, ~%s gp em itens", fmt(e.xp), fmt(e.gold), fmt(e.itemsValue))
	lines[#lines + 1] = string.format("Supplies: %s gp por hora (do banco; horas não usadas voltam)", fmt(area.suppliesPerHour))
	local best = {}
	for _, l in ipairs(area.loot) do
		best[#best + 1] = l
	end
	table.sort(best, function(a, b)
		return a.value > b.value
	end)
	local names = {}
	for i = 1, math.min(4, #best) do
		names[i] = best[i].name
	end
	lines[#lines + 1] = "Loot de destaque: " .. table.concat(names, ", ")
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Escolha por quanto tempo:"

	local maxHours = player:isVip() and c.vipMaxSessionHours or c.maxSessionHours
	local choices = {}
	for h = 1, maxHours do
		choices[h] = string.format("%d hora%s (supplies %s gp)", h, h > 1 and "s" or "", fmt(area.suppliesPerHour * h))
	end
	local buttons = {
		{
			"Iniciar",
			function(p, idx)
				if not idx then
					p:sendCancelMessage("Escolha por quanto tempo.")
					return Menu.idleArea(p, area)
				end
				Gerivia.Idle.start(p, area.id, idx)
			end,
		},
	}
	local party = player:getParty()
	if Gerivia.GroupHunt and c.group.enabled and party and party:getLeader():getGuid() == player:getGuid() then
		local n = math.min(#(Gerivia.GroupHunt.partyMembers(player) or {}), c.group.maxMembers)
		local gx, gl = Gerivia.GroupHunt.bonus(n, false)
		lines[#lines + 1] = string.format("Em grupo com sua party (%d): +%d%% de XP e +%d%% de loot para todos.", n, gx, gl)
		buttons[#buttons + 1] = {
			"Em grupo",
			function(p, idx)
				if not idx then
					p:sendCancelMessage("Escolha por quanto tempo.")
					return Menu.idleArea(p, area)
				end
				Gerivia.GroupHunt.invite(p, area.id, idx)
			end,
		}
	elseif c.group.enabled then
		lines[#lines + 1] = string.format("Dica: em party, o líder pode chamar uma hunt em grupo (até +%d%% de XP).", (c.group.maxMembers - 1) * c.group.xpPerExtraMember + c.group.sameGuildXp)
	end
	buttons[#buttons + 1] = {
		"Voltar",
		function(p)
			Menu.idle(p)
		end,
	}
	window(player, area.name, table.concat(lines, "\n"), choices, buttons)
end

-- Convite para hunt idle em grupo (aparece para cada membro da party).
function Menu.groupInvite(player, leaderName, leaderGuid, area, hours)
	local c = Gerivia.Config.idle
	local lines = {
		string.format("%s chamou a party para uma hunt idle em grupo.", leaderName),
		string.format("Área: %s, por até %d h.", area.name, hours),
		string.format("Supplies: %s gp do seu banco (horas não usadas voltam).", fmt(area.suppliesPerHour * hours)),
		"Ao aceitar você sai do jogo junto com o grupo e recebe o resultado no próximo login.",
		string.format("Responda em até %d segundos.", c.group.inviteSeconds),
	}
	window(player, "Hunt em grupo", table.concat(lines, "\n"), {}, {
		{
			"Aceitar",
			function(p)
				Gerivia.GroupHunt.answer(p, leaderGuid, true)
			end,
		},
		{
			"Recusar",
			function(p)
				Gerivia.GroupHunt.answer(p, leaderGuid, false)
			end,
		},
	})
end

-- Hunt em party com o bot online (party_hunt.lua) -----------------------------------------

function Menu.partyHunt(player)
	local P = Gerivia.PartyHunt
	if not P or (Gerivia.PartyAccess and not Gerivia.PartyAccess.allowed(player)) then
		return Menu.bot(player)
	end
	local party = player:getParty()
	local solo = P.soloWithMercs and P.soloWithMercs(player)
	if not solo and not party then
		-- 16/12: aberto pelo menu do cliente sem party: explica os dois jeitos de ir
		window(player, "Hunt em party", "Para a hunt em party, convide jogadores para a sua party (você como líder) ou ligue os mercenários para ir sozinho.", {}, {
			{ "Mercenários", Menu.botMercs },
			{ "Fechar", function() end },
		})
		return
	end
	if not solo and party:getLeader():getGuid() ~= player:getGuid() then
		window(player, "Hunt em party", "Só o líder da party chama a hunt em party. Peça ao líder para abrir este menu.", {}, { { "Voltar", Menu.bot } })
		return
	end
	local hunts, minLevel = P.huntsFor(player)
	local choices = {}
	for i, h in ipairs(hunts) do
		choices[i] = string.format("%s (nível %d+)", h.name, h.minLevel)
	end
	local c = Gerivia.Config.party
	local lines = {
		"Escolha a hunt. A party entra junto numa sala só de vocês, com mais monstros conforme o tamanho do grupo.",
		"O bot de cada um faz o papel da vocação: knight segura os monstros, druid cura a party, os outros atacam o alvo do líder.",
		"Party ideal para hunt de nível alto: knight, druid e sorcerer, mais um paladin ou monk.",
		"A XP é compartilhada. No fim, o loot e os gastos são divididos igual entre quem terminou junto.",
		string.format("O líder precisa ser VIP e a party precisa de um druida. Todos precisam estar no templo ou no depot. Até %d jogadores.", c.maxMembers),
	}
	if solo then
		lines[#lines + 1] = "Sozinho com os mercenários ligados: você entra sem party e eles fazem tanque, cura e ataque."
	end
	if #hunts == 0 then
		lines[#lines + 1] = string.format("Nenhuma hunt cabe no menor nível da party (%d).", minLevel)
	end
	window(player, "Hunt em party", table.concat(lines, "\n"), choices, {
		{
			"Chamar",
			function(p, idx)
				local h = hunts[idx or 0]
				if not h then return Menu.bot(p) end
				-- cliente com o assistente: o líder configura loot, cura e ataque da hunt antes de chamar
				local okCall, errCall = P.canCall(p, h.id)
				local Hud = Gerivia.BotHud
				if okCall and Hud and Hud.partyWizard and Hud.partyWizard(p, { mode = "call", hunt = h.id, name = h.name, minLevel = h.minLevel,
					leader = p:getGuid(), leaderName = p:getName(), role = P.ROLE_NAMES[P.role(p)] }) then
					return
				elseif not okCall then
					return p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Party] " .. errCall)
				end
				local ok, err = P.call(p, h.id)
				if not ok then
					p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Party] " .. err)
				end
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

-- Party de mercenários (VIP): liga e desliga, com a explicação.
function Menu.botMercs(player)
	if Gerivia.PartyAccess and not Gerivia.PartyAccess.allowed(player) then
		return Menu.bot(player)
	end
	local B = Gerivia.Bot
	local c = Gerivia.Config.mercs
	local on = (tonumber(B.getSettings(player).mercs) or 0) ~= 0
	local lines = {
		"Na hunt dedicada, o bot leva mercenários que completam o que falta no seu grupo:",
		"- tanque: puxa para ele os monstros que atacam você ou a party e usa exori e exori gran",
		"- druida: dá sio em quem estiver com menos vida, cura em área, tira o paralyze e ataca com strike e runa",
		"- arqueiro: ataca o seu alvo",
		"- feiticeiro: strike e runa de área",
		"Eles completam as 4 vocações (knight, druid, paladin e sorcerer) e todos atacam.",
		string.format("A XP é dividida como numa party: cada mercenário conta como um jogador, e a sala tem mais monstros como numa party desse tamanho. Eles ficam com %d%% do ouro da hunt.", c.goldCutPct),
		string.format("Com eles você entra em hunts até %d níveis abaixo do mínimo.", c.levelBelow),
		string.format("A força deles acompanha o seu nível. Se um cair, volta em %d segundos.", c.respawnSeconds or 20),
		"Agora: " .. (on and "ligados." or "desligados."),
	}
	window(player, "Mercenários (VIP)", table.concat(lines, "\n"), {}, {
		{ on and "Desligar" or "Ligar", function(p)
			B.set(p, "mercs", on and 0 or 1)
			Menu.botMercs(p) -- mostra o estado novo (antes voltava ao painel do bot)
		end },
		{ "Voltar", Menu.bot },
	})
end

-- Convite para a hunt em party (aparece para cada membro).
function Menu.partyInvite(player, leaderName, leaderGuid, hunt, role)
	local P = Gerivia.PartyHunt
	local lines = {
		string.format("%s chamou a party para caçar com o bot em %s (nível %d+).", leaderName, hunt.name, hunt.minLevel),
		"Seu papel: " .. (P.ROLE_NAMES[role] or "ataca o alvo do líder") .. ".",
		"Seu bot liga sozinho e segue o líder. A XP é compartilhada e, no fim, o loot e os gastos são divididos igual.",
		"Fique no templo ou no depot até a hunt começar.",
		string.format("Responda em até %d segundos.", Gerivia.Config.party.inviteSeconds),
	}
	window(player, "Hunt em party", table.concat(lines, "\n"), {}, {
		{ "Aceitar", function(p) P.answer(p, leaderGuid, true) end },
		{ "Recusar", function(p) P.answer(p, leaderGuid, false) end },
	})
end

-- Eventos de hunt ------------------------------------------------------------------------

function Menu.events(player)
	local E = Gerivia.Events
	local lines = {}
	local list = E.upcoming(8)
	if #list == 0 then
		lines[#lines + 1] = "Nenhum evento marcado nos próximos dias."
	end
	local now = os.time()
	for _, w in ipairs(list) do
		lines[#lines + 1] = E.describe(w, now)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Horários de Brasília. O bônus vale na hunt ativa, no bot e na parte da hunt idle que coincidir com o evento. Eventos ao mesmo tempo não somam: vale o maior."
	window(player, "Eventos de hunt", table.concat(lines, "\n"), {}, {
		{
			"Voltar",
			function(p)
				Menu.main(p)
			end,
		},
	})
end

-- Bot ----------------------------------------------------------------------------

local Bot = function()
	return Gerivia.Bot
end

local function listText(str, empty)
	local l = Bot().split(str)
	return #l > 0 and table.concat(l, ", ") or empty
end

local function knownSpells(player, group)
	local out = {}
	for _, sp in ipairs(player:getInstantSpells() or {}) do
		local spell = Spell(sp.words)
		local primary = spell and spell:group()
		if (group == nil or primary == group) and sp.words and sp.words ~= "" and Bot().canUseSpell(player, sp.words) then
			out[#out + 1] = { name = sp.name, words = sp.words, level = sp.level or 0 }
		end
	end
	table.sort(out, function(a, b)
		return a.level < b.level
	end)
	return out
end

local function toggle(current, value, max)
	local list, found = {}, false
	for _, v in ipairs(Bot().split(current)) do
		if v == value then
			found = true
		else
			list[#list + 1] = v
		end
	end
	if not found then
		if max and #list >= max then
			return current, false
		end
		list[#list + 1] = value
	end
	return table.concat(list, ";"), true
end

local function checked(current, value)
	for _, v in ipairs(Bot().split(current)) do
		if v == value then
			return "[x] "
		end
	end
	return "[ ] "
end

local WALK_LABELS = {
	auto = "automático (rota se tiver, senão explora)",
	route = "só pela rota gravada",
	explore = "explorar em volta",
	stay = "parado (só ataca o que chegar)",
}
local WALK_ORDER = { "auto", "route", "explore", "stay" }

function Menu.botWalk(player)
	local B = Bot()
	local s = B.getSettings(player)
	local choices = {}
	for i, m in ipairs(WALK_ORDER) do
		choices[i] = (s.walkMode == m and "[x] " or "[ ] ") .. WALK_LABELS[m]
	end
	local radius = B.exploreRadius(s)
	choices[#choices + 1] = "Raio do explorar: " .. radius .. " sqm (trocar)"
	window(player, "Como o bot anda", "Explorar anda sozinho em volta de onde o bot foi ligado, procurando criaturas.", choices, {
		{
			"Escolher",
			function(p, idx)
				if WALK_ORDER[idx] then
					B.set(p, "walkMode", WALK_ORDER[idx])
				elseif idx == #WALK_ORDER + 1 then
					local steps = { 5, 8, 12, Gerivia.BotConfig.walk.maxExploreRadius }
					local nextR = steps[1]
					for _, r in ipairs(steps) do
						if r > radius then
							nextR = r
							break
						end
					end
					B.set(p, "exploreRadius", nextR)
				end
				Menu.botWalk(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.bot(player)
	local B = Bot()
	local s = B.getSettings(player)
	local active = B.active[player:getId()] ~= nil
	local vip = player:isVip()

	local lines = {
		string.format("Bot %s. %s.", active and "LIGADO" or "desligado", B.timeLeftText(player)),
		vip and "VIP: caça em respawn privado, só seu." or "Sem VIP: caça no mapa e divide o respawn com quem estiver lá.",
	}

	local items = {
		{ active and "Desligar o bot" or "Ligar o bot", "power" },
		{ string.format("Cura com poção: %s", s.healPotion ~= "" and (s.healPotion .. " abaixo de " .. s.healAt .. "%") or "nenhuma"), "heal" },
		{ string.format("Mana com poção: %s", s.manaPotion ~= "" and (s.manaPotion .. " abaixo de " .. s.manaAt .. "%") or "nenhuma"), "mana" },
		{ string.format("Magia de cura: %s", s.healSpell ~= "" and (s.healSpell .. " abaixo de " .. s.healSpellAt .. "%") or "nenhuma"), "healspell" },
		{ "Magias de ataque: " .. listText(s.attackSpells, "nenhuma"), "attack" },
		{ "Runa de ataque: " .. (s.attackRune ~= "" and s.attackRune or "nenhuma"), "rune" },
		{ "Combate: " .. B.combatText(player, s), "combat" },
		{ "Treino de mana: " .. B.trainText(s), "train" },
		{ "Guerra (PvP): " .. ((tonumber(s.warEnabled) or 0) ~= 0 and "ligada" or "desligada"), "war" },
		{ "Alvos: " .. listText(s.targets, "todos"), "targets" },
		{ "Comer sozinho: " .. (s.eatEnabled ~= 0 and "ligado" or "desligado"), "eat" },
	}
	if vip and Gerivia.PrivateHunt then
		items[#items + 1] = { "Respawn privado: " .. (Gerivia.PrivateHunt.chosenName(player) or "nenhum"), "private" }
		local PHd = Gerivia.PrivateHunt
		local chosen, d = PHd.chosen(player), PHd.difficulty(player)
		items[#items + 1] = { "Dificuldade da sala: " .. d.name .. (chosen and string.format(" (%d monstros)", Gerivia.privateHuntMonsterCount(chosen, d.id, chosen.rooms[1] and #chosen.rooms[1].spawns or nil)) or ""), "difficulty" }
	end
	local partyOk = not Gerivia.PartyAccess or Gerivia.PartyAccess.allowed(player)
	if vip and Gerivia.Mercs and partyOk then
		items[#items + 1] = { "Mercenários na hunt dedicada (VIP): " .. ((tonumber(s.mercs) or 0) ~= 0 and "ligados" or "desligados"), "mercs" }
	end
	if Gerivia.PartyHunt and partyOk and (player:getParty() or (Gerivia.PartyHunt.soloWithMercs and Gerivia.PartyHunt.soloWithMercs(player))) then
		items[#items + 1] = { "Hunt em party: chamar a party para uma hunt", "party" }
	end
	items[#items + 1] = { "Rota: " .. #B.parseRoute(s.route) .. " pontos", "route" }
	items[#items + 1] = { "Andar: " .. (WALK_LABELS[s.walkMode] or WALK_LABELS.auto), "walk" }
	if vip then
		local sellText = B.sellMode(s) == "all" and ("tudo menos " .. #B.split(s.sellExcept) .. " itens") or (#B.split(s.sellList) .. " itens")
		items[#items + 1] = { "Vender loot (VIP): " .. sellText, "sell" }
		local nRefill = 0
		for _ in pairs(B.refillTargets(s)) do
			nRefill = nRefill + 1
		end
		items[#items + 1] = { "Comprar supplies (VIP): " .. (nRefill > 0 and (nRefill .. " itens") or "desligado"), "refill" }
	else
		items[#items + 1] = { "Vender loot e comprar supplies: só VIP", "vipinfo" }
	end

	local choices = {}
	for i, it in ipairs(items) do
		choices[i] = it[1]
	end

	local actions = {
		power = function(p)
			if B.active[p:getId()] then
				B.stop(p, "desligado pelo jogador")
			else
				local ok, err = B.start(p)
				if not ok then
					p:sendCancelMessage(err)
				end
			end
			Menu.bot(p)
		end,
		heal = function(p)
			Menu.botPotion(p, false)
		end,
		mana = function(p)
			Menu.botPotion(p, true)
		end,
		healspell = function(p)
			Menu.botHealSpell(p)
		end,
		attack = function(p)
			Menu.botAttackSpells(p)
		end,
		eat = function(p)
			local B = Bot()
			B.set(p, "eatEnabled", B.getSettings(p).eatEnabled ~= 0 and 0 or 1)
			Menu.bot(p)
		end,
		rune = function(p)
			Menu.botAttackRune(p)
		end,
		combat = function(p)
			Menu.botCombat(p)
		end,
		train = function(p)
			Menu.botTrain(p)
		end,
		war = function(p)
			Menu.botWar(p)
		end,
		targets = function(p)
			Menu.botTargets(p)
		end,
		private = function(p)
			Menu.botPrivate(p)
		end,
		party = function(p)
			Menu.partyHunt(p)
		end,
		mercs = function(p)
			Menu.botMercs(p)
		end,
		difficulty = function(p)
			Menu.botDifficulty(p)
		end,
		route = function(p)
			Menu.botRoute(p)
		end,
		walk = function(p)
			Menu.botWalk(p)
		end,
		sell = function(p)
			Menu.botSell(p)
		end,
		refill = function(p)
			Menu.botRefill(p)
		end,
		vipinfo = function(p)
			p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Com VIP o bot vende o loot escolhido e compra poções, runas, munição e comida sem sair da hunt, e caça em respawn privado.")
			Menu.bot(p)
		end,
	}

	window(player, "Bot de hunt", table.concat(lines, "\n"), choices, {
		{
			"Abrir",
			function(p, idx)
				local it = items[idx]
				if it then
					actions[it[2]](p)
				end
			end,
		},
		{
			"Voltar",
			function(p)
				Menu.main(p)
			end,
		},
	})
end

local function percentMenu(player, title, onPick, back)
	local choices = {}
	for i, pct in ipairs(PERCENTS) do
		choices[i] = "Abaixo de " .. pct .. "%"
	end
	window(player, title, "Usar quando ficar abaixo de:", choices, {
		{
			"Escolher",
			function(p, idx)
				if PERCENTS[idx] then
					onPick(p, PERCENTS[idx])
				end
				back(p)
			end,
		},
		{ "Voltar", back },
	})
end

function Menu.botPotion(player, isMana)
	local list = isMana and Gerivia.BotConfig.manaPotions or Gerivia.BotConfig.healthPotions
	local names = {}
	for name in pairs(list) do
		names[#names + 1] = name
	end
	table.sort(names, function(a, b)
		return list[a][1] < list[b][1]
	end)
	local choices = { "Nenhuma" }
	for _, n in ipairs(names) do
		local id = ItemType(n):getId()
		choices[#choices + 1] = string.format("%s (você tem %d)", n, id ~= 0 and player:getItemCount(id) or 0)
	end
	local keyPotion = isMana and "manaPotion" or "healPotion"
	local keyAt = isMana and "manaAt" or "healAt"
	window(player, isMana and "Poção de mana" or "Poção de vida", "Escolha a poção que o bot usa:", choices, {
		{
			"Escolher",
			function(p, idx)
				if idx == 1 then
					Bot().set(p, keyPotion, "")
					return Menu.bot(p)
				end
				local name = names[(idx or 0) - 1]
				if not name then
					return Menu.bot(p)
				end
				local problem = Bot().potionProblem and Bot().potionProblem(p, name)
				if problem then
					p:sendCancelMessage(problem)
					return Menu.botPotion(p, isMana)
				end
				Bot().set(p, keyPotion, name)
				percentMenu(p, name, function(pp, pct)
					Bot().set(pp, keyAt, pct)
				end, Menu.bot)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botHealSpell(player)
	local spells = knownSpells(player, SPELLGROUP_HEALING)
	local choices = { "Nenhuma" }
	for _, sp in ipairs(spells) do
		choices[#choices + 1] = string.format("%s (%s)", sp.name, sp.words)
	end
	window(player, "Magia de cura", #spells > 0 and "Magias de cura que você sabe usar:" or "Você ainda não tem magias de cura.", choices, {
		{
			"Escolher",
			function(p, idx)
				if idx == 1 then
					Bot().set(p, "healSpell", "")
					return Menu.bot(p)
				end
				local sp = spells[(idx or 0) - 1]
				if not sp then
					return Menu.bot(p)
				end
				Bot().set(p, "healSpell", sp.words)
				percentMenu(p, sp.name, function(pp, pct)
					Bot().set(pp, "healSpellAt", pct)
				end, Menu.bot)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botAttackSpells(player)
	local spells = knownSpells(player, SPELLGROUP_ATTACK)
	local s = Bot().getSettings(player)
	local choices = {}
	for i, sp in ipairs(spells) do
		choices[i] = checked(s.attackSpells, sp.words) .. string.format("%s (%s)", sp.name, sp.words)
	end
	local max = Gerivia.BotConfig.maxAttackSpells
	local msg = #spells > 0 and ("Marque até " .. max .. " magias. O bot tenta na ordem em que foram marcadas.") or "Você ainda não tem magias de ataque."
	window(player, "Magias de ataque", msg, choices, {
		{
			"Marcar",
			function(p, idx)
				local sp = spells[idx or 0]
				if sp then
					local list, ok = toggle(Bot().getSettings(p).attackSpells, sp.words, max)
					if ok then
						Bot().set(p, "attackSpells", list)
					else
						p:sendCancelMessage("Máximo de " .. max .. " magias de ataque.")
					end
				end
				Menu.botAttackSpells(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

local FIGHT_ORDER = { "", "offensive", "balanced", "defensive" }

local function nextOf(list, current)
	for i, v in ipairs(list) do
		if v == current then
			return list[i % #list + 1]
		end
	end
	return list[1]
end

function Menu.botCombat(player)
	local B = Bot()
	local s = B.getSettings(player)
	local c = Gerivia.BotConfig.combat or {}
	local mode = B.chaseModeNow(player, s)
	local choices = {
		"Modo de ataque: " .. B.FIGHT_LABELS[s.fightMode or ""] .. " (trocar)",
		"Movimento: " .. B.CHASE_LABELS[s.chaseMode] .. (s.chaseMode == "auto" and (" = " .. B.CHASE_LABELS[mode]) or "") .. " (trocar)",
		"Distância do alvo: " .. B.keepDistanceNow(player, s) .. " sqm" .. ((tonumber(s.keepDistance) or 0) <= 0 and " (padrão da vocação)" or "") .. " (trocar)",
		"Magia de área: " .. (s.areaSpell ~= "" and s.areaSpell or "nenhuma") .. " (escolher)",
		"Usar a área com " .. s.areaMinMonsters .. " ou mais criaturas (trocar)",
	}
	local msg = "Manter distância: o bot fica a essa distância do alvo, recua quando ele chega perto e se aproxima quando ele foge ou some da vista. Automático: magos e paladinos mantêm distância; knights e monks perseguem."
	window(player, "Combate do bot", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				local cur = B.getSettings(p)
				if idx == 1 then
					B.set(p, "fightMode", nextOf(FIGHT_ORDER, cur.fightMode))
				elseif idx == 2 then
					B.set(p, "chaseMode", nextOf(B.CHASE_MODES, cur.chaseMode))
				elseif idx == 3 then
					local d = (tonumber(cur.keepDistance) or 0) <= 0 and B.keepDistanceNow(p, cur) or tonumber(cur.keepDistance)
					d = d + 1
					if d > (c.maxDistance or 5) then
						d = c.minDistance or 2
					end
					B.set(p, "keepDistance", d)
					if cur.chaseMode == "chase" or cur.chaseMode == "stand" then
						B.set(p, "chaseMode", "distance")
					end
				elseif idx == 4 then
					return Menu.botSpellPick(p, "Magia de área", SPELLGROUP_ATTACK, "areaSpell", Menu.botCombat)
				elseif idx == 5 then
					local n = (tonumber(cur.areaMinMonsters) or 3) + 1
					if n > (c.maxAreaMinMonsters or 8) then
						n = 1
					end
					B.set(p, "areaMinMonsters", n)
				end
				Menu.botCombat(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

-- Escolhe uma magia (grupo nil = todas) e grava em key.
function Menu.botSpellPick(player, title, group, key, back)
	local spells = knownSpells(player, group)
	local current = Bot().getSettings(player)[key]
	local choices = { (current == "" and "[x] " or "[ ] ") .. "Nenhuma" }
	for _, sp in ipairs(spells) do
		choices[#choices + 1] = (current == sp.words and "[x] " or "[ ] ") .. string.format("%s (%s)", sp.name, sp.words)
	end
	window(player, title, #spells > 0 and "Magias que você sabe usar:" or "Você ainda não tem magias para isso.", choices, {
		{
			"Escolher",
			function(p, idx)
				if idx == 1 then
					Bot().set(p, key, "")
				elseif spells[(idx or 0) - 1] then
					Bot().set(p, key, spells[idx - 1].words)
				end
				back(p)
			end,
		},
		{ "Voltar", back },
	})
end

local ENEMY_LABELS = { off = "não atacar jogadores", list = "só a lista e as guilds inimigas", all = "todo jogador que não é amigo" }
local FRIEND_HEAL_STEPS = { 0, 40, 50, 60, 70, 80 }
local FLEE_STEPS = { 0, 20, 30, 40, 50 }

local function nextStep(list, current)
	current = tonumber(current) or 0
	for _, v in ipairs(list) do
		if v > current then
			return v
		end
	end
	return list[1]
end

local function onOff(v)
	return (tonumber(v) or 0) ~= 0 and "ligado" or "desligado"
end

function Menu.botWar(player)
	local B = Bot()
	local s = B.getSettings(player)
	local w = Gerivia.BotConfig.war or {}
	local friendHeal = s.healFriendRune ~= "" and s.healFriendRune or (s.healFriendSpell ~= "" and s.healFriendSpell or "nada")
	local choices = {
		"Guerra: " .. ((tonumber(s.warEnabled) or 0) ~= 0 and "LIGADA" or "desligada") .. " (trocar)",
		"Atacar: " .. (ENEMY_LABELS[s.enemyMode] or ENEMY_LABELS.list) .. " (trocar)",
		"Líder: " .. (s.leader ~= "" and s.leader or "nenhum") .. " (use !bot lider <nome>)",
		"Seguir o líder: " .. onOff(s.followLeader) .. " (trocar)",
		"Combo (atacar o alvo do líder): " .. onOff(s.combo) .. " (trocar)",
		"Curar amigos abaixo de: " .. ((tonumber(s.healFriendAt) or 0) > 0 and (s.healFriendAt .. "%") or "desligado") .. " (trocar)",
		"Curar amigos com: " .. friendHeal .. " (trocar)",
		"Paralyze no inimigo: " .. (s.paralyzeRune ~= "" and s.paralyzeRune or "não") .. " (trocar)",
		"Fugir com vida abaixo de: " .. ((tonumber(s.fleeAt) or 0) > 0 and (s.fleeAt .. "%") or "desligado") .. " (trocar)",
		"Aviso de inimigo na tela: " .. onOff(s.enemyAlert) .. " (trocar)",
	}
	local msg = string.format("Amigos: %d | Inimigos: %d | Guilds inimigas: %d. Party e guild já contam como amigos.\nListas: !bot amigo add <nome>, !bot inimigo add <nome>, !bot guildinimiga add <guild> (limpar para zerar).\nO modo seguro e as regras do mundo continuam valendo.", #B.split(s.friends), #B.split(s.enemies), #B.split(s.enemyGuilds))
	window(player, "Guerra (PvP)", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				local cur = B.getSettings(p)
				if idx == 1 then
					B.set(p, "warEnabled", (tonumber(cur.warEnabled) or 0) ~= 0 and 0 or 1)
				elseif idx == 2 then
					B.set(p, "enemyMode", nextOf(B.War.ENEMY_MODES, cur.enemyMode))
				elseif idx == 3 then
					p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "[Bot] Para escolher o líder: !bot lider <nome> (ou !bot lider limpar).")
				elseif idx == 4 then
					B.set(p, "followLeader", (tonumber(cur.followLeader) or 0) ~= 0 and 0 or 1)
				elseif idx == 5 then
					B.set(p, "combo", (tonumber(cur.combo) or 0) ~= 0 and 0 or 1)
				elseif idx == 6 then
					B.set(p, "healFriendAt", nextStep(FRIEND_HEAL_STEPS, cur.healFriendAt))
				elseif idx == 7 then
					-- nada -> magias que sabe -> runas -> nada
					local opts = { { "", "" } }
					for _, sp in ipairs(w.friendHealSpells or {}) do
						if B.canUseSpell(p, sp) then
							opts[#opts + 1] = { sp, "" }
						end
					end
					for _, r in ipairs(w.friendHealRunes or {}) do
						if not (B.catalogEntry(r) and B.supplyProblem(p, r)) then
							opts[#opts + 1] = { "", r }
						end
					end
					local at = 1
					for i, o in ipairs(opts) do
						if o[1] == cur.healFriendSpell and o[2] == cur.healFriendRune then
							at = i
						end
					end
					local o = opts[at % #opts + 1]
					B.set(p, "healFriendSpell", o[1])
					B.set(p, "healFriendRune", o[2])
				elseif idx == 8 then
					local opts = { "" }
					for _, r in ipairs(w.paralyzeRunes or {}) do
						if not (B.catalogEntry(r) and B.supplyProblem(p, r)) then
							opts[#opts + 1] = r
						end
					end
					B.set(p, "paralyzeRune", nextOf(opts, cur.paralyzeRune))
				elseif idx == 9 then
					B.set(p, "fleeAt", nextStep(FLEE_STEPS, cur.fleeAt))
				elseif idx == 10 then
					B.set(p, "enemyAlert", (tonumber(cur.enemyAlert) or 1) ~= 0 and 0 or 1)
				end
				Menu.botWar(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

local TRAIN_PERCENTS = { 50, 70, 80, 90, 95, 100 }
local TRAIN_FRACTIONS = { 0.25, 0.5, 0.75, 0.9, 1 }

function Menu.botTrain(player)
	local B = Bot()
	local s = B.getSettings(player)
	local points = s.trainManaUnit == "points"
	local at = tonumber(s.trainManaAt) or 0
	local choices = {
		"Magia: " .. (s.trainSpell ~= "" and s.trainSpell or "nenhuma") .. " (escolher)",
		"Usar com mana acima de: " .. (at > 0 and (at .. (points and " pontos" or "%")) or "desligado") .. " (trocar)",
		"Contar em: " .. (points and "pontos de mana" or "porcentagem") .. " (trocar)",
		"Desligar o treino",
	}
	local msg = "O bot usa a magia sempre que a mana passar do valor, até parado na zona protegida. Para um número exato de pontos: !bot treino <mana> <palavras> (ou <mana>% para porcentagem)."
	window(player, "Treino de mana", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				local cur = B.getSettings(p)
				local curAt = tonumber(cur.trainManaAt) or 0
				if idx == 1 then
					return Menu.botSpellPick(p, "Magia do treino", nil, "trainSpell", Menu.botTrain)
				elseif idx == 2 then
					local list = {}
					if cur.trainManaUnit == "points" then
						local maxMana = math.max(1, p:getMaxMana())
						for i, f in ipairs(TRAIN_FRACTIONS) do
							list[i] = math.max(1, math.floor(maxMana * f))
						end
					else
						list = TRAIN_PERCENTS
					end
					local nextAt = list[1]
					for _, v in ipairs(list) do
						if v > curAt then
							nextAt = v
							break
						end
					end
					B.set(p, "trainManaAt", nextAt)
				elseif idx == 3 then
					local maxMana = math.max(1, p:getMaxMana())
					if cur.trainManaUnit == "points" then
						B.set(p, "trainManaUnit", "percent")
						B.set(p, "trainManaAt", math.min(100, math.floor(curAt * 100 / maxMana)))
					else
						B.set(p, "trainManaUnit", "points")
						B.set(p, "trainManaAt", math.floor(curAt * maxMana / 100))
					end
				elseif idx == 4 then
					B.set(p, "trainManaAt", 0)
				end
				Menu.botTrain(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botAttackRune(player)
	local B = Bot()
	local runes = B.usableAttackRunes(player)
	local current = B.getSettings(player).attackRune
	local choices = { (current == "" and "[x] " or "[ ] ") .. "Nenhuma" }
	for _, name in ipairs(runes) do
		choices[#choices + 1] = (current == name and "[x] " or "[ ] ") .. name
	end
	local msg = #runes > 0 and "O bot usa a runa no alvo antes das magias de ataque. Ela precisa estar na mochila (VIP pode ligar a compra automática)." or "Você ainda não consegue usar nenhuma runa de ataque (nível ou magic level)."
	window(player, "Runa de ataque", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				if idx == 1 then
					B.set(p, "attackRune", "")
				elseif runes[(idx or 0) - 1] then
					B.set(p, "attackRune", runes[idx - 1])
				end
				Menu.bot(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botTargets(player)
	local s = Bot().getSettings(player)
	local names, seen = {}, {}
	for _, n in ipairs(Bot().split(s.targets)) do
		if not seen[n] then
			seen[n] = true
			names[#names + 1] = n
		end
	end
	local cfg = Gerivia.BotConfig
	for _, c in ipairs(Game.getSpectators(player:getPosition(), false, false, cfg.targetRangeX, cfg.targetRangeX, cfg.targetRangeY, cfg.targetRangeY)) do
		if c:isMonster() and not c:getMaster() then
			local n = c:getName():lower()
			if not seen[n] then
				seen[n] = true
				names[#names + 1] = n
			end
		end
	end
	local choices = { (s.targets == "" and "[x] " or "[ ] ") .. "Atacar todos" }
	for _, n in ipairs(names) do
		choices[#choices + 1] = checked(s.targets, n) .. n
	end
	window(player, "Alvos", "Marque quais criaturas o bot ataca.\nAparecem as que estão na sua tela e as já marcadas.", choices, {
		{
			"Marcar",
			function(p, idx)
				if idx == 1 then
					Bot().set(p, "targets", "")
				elseif names[(idx or 0) - 1] then
					Bot().set(p, "targets", (toggle(Bot().getSettings(p).targets, names[idx - 1])))
				end
				Menu.botTargets(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botRoute(player)
	local s = Bot().getSettings(player)
	local n = #Bot().parseRoute(s.route)
	local msg = string.format('A rota tem %d pontos.\nAnde até cada ponto da hunt e escolha "Adicionar posição atual".\nSem alvos, o bot anda pelos pontos em ordem.', n)
	window(player, "Rota", msg, { "Adicionar posição atual", "Limpar rota" }, {
		{
			"Escolher",
			function(p, idx)
				if idx == 1 then
					local route = Bot().parseRoute(Bot().getSettings(p).route)
					if #route >= Gerivia.BotConfig.maxWaypoints then
						p:sendCancelMessage("Máximo de " .. Gerivia.BotConfig.maxWaypoints .. " pontos na rota.")
					else
						local pos = p:getPosition()
						local cur = Bot().getSettings(p).route
						Bot().set(p, "route", (cur ~= "" and (cur .. ";") or "") .. string.format("%d,%d,%d", pos.x, pos.y, pos.z))
					end
				elseif idx == 2 then
					Bot().set(p, "route", "")
				end
				Menu.botRoute(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botSell(player)
	if not player:isVip() then
		return Menu.bot(player)
	end
	local B = Bot()
	local s = B.getSettings(player)
	local all = B.sellMode(s) == "all"
	local key = all and "sellExcept" or "sellList"
	-- itens com preço na mochila agora + os já marcados (a tabela inteira tem ~1400)
	local names, prices, counts = {}, {}, {}
	for _, e in ipairs(B.sellableInBackpack(player, 100)) do
		names[#names + 1] = e.item
		prices[e.item], counts[e.item] = e.price, e.count
	end
	for _, n in ipairs(B.split(s[key])) do
		if not prices[n] and B.sellPriceByName(n) and #names < 200 then
			names[#names + 1] = n
			prices[n] = B.sellPriceByName(n)
		end
	end
	local choices = { all and "Modo: vender TUDO com preço, menos os marcados (trocar)" or "Modo: vender só os marcados (trocar)" }
	for _, n in ipairs(names) do
		local inBag = counts[n] and string.format(" x%d na mochila", counts[n]) or ""
		choices[#choices + 1] = checked(s[key], n) .. string.format("%s (%s gp)%s", n, fmt(prices[n]), inBag)
	end
	local text = all and "O bot vende a cada minuto todo item que algum NPC compra, menos os marcados aqui e os supplies (poções, runas, munição, comida). O dinheiro vai para o banco."
		or "Marque os itens que o bot vende sozinho a cada minuto. O dinheiro vai para o banco. Aparecem os itens da mochila que algum NPC compra; outro item: !bot vender add <nome>."
	window(player, "Vender loot (VIP)", text, choices, {
		{
			"Marcar",
			function(p, idx)
				if idx == 1 then
					B.set(p, "sellMode", all and "list" or "all")
				elseif names[(idx or 0) - 1] then
					B.set(p, key, (toggle(B.getSettings(p)[key], names[idx - 1])))
				end
				Menu.botSell(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

local REFILL_CATEGORIES = {
	{ id = "potion", label = "Poções" },
	{ id = "rune", label = "Runas" },
	{ id = "ammo", label = "Munição" },
	{ id = "food", label = "Comida" },
}

function Menu.botRefill(player)
	if not player:isVip() then
		return Menu.bot(player)
	end
	local B = Bot()
	local targets = B.refillTargets(B.getSettings(player))
	local cats, choices = {}, {}
	for _, cat in ipairs(REFILL_CATEGORIES) do
		local usable = B.usableSupplies(player, cat.id)
		if #usable > 0 then
			local on = 0
			for _, e in ipairs(usable) do
				if (targets[e.item] or 0) > 0 then
					on = on + 1
				end
			end
			cats[#cats + 1] = cat
			choices[#choices + 1] = string.format("%s: %s", cat.label, on > 0 and (on .. " marcados") or "nenhum")
		end
	end
	local msg = "Compra automática: escolha o item e quantos o bot mantém na mochila.\nQuando ficar abaixo disso ele compra com o dinheiro do banco, sem sair da hunt (confere a cada minuto).\nSó aparecem itens que o seu personagem já consegue usar."
	window(player, "Comprar supplies (VIP)", msg, choices, {
		{
			"Abrir",
			function(p, idx)
				if cats[idx or 0] then
					Menu.botRefillCategory(p, cats[idx].id)
				else
					Menu.botRefill(p)
				end
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

function Menu.botRefillCategory(player, category)
	if not player:isVip() then
		return Menu.bot(player)
	end
	local B = Bot()
	local targets = B.refillTargets(B.getSettings(player))
	local entries = B.usableSupplies(player, category)
	local choices, label = {}, category
	for _, cat in ipairs(REFILL_CATEGORIES) do
		if cat.id == category then
			label = cat.label
		end
	end
	for i, e in ipairs(entries) do
		local qty = targets[e.item] or 0
		choices[i] = string.format("%s (%s gp): %s", e.item, fmt(e.price), qty > 0 and ("manter " .. qty) or "não comprar")
	end
	window(player, label .. " (VIP)", "Escolha o item e depois a quantidade.", choices, {
		{
			"Quantidade",
			function(p, idx)
				if entries[idx or 0] then
					Menu.botRefillAmount(p, entries[idx].item, category)
				else
					Menu.botRefillCategory(p, category)
				end
			end,
		},
		{ "Voltar", Menu.botRefill },
	})
end

function Menu.botRefillAmount(player, name, category)
	local choices = {}
	for i, n in ipairs(REFILL_AMOUNTS) do
		choices[i] = n == 0 and "Não comprar" or ("Manter " .. n)
	end
	window(player, name, "Quantos manter na mochila?", choices, {
		{
			"Escolher",
			function(p, idx)
				local qty = REFILL_AMOUNTS[idx or 0]
				if qty then
					local B = Bot()
					local targets = B.refillTargets(B.getSettings(p))
					targets[name] = qty
					B.set(p, "refillList", B.encodeRefill(targets))
					B.set(p, "refillAmount", 0)
				end
				Menu.botRefillCategory(p, category or "potion")
			end,
		},
		{
			"Voltar",
			function(p)
				Menu.botRefillCategory(p, category or "potion")
			end,
		},
	})
end

-- Respawn privado (VIP) ----------------------------------------------------------

function Menu.botPrivate(player)
	local PH = Gerivia.PrivateHunt
	if not PH or not player:isVip() then
		return Menu.bot(player)
	end
	local rooms = PH.availableFor(player)
	local choices = {}
	for i, r in ipairs(rooms) do
		choices[i] = string.format("%s (nível %d+) - monstros: %s", r.name, r.minLevel, r.countsText) .. (r.dynamic and "" or string.format(" - %d livres de %d", r.free, r.total))
	end
	local msg = #rooms > 0 and "Escolha a hunt. Cada sala é só sua. Os números são os monstros vivos ao mesmo tempo em cada dificuldade (baixa, normal, média, forte, alta); depois de escolher a hunt você escolhe a dificuldade.\nCom o bot ligado, escolher outra hunt troca a sala e continua a caçada. Ao desligar, volta para o templo." or "Nenhuma sala privada configurada no servidor."
	window(player, "Respawn privado (VIP)", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				local r = rooms[idx or 0]
				-- primeiro a dificuldade, depois entra na sala (já com os monstros certos)
				if r then return Menu.botDifficulty(p, Menu.bot, r.id) end
				Menu.bot(p)
			end,
		},
		{ "Voltar", Menu.bot },
	})
end

-- Dificuldade da sala privada: mais monstros vivos ao mesmo tempo.
-- back: para onde voltar (padrão: menu do bot).
-- huntId: hunt ainda não escolhida; a escolha da dificuldade grava e SÓ ENTÃO entra nela.
function Menu.botDifficulty(player, back, huntId)
	back = back or Menu.bot
	local PH = Gerivia.PrivateHunt
	if not PH or not player:isVip() then
		return back(player)
	end
	local h = PH.chosen(player)
	if huntId then
		for _, x in ipairs(Gerivia.PrivateHuntConfig.hunts) do
			if x.id == huntId then h = x end
		end
	end
	local current = PH.difficulty(player)
	local list = Gerivia.PrivateHuntConfig.difficulties
	local choices = {}
	for i, d in ipairs(list) do
		local count = h and Gerivia.privateHuntMonsterCount(h, d.id, h.rooms[1] and #h.rooms[1].spawns or nil)
		choices[i] = d.name .. (count and (" - " .. count .. " monstros") or "") .. (d.id == current.id and " (atual)" or "")
	end
	local msg = (h and ("Hunt: " .. h.name .. ".\n") or "Escolha primeiro a hunt no respawn privado.\n")
		.. (huntId and "Escolha a dificuldade para entrar na hunt.\n" or "")
		.. "Quanto maior a dificuldade, mais monstros vivos ao mesmo tempo na sua sala: mais XP e loot por hora, e mais dano e gasto de poções. Com o bot ligado, a sala muda na hora."
	window(player, "Dificuldade da sala (VIP)", msg, choices, {
		{
			"Escolher",
			function(p, idx)
				local d = list[idx or 0]
				if d then
					local ok, err
					if huntId then ok, err = PH.chooseWith(p, huntId, d.id)
					else ok, err = PH.setDifficulty(p, d.id) end
					if not ok then p:sendCancelMessage(err or "Nao foi possivel trocar a dificuldade.") end
				end
				back(p)
			end,
		},
		{ "Voltar", back },
	})
end

-- Conquistas e ranking ---------------------------------------------------------------

local function back(p)
	Menu.main(p)
end

function Menu.achievements(player)
	local A = Gerivia.Achievements
	local guid = player:getGuid()
	A.check(player)
	local stats = A.loadStats(guid)
	local unlocked = A.loadUnlocked(guid)
	local done = 0
	local choices = {}
	for i, a in ipairs(A.List) do
		local cur, goal, ok = A.progress(stats, a)
		if unlocked[a.id] then
			done = done + 1
			choices[i] = string.format("[ok] %s (%d pts)", a.name, a.points)
		else
			choices[i] = string.format("[  ] %s: %s/%s", a.name, fmt(cur), fmt(goal))
		end
	end
	local msg = string.format("Pontos: %d de %d. Conquistas: %d de %d.\nIdle: %s hunts, %d h. Bot: %d h, %s abates.\nEscolha uma para ver os detalhes.", A.totalPoints(unlocked), A.maxPoints(), done, #A.List, fmt(stats.idleHunts), stats.idleHours, stats.botHours, fmt(stats.botKills))
	window(player, "Conquistas", msg, choices, {
		{
			"Ver",
			function(p, idx)
				local a = A.List[idx]
				if a then
					Menu.achievement(p, a, stats, unlocked)
				end
			end,
		},
		{ "Voltar", back },
	})
end

function Menu.achievement(player, a, stats, unlocked)
	local A = Gerivia.Achievements
	local cur, goal = A.progress(stats, a)
	local lines = {
		a.description,
		"Categoria: " .. (A.CategoryNames[a.category] or a.category),
		string.format("Pontos: %d", a.points),
	}
	local prize = A.rewardText and A.rewardText(a) or ""
	if A.Config.rewardsEnabled and prize ~= "" then
		lines[#lines + 1] = "Prêmio: " .. prize
	end
	if unlocked[a.id] then
		lines[#lines + 1] = "Desbloqueada em " .. os.date("%d/%m/%Y", unlocked[a.id]) .. "."
	else
		lines[#lines + 1] = string.format("Progresso: %s de %s (%d%%)", fmt(cur), fmt(goal), math.floor(cur * 100 / goal))
	end
	window(player, a.name, table.concat(lines, "\n"), {}, {
		{
			"Voltar",
			function(p)
				Menu.achievements(p)
			end,
		},
	})
end

function Menu.ranking(player)
	local A = Gerivia.Achievements
	local lines = { "Pontos de conquista:" }
	local top = A.topPoints(10)
	if #top == 0 then
		lines[#lines + 1] = "  ninguém ainda"
	end
	for i, r in ipairs(top) do
		lines[#lines + 1] = string.format("  %d. %s: %d pts", i, r.name, r.value)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Horas de hunt nos últimos 7 dias (idle + bot):"
	top = A.topHours(os.time() - 7 * 86400, 10)
	if #top == 0 then
		lines[#lines + 1] = "  ninguém ainda"
	end
	for i, r in ipairs(top) do
		lines[#lines + 1] = string.format("  %d. %s: %d h", i, r.name, r.value)
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Ranking completo no site, em Conquistas."
	window(player, "Ranking de hunts", table.concat(lines, "\n"), {}, {
		{ "Voltar", back },
	})
end

function Menu.awards(player)
	local W = Gerivia.Awards
	local lines = {}
	local titles = W.titles(player:getGuid())
	lines[#lines + 1] = #titles > 0 and ("Seus títulos: " .. table.concat(titles, ", ") .. ".") or "Você não tem título agora."
	for _, part in ipairs({ { "daily", "Melhores de ontem" }, { "weekly", "Destaques da semana passada" } }) do
		local res = W.lastResults(part[1])
		lines[#lines + 1] = ""
		lines[#lines + 1] = part[2] .. ":"
		if #res.list == 0 then
			lines[#lines + 1] = "  ainda sem resultado"
		end
		for _, r in ipairs(res.list) do
			lines[#lines + 1] = string.format("  %s: %s (%s)", r.title, r.name, W.valueText(r.category, r.value))
		end
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Fecha todo dia às 00:00 (Brasília); a semana fecha na virada de domingo."
	lines[#lines + 1] = "Prêmio: boost em Boosts e título (24 h no dia, 7 dias na semana)."
	lines[#lines + 1] = "A cada 100 níveis: baú no inbox, boost e título."
	lines[#lines + 1] = "Pódio completo no site, em Premiações."
	window(player, "Premiações", table.concat(lines, "\n"), {}, {
		{ "Voltar", back },
	})
end

local function timeLeft(endsAt)
	local secs = math.max(0, endsAt - os.time())
	if secs >= 86400 then
		return string.format("%d d %d h", math.floor(secs / 86400), math.floor((secs % 86400) / 3600))
	end
	return string.format("%d h %d min", math.floor(secs / 3600), math.floor((secs % 3600) / 60))
end

function Menu.guildRanking(player)
	local G = Gerivia.Tournament
	local lines = {}
	if G and G.Config.enabled then
		local M = Gerivia.Missions
		local t = os.time()
		local week, _, weekEnd = M.period("weekly", t)
		G.update(player)
		lines[#lines + 1] = string.format("Torneio de guildas da semana (termina em %s):", timeLeft(weekEnd))
		local top = G.standings(week, 10)
		if #top == 0 then
			lines[#lines + 1] = "  nenhuma guilda pontuou ainda"
		end
		for _, r in ipairs(top) do
			lines[#lines + 1] = string.format("  %d. %s: %s pts (%d membros)", r.rank, r.name, fmt(r.points), r.members)
		end
		local gid = G.guildOf(player:getGuid())
		if gid > 0 then
			lines[#lines + 1] = string.format("Você fez %s pts para a sua guilda nesta semana.", fmt(G.myPoints(player:getGuid(), gid, week)))
		else
			lines[#lines + 1] = "Você não está numa guilda. Pontos feitos fora de guilda não contam."
		end
		lines[#lines + 1] = ""
		lines[#lines + 1] = string.format("Pontos: 10 por hora de hunt (idle + bot), %d por task de caça, %d por missão diária.", G.Config.pointsPerTask, G.Config.pointsPerMission)
		local prizes = {}
		for _, pz in ipairs(G.Prizes) do
			local prod = Gerivia.Boosts and Gerivia.Boosts.product(pz.boost)
			prizes[#prizes + 1] = string.format("%dº %s", pz.place, prod and prod.name or pz.boost)
		end
		lines[#lines + 1] = string.format("Prêmio para cada membro com %d+ pts: %s.", G.Config.minPointsForPrize, table.concat(prizes, "; "))
		local last = G.results(week - 1)
		if #last > 0 and last[1].place > 0 then
			local names = {}
			for _, r in ipairs(last) do
				names[#names + 1] = string.format("%dº %s", r.place, r.name)
			end
			lines[#lines + 1] = "Semana passada: " .. table.concat(names, ", ") .. "."
		end
	else
		local A = Gerivia.Achievements
		lines[#lines + 1] = "Horas de hunt nos últimos 7 dias (idle + bot, membros atuais):"
		local top = A.topGuildHours(os.time() - 7 * 86400, 10)
		if #top == 0 then
			lines[#lines + 1] = "  nenhuma guilda ainda"
		end
		for i, r in ipairs(top) do
			lines[#lines + 1] = string.format("  %d. %s: %d h", i, r.name, r.value)
		end
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = "Crie ou entre numa guilda em Mundo > Minha guilda (ou pelo site). Hunt idle em grupo da mesma guilda ganha XP extra."
	window(player, "Torneio de guildas", table.concat(lines, "\n"), {}, {
		{ "Voltar", back },
	})
end

-- Missões diárias e semanais ------------------------------------------------------------


local function rewardText(e)
	local parts = {}
	if e.rewardGold > 0 then
		parts[#parts + 1] = fmt(e.rewardGold) .. " gp"
	end
	if e.rewardXp > 0 then
		parts[#parts + 1] = fmt(e.rewardXp) .. " XP"
	end
	return #parts > 0 and table.concat(parts, " + ") or "sem prêmio"
end

function Menu.missions(player)
	local M = Gerivia.Missions
	local views = M.refresh(player, true)
	if not views then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Missões indisponíveis para este personagem.")
		return
	end
	local entries, choices = {}, {}
	local ready = 0
	-- diárias e semanais numa lista só: prêmios para resgatar no topo, depois por progresso
	local all = {}
	for _, scope in ipairs({ "daily", "weekly" }) do
		for _, e in ipairs(views[scope].list) do
			all[#all + 1] = e
		end
	end
	M.sortReadyFirst(all)
	for _, e in ipairs(all) do
		local tag = e.scope == "daily" and "Diária" or "Semanal"
		local text
		if e.claimedAt > 0 then
			text = string.format("[ok] %s: %s", tag, e.def.name)
		elseif e.done then
			ready = ready + 1
			text = string.format("[resgatar] %s: %s", tag, e.def.name)
		else
			text = string.format("[  ] %s: %s %s/%s", tag, e.def.name, fmt(e.cur), fmt(e.goal))
		end
		entries[#entries + 1] = e
		choices[#choices + 1] = text
	end
	local msg = string.format("Diárias renovam em %s. Semanais renovam em %s.\n%s\nEscolha uma missão para ver o prêmio e resgatar.", timeLeft(views.daily.endsAt), timeLeft(views.weekly.endsAt), ready > 0 and string.format("%d prêmio(s) para resgatar.", ready) or "Cumpra as missões para ganhar ouro e XP.")
	window(player, "Missões", msg, choices, {
		{
			"Ver",
			function(p, idx)
				if entries[idx] then
					Menu.mission(p, entries[idx])
				end
			end,
		},
		{ "Voltar", back },
	})
end

function Menu.mission(player, e)
	local M = Gerivia.Missions
	local lines = {
		e.def.description,
		"Tipo: " .. (M.ScopeNames[e.scope] or e.scope),
		string.format("Progresso: %s de %s", fmt(e.cur), fmt(e.goal)),
		"Prêmio: " .. rewardText(e),
	}
	local buttons = {}
	if e.claimedAt > 0 then
		lines[#lines + 1] = "Prêmio resgatado."
	elseif e.done then
		buttons[#buttons + 1] = {
			"Resgatar",
			function(p)
				local ok, text = M.claim(p, e.scope, e.def.id)
				p:sendTextMessage(ok and MESSAGE_EVENT_ADVANCE or MESSAGE_STATUS, text)
				Menu.missions(p)
			end,
		}
	end
	buttons[#buttons + 1] = {
		"Voltar",
		function(p)
			Menu.missions(p)
		end,
	}
	window(player, e.def.name, table.concat(lines, "\n"), {}, buttons)
end

-- Tasks de caça diárias ------------------------------------------------------------------

local function taskReward(task)
	local parts = { fmt(task.rewardGold) .. " gp" }
	if task.rewardXp > 0 then
		parts[#parts + 1] = fmt(task.rewardXp) .. " XP"
	end
	return table.concat(parts, " + ")
end

local function chestText(streak)
	local T = Gerivia.Tasks
	local r = T.streakReward(streak)
	local parts = {}
	if r.gold and r.gold > 0 then
		parts[#parts + 1] = fmt(r.gold) .. " gp"
	end
	if r.boost and Gerivia.Boosts and Gerivia.Boosts.product(r.boost) then
		parts[#parts + 1] = Gerivia.Boosts.product(r.boost).name
	end
	return table.concat(parts, " + ")
end

function Menu.tasks(player)
	local T = Gerivia.Tasks
	local view = T.refresh(player, true)
	if not view then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Tasks indisponíveis para este personagem.")
		return
	end
	local choices, ready, claimed = {}, 0, 0
	for i, task in ipairs(view.tasks) do
		if task.claimedAt > 0 then
			claimed = claimed + 1
			choices[i] = string.format("[ok] %s: %d %s", task.tierName, task.goal, task.creature)
		elseif task.done then
			ready = ready + 1
			choices[i] = string.format("[resgatar] %s: %d %s", task.tierName, task.goal, task.creature)
		else
			choices[i] = string.format("[  ] %s: %s %s/%s", task.tierName, task.creature, fmt(task.progress), fmt(task.goal))
		end
	end
	local lines = {
		string.format("Renovam em %s. Trocas restantes hoje: %d.", timeLeft(view.dayEnd), view.rerollsLeft),
		"Abates online (com ou sem bot) contam inteiros; na hunt idle da mesma área, metade.",
	}
	if view.chestOpenedToday then
		lines[#lines + 1] = string.format("Baú do caçador de hoje aberto. Sequência: %d dia%s.", view.streak, view.streak == 1 and "" or "s")
	else
		local nextStreak = view.streak + 1
		lines[#lines + 1] = string.format("Resgate as 3 para abrir o Baú do caçador (dia %d seguido: %s).", nextStreak, chestText(nextStreak))
	end
	if ready > 0 then
		lines[#lines + 1] = string.format("%d prêmio(s) para resgatar.", ready)
	end
	window(player, "Tasks de caça", table.concat(lines, "\n"), choices, {
		{
			"Ver",
			function(p, idx)
				local task = view.tasks[idx]
				if task then
					Menu.task(p, task, view)
				end
			end,
		},
		{ "Voltar", back },
	})
end

function Menu.task(player, task, view)
	local T = Gerivia.Tasks
	local lines = {
		T.description(task),
		"Dificuldade: " .. task.tierName,
		string.format("Progresso: %s de %s (online %s, idle %s)", fmt(task.progress), fmt(task.goal), fmt(task.onlineKills), fmt(task.idleKills)),
		"Prêmio: " .. taskReward(task),
	}
	local buttons = {}
	if task.claimedAt > 0 then
		lines[#lines + 1] = "Prêmio resgatado."
	elseif task.done then
		buttons[#buttons + 1] = {
			"Resgatar",
			function(p)
				local ok, text = T.claim(p, task.slot)
				p:sendTextMessage(ok and MESSAGE_EVENT_ADVANCE or MESSAGE_STATUS, text)
				Menu.tasks(p)
			end,
		}
	else
		lines[#lines + 1] = string.format("Dica: a hunt idle em %s também conta.", task.areaName)
		if view.rerollsLeft > 0 then
			lines[#lines + 1] = "Trocar sorteia outra criatura da mesma dificuldade e zera o progresso."
			buttons[#buttons + 1] = {
				"Trocar",
				function(p)
					local ok, text = T.reroll(p, task.slot)
					p:sendTextMessage(ok and MESSAGE_EVENT_ADVANCE or MESSAGE_STATUS, text)
					Menu.tasks(p)
				end,
			}
		end
	end
	buttons[#buttons + 1] = {
		"Voltar",
		function(p)
			Menu.tasks(p)
		end,
	}
	window(player, "Task " .. task.tierName, table.concat(lines, "\n"), {}, buttons)
end

-- Boosts ---------------------------------------------------------------------------------

function Menu.boosts(player)
	local GB = Gerivia.Boosts
	local inv = GB.inventory(player:getAccountId())
	local choices = {}
	for i, it in ipairs(inv) do
		choices[i] = string.format("%dx %s", it.count, it.product.name)
	end
	local lines = {}
	local active = GB.statusLines(player)
	if #active > 0 then
		lines[#lines + 1] = "Ativos agora:"
		for _, l in ipairs(active) do
			lines[#lines + 1] = "  " .. l
		end
	else
		lines[#lines + 1] = "Nenhum boost ativo."
	end
	lines[#lines + 1] = ""
	if #inv > 0 then
		lines[#lines + 1] = "Guardados na conta (servem em qualquer personagem). Escolha um para ver e usar."
		lines[#lines + 1] = "O tempo de XP e loot só corre com o personagem online."
	else
		lines[#lines + 1] = "Você não tem boosts guardados. Ganhe nas conquistas ou compre na Loja do site."
	end
	window(player, "Boosts", table.concat(lines, "\n"), choices, {
		{
			"Ver",
			function(p, idx)
				local it = inv[idx]
				if it then
					Menu.boost(p, it.product, it.count)
				end
			end,
		},
		{ "Voltar", back },
	})
end

function Menu.boost(player, product, count)
	local GB = Gerivia.Boosts
	local lines = { GB.describe(product), string.format("Guardados: %d", count) }
	local why = GB.cannotUse(player, product)
	if why then
		lines[#lines + 1] = ""
		lines[#lines + 1] = why
	end
	window(player, product.name, table.concat(lines, "\n"), {}, {
		{
			"Usar",
			function(p)
				local ok, err = GB.use(p, product.id)
				if not ok then
					p:sendCancelMessage(err)
				end
				Menu.boosts(p)
			end,
		},
		{
			"Voltar",
			function(p)
				Menu.boosts(p)
			end,
		},
	})
end

local talk = TalkAction("!menu")

function talk.onSay(player, words, param)
	Menu.main(player)
	return true
end

talk:groupType("normal")
talk:register()
