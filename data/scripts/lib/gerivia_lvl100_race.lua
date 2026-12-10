-- Gerivia: corrida ao nível 100. Os primeiros personagens a chegar ao nível depois da abertura
-- (geriviaLaunchAt) ganham o item de Gerivia.Config.lvl100Race (Botas da Vitalidade Gerivia).
--
-- Regras:
--   * só conta depois da abertura; antes dela nada é registrado;
--   * equipe (group_id > maxPublicGroupId), contas de teste (gerivia_contas_teste) e as contas
--     fora das premiações (excludedAccountIds e gerivia_award_excluded) ficam fora;
--   * quem já tinha o nível antes da abertura fica fora: storage preLaunchStorage (marcado no
--     boot, no login e no onAdvance antes da abertura) ou marco do nível em gerivia_milestones
--     com data anterior à abertura;
--   * um prêmio por conta e no máximo `winners` (PK em `position`, UNIQUE em player e conta);
--   * a entrega vai para a fila durável da loja (gerivia_equipment_deliveries, ref única por
--     conta), que põe o item na caixa de entrada do depot com recibo no personagem.
--
-- Tabela gerivia_lvl100_race (db_setup.lua e gerivia/sql/001_gerivia.sql); o site lê.

Gerivia = Gerivia or {}
Gerivia.Lvl100Race = Gerivia.Lvl100Race or {}
local R = Gerivia.Lvl100Race
R.full = R.full or false -- memória: já tem todos os ganhadores (evita consulta a cada login)

local function cfg()
	return Gerivia.Config and Gerivia.Config.lvl100Race or { enabled = false }
end

function R.launchAt()
	if not (configKeys and configKeys.GERIVIA_LAUNCH_AT and configManager) then
		return 0
	end
	return tonumber(configManager.getNumber(configKeys.GERIVIA_LAUNCH_AT)) or 0
end

-- A corrida está valendo (abertura marcada e já passou).
function R.running(now)
	local c = cfg()
	local launchAt = R.launchAt()
	return c.enabled == true and launchAt > 0 and (now or os.time()) >= launchAt
end

function R.product()
	local E = Gerivia.Equipment
	return E and E.product and E.product(cfg().productId) or nil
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

-- Antes da abertura: marca quem já está no nível (não pode ganhar depois).
function R.markPreLaunch(player, now)
	local c = cfg()
	if not c.enabled or not player or R.running(now) then
		return false
	end
	if player:getLevel() >= c.level then
		player:setStorageValue(c.preLaunchStorage, 1)
		return true
	end
	return false
end

-- Pode entrar na corrida? (sem olhar a tabela)
function R.eligible(player, now)
	local c = cfg()
	if not player or not R.running(now) or player:getLevel() < c.level then
		return false
	end
	local group = player:getGroup()
	if group and group:getId() > c.maxPublicGroupId then
		return false
	end
	if player:getStorageValue(c.preLaunchStorage) == 1 then
		return false
	end
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_milestones` WHERE `player_id` = %d AND `level` = %d AND `reached_at` < %d", player:getGuid(), c.level, R.launchAt()))
	if resultId then
		Result.free(resultId)
		return false
	end
	return not excludedAccount(player:getAccountId())
end

local function count()
	local resultId = db.storeQuery("SELECT COUNT(*) AS `c` FROM `gerivia_lvl100_race`")
	if not resultId then
		return nil
	end
	local c = Result.getNumber(resultId, "c") or 0
	Result.free(resultId)
	return c
end

-- Põe na fila da loja a entrega de quem ganhou e ainda não tem (também conserta uma entrega
-- que falhou entre a vaga e a fila). INSERT IGNORE: a ref é única por conta.
function R.queueDeliveries(now)
	local p = R.product()
	if not p then
		logger.error("[GeriviaLvl100] item {} fora do catálogo", tostring(cfg().productId))
		return false
	end
	return db.query(string.format(
		"INSERT IGNORE INTO `gerivia_equipment_deliveries` (`account_id`, `player_id`, `product_id`, `item_id`, `ref`, `status`, `created_at`) "
			.. "SELECT `r`.`account_id`, `r`.`player_id`, %s, %d, %s, 'pending', %d FROM `gerivia_lvl100_race` `r`",
		db.escapeString(p.id), p.registeredItemId, db.escapeString(cfg().ref), now or os.time()
	)) and true or false
end

-- Tenta registrar o personagem. Devolve a posição (1..winners) se ganhou agora, ou nil.
function R.claim(player, now)
	now = now or os.time()
	local c = cfg()
	if R.full or not R.eligible(player, now) then
		return nil
	end
	local p = R.product()
	if not p then
		return nil
	end
	local total = count()
	if not total then
		return nil
	end
	if total >= c.winners then
		R.full = true
		return nil
	end
	local guid, account = player:getGuid(), player:getAccountId()
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_lvl100_race` WHERE `player_id` = %d OR `account_id` = %d", guid, account))
	if resultId then
		Result.free(resultId)
		return nil
	end
	-- menor posição livre (se alguém apagar uma linha à mão, a vaga volta a valer)
	local position
	for pos = 1, c.winners do
		local r = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_lvl100_race` WHERE `position` = %d", pos))
		if r then
			Result.free(r)
		else
			position = pos
			break
		end
	end
	if not position then
		R.full = true
		return nil
	end
	-- PK em `position` e UNIQUE em player/conta: se algo já ocupou a vaga, o INSERT falha.
	if not db.query(string.format(
		"INSERT INTO `gerivia_lvl100_race` (`position`, `player_id`, `account_id`, `player_name`, `reached_at`) VALUES (%d, %d, %d, %s, %d)",
		position, guid, account, db.escapeString(player:getName()), now
	)) then
		return nil
	end
	if total + 1 >= c.winners then
		R.full = true
	end
	if not R.queueDeliveries(now) then
		logger.error("[GeriviaLvl100] fila de entrega falhou para {}; tenta de novo no próximo boot", player:getName())
	end
	logger.info("[GeriviaLvl100] {} foi o {}º a chegar ao nível {}", player:getName(), position, c.level)
	R.announce(player, position, p, c.winners - total - 1)
	return position
end

function R.announce(player, position, p, left)
	local c = cfg()
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format(
		"Parabéns! Você foi o %dº a chegar ao nível %d no Gerivia e ganhou %s. O item chega na caixa de entrada do depot.",
		position, c.level, p.name
	))
	if CONST_ME_FIREWORK_YELLOW then
		player:getPosition():sendMagicEffect(CONST_ME_FIREWORK_YELLOW)
	end
	if Game.broadcastMessage then
		local tail = left > 0 and string.format(" Ainda há %d %s.", left, left == 1 and "prêmio" or "prêmios") or " Os prêmios acabaram."
		Game.broadcastMessage(string.format("Corrida ao nível %d: %s foi o %dº a chegar e ganhou %s!%s", c.level, player:getName(), position, p.name, tail), MESSAGE_EVENT_ADVANCE)
	end
end

-- Boot antes da abertura (no onStartup, antes de qualquer login): marca todos que já têm o
-- nível, inclusive quem não entra de novo antes da abertura. O storage é lido no próximo login.
function R.markPreLaunchAll(now)
	local c = cfg()
	if not c.enabled or R.launchAt() <= 0 or R.running(now) then
		return false
	end
	return db.query(string.format(
		"INSERT INTO `player_storage` (`player_id`, `key`, `value`) SELECT `id`, %d, 1 FROM `players` WHERE `level` >= %d ON DUPLICATE KEY UPDATE `value` = 1",
		c.preLaunchStorage, c.level
	)) and true or false
end

-- No boot (depois da loja criar a fila): lembra se já acabou e refaz entregas que faltaram.
function R.startup(now)
	local c = cfg()
	if not c.enabled then
		return
	end
	local total = count()
	R.full = total ~= nil and total >= c.winners
	if total and total > 0 then
		R.queueDeliveries(now)
	end
end
