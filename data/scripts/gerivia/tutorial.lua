-- Gerivia: tutorial guiado (primeiros passos).
--   !tutorial   abre a janela do tutorial (também fica no topo do !menu enquanto não termina)
-- Passos e prêmios em data/scripts/lib/gerivia_tutorial.lua.
--
-- Estado no kv do personagem, escopo "gerivia-tutorial":
--   state      "active", "done" ou "skipped"
--   step-<id>  quando o passo foi cumprido
--   kills      abates contados para o passo "kills"
-- Como cada passo é detectado:
--   menu   Gerivia.Menu.main chama Gerivia.Tutorial.mark(player, "menu")
--   kills  callback de loot (dono do corpo)
--   claim  prêmio resgatado em gerivia_mission_status ou gerivia_task_status
--   bot    bot ligado (Gerivia.Bot.active)
--   idle   alguma hunt idle do personagem em idle_hunts (vale no login seguinte)

Gerivia = Gerivia or {}
local Tu = Gerivia.Tutorial

local function cfg()
	return Tu.Config
end

local function store(player)
	return player:kv():scoped("gerivia-tutorial")
end

-- personagens no tutorial que estão online (id da criatura -> true)
Tu.online = Tu.online or {}

function Tu.state(player)
	return store(player):get("state")
end

function Tu.isActive(player)
	return cfg().enabled and Tu.state(player) == "active"
end

function Tu.doneMap(player)
	local s = store(player)
	local done = {}
	for _, step in ipairs(Tu.Steps) do
		if (s:get("step-" .. step.id) or 0) > 0 then
			done[step.id] = true
		end
	end
	return done
end

local function count(q)
	local resultId = db.storeQuery(q)
	if not resultId then
		return 0
	end
	local v = Result.getNumber(resultId, "c") or 0
	Result.free(resultId)
	return v
end

local function finish(player)
	local s = store(player)
	local already = (s:get("finished-at") or 0) > 0
	s:set("state", "done")
	Tu.online[player:getId()] = nil
	if already then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Tutorial concluído de novo. Os prêmios só valem uma vez.")
		return
	end
	s:set("finished-at", os.time())
	local parts = {}
	local gold = cfg().finalGold or 0
	if gold > 0 then
		player:setBankBalance(player:getBankBalance() + gold)
		parts[#parts + 1] = gold .. " gp no banco"
	end
	local B = Gerivia.Boosts
	local boostId = cfg().finalBoost
	if boostId and B and B.Config.enabled and B.product(boostId) then
		local acc = player:getAccountId()
		if count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = %d AND `source` = 'tutorial'", acc)) == 0 and B.grant(acc, boostId, 1, "tutorial", "conta") then
			parts[#parts + 1] = B.product(boostId).name .. " (no painel Gerivia, em Boosts)"
		end
	end
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	logger.info("[GeriviaTutorial] {} terminou o tutorial", player:getName())
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Tutorial concluído! Prêmio final: " .. (#parts > 0 and table.concat(parts, " e ") or "parabéns") .. ". Acompanhe seus personagens também pelo site, em gerivia.com.")
end

-- Marca um passo como cumprido (se o personagem está no tutorial). Devolve true se marcou agora.
function Tu.mark(player, stepId)
	if not player or not Tu.isActive(player) then
		return false
	end
	local step = Tu.step(stepId)
	local s = store(player)
	if not step or (s:get("step-" .. stepId) or 0) > 0 then
		return false
	end
	s:set("step-" .. stepId, os.time())
	if (step.gold or 0) > 0 then
		player:setBankBalance(player:getBankBalance() + step.gold)
	end
	if CONST_ME_GIFT_WRAPS then
		player:getPosition():sendMagicEffect(CONST_ME_GIFT_WRAPS)
	end
	local done = Tu.doneMap(player)
	local nextStep, n = Tu.current(done)
	if not nextStep then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Tutorial: %s cumprido (+%d gp).", step.name, step.gold or 0))
		finish(player)
		return true
	end
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Tutorial %d/%d: %s cumprido (+%d gp no banco). Próximo passo: %s. %s", n, #Tu.Steps, step.name, step.gold or 0, nextStep.name, Tu.text(nextStep)))
	return true
end

-- Confere os passos que dependem do banco ou de outros sistemas.
function Tu.check(player)
	if not Tu.isActive(player) then
		Tu.online[player:getId()] = nil
		return
	end
	local guid = player:getGuid()
	local done = Tu.doneMap(player)
	if not done.claim then
		local claimed = count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_mission_status` WHERE `player_id` = %d AND `claimed_at` > 0", guid))
		if claimed == 0 and Gerivia.Tasks then
			claimed = count(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_task_status` WHERE `player_id` = %d AND `claimed_at` > 0", guid))
		end
		if claimed > 0 then
			Tu.mark(player, "claim")
		end
	end
	if not done.bot and Gerivia.Bot and Gerivia.Bot.active and Gerivia.Bot.active[player:getId()] then
		Tu.mark(player, "bot")
	end
	if not done.idle and count(string.format("SELECT COUNT(*) AS `c` FROM `idle_hunts` WHERE `player_id` = %d", guid)) > 0 then
		Tu.mark(player, "idle")
	end
end

-- Painel do cliente (panel_hud.lua) ----------------------------------------------------------

function Tu.restart(player)
	store(player):set("state", "active")
	Tu.online[player:getId()] = true
end

function Tu.skip(player)
	store(player):set("state", "skipped")
	Tu.online[player:getId()] = nil
end

function Tu.killsDone(player)
	return store(player):get("kills") or 0
end

-- Janelas -----------------------------------------------------------------------------------

local function window(player, title, message, choices, buttons)
	if Gerivia.Menu and Gerivia.Menu.window then
		return Gerivia.Menu.window(player, title, message, choices, buttons)
	end
end

function Tu.show(player)
	if not cfg().enabled then
		return
	end
	local state = Tu.state(player)
	if state ~= "active" then
		local lines = { state == "skipped" and "Você pulou o tutorial." or "Você já terminou o tutorial." }
		lines[#lines + 1] = "Quer fazer de novo? Os prêmios não se repetem, mas os passos continuam valendo como guia."
		window(player, "Primeiros passos", table.concat(lines, "\n"), {}, {
			{
				"Recomeçar",
				function(p)
					store(p):set("state", "active")
					Tu.online[p:getId()] = true
					Tu.show(p)
				end,
			},
			{ "Fechar", function() end },
		})
		return
	end
	local done = Tu.doneMap(player)
	local cur, n = Tu.current(done)
	if not cur then
		finish(player)
		return
	end
	local choices = {}
	for i, s in ipairs(Tu.Steps) do
		choices[i] = (done[s.id] and "[ok] " or "[  ] ") .. s.name
	end
	local lines = {
		string.format("Passo %d de %d: %s", n + 1, #Tu.Steps, cur.name),
		Tu.text(cur),
		string.format("Prêmio do passo: %d gp. No fim: %d gp e um boost de XP.", cur.gold or 0, cfg().finalGold or 0),
	}
	if cur.id == "kills" then
		lines[#lines + 1] = string.format("Abates: %d de %d.", math.min(store(player):get("kills") or 0, cfg().killsGoal), cfg().killsGoal)
	end
	window(player, string.format("Primeiros passos (%d de %d)", n, #Tu.Steps), table.concat(lines, "\n"), choices, {
		{
			"Ver",
			function(p, idx)
				local s = Tu.Steps[idx]
				if not s then
					return
				end
				local d = Tu.doneMap(p)
				window(p, s.name, Tu.text(s) .. (d[s.id] and "\n\nJá cumprido." or ""), {}, {
					{
						"Voltar",
						function(pp)
							Tu.show(pp)
						end,
					},
				})
			end,
		},
		{
			"Pular tutorial",
			function(p)
				window(p, "Pular o tutorial?", "Você não recebe os prêmios que faltam. Dá para recomeçar depois no painel Gerivia, em Primeiros passos.", {}, {
					{
						"Pular",
						function(pp)
							store(pp):set("state", "skipped")
							Tu.online[pp:getId()] = nil
							pp:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Tutorial pulado. Dá para voltar a ele no painel Gerivia, em Primeiros passos.")
						end,
					},
					{
						"Voltar",
						function(pp)
							Tu.show(pp)
						end,
					},
				})
			end,
		},
		{ "Fechar", function() end },
	})
end

-- Eventos ------------------------------------------------------------------------------------

local login = CreatureEvent("GeriviaTutorialLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	local group = player:getGroup()
	if group and group:getId() > cfg().maxPublicGroupId then
		return true
	end
	local s = store(player)
	local state = s:get("state")
	if not state then
		state = player:getLevel() <= cfg().maxLevelToStart and "active" or "done"
		s:set("state", state)
		s:set("started-at", os.time())
	end
	if state ~= "active" then
		return true
	end
	Tu.online[player:getId()] = true
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if not p or not Tu.isActive(p) then
			return
		end
		Tu.check(p)
		if Tu.isActive(p) then
			local cur = Tu.current(Tu.doneMap(p))
			if cur then
				p:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Tutorial: " .. cur.name .. ". " .. Tu.text(cur))
			end
			Tu.show(p)
		end
	end, 4000)
	return true
end
login:register()

local kill = EventCallback("GeriviaTutorialKill")
function kill.monsterPostDropLoot(monster, corpse)
	if not cfg().enabled or not monster or not corpse or monster:getMaster() then
		return
	end
	local player = Player(corpse:getCorpseOwner())
	if not player or not Tu.online[player:getId()] then
		return
	end
	local s = store(player)
	if (s:get("step-kills") or 0) > 0 then
		return
	end
	local k = (s:get("kills") or 0) + 1
	s:set("kills", k)
	if k >= cfg().killsGoal then
		Tu.mark(player, "kills")
	end
end
kill:register()

local logout = CreatureEvent("GeriviaTutorialLogout")
function logout.onLogout(player)
	Tu.online[player:getId()] = nil
	return true
end
logout:register()

local tick = GlobalEvent("GeriviaTutorialCheck")
function tick.onThink()
	if not cfg().enabled then
		return true
	end
	for pid in pairs(Tu.online) do
		local p = Player(pid)
		if p then
			Tu.check(p)
		else
			Tu.online[pid] = nil
		end
	end
	return true
end
tick:interval(Tu.Config.checkSeconds * 1000)
tick:register()

local talk = TalkAction("!tutorial")
function talk.onSay(player)
	Tu.show(player)
	return true
end
talk:groupType("normal")
talk:register()
