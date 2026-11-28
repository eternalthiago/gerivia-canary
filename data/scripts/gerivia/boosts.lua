-- Gerivia: boosts guardados por conta e ativados pelo jogador.
--   !boost   abre a janela de boosts (também está no !menu)
-- Lista de produtos e regras em data/scripts/lib/gerivia_boosts.lua.
-- O site entrega as compras gravando em gerivia_boosts; as conquistas também.
-- O +XP é aplicado em data/events/scripts/player.lua (lê o kv "gerivia" boost-xp-*),
-- o loot extra no EventCallback abaixo.

Gerivia = Gerivia or {}
local B = Gerivia.Boosts

local function cfg()
	return B.Config
end

local function kv(player)
	return player:kv():scoped("gerivia")
end

local TIMED = { "xp", "loot" }

-- Tabelas e catálogo -----------------------------------------------------------------

function B.createTables()
	local ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_boost_products` (
    `id` varchar(32) NOT NULL,
    `kind` varchar(16) NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_boost_products_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_boost_products")
	end
	ok = db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_boosts` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `account_id` int(11) UNSIGNED NOT NULL,
    `product_id` varchar(32) NOT NULL,
    `source` varchar(16) NOT NULL,
    `ref` varchar(64) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL,
    `used_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `used_by` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_boosts_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_boosts_account` (`account_id`, `used_at`),
    INDEX `gerivia_boosts_ref` (`source`, `ref`),
    CONSTRAINT `gerivia_boosts_accounts_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_boosts")
	end
end

function B.syncProducts()
	db.query("DELETE FROM `gerivia_boost_products`")
	for i, p in ipairs(B.Products) do
		db.query(string.format("INSERT INTO `gerivia_boost_products` (`id`, `kind`, `name`, `description`, `sort`) VALUES (%s, %s, %s, %s, %d)", db.escapeString(p.id), db.escapeString(p.kind), db.escapeString(p.name), db.escapeString(B.describe(p)), i))
	end
end

-- Inventário da conta ------------------------------------------------------------------

function B.grant(accountId, productId, qty, source, ref)
	if not B.product(productId) then
		logger.error("[Gerivia] Boost desconhecido: " .. tostring(productId))
		return false
	end
	for _ = 1, qty or 1 do
		db.query(string.format("INSERT INTO `gerivia_boosts` (`account_id`, `product_id`, `source`, `ref`, `created_at`) VALUES (%d, %s, %s, %s, %d)", accountId, db.escapeString(productId), db.escapeString(source), db.escapeString(ref or ""), os.time()))
	end
	return true
end

-- Lista na ordem do catálogo: { { product, count } }
function B.inventory(accountId)
	local counts = {}
	local resultId = db.storeQuery(string.format("SELECT `product_id`, COUNT(*) AS `c` FROM `gerivia_boosts` WHERE `account_id` = %d AND `used_at` = 0 GROUP BY `product_id`", accountId))
	if resultId then
		repeat
			counts[Result.getString(resultId, "product_id")] = Result.getNumber(resultId, "c")
		until not Result.next(resultId)
		Result.free(resultId)
	end
	local out = {}
	for _, p in ipairs(B.Products) do
		if (counts[p.id] or 0) > 0 then
			out[#out + 1] = { product = p, count = counts[p.id] }
		end
	end
	return out
end

-- Efeitos ativos --------------------------------------------------------------------------

-- { xp = { untilTs, pct }, loot = { untilTs, pct } } a partir do kv (personagem online)
function B.activeState(player)
	local store = kv(player)
	local state = {}
	for _, kind in ipairs(TIMED) do
		state[kind] = { untilTs = store:get("boost-" .. kind .. "-until") or 0, pct = store:get("boost-" .. kind .. "-pct") or 0 }
	end
	return state
end

local function saveTimed(player, kind, entry)
	local store = kv(player)
	local left = math.max(0, entry.untilTs - os.time())
	store:set("boost-" .. kind .. "-until", entry.untilTs)
	store:set("boost-" .. kind .. "-pct", entry.pct)
	store:set("boost-" .. kind .. "-left", left)
end

-- Grava o tempo restante (chamado no logout e de tempos em tempos).
function B.saveLeft(player)
	local store = kv(player)
	for _, kind in ipairs(TIMED) do
		local untilTs = store:get("boost-" .. kind .. "-until") or 0
		local left = math.max(0, untilTs - os.time())
		if left > 0 or (store:get("boost-" .. kind .. "-left") or 0) > 0 then
			store:set("boost-" .. kind .. "-left", left)
		end
	end
end

-- No login o relógio volta a correr de onde parou.
function B.resume(player)
	local store = kv(player)
	local lines = {}
	for _, kind in ipairs(TIMED) do
		local left = store:get("boost-" .. kind .. "-left") or 0
		store:set("boost-" .. kind .. "-until", os.time() + left)
		if left > 0 then
			lines[#lines + 1] = string.format("%s +%d%% por mais %s", kind == "xp" and "XP" or "Loot", store:get("boost-" .. kind .. "-pct") or 0, B.durationText(left))
		end
	end
	return lines
end

function B.timeLeft(player, kind)
	return math.max(0, (kv(player):get("boost-" .. kind .. "-until") or 0) - os.time())
end

function B.idlePending(player)
	return kv(player):get("idle-boost-pct") or 0
end

function B.setIdlePending(player, pct)
	if pct and pct > 0 then
		kv(player):set("idle-boost-pct", pct)
	else
		kv(player):remove("idle-boost-pct")
	end
end

function B.botExtraSeconds(player)
	return player:kv():scoped("gerivia-bot"):get("extraSeconds") or 0
end

function B.setBotExtraSeconds(player, seconds)
	player:kv():scoped("gerivia-bot"):set("extraSeconds", math.max(0, math.floor(seconds)))
end

-- Pode usar agora? Devolve nil ou o motivo.
function B.cannotUse(player, p)
	if p.kind == "bot" and Gerivia.BotConfig and Gerivia.BotConfig.unlimitedOnline then
		return "O bot online agora e ilimitado. Seu boost de horas permanece guardado, sem ser consumido."
	end
	if p.kind == "idle" and B.idlePending(player) > 0 then
		return "Você já tem uma hunt idle turbinada esperando. Use-a antes de ativar outra."
	end
	if p.kind == "stamina" and player:getStamina() >= cfg().maxStamina then
		return "Sua stamina já está cheia."
	end
	return nil
end

local function applyEffect(player, p)
	local now = os.time()
	if p.kind == "xp" or p.kind == "loot" or p.kind == "combo" then
		local state = B.activeState(player)
		if p.kind ~= "loot" then
			saveTimed(player, "xp", B.applyTimed(state, "xp", p.pct, p.seconds, now))
		end
		if p.kind ~= "xp" then
			saveTimed(player, "loot", B.applyTimed(state, "loot", p.lootPct or p.pct, p.seconds, now))
		end
	elseif p.kind == "idle" then
		B.setIdlePending(player, p.pct)
	elseif p.kind == "bot" then
		B.setBotExtraSeconds(player, B.botExtraSeconds(player) + p.minutes * 60)
	elseif p.kind == "stamina" then
		player:setStamina(math.min(cfg().maxStamina, player:getStamina() + p.minutes))
	end
end

-- Usa um boost guardado da conta neste personagem.
function B.use(player, productId)
	local p = B.product(productId)
	if not p then
		return false, "Boost desconhecido."
	end
	local why = B.cannotUse(player, p)
	if why then
		return false, why
	end
	local resultId = db.storeQuery(string.format("SELECT `id` FROM `gerivia_boosts` WHERE `account_id` = %d AND `product_id` = %s AND `used_at` = 0 ORDER BY `id` LIMIT 1", player:getAccountId(), db.escapeString(p.id)))
	if not resultId then
		return false, "Você não tem esse boost guardado."
	end
	local rowId = Result.getNumber(resultId, "id")
	Result.free(resultId)
	db.query(string.format("UPDATE `gerivia_boosts` SET `used_at` = %d, `used_by` = %d WHERE `id` = %d AND `used_at` = 0", os.time(), player:getGuid(), rowId))
	applyEffect(player, p)
	logger.info("[GeriviaBoost] {} usou {} (#{})", player:getName(), p.id, rowId)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Boost ativado: " .. p.name .. ". " .. B.describe(p))
	if CONST_ME_MAGIC_GREEN then
		player:getPosition():sendMagicEffect(CONST_ME_MAGIC_GREEN)
	end
	return true
end

-- Resumo do que está valendo agora (para o menu).
function B.statusLines(player)
	local lines = {}
	local state = B.activeState(player)
	for _, kind in ipairs(TIMED) do
		local left = math.max(0, state[kind].untilTs - os.time())
		if left > 0 then
			lines[#lines + 1] = string.format("%s +%d%%: %s restantes", kind == "xp" and "XP" or "Loot", state[kind].pct, B.durationText(left))
		end
	end
	local idle = B.idlePending(player)
	if idle > 0 then
		lines[#lines + 1] = string.format("Próxima hunt idle: +%d%%", idle)
	end
	local extra = B.botExtraSeconds(player)
	if extra >= 60 then
		lines[#lines + 1] = "Horas extras de bot: " .. B.durationText(extra)
	end
	return lines
end

-- Eventos ---------------------------------------------------------------------------------

local startup = GlobalEvent("GeriviaBoostsSetup")
function startup.onStartup()
	B.createTables()
	B.syncProducts()
	return true
end
startup:register()

local login = CreatureEvent("GeriviaBoostsLogin")
function login.onLogin(player)
	if not cfg().enabled then
		return true
	end
	local active = B.resume(player)
	if #active > 0 then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Boosts ativos: " .. table.concat(active, "; ") .. ".")
	end
	local total = 0
	for _, it in ipairs(B.inventory(player:getAccountId())) do
		total = total + it.count
	end
	if total > 0 then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("Você tem %d boost%s guardado%s. Use no painel Gerivia, em Boosts.", total, total > 1 and "s" or "", total > 1 and "s" or ""))
	end
	return true
end
login:register()

local logout = CreatureEvent("GeriviaBoostsLogout")
function logout.onLogout(player)
	B.saveLeft(player)
	return true
end
logout:register()

local saver = GlobalEvent("GeriviaBoostsSave")
function saver.onThink(interval)
	for _, player in ipairs(Game.getPlayers()) do
		B.saveLeft(player)
	end
	return true
end
saver:interval(cfg().saveEverySeconds * 1000)
saver:register()

-- Loot extra: com chance pct, o corpo recebe uma segunda rolagem de loot.
local loot = EventCallback("GeriviaBoostLoot")
function loot.monsterOnDropLoot(monster, corpse)
	if not monster or not corpse then
		return
	end
	local player = Player(corpse:getCorpseOwner())
	if not player or not player:canReceiveLoot() then
		return
	end
	if B.timeLeft(player, "loot") <= 0 then
		return
	end
	local mType = monster:getType()
	if not mType or mType:isRewardBoss() then
		return
	end
	local pct = kv(player):get("boost-loot-pct") or 0
	if math.random(1, 100) > pct then
		return
	end
	corpse:addLoot(mType:generateLootRoll({ factor = 1.0, gut = false }, {}, player))
	local suffix = corpse:getAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX) or ""
	corpse:setAttribute(ITEM_ATTRIBUTE_LOOTMESSAGE_SUFFIX, suffix .. (suffix ~= "" and ", " or "") .. "boost de loot")
end
loot:register()

local talk = TalkAction("!boost")
function talk.onSay(player)
	if cfg().enabled and Gerivia.Menu and Gerivia.Menu.boosts then
		Gerivia.Menu.boosts(player)
	end
	return true
end
talk:groupType("normal")
talk:register()
