-- Gerivia: corridas de nível. Os primeiros personagens a chegar a cada nível de
-- Gerivia.Config.levelRace.races depois da abertura (geriviaLaunchAt) ganham o prêmio:
--   nível 100: os 5 primeiros ganham as Botas da Vitalidade Gerivia;
--   nível 200: o 1º ganha o set Gerivia completo da vocação dele (sets em levelRace.sets).
--
-- Regras:
--   * só conta depois da abertura; antes dela nada é registrado;
--   * equipe (group_id > maxPublicGroupId), contas de teste (gerivia_contas_teste) e as contas
--     fora das premiações (excludedAccountIds e gerivia_award_excluded) ficam fora;
--   * quem já tinha o nível antes da abertura fica fora daquela corrida: storage preLaunchStorage
--     guarda o maior nível visto antes da abertura (marcado no boot, no login e no onAdvance) e o
--     marco do nível em gerivia_milestones com data anterior à abertura também tira;
--   * um prêmio por conta em cada corrida e no máximo `winners` (PK level+position, UNIQUE
--     level+player e level+conta);
--   * a entrega vai para a fila durável da loja (gerivia_equipment_deliveries, ref
--     "<ref>-<produto>", única por conta), que põe os itens na caixa de entrada do depot com
--     recibo no personagem. As peças sorteadas ficam em `prize` para refazer a fila no boot.
--
-- Tabela gerivia_level_race (db_setup.lua e gerivia/sql/001_gerivia.sql); o site lê.

Gerivia = Gerivia or {}
Gerivia.LevelRace = Gerivia.LevelRace or {}
local R = Gerivia.LevelRace
R.full = R.full or {} -- memória: level -> já tem todos os ganhadores

local VOCATION_NAMES = { [1] = "Sorcerer", [2] = "Druid", [3] = "Paladin", [4] = "Knight", [9] = "Monk" }

local function cfg()
	return Gerivia.Config and Gerivia.Config.levelRace or { enabled = false, races = {} }
end

function R.races()
	return cfg().races or {}
end

function R.race(level)
	for _, race in ipairs(R.races()) do
		if race.level == level then
			return race
		end
	end
end

-- Menor nível de corrida (marcação de quem já estava lá antes da abertura).
function R.minLevel()
	local min
	for _, race in ipairs(R.races()) do
		min = math.min(min or race.level, race.level)
	end
	return min or math.huge
end

function R.launchAt()
	if not (configKeys and configKeys.GERIVIA_LAUNCH_AT and configManager) then
		return 0
	end
	return tonumber(configManager.getNumber(configKeys.GERIVIA_LAUNCH_AT)) or 0
end

-- As corridas estão valendo (abertura marcada e já passou).
function R.running(now)
	local launchAt = R.launchAt()
	return cfg().enabled == true and launchAt > 0 and (now or os.time()) >= launchAt
end

local function product(id)
	local E = Gerivia.Equipment
	return E and E.product and E.product(id) or nil
end

function R.baseVocation(player)
	local v = player:getVocation()
	if not v then
		return 0
	end
	return v.getBaseId and v:getBaseId() or v:getId()
end

local SKILLS = { sword = "SKILL_SWORD", axe = "SKILL_AXE", club = "SKILL_CLUB" }

-- Produtos do prêmio para este personagem (lista de ids do catálogo) e o nome para o aviso.
function R.prizeFor(race, player)
	if race.products then
		local p = product(race.products[1])
		return race.products, p and p.name or race.products[1]
	end
	local voc = R.baseVocation(player)
	local parts = cfg().sets and cfg().sets[voc]
	if not parts then
		return nil
	end
	local ids = {}
	for _, part in ipairs(parts) do
		local family = part
		if type(part) == "table" then
			-- escolhe a arma da maior skill (empate: a primeira da lista)
			local best, bestSkill = part[1], -1
			for _, f in ipairs(part) do
				local skillId = _G[SKILLS[f] or ""]
				local level = skillId and player:getSkillLevel(skillId) or 0
				if level > bestSkill then
					best, bestSkill = f, level
				end
			end
			family = best
		end
		ids[#ids + 1] = family .. "_" .. race.set
	end
	return ids, string.format("o set Gerivia completo de %s", VOCATION_NAMES[voc] or "sua vocação")
end

local function validProducts(ids)
	if not ids or #ids == 0 then
		return false
	end
	for _, id in ipairs(ids) do
		if not product(id) then
			logger.error("[GeriviaLevelRace] item {} fora do catálogo", tostring(id))
			return false
		end
	end
	return true
end

local function excludedAccount(accountId)
	if Gerivia.isTestAccount and Gerivia.isTestAccount(accountId) then
		return true
	end
	local awards = Gerivia.Awards and Gerivia.Awards.Config
	for _, id in ipairs(awards and awards.excludedAccountIds or {}) do
		if tonumber(id) == accountId then
			return true
		end
	end
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_award_excluded` WHERE `account_id` = %d", accountId))
	if resultId then
		Result.free(resultId)
		return true
	end
	return false
end

-- Antes da abertura: guarda o maior nível visto (não ganha corrida de nível que já tinha).
function R.markPreLaunch(player, now)
	local c = cfg()
	if not c.enabled or not player or R.running(now) then
		return false
	end
	local level = player:getLevel()
	if level >= R.minLevel() and level > player:getStorageValue(c.preLaunchStorage) then
		player:setStorageValue(c.preLaunchStorage, level)
		return true
	end
	return false
end

-- Pode entrar nesta corrida? (sem olhar a tabela)
function R.eligible(player, race, now)
	local c = cfg()
	if not player or not race or not R.running(now) or player:getLevel() < race.level then
		return false
	end
	local group = player:getGroup()
	if group and group:getId() > c.maxPublicGroupId then
		return false
	end
	if player:getStorageValue(c.preLaunchStorage) >= race.level then
		return false
	end
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_milestones` WHERE `player_id` = %d AND `level` = %d AND `reached_at` < %d", player:getGuid(), race.level, R.launchAt()))
	if resultId then
		Result.free(resultId)
		return false
	end
	return not excludedAccount(player:getAccountId())
end

local function count(level)
	local resultId = db.storeQuery(string.format("SELECT COUNT(*) AS `c` FROM `gerivia_level_race` WHERE `level` = %d", level))
	if not resultId then
		return nil
	end
	local c = Result.getNumber(resultId, "c") or 0
	Result.free(resultId)
	return c
end

local function split(list)
	local out = {}
	for id in tostring(list or ""):gmatch("[%w_]+") do
		out[#out + 1] = id
	end
	return out
end

-- Põe na fila da loja as peças de quem ganhou e ainda não tem (também conserta uma entrega
-- que falhou entre a vaga e a fila). INSERT IGNORE: a ref é única por conta.
function R.queueDeliveries(now)
	local resultId = db.storeQuery("SELECT `level`, `player_id`, `account_id`, `prize` FROM `gerivia_level_race`")
	if not resultId then
		return true
	end
	local rows = {}
	repeat
		rows[#rows + 1] = { level = Result.getNumber(resultId, "level"), player = Result.getNumber(resultId, "player_id"), account = Result.getNumber(resultId, "account_id"), prize = Result.getString(resultId, "prize") }
	until not Result.next(resultId)
	Result.free(resultId)
	local ok = true
	for _, row in ipairs(rows) do
		local race = R.race(row.level)
		for _, id in ipairs(race and split(row.prize) or {}) do
			local p = product(id)
			if p then
				ok = db.query(string.format(
					"INSERT IGNORE INTO `gerivia_equipment_deliveries` (`account_id`, `player_id`, `product_id`, `item_id`, `ref`, `status`, `created_at`) VALUES (%d, %d, %s, %d, %s, 'pending', %d)",
					row.account, row.player, db.escapeString(p.id), p.registeredItemId, db.escapeString(race.ref .. "-" .. p.id), now or os.time()
				)) and ok
			else
				ok = false
			end
		end
	end
	return ok and true or false
end

-- Tenta registrar o personagem numa corrida. Devolve a posição se ganhou agora, ou nil.
function R.claim(player, race, now)
	now = now or os.time()
	if not race or R.full[race.level] or not R.eligible(player, race, now) then
		return nil
	end
	local ids, prizeName = R.prizeFor(race, player)
	if not validProducts(ids) then
		return nil
	end
	local total = count(race.level)
	if not total then
		return nil
	end
	if total >= race.winners then
		R.full[race.level] = true
		return nil
	end
	local guid, account = player:getGuid(), player:getAccountId()
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_level_race` WHERE `level` = %d AND (`player_id` = %d OR `account_id` = %d)", race.level, guid, account))
	if resultId then
		Result.free(resultId)
		return nil
	end
	-- menor posição livre (se alguém apagar uma linha à mão, a vaga volta a valer)
	local position
	for pos = 1, race.winners do
		local r = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_level_race` WHERE `level` = %d AND `position` = %d", race.level, pos))
		if r then
			Result.free(r)
		else
			position = pos
			break
		end
	end
	if not position then
		R.full[race.level] = true
		return nil
	end
	-- PK level+position e UNIQUE level+player/conta: se algo já ocupou a vaga, o INSERT falha.
	if not db.query(string.format(
		"INSERT INTO `gerivia_level_race` (`level`, `position`, `player_id`, `account_id`, `player_name`, `prize`, `reached_at`) VALUES (%d, %d, %d, %d, %s, %s, %d)",
		race.level, position, guid, account, db.escapeString(player:getName()), db.escapeString(table.concat(ids, ",")), now
	)) then
		return nil
	end
	if total + 1 >= race.winners then
		R.full[race.level] = true
	end
	if not R.queueDeliveries(now) then
		logger.error("[GeriviaLevelRace] fila de entrega falhou para {}; tenta de novo no próximo boot", player:getName())
	end
	logger.info("[GeriviaLevelRace] {} foi o {}º a chegar ao nível {}", player:getName(), position, race.level)
	R.announce(player, race, position, prizeName, race.winners - total - 1)
	return position
end

-- Tenta todas as corridas que o nível atual alcança.
function R.claimAll(player, now)
	local got = 0
	for _, race in ipairs(R.races()) do
		if not R.full[race.level] and player:getLevel() >= race.level and R.claim(player, race, now) then
			got = got + 1
		end
	end
	return got
end

function R.allFull()
	for _, race in ipairs(R.races()) do
		if not R.full[race.level] then
			return false
		end
	end
	return true
end

function R.announce(player, race, position, prizeName, left)
	local first = race.winners == 1
	local place = first and "primeiro" or string.format("%dº", position)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format(
		"Parabéns! Você foi o %s a chegar ao nível %d no Gerivia e ganhou %s. Chega na caixa de entrada do depot.",
		place, race.level, prizeName
	))
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	if Game.broadcastMessage then
		local tail = ""
		if left > 0 then
			tail = string.format(" Ainda há %d %s.", left, left == 1 and "prêmio" or "prêmios")
		elseif not first then
			tail = " Os prêmios acabaram."
		end
		Game.broadcastMessage(string.format("Corrida ao nível %d: %s foi o %s a chegar e ganhou %s!%s", race.level, player:getName(), place, prizeName, tail), MESSAGE_EVENT_ADVANCE)
	end
end

-- Boot antes da abertura (no onStartup, antes de qualquer login): guarda o nível de todos que já
-- estão numa faixa de corrida, inclusive quem não entra de novo antes da abertura.
function R.markPreLaunchAll(now)
	local c = cfg()
	if not c.enabled or R.launchAt() <= 0 or R.running(now) then
		return false
	end
	return db.query(string.format(
		"INSERT INTO `player_storage` (`player_id`, `key`, `value`) SELECT `id`, %d, `level` FROM `players` WHERE `level` >= %d ON DUPLICATE KEY UPDATE `value` = GREATEST(`value`, VALUES(`value`))",
		c.preLaunchStorage, R.minLevel()
	)) and true or false
end

-- No boot (depois da loja criar a fila): lembra quais corridas acabaram e refaz entregas que faltaram.
function R.startup(now)
	if not cfg().enabled then
		return
	end
	local any = false
	for _, race in ipairs(R.races()) do
		local total = count(race.level)
		R.full[race.level] = total ~= nil and total >= race.winners
		any = any or (total or 0) > 0
	end
	if any then
		R.queueDeliveries(now)
	end
end
