-- Gerivia: teste de carga no servidor real (07/12, antes da abertura).
--
-- DESLIGADO por padrão: só faz alguma coisa com GERIVIA_CARGA=1 no ambiente do container.
-- Personagens "Carga NNNN" (contas carga0001..., e-mail cargaNNNN@carga.invalid). Dois jeitos de entrar:
--   * pelo cliente (gerivia/loadtest/carga-cliente.py, de outra máquina, pelo mesmo caminho do jogador):
--     a conta precisa de senha, dada em "criar N <sha1 da senha>";
--   * sem cliente ("iniciar N"), pelo caminho do revezamento (Game.loginBotCharacter).
-- Ao entrar, de qualquer jeito, cada um vai para a sala privada (VIP) de uma
-- hunt do nível dele, com a configuração do Assistente (Bot.applyPreset) e reposição automática,
-- e liga o bot oficial. As salas ficam na região vazia do mapa (autoRooms): nada aparece no
-- mapa dos jogadores.
--
-- Comandos (uma linha no arquivo /tmp/gerivia-carga-cmd dentro do container, lido a cada 2 s;
-- use gerivia/loadtest/carga-real.sh):
--   criar N [H]    cria as contas e personagens que faltam até N (níveis 20 a 200, 4 vocações);
--                  H = sha1 (hex) da senha: vale para todas as contas do kit. Sem H ninguém entra pelo cliente.
--   iniciar N      põe online até N personagens no total (1 a cada CARGA_LOGIN_MS, padrão 400 ms)
--   parar          tira todos do jogo (o bot desliga e o personagem é salvo)
--   apagar         parar + apaga contas e personagens "carga" do banco
-- A cada 10 s: linha [Carga] no log e em /tmp/gerivia-carga.csv (jogadores, bots, salas,
-- monstros, atraso do dispatcher). Vigia: atraso médio acima de CARGA_VIGIA_MS (padrão 300) em
-- 3 relatórios seguidos -> parar.

if os.getenv("GERIVIA_CARGA") ~= "1" then
	return
end

local CMD_FILE = "/tmp/gerivia-carga-cmd"
local CSV_FILE = "/tmp/gerivia-carga.csv"
local LOGIN_MS = tonumber(os.getenv("CARGA_LOGIN_MS") or "") or 400
local VIGIA_MS = tonumber(os.getenv("CARGA_VIGIA_MS") or "") or 300
local TOWN = tonumber(os.getenv("CARGA_TOWN") or "") or 8
local NO_LOGIN_PASSWORD = "carga-sem-login" -- não é hash válido: ninguém entra nessas contas
-- Marca das contas do kit: nome carga* e e-mail <nome>@carga.invalid (.invalid nunca existe). O site
-- cria contas com nome g<número>, então nenhum jogador consegue uma conta com essa marca.
local MAIL_DOMAIN = "@carga.invalid"
local KIT_ACCOUNT = "`a`.`name` LIKE 'carga%' AND `a`.`email` = CONCAT(`a`.`name`, '" .. MAIL_DOMAIN .. "')"

-- nível -> peso (%). As hunts começam no nível 20.
local LEVELS = { { 20, 20 }, { 50, 30 }, { 100, 30 }, { 200, 20 } }
local DIFFICULTY = { { "baixa", 50 }, { "media", 30 }, { "alta", 20 } }

Gerivia = Gerivia or {}
Gerivia.Carga = Gerivia.Carga or { online = {}, queue = {}, saved = 0, highLag = 0, logins = 0, loginFails = 0 }
local C = Gerivia.Carga

local function log(fmt, ...)
	logger.info("[Carga] " .. fmt, ...)
end

local function pickWeighted(list, i)
	local total = 0
	for _, e in ipairs(list) do
		total = total + e[2]
	end
	local x = (i * 37) % total -- determinístico: a mesma conta tem sempre o mesmo perfil
	for _, e in ipairs(list) do
		if x < e[2] then
			return e[1]
		end
		x = x - e[2]
	end
	return list[1][1]
end

-- Perfil do personagem i -----------------------------------------------------------------------

local function profile(i)
	local voc = (i - 1) % 4 + 1 -- 1 sorcerer, 2 druid, 3 paladin, 4 knight
	local level = pickWeighted(LEVELS, math.floor((i - 1) / 4) + 1) -- as 4 vocações com os mesmos níveis
	local d = level - 8
	local hp, mana, cap
	if voc == 4 then
		hp, mana, cap = 185 + 15 * d, 90 + 5 * d, 470 + 25 * d
	elseif voc == 3 then
		hp, mana, cap = 185 + 10 * d, 90 + 15 * d, 470 + 20 * d
	else
		hp, mana, cap = 185 + 5 * d, 90 + 30 * d, 470 + 10 * d
	end
	local melee = voc == 4 and math.min(110, 40 + math.floor(level / 3)) or 10
	local dist = voc == 3 and math.min(110, 40 + math.floor(level / 3)) or 10
	local magic = (voc <= 2 and math.min(100, 5 + math.floor(level / 3))) or (voc == 3 and math.min(30, 2 + math.floor(level / 10))) or math.min(12, 1 + math.floor(level / 20))
	return { voc = voc, level = level, hp = hp, mana = mana, cap = cap, melee = melee, dist = dist, magic = magic }
end

local function expForLevel(l)
	l = l - 1
	return math.floor((50 * l * l * l - 150 * l * l + 400 * l) / 3)
end

local function name(i)
	return string.format("Carga %04d", i)
end

-- Criar contas -----------------------------------------------------------------------------

-- Só personagens das contas do kit (e-mail marcado): um jogador real chamado "Carga 0001" fica de fora.
local function playerGuid(n)
	local q = db.storeQuery("SELECT `p`.`id` FROM `players` `p` JOIN `accounts` `a` ON `a`.`id` = `p`.`account_id` WHERE `p`.`name` = "
		.. db.escapeString(n) .. " AND " .. KIT_ACCOUNT)
	if not q then
		return nil
	end
	local id = Result.getNumber(q, "id")
	Result.free(q)
	return id
end

local function createOne(i, passHash)
	local n = name(i)
	local taken = db.storeQuery("SELECT `id` FROM `players` WHERE `name` = " .. db.escapeString(n))
	if taken then
		Result.free(taken)
		return false
	end
	local p = profile(i)
	local acc = string.format("carga%04d", i)
	local mail = acc .. MAIL_DOMAIN
	-- VIP por 30 dias (salas privadas e reposição); e-mail .invalid: nenhum aviso sai por e-mail
	db.query(string.format("INSERT INTO `accounts` (`name`, `password`, `email`, `creation`, `lastday`) VALUES (%s, %s, %s, %d, %d)",
		db.escapeString(acc), db.escapeString(passHash or NO_LOGIN_PASSWORD), db.escapeString(mail), os.time(), os.time() + 30 * 86400))
	local q = db.storeQuery("SELECT `id` FROM `accounts` WHERE `name` = " .. db.escapeString(acc) .. " AND `email` = " .. db.escapeString(mail))
	if not q then
		return false -- nome de conta já usado por outra pessoa
	end
	local accId = Result.getNumber(q, "id")
	Result.free(q)
	db.query(string.format(
		"INSERT INTO `players` (`name`, `group_id`, `account_id`, `level`, `vocation`, `health`, `healthmax`, `experience`, `lookbody`, `lookfeet`, `lookhead`, `looklegs`, `looktype`, `maglevel`, `mana`, `manamax`, `town_id`, `conditions`, `cap`, `sex`, `skill_sword`, `skill_axe`, `skill_club`, `skill_dist`, `skill_shielding`) "
			.. "VALUES (%s, 1, %d, %d, %d, %d, %d, %d, 106, 95, 78, 116, 128, %d, %d, %d, %d, '', %d, 1, %d, %d, %d, %d, %d)",
		db.escapeString(n), accId, p.level, p.voc, p.hp, p.hp, expForLevel(p.level), p.magic, p.mana, p.mana, TOWN, p.cap,
		p.melee, p.melee, p.melee, p.dist, p.voc == 4 and p.melee or 30))
	return true
end

-- Itens ----------------------------------------------------------------------------------------

-- ItemType por nome pode cair num item decorativo (ex.: "sword" -> 5857): só vale arma de verdade.
local function weaponId(names)
	for _, n in ipairs(names) do
		local it = ItemType(n)
		if it and it:getId() > 0 and it:getWeaponType() ~= WEAPON_NONE then
			return it:getId()
		end
	end
	return 0
end

local WEAPONS = {
	[1] = { { 0, { "wand of vortex" } }, { 30, { "wand of decay", "wand of dragonbreath" } }, { 65, { "wand of inferno", "wand of cosmic energy" } } },
	[2] = { { 0, { "snakebite rod" } }, { 30, { "necrotic rod", "moonlight rod" } }, { 65, { "underworld rod", "terra rod" } } },
	[3] = { { 0, { "bow" } } },
	[4] = { { 0, { "fire sword", "bright sword" } }, { 80, { "giant sword", "fire sword" } } },
}

local function weaponFor(voc, level)
	local pick = nil
	for _, e in ipairs(WEAPONS[voc] or {}) do
		if level >= e[1] then
			pick = e[2]
		end
	end
	local id = pick and weaponId(pick) or 0
	if id == 0 and voc == 4 then
		id = 3264 -- sword
	end
	return id
end

-- Armadura básica pelo nível (sem ela os personagens apanham muito mais que um jogador de verdade)
local ARMOR = {
	{ 0, { [CONST_SLOT_HEAD] = "brass helmet", [CONST_SLOT_ARMOR] = "brass armor", [CONST_SLOT_LEGS] = "brass legs", [CONST_SLOT_FEET] = "leather boots" } },
	{ 50, { [CONST_SLOT_HEAD] = "steel helmet", [CONST_SLOT_ARMOR] = "plate armor", [CONST_SLOT_LEGS] = "plate legs", [CONST_SLOT_FEET] = "leather boots" } },
	{ 100, { [CONST_SLOT_HEAD] = "crusader helmet", [CONST_SLOT_ARMOR] = "knight armor", [CONST_SLOT_LEGS] = "knight legs", [CONST_SLOT_FEET] = "boots of haste" } },
}

local function dress(player, voc, level)
	local set = ARMOR[1][2]
	for _, e in ipairs(ARMOR) do
		if level >= e[1] then
			set = e[2]
		end
	end
	for slot, n in pairs(set) do
		local it = ItemType(n)
		if it and it:getId() > 0 and not player:getSlotItem(slot) then
			player:addItem(it:getId(), 1, false, 1, slot)
		end
	end
	if voc == 4 and not player:getSlotItem(CONST_SLOT_RIGHT) then
		local shield = ItemType(level >= 100 and "tower shield" or "dwarven shield")
		if shield and shield:getId() > 0 then
			player:addItem(shield:getId(), 1, false, 1, CONST_SLOT_RIGHT)
		end
	end
end

local function give(player, itemName, count)
	if type(itemName) ~= "string" or itemName == "" then
		return
	end
	local it = ItemType(itemName)
	if it and it:getId() > 0 and player:getItemCount(it:getId()) < count then
		player:addItem(it:getId(), count)
	end
end

local function supplies(player, preset)
	local Bot = Gerivia.Bot
	local s = Bot.getSettings(player)
	give(player, s.healPotion, 300)
	give(player, s.manaPotion, 300)
	give(player, s.attackRune, 300)
	for _, r in ipairs(Bot.parseHealRules(s.healRules) or {}) do
		if r.kind ~= "spell" then
			give(player, r.name, 300)
		end
	end
	if preset and preset.attack and preset.attack.ammo then
		give(player, preset.attack.ammo, 600)
	end
end

-- Entrar -----------------------------------------------------------------------------------

local function setup(pid, i)
	local player = Player(pid)
	if not player then
		return
	end
	local Bot, PH = Gerivia.Bot, Gerivia.PrivateHunt
	player:registerEvent("GeriviaCargaPrepareDeath")
	-- a sala privada só abre de zona protegida; na 2ª rodada ele pode voltar onde saiu
	local town = player:getTown()
	if town then
		player:teleportTo(town:getTemplePosition())
	end
	player:setCapacity(10000000) -- sem "capacidade cheia" no meio do teste
	player:setBankBalance(100000000) -- a reposição automática compra pelo banco
	if not player:getSlotItem(CONST_SLOT_BACKPACK) then
		player:addItem(2854, 1, false, 1, CONST_SLOT_BACKPACK)
	end
	local p = profile(i)
	local w = weaponFor(p.voc, p.level)
	if w > 0 and not player:getSlotItem(CONST_SLOT_LEFT) then
		player:addItem(w, 1, false, 1, CONST_SLOT_LEFT)
	end
	dress(player, p.voc, p.level)
	-- hunt do nível: uma das 3 de maior nível mínimo que ele já pode
	local ok = {}
	for _, h in ipairs(Bot.presetHunts()) do
		if h.minLevel <= player:getLevel() then
			ok[#ok + 1] = h
		end
	end
	local hunt = #ok > 0 and (ok[#ok - (i % math.min(3, #ok))] or ok[#ok]) or nil
	if not hunt then
		log("{} sem hunt para o nível {}", player:getName(), player:getLevel())
		return
	end
	local chosen, err = PH.chooseWith(player, hunt.id, pickWeighted(DIFFICULTY, i * 7))
	if not chosen then
		log("{} não escolheu {}: {}", player:getName(), hunt.id, tostring(err))
	end
	local applied, aerr = Bot.applyPreset(player, hunt.id, "all")
	if not applied then
		log("{} sem configuração do Assistente: {}", player:getName(), tostring(aerr))
	end
	supplies(player, Bot.preset(player, hunt.id))
	Bot.presetFix(player, "refill")
	local started, serr = Bot.start(player)
	if not started then
		log("{} bot não ligou: {}", player:getName(), tostring(serr))
	end
end

local function loginOne(i)
	local guid = playerGuid(name(i))
	if not guid then
		return false
	end
	if Player(guid) then
		C.online[guid] = i
		return true
	end
	local player, err = Game.loginBotCharacter(guid)
	if not player then
		C.loginFails = C.loginFails + 1
		log("{} não entrou: {}", name(i), tostring(err))
		return false
	end
	C.online[guid] = i -- o preparo (setup) vem do onLogin, igual a quem entra pelo cliente
	return true
end

local function onlineCount()
	local n = 0
	for guid in pairs(C.online) do
		if Player(guid) then
			n = n + 1
		else
			C.online[guid] = nil
		end
	end
	return n
end

-- Sair -------------------------------------------------------------------------------------

local function removeOne(guid)
	local p = Player(guid)
	C.online[guid] = nil
	if not p then
		return
	end
	if Gerivia.Bot and Gerivia.Bot.active[p:getId()] then
		Gerivia.Bot.stop(p, "teste de carga")
	end
	p:remove() -- p fica inválido daqui em diante
end

-- Sai em lotes de 20 a cada 500 ms: tirar 500 de uma vez salvaria todos no mesmo instante.
local function stopAll(reason, onDone)
	C.queue = {}
	local list = {}
	for guid in pairs(C.online) do
		list[#list + 1] = guid
	end
	-- quem ficou de uma execução anterior (reload do script)
	for _, p in ipairs(Game.getPlayers()) do
		if p:getName():find("^Carga %d%d%d%d$") and not C.online[p:getGuid()] and playerGuid(p:getName()) then
			list[#list + 1] = p:getGuid()
		end
	end
	C.online = {}
	local function batch(from)
		for k = from, math.min(#list, from + 19) do
			removeOne(list[k])
		end
		if from + 20 <= #list then
			addEvent(batch, 500, from + 20)
		else
			log("parar ({}): {} personagens saíram", reason, #list)
			if onDone then
				addEvent(onDone, 2000) -- o último lote ainda está sendo salvo
			end
		end
	end
	if #list == 0 then
		log("parar ({}): ninguém online", reason)
		if onDone then
			onDone()
		end
	else
		batch(1)
	end
	return #list
end

-- Fila de trabalho (criar/entrar), um passo por vez para não travar o jogo ------------------

local working = false
local function work()
	local job = C.queue[1]
	if not job then
		working = false
		return
	end
	if job.kind == "criar" then
		local made = 0
		for _ = 1, 20 do -- 20 contas por passo (~40 consultas)
			if job.i > job.n then
				break
			end
			if createOne(job.i, job.hash) then
				made = made + 1
			end
			job.i = job.i + 1
		end
		job.made = (job.made or 0) + made
		if job.i > job.n then
			table.remove(C.queue, 1)
			log("criar: {} personagens novos (total pedido {})", job.made, job.n)
		end
		addEvent(work, 200)
	elseif job.kind == "iniciar" then
		if onlineCount() >= job.n or job.i > job.n + 50 then
			table.remove(C.queue, 1)
			log("iniciar: {} online (meta {})", onlineCount(), job.n)
			addEvent(work, 100)
			return
		end
		local guidTaken = playerGuid(name(job.i))
		if guidTaken and not Player(guidTaken) then
			loginOne(job.i)
		elseif guidTaken then
			C.online[guidTaken] = job.i
		end
		job.i = job.i + 1
		addEvent(work, LOGIN_MS)
	else
		table.remove(C.queue, 1)
		addEvent(work, 100)
	end
end

local function enqueue(job)
	C.queue[#C.queue + 1] = job
	if not working then
		working = true
		addEvent(work, 100)
	end
end

local function run(line)
	local cmd, arg, extra = line:match("^%s*(%a+)%s*(%d*)%s*(%x*)")
	local n = tonumber(arg)
	if cmd == "criar" and n then
		local hash = nil
		if extra ~= "" then
			if #extra ~= 40 then
				log("criar: senha precisa ser o sha1 em hex (40 letras)")
				return
			end
			hash = extra:lower()
			-- as contas que já existem passam a usar a senha nova
			db.query("UPDATE `accounts` `a` SET `a`.`password` = " .. db.escapeString(hash) .. " WHERE " .. KIT_ACCOUNT)
		end
		log("comando: criar {} ({})", n, hash and "com senha" or "sem senha: só iniciar")
		enqueue({ kind = "criar", n = math.min(n, 2000), i = 1, hash = hash })
	elseif cmd == "iniciar" and n then
		log("comando: iniciar {} (agora {})", n, onlineCount())
		enqueue({ kind = "iniciar", n = math.min(n, 2000), i = 1 })
	elseif cmd == "parar" then
		stopAll("comando")
	elseif cmd == "apagar" then
		-- apaga só depois que o último lote saiu do jogo (e foi salvo)
		stopAll("apagar", function()
			db.query("DELETE `p` FROM `players` `p` JOIN `accounts` `a` ON `a`.`id` = `p`.`account_id` WHERE " .. KIT_ACCOUNT)
			db.query("DELETE `a` FROM `accounts` `a` WHERE " .. KIT_ACCOUNT)
			log("apagar: contas e personagens carga apagados")
		end)
	else
		log("comando desconhecido: {}", line)
	end
end

local reader = GlobalEvent("GeriviaCargaComandos")
function reader.onThink()
	local f = io.open(CMD_FILE, "r")
	if f then
		local text = f:read("*a") or ""
		f:close()
		os.remove(CMD_FILE)
		for line in text:gmatch("[^\r\n]+") do
			run(line)
		end
	end
	return true
end
reader:interval(2000)
reader:register()

-- Entrada (cliente ou iniciar): prepara o personagem 1 s depois de entrar.
local loginEvent = CreatureEvent("GeriviaCargaLogin")
function loginEvent.onLogin(player)
	local n = player:getName()
	local i = tonumber(n:match("^Carga (%d%d%d%d)$") or "")
	if i and playerGuid(n) then
		C.logins = C.logins + 1
		C.online[player:getGuid()] = i
		addEvent(setup, 1000, player:getId(), i)
	end
	return true
end
loginEvent:register()

-- Sem morte no teste: a morte tiraria o bot. Conta quantas teriam acontecido.
local prepareDeath = CreatureEvent("GeriviaCargaPrepareDeath")
function prepareDeath.onPrepareDeath(creature, killer, realDamage)
	if creature:isPlayer() and creature:getName():find("^Carga %d%d%d%d$") then
		C.saved = C.saved + 1
		local key = string.format("%s nível %d", creature:getVocation():getName(), creature:getLevel())
		C.deaths = C.deaths or {}
		C.deaths[key] = (C.deaths[key] or 0) + 1
		creature:addHealth(creature:getMaxHealth())
		return false
	end
	return true
end
prepareDeath:register()

-- Medidor: atraso do dispatcher (evento marcado para daqui a 250 ms, quanto demorou a mais) --

local lag = { n = 0, sum = 0, max = 0 }
local function probe(expected)
	local delay = math.max(0, systemTime() - expected)
	lag.n, lag.sum, lag.max = lag.n + 1, lag.sum + delay, math.max(lag.max, delay)
	addEvent(probe, 250, systemTime() + 250)
end
addEvent(probe, 250, systemTime() + 250)

local csvHeader = false
do -- o arquivo pode ter ficado de uma execução anterior
	local f = io.open(CSV_FILE, "r")
	if f then
		csvHeader = true
		f:close()
	end
end
local report = GlobalEvent("GeriviaCargaRelatorio")
function report.onThink()
	local bots, kills = 0, 0
	for pid, st in pairs(Gerivia.Bot and Gerivia.Bot.active or {}) do
		local p = Player(pid)
		if p and p:getName():find("^Carga ") then
			bots = bots + 1
			kills = kills + (st.kills or 0)
		end
	end
	local rooms = 0
	for _ in pairs(Gerivia.PrivateHunt and Gerivia.PrivateHunt.rooms or {}) do
		rooms = rooms + 1
	end
	local avg = lag.n > 0 and math.floor(lag.sum / lag.n) or 0
	local carga = onlineCount()
	log("jogadores={} carga={} bots={} salas={} monstros={} atraso_medio_ms={} atraso_max_ms={} abates={} mortes_evitadas={} logins={} falhas={}",
		Game.getPlayerCount(), carga, bots, rooms, Game.getMonsterCount(), avg, lag.max, kills, C.saved, C.logins, C.loginFails)
	local f = io.open(CSV_FILE, "a")
	if f then
		if not csvHeader then
			f:write("hora,jogadores,carga,bots,salas,monstros,atraso_medio_ms,atraso_max_ms,abates,mortes_evitadas,logins,falhas\n")
			csvHeader = true
		end
		f:write(string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d\n", os.time(), Game.getPlayerCount(), carga, bots, rooms, Game.getMonsterCount(), avg, lag.max, kills, C.saved, C.logins, C.loginFails))
		f:close()
	end
	-- vigia: jogo lento por 30 s seguidos -> tira a carga
	if carga > 0 and avg > VIGIA_MS then
		C.highLag = C.highLag + 1
		if C.highLag >= 3 then
			log("VIGIA: atraso médio acima de {} ms por 30 s; parando a carga", VIGIA_MS)
			C.highLag = 0
			stopAll("vigia")
		end
	else
		C.highLag = 0
	end
	if C.deaths and next(C.deaths) then
		local parts = {}
		for k, v in pairs(C.deaths) do
			parts[#parts + 1] = k .. "=" .. v
		end
		table.sort(parts)
		logger.info("[CargaMortes] {}", table.concat(parts, " "))
	end
	lag.n, lag.sum, lag.max = 0, 0, 0
	return true
end
report:interval(10000)
report:register()

log("kit de carga LIGADO (GERIVIA_CARGA=1): comandos em {}", CMD_FILE)
