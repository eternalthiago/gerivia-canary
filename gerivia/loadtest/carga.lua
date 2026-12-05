-- Gerivia: teste de carga. NÃO vai para produção: só é montado pelo
-- docker-compose.carga.yml em data/scripts/gerivia_carga/.
--
-- Personagens "Carga NNNN" (criados pelo carga.py) entram, vão para um ponto livre fora da
-- zona protegida perto do templo, recebem poções e uma arma e ligam o bot oficial do Gerivia.
-- Cada um ganha CARGA.monstersPerBot criaturas por perto, que renascem a cada 15 s.
-- A cada 10 s o servidor registra no log: jogadores, monstros e o atraso do dispatcher
-- (quanto um evento marcado para daqui a 250 ms realmente demora a mais).

local CARGA = {
	monster = "Rotworm",
	monstersPerBot = 3,
	spotSpacing = 6,
	searchRadius = 120,
	potions = 300,
	-- true: grava os valores padrão do bot no KV ao entrar. Servia para simular a correção do
	-- Bot.getSettings antes do cache em memória (online_bot.lua); hoje não muda o resultado e
	-- fica só para comparar com versões antigas do servidor.
	prefillBotDefaults = os.getenv("CARGA_PREFILL") == "1",
}

Gerivia.BotConfig.dailyMinutes = 100000 -- sem limite diário durante o teste
Gerivia.BotConfig.vipDailyMinutes = 100000

local spots, nextSpot = {}, 1
local mobs = {} -- playerGuid -> { spot = pos, list = { monsterId... } }

local function isFreeSpot(pos)
	local tile = Tile(pos)
	if not tile or not tile:getGround() then
		return false
	end
	if tile:hasFlag(TILESTATE_PROTECTIONZONE) or tile:getHouse() or tile:hasProperty(CONST_PROP_BLOCKSOLID) or tile:hasProperty(CONST_PROP_BLOCKPATH) then
		return false
	end
	if tile:getTopCreature() then
		return false
	end
	return true
end

local function buildSpots()
	local towns = Game.getTowns()
	local center = towns[1] and towns[1]:getTemplePosition() or Position(32369, 32241, 7)
	for _, t in ipairs(towns) do
		if t:getId() == 8 then -- Thais no datapack global
			center = t:getTemplePosition()
		end
	end
	local r, step = CARGA.searchRadius, CARGA.spotSpacing
	for dx = -r, r, step do
		for dy = -r, r, step do
			local p = Position(center.x + dx, center.y + dy, center.z)
			-- precisa de vizinhos livres para as criaturas
			local around = 0
			for ox = -1, 1 do
				for oy = -1, 1 do
					if isFreeSpot(Position(p.x + ox, p.y + oy, p.z)) then
						around = around + 1
					end
				end
			end
			if around >= 7 then
				spots[#spots + 1] = p
			end
		end
	end
	logger.info("[Carga] {} pontos de caça perto de {},{},{}", #spots, center.x, center.y, center.z)
end

local function spawnAround(guid)
	local entry = mobs[guid]
	local player = Player(guid)
	if not entry or not player then
		return
	end
	local alive = {}
	for _, id in ipairs(entry.list) do
		if Monster(id) then
			alive[#alive + 1] = id
		end
	end
	local base = player:getPosition()
	local tries = 0
	while #alive < CARGA.monstersPerBot and tries < 12 do
		tries = tries + 1
		local p = Position(base.x + math.random(-3, 3), base.y + math.random(-3, 3), base.z)
		if isFreeSpot(p) then
			local m = Game.createMonster(CARGA.monster, p, false, true)
			if m then
				alive[#alive + 1] = m:getId()
			end
		end
	end
	entry.list = alive
end

local function setup(player)
	-- ids fixos: ItemType("sword") resolve para a espada decorativa 5857, que não vai para a mão
	local bp = 2854 -- backpack
	if bp > 0 and not player:getSlotItem(CONST_SLOT_BACKPACK) then
		player:addItem(bp, 1, false, 1, CONST_SLOT_BACKPACK)
	end
	local weapon = 3264 -- sword
	if weapon > 0 and not player:getSlotItem(CONST_SLOT_LEFT) then
		player:addItem(weapon, 1, false, 1, CONST_SLOT_LEFT)
	end
	local pot = 266 -- health potion
	if pot > 0 and player:getItemCount(pot) < 50 then
		player:addItem(pot, CARGA.potions)
	end
	-- capacidade alta: sem isso o bot para com "capacidade cheia" e a carga cai durante o teste
	player:setCapacity(1000000)
	player:registerEvent("GeriviaCargaPrepareDeath")
	local store = player:kv():scoped("gerivia-bot")
	store:set("healAt", 60)
	store:set("healPotion", "health potion")
	store:set("targets", "")
	store:set("route", "")
	if CARGA.prefillBotDefaults then
		local defaults = { manaAt = 0, manaPotion = "", healSpellAt = 0, healSpell = "", attackSpells = "", sellList = "", refillAmount = 0, refillList = "" }
		for k, v in pairs(defaults) do
			if store:get(k) == nil then
				store:set(k, v)
			end
		end
	end
	if #spots == 0 then
		return
	end
	local spot = spots[nextSpot]
	nextSpot = nextSpot % #spots + 1
	player:teleportTo(spot, true)
	mobs[player:getGuid()] = { list = {} }
	spawnAround(player:getGuid())
	local pid = player:getId()
	addEvent(function()
		local p = Player(pid)
		if p and Gerivia.Bot and not Gerivia.Bot.active[pid] then
			local ok, err = Gerivia.Bot.start(p)
			if not ok then
				logger.warn("[Carga] bot de {} não ligou: {}", p:getName(), tostring(err))
			end
		end
	end, 2000)
end

local login = CreatureEvent("GeriviaCargaLogin")
function login.onLogin(player)
	if player:getName():find("^Carga ") then
		setup(player)
	end
	return true
end
login:register()

-- Bots não morrem no teste (valkyries e bears passeiam pelos pontos): a morte cancelaria o bot e
-- tiraria o jogador do jogo. Contamos quantas mortes teriam acontecido.
local saved = 0
local prepareDeath = CreatureEvent("GeriviaCargaPrepareDeath")
function prepareDeath.onPrepareDeath(creature, killer, realDamage)
	if creature:isPlayer() and creature:getName():find("^Carga ") then
		saved = saved + 1
		creature:addHealth(creature:getMaxHealth())
		return false
	end
	return true
end
prepareDeath:register()

local startup = GlobalEvent("GeriviaCargaStartup")
function startup.onStartup()
	logger.info("[Carga] prefillBotDefaults={}", tostring(CARGA.prefillBotDefaults))
	buildSpots()
	return true
end
startup:register()

local respawn = GlobalEvent("GeriviaCargaRespawn")
function respawn.onThink()
	for guid in pairs(mobs) do
		if Player(guid) then
			spawnAround(guid)
		else
			mobs[guid] = nil
		end
	end
	return true
end
respawn:interval(15000)
respawn:register()

-- Medidor de atraso do dispatcher.
local lag = { n = 0, sum = 0, max = 0 }
local function probe(expected)
	local delay = math.max(0, systemTime() - expected)
	lag.n, lag.sum, lag.max = lag.n + 1, lag.sum + delay, math.max(lag.max, delay)
	addEvent(probe, 250, systemTime() + 250)
end
addEvent(probe, 250, systemTime() + 250)

local report = GlobalEvent("GeriviaCargaReport")
function report.onThink()
	local bots = 0
	for _ in pairs(Gerivia.Bot and Gerivia.Bot.active or {}) do
		bots = bots + 1
	end
	logger.info("[Carga] jogadores={} bots={} monstros={} atraso_medio_ms={} atraso_max_ms={}", Game.getPlayerCount(), bots, Game.getMonsterCount(), lag.n > 0 and math.floor(lag.sum / lag.n) or 0, lag.max)
	lag.n, lag.sum, lag.max = 0, 0, 0
	local kills = 0
	for _, st in pairs(Gerivia.Bot and Gerivia.Bot.active or {}) do
		kills = kills + (st.kills or 0)
	end
	logger.info("[CargaAbates] abates_total={} mortes_evitadas={}", kills, saved)
	return true
end
report:interval(10000)
report:register()

-- Raids forçadas durante o teste (CARGA_RAIDS="Nomad,Undead Darashia,..."), uma a cada
-- CARGA_RAID_EVERY segundos (padrão 90), em rodízio. Serve para medir o pico das raids grandes.
local raidList = {}
for name in string.gmatch(os.getenv("CARGA_RAIDS") or "", "[^,]+") do
	raidList[#raidList + 1] = name:gsub("^%s+", ""):gsub("%s+$", "")
end
if #raidList > 0 then
	local raidIndex = 0
	local raidTick = GlobalEvent("GeriviaCargaRaids")
	function raidTick.onThink()
		if Game.getPlayerCount() < 10 then
			return true
		end
		raidIndex = raidIndex % #raidList + 1
		local ok = Game.startRaid(raidList[raidIndex])
		logger.info("[CargaRaid] raid={} iniciada={} monstros={}", raidList[raidIndex], tostring(ok), Game.getMonsterCount())
		return true
	end
	raidTick:interval((tonumber(os.getenv("CARGA_RAID_EVERY")) or 90) * 1000)
	raidTick:register()
end

-- Gravação geral forçada (CARGA_SAVE_EVERY segundos): limpeza do mapa + saveServer(), a gravação de todos
-- os jogadores de uma vez (o que rodava de hora em hora antes da gravação espalhada). A parada aparece
-- no atraso_max_ms do [Carga]. Para medir a gravação espalhada, deixe CARGA_SAVE_EVERY vazio e use
-- GERIVIA_ROLLING_SAVE_MINUTES (ex.: 3 = cada jogador gravado a cada 3 min) e GERIVIA_WORLD_SAVE_MINUTES.
local saveEvery = tonumber(os.getenv("CARGA_SAVE_EVERY") or "")
if saveEvery and saveEvery > 0 then
	local saveTick = GlobalEvent("GeriviaCargaSave")
	function saveTick.onThink()
		if Game.getPlayerCount() < 10 then
			return true
		end
		local cleaned = cleanMap()
		saveServer()
		-- systemTime() fica parado dentro do mesmo ciclo do jogo: a duração real é o atraso_max_ms do [Carga]
		logger.info("[CargaSave] jogadores={} itens_limpos={} (gravação geral feita; ver atraso_max_ms)", Game.getPlayerCount(), tostring(cleaned))
		return true
	end
	saveTick:interval(saveEvery * 1000)
	saveTick:register()
end
