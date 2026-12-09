-- Gerivia: tabelas e procedures do mercado (bazar) de personagens e itens.
--
-- O jogo e o site usam as MESMAS procedures, então a regra de negócio (taxa, lance mínimo,
-- saldo, venda única) existe num lugar só. Cada procedure roda numa transação própria e
-- grava o resultado em `gerivia_market_ops` com o token de quem chamou; quem chamou lê o
-- resultado pelo token. Nenhuma procedure devolve result set (o Canary não lê result sets
-- de CALL).
--
-- Quem escreve onde:
--   * Site e jogo: anúncios, lances, carteira (via procedures).
--   * Só o jogo: tabela `players` e itens (entregas e troca de conta do personagem vendido),
--     para o salvamento do jogo nunca sobrescrever uma mudança feita de fora.

Gerivia = Gerivia or {}

local T = {}

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_config` (
    `key` varchar(32) NOT NULL,
    `value` bigint(20) NOT NULL,
    CONSTRAINT `gerivia_market_config_pk` PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Prazo imutável por conta; VIP pago não encerra antecipadamente o teste.
T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_trials` (
    `account_id` int(11) UNSIGNED NOT NULL PRIMARY KEY,
    `until_at` int(11) UNSIGNED NOT NULL,
    FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Migração dos testes já concedidos. timestamp do KV usa milissegundos.
-- O menor marcador (global ou legado do personagem) evita reiniciar o prazo.
T[#T + 1] = [[
INSERT IGNORE INTO `gerivia_market_trials` (`account_id`, `until_at`)
SELECT grants.account_id, FLOOR(MIN(grants.granted_ms) / 1000) + 86400
FROM (
    SELECT a.id AS account_id, k.timestamp AS granted_ms, a.creation
    FROM accounts a JOIN kv_store k ON k.key_name = CONCAT('gerivia-account.', a.id, '.welcome-vip')
    UNION ALL
    SELECT p.account_id, k.timestamp, a.creation
    FROM players p JOIN accounts a ON a.id = p.account_id
    JOIN kv_store k ON k.key_name = CONCAT('player.', p.id, '.account.gerivia.welcome-vip')
) AS grants
WHERE grants.creation > 0 AND grants.creation <= FLOOR(grants.granted_ms / 1000)
  AND grants.creation > FLOOR(grants.granted_ms / 1000) - 7 * 86400
GROUP BY grants.account_id
HAVING FLOOR(MIN(grants.granted_ms) / 1000) + 86400 > UNIX_TIMESTAMP()]]

-- Valores padrão. Para mudar, altere no banco (o site e o jogo leem daqui).
-- bp = pontos-base: 500 = 5%.
T[#T + 1] = [[
INSERT IGNORE INTO `gerivia_market_config` (`key`, `value`) VALUES
    ('fee_gold_bp', 500),
    ('fee_brl_bp', 1000),
    ('bid_step_bp', 500),
    ('anti_snipe_sec', 300),
    ('max_active_per_account', 10),
    ('min_char_level', 8),
    ('char_offline_sec', 60),
    ('min_price_gold', 100),
    ('min_price_brl', 500),
    ('min_fee_brl', 100),
    ('brl_enabled', 0)]]

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_wallets` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `brl_cents` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_wallets_pk` PRIMARY KEY (`account_id`),
    CONSTRAINT `gerivia_wallets_accounts_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_wallet_ledger` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `account_id` int(11) UNSIGNED NOT NULL,
    `currency` enum('gold','brl') NOT NULL,
    `amount` bigint(20) NOT NULL,
    `balance_after` bigint(20) UNSIGNED NOT NULL,
    `kind` varchar(32) NOT NULL,
    `ref_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_wallet_ledger_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_wallet_ledger_account` (`account_id`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_listings` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `kind` enum('item','character') NOT NULL,
    `status` enum('active','sold','cancelled','expired') NOT NULL DEFAULT 'active',
    `settled` tinyint(1) NOT NULL DEFAULT 1,
    `seller_account_id` int(11) UNSIGNED NOT NULL,
    `seller_player_id` int(11) NOT NULL,
    `item_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `item_count` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `item_tier` tinyint(3) UNSIGNED NOT NULL DEFAULT 0,
    `title` varchar(100) NOT NULL,
    `snapshot` text NULL,
    `currency` enum('gold','brl') NOT NULL DEFAULT 'gold',
    `mode` enum('fixed','auction') NOT NULL DEFAULT 'fixed',
    `price` bigint(20) UNSIGNED NOT NULL,
    `bid` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `bidder_account_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `bidder_player_id` int(11) NOT NULL DEFAULT 0,
    `bids` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `fee_bp` int(11) UNSIGNED NOT NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    `ends_at` int(11) UNSIGNED NOT NULL,
    `closed_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `buyer_account_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `buyer_player_id` int(11) NOT NULL DEFAULT 0,
    `sold_price` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `fee_amount` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_market_listings_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_market_listings_status` (`status`, `kind`, `ends_at`),
    INDEX `gerivia_market_listings_seller` (`seller_account_id`, `status`),
    INDEX `gerivia_market_listings_player` (`seller_player_id`, `kind`, `status`),
    INDEX `gerivia_market_listings_item` (`item_id`, `status`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_bids` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `listing_id` int(11) UNSIGNED NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL DEFAULT 0,
    `amount` bigint(20) UNSIGNED NOT NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_market_bids_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_market_bids_listing` (`listing_id`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Fila de entregas que só o jogo executa: item comprado, item devolvido e gold sacado
-- pelo site para o banco de um personagem.
T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_deliveries` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `player_id` int(11) NOT NULL,
    `listing_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `kind` enum('item','gold') NOT NULL,
    `reason` enum('bought','returned','withdraw') NOT NULL,
    `item_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `amount` bigint(20) UNSIGNED NOT NULL,
    `item_tier` tinyint(3) UNSIGNED NOT NULL DEFAULT 0,
    `status` enum('pending','delivered') NOT NULL DEFAULT 'pending',
    `created_at` int(11) UNSIGNED NOT NULL,
    `delivered_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_market_deliveries_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_market_deliveries_status` (`status`, `player_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Histórico de transferências de personagem (suporte e reclamações).
T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_transfers` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `listing_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `from_account_id` int(11) UNSIGNED NOT NULL,
    `to_account_id` int(11) UNSIGNED NOT NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_market_transfers_pk` PRIMARY KEY (`id`),
    CONSTRAINT `gerivia_market_transfers_listing` UNIQUE (`listing_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Mercado em reais por PIX com split (08/12): o comprador paga o anúncio direto e o Mercado Pago
-- divide na hora (vendedor recebe na conta MP dele, a taxa do mercado fica com o Gerivia).
-- Vendedor em reais precisa ter conectado o Mercado Pago no site; o site grava aqui (o token fica
-- só no banco do site). Enquanto alguém paga o PIX, o anúncio fica reservado para essa pessoa.
T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_sellers` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `mp_user_id` bigint(20) UNSIGNED NOT NULL,
    `connected_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_market_sellers_pk` PRIMARY KEY (`account_id`),
    CONSTRAINT `gerivia_market_sellers_accounts_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

T[#T + 1] = [[
ALTER TABLE `gerivia_market_listings`
    ADD COLUMN IF NOT EXISTS `reserved_by` int(11) UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS `reserved_player` int(11) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS `reserved_until` int(11) UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS `paid_ref` varchar(40) NOT NULL DEFAULT '']]

-- Quem está online agora (gravado no login e apagado no logout pelo jogo). A tabela
-- `players_online` do Canary só é atualizada a cada 10 minutos.
T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_online` (
    `player_id` int(11) NOT NULL,
    `since` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_online_pk` PRIMARY KEY (`player_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

T[#T + 1] = [[
CREATE TABLE IF NOT EXISTS `gerivia_market_ops` (
    `token` varchar(40) NOT NULL,
    `result` varchar(32) NOT NULL,
    `listing_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `amount` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_market_ops_pk` PRIMARY KEY (`token`),
    INDEX `gerivia_market_ops_time` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]]

-- Procedures -----------------------------------------------------------------------------
-- Cada entrada: { nome, corpo }. O setup faz DROP + CREATE para sempre ter a versão atual.

local P = {}

P[#P + 1] = {
	"gerivia_market_cfg",
	[[
CREATE FUNCTION `gerivia_market_cfg`(p_key VARCHAR(32)) RETURNS BIGINT
READS SQL DATA
BEGIN
    DECLARE v BIGINT DEFAULT 0;
    SELECT `value` INTO v FROM `gerivia_market_config` WHERE `key` = p_key;
    RETURN IFNULL(v, 0);
END]],
	"FUNCTION",
}

P[#P + 1] = {
	"gerivia_market_is_vip",
	[[
CREATE FUNCTION `gerivia_market_is_vip`(p_account INT UNSIGNED, p_now INT UNSIGNED) RETURNS TINYINT
READS SQL DATA
BEGIN
    DECLARE v TINYINT DEFAULT 0;
    SELECT (`premdays` > 0 OR `lastday` > p_now) INTO v FROM `accounts` WHERE `id` = p_account;
    RETURN IFNULL(v, 0);
END]],
	"FUNCTION",
}

P[#P + 1] = {
    "gerivia_market_trial_until",
    [[CREATE FUNCTION `gerivia_market_trial_until`(p_account INT UNSIGNED) RETURNS BIGINT
READS SQL DATA
BEGIN
    RETURN (SELECT COALESCE(MAX(until_at), 0) FROM gerivia_market_trials WHERE account_id = p_account);
END]],
    "FUNCTION",
}

-- Termina a operação com erro: desfaz a transação e grava o motivo.
P[#P + 1] = {
	"gerivia_market_fail",
	[[
CREATE PROCEDURE `gerivia_market_fail`(IN p_token VARCHAR(40), IN p_result VARCHAR(32), IN p_now INT UNSIGNED)
BEGIN
    ROLLBACK;
    INSERT INTO `gerivia_market_ops` (`token`, `result`, `created_at`) VALUES (p_token, p_result, p_now)
        ON DUPLICATE KEY UPDATE `result` = VALUES(`result`);
END]],
}

P[#P + 1] = {
	"gerivia_market_ok",
	[[
CREATE PROCEDURE `gerivia_market_ok`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_amount BIGINT UNSIGNED, IN p_now INT UNSIGNED)
BEGIN
    INSERT INTO `gerivia_market_ops` (`token`, `result`, `listing_id`, `amount`, `created_at`) VALUES (p_token, 'ok', p_listing, p_amount, p_now)
        ON DUPLICATE KEY UPDATE `result` = 'ok', `listing_id` = VALUES(`listing_id`), `amount` = VALUES(`amount`);
    COMMIT;
END]],
}

-- Crédito na carteira (dentro da transação de quem chamou).
P[#P + 1] = {
	"gerivia_wallet_credit",
	[[
CREATE PROCEDURE `gerivia_wallet_credit`(IN p_account INT UNSIGNED, IN p_currency VARCHAR(4), IN p_amount BIGINT UNSIGNED, IN p_kind VARCHAR(32), IN p_ref INT UNSIGNED, IN p_now INT UNSIGNED)
BEGIN
    DECLARE v_after BIGINT UNSIGNED DEFAULT 0;
    INSERT INTO `gerivia_wallets` (`account_id`, `updated_at`) VALUES (p_account, p_now)
        ON DUPLICATE KEY UPDATE `updated_at` = p_now;
    IF p_currency = 'brl' THEN
        UPDATE `gerivia_wallets` SET `brl_cents` = `brl_cents` + p_amount WHERE `account_id` = p_account;
        SELECT `brl_cents` INTO v_after FROM `gerivia_wallets` WHERE `account_id` = p_account;
    ELSE
        UPDATE `gerivia_wallets` SET `gold` = `gold` + p_amount WHERE `account_id` = p_account;
        SELECT `gold` INTO v_after FROM `gerivia_wallets` WHERE `account_id` = p_account;
    END IF;
    INSERT INTO `gerivia_wallet_ledger` (`account_id`, `currency`, `amount`, `balance_after`, `kind`, `ref_id`, `created_at`)
        VALUES (p_account, p_currency, p_amount, v_after, p_kind, p_ref, p_now);
END]],
}

-- Débito na carteira se houver saldo (dentro da transação de quem chamou). p_ok = 1 se debitou.
P[#P + 1] = {
	"gerivia_wallet_try_debit",
	[[
CREATE PROCEDURE `gerivia_wallet_try_debit`(IN p_account INT UNSIGNED, IN p_currency VARCHAR(4), IN p_amount BIGINT UNSIGNED, IN p_kind VARCHAR(32), IN p_ref INT UNSIGNED, IN p_now INT UNSIGNED, OUT p_ok TINYINT)
BEGIN
    DECLARE v_balance BIGINT UNSIGNED DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_balance = 0;
    SET p_ok = 0;
    IF p_currency = 'brl' THEN
        SELECT `brl_cents` INTO v_balance FROM `gerivia_wallets` WHERE `account_id` = p_account FOR UPDATE;
    ELSE
        SELECT `gold` INTO v_balance FROM `gerivia_wallets` WHERE `account_id` = p_account FOR UPDATE;
    END IF;
    IF p_amount > 0 AND v_balance >= p_amount THEN
        IF p_currency = 'brl' THEN
            UPDATE `gerivia_wallets` SET `brl_cents` = `brl_cents` - p_amount, `updated_at` = p_now WHERE `account_id` = p_account;
        ELSE
            UPDATE `gerivia_wallets` SET `gold` = `gold` - p_amount, `updated_at` = p_now WHERE `account_id` = p_account;
        END IF;
        INSERT INTO `gerivia_wallet_ledger` (`account_id`, `currency`, `amount`, `balance_after`, `kind`, `ref_id`, `created_at`)
            VALUES (p_account, p_currency, -CAST(p_amount AS SIGNED), v_balance - p_amount, p_kind, p_ref, p_now);
        SET p_ok = 1;
    END IF;
END]],
}

-- Venda concluída (dentro da transação de quem chamou): taxa, crédito do vendedor e entrega.
P[#P + 1] = {
	"gerivia_market_settle",
	[[
CREATE PROCEDURE `gerivia_market_settle`(IN p_listing INT UNSIGNED, IN p_buyer_account INT UNSIGNED, IN p_buyer_player INT, IN p_price BIGINT UNSIGNED, IN p_now INT UNSIGNED, IN p_credit TINYINT)
BEGIN
    DECLARE v_kind VARCHAR(16);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_item INT UNSIGNED;
    DECLARE v_count INT UNSIGNED;
    DECLARE v_tier INT UNSIGNED;
    DECLARE v_fee_bp INT UNSIGNED;
    DECLARE v_fee BIGINT UNSIGNED;
    SELECT `kind`, `currency`, `seller_account_id`, `item_id`, `item_count`, `item_tier`, `fee_bp`
        INTO v_kind, v_currency, v_seller, v_item, v_count, v_tier, v_fee_bp
        FROM `gerivia_market_listings` WHERE `id` = p_listing;
    SET v_fee = FLOOR(p_price * v_fee_bp / 10000);
    IF v_currency = 'brl' THEN
        SET v_fee = GREATEST(v_fee, LEAST(p_price, gerivia_market_cfg('min_fee_brl')));
    END IF;
    -- p_credit = 0: pago por PIX com split, o vendedor já recebeu no Mercado Pago.
    IF p_credit = 1 AND p_price > v_fee THEN
        CALL gerivia_wallet_credit(v_seller, v_currency, p_price - v_fee, 'venda', p_listing, p_now);
    END IF;
    UPDATE `gerivia_market_listings`
        SET `status` = 'sold', `settled` = IF(v_kind = 'character', 0, 1), `closed_at` = p_now,
            `buyer_account_id` = p_buyer_account, `buyer_player_id` = p_buyer_player,
            `sold_price` = p_price, `fee_amount` = v_fee
        WHERE `id` = p_listing;
    IF v_kind = 'item' THEN
        INSERT INTO `gerivia_market_deliveries` (`player_id`, `listing_id`, `kind`, `reason`, `item_id`, `amount`, `item_tier`, `created_at`)
            VALUES (p_buyer_player, p_listing, 'item', 'bought', v_item, v_count, v_tier, p_now);
    END IF;
END]],
}

-- Checagens comuns de um novo anúncio. Devolve '' se pode anunciar, senão o motivo.
P[#P + 1] = {
	"gerivia_market_check_new",
	[[
CREATE PROCEDURE `gerivia_market_check_new`(IN p_account INT UNSIGNED, IN p_currency VARCHAR(4), IN p_mode VARCHAR(8), IN p_price BIGINT UNSIGNED, IN p_duration INT UNSIGNED, IN p_now INT UNSIGNED, OUT p_reason VARCHAR(32))
BEGIN
    DECLARE v_active INT DEFAULT 0;
    SET p_reason = '';
    SELECT COUNT(*) INTO v_active FROM `gerivia_market_listings` WHERE `seller_account_id` = p_account AND `status` = 'active';
    IF p_currency NOT IN ('gold', 'brl') OR p_mode NOT IN ('fixed', 'auction') THEN
        SET p_reason = 'invalid';
    ELSEIF p_duration < 3600 OR p_duration > 30 * 86400 THEN
        SET p_reason = 'invalid_duration';
    ELSEIF p_currency = 'brl' AND gerivia_market_cfg('brl_enabled') = 0 THEN
        SET p_reason = 'brl_disabled';
    ELSEIF p_currency = 'brl' AND gerivia_market_trial_until(p_account) > p_now THEN
        SET p_reason = 'trial_restricted';
    ELSEIF p_currency = 'brl' AND gerivia_market_is_vip(p_account, p_now) = 0 THEN
        SET p_reason = 'vip_required';
    ELSEIF p_currency = 'brl' AND p_mode <> 'fixed' THEN
        SET p_reason = 'brl_fixed_only';
    ELSEIF p_currency = 'brl' AND NOT EXISTS (SELECT 1 FROM `gerivia_market_sellers` WHERE `account_id` = p_account) THEN
        SET p_reason = 'mp_required';
    ELSEIF p_price < gerivia_market_cfg(IF(p_currency = 'brl', 'min_price_brl', 'min_price_gold')) THEN
        SET p_reason = 'price_too_low';
    ELSEIF v_active >= gerivia_market_cfg('max_active_per_account') THEN
        SET p_reason = 'too_many_listings';
    END IF;
END]],
}

-- Anúncio de item. O jogo já tirou o item do personagem antes de chamar; se o resultado não
-- for 'ok', o jogo devolve o item.
P[#P + 1] = {
	"gerivia_market_list_item",
	[[
CREATE PROCEDURE `gerivia_market_list_item`(IN p_token VARCHAR(40), IN p_account INT UNSIGNED, IN p_player INT,
    IN p_item INT UNSIGNED, IN p_count INT UNSIGNED, IN p_tier INT UNSIGNED, IN p_title VARCHAR(100),
    IN p_currency VARCHAR(4), IN p_mode VARCHAR(8), IN p_price BIGINT UNSIGNED, IN p_duration INT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_reason VARCHAR(32) DEFAULT '';
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_owner = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
    IF v_owner <> p_account OR p_item = 0 OR p_count = 0 THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_market_check_new(p_account, p_currency, p_mode, p_price, p_duration, p_now, v_reason);
    IF v_reason <> '' THEN
        CALL gerivia_market_fail(p_token, v_reason, p_now);
        LEAVE proc;
    END IF;
    INSERT INTO `gerivia_market_listings` (`kind`, `seller_account_id`, `seller_player_id`, `item_id`, `item_count`, `item_tier`, `title`,
        `currency`, `mode`, `price`, `fee_bp`, `created_at`, `ends_at`)
        VALUES ('item', p_account, p_player, p_item, p_count, p_tier, p_title, p_currency, p_mode, p_price,
        gerivia_market_cfg(IF(p_currency = 'brl', 'fee_brl_bp', 'fee_gold_bp')), p_now, p_now + p_duration);
    CALL gerivia_market_ok(p_token, LAST_INSERT_ID(), 0, p_now);
END]],
}

-- Anúncio de personagem: precisa estar deslogado, sem guild própria, sem hunt idle ativa.
P[#P + 1] = {
	"gerivia_market_list_character",
	[[
CREATE PROCEDURE `gerivia_market_list_character`(IN p_token VARCHAR(40), IN p_account INT UNSIGNED, IN p_player INT,
    IN p_currency VARCHAR(4), IN p_mode VARCHAR(8), IN p_price BIGINT UNSIGNED, IN p_duration INT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_reason VARCHAR(32) DEFAULT '';
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE v_level INT DEFAULT 0;
    DECLARE v_logout BIGINT DEFAULT 0;
    DECLARE v_name VARCHAR(255) DEFAULT '';
    DECLARE v_snapshot TEXT;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_owner = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `account_id`, `level`, `lastlogout`, `name`,
        JSON_OBJECT('name', `name`, 'level', `level`, 'vocation', `vocation`, 'sex', `sex`, 'maglevel', `maglevel`,
            'health', `healthmax`, 'mana', `manamax`, 'balance', `balance`,
            'fist', `skill_fist`, 'club', `skill_club`, 'sword', `skill_sword`, 'axe', `skill_axe`,
            'dist', `skill_dist`, 'shielding', `skill_shielding`, 'fishing', `skill_fishing`)
        INTO v_owner, v_level, v_logout, v_name, v_snapshot
        FROM `players` WHERE `id` = p_player FOR UPDATE;
    IF v_owner <> p_account THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM `players_online` WHERE `player_id` = p_player)
        OR EXISTS (SELECT 1 FROM `gerivia_online` WHERE `player_id` = p_player) OR v_logout > p_now - gerivia_market_cfg('char_offline_sec') THEN
        CALL gerivia_market_fail(p_token, 'char_online', p_now);
        LEAVE proc;
    END IF;
    IF v_level < gerivia_market_cfg('min_char_level') THEN
        CALL gerivia_market_fail(p_token, 'level_too_low', p_now);
        LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM `guilds` WHERE `ownerid` = p_player) THEN
        CALL gerivia_market_fail(p_token, 'guild_leader', p_now);
        LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM `idle_hunts` WHERE `player_id` = p_player AND `status` = 'active') THEN
        CALL gerivia_market_fail(p_token, 'idle_active', p_now);
        LEAVE proc;
    END IF;
    IF EXISTS (SELECT 1 FROM `gerivia_market_listings` WHERE `kind` = 'character' AND `seller_player_id` = p_player
        AND (`status` = 'active' OR (`status` = 'sold' AND `settled` = 0))) THEN
        CALL gerivia_market_fail(p_token, 'already_listed', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_market_check_new(p_account, p_currency, p_mode, p_price, p_duration, p_now, v_reason);
    IF v_reason <> '' THEN
        CALL gerivia_market_fail(p_token, v_reason, p_now);
        LEAVE proc;
    END IF;
    INSERT INTO `gerivia_market_listings` (`kind`, `seller_account_id`, `seller_player_id`, `title`, `snapshot`,
        `currency`, `mode`, `price`, `fee_bp`, `created_at`, `ends_at`)
        VALUES ('character', p_account, p_player, LEFT(v_name, 100), v_snapshot, p_currency, p_mode, p_price,
        gerivia_market_cfg(IF(p_currency = 'brl', 'fee_brl_bp', 'fee_gold_bp')), p_now, p_now + p_duration);
    CALL gerivia_market_ok(p_token, LAST_INSERT_ID(), 0, p_now);
END]],
}

-- Compra a preço fixo, paga com a carteira. p_player = personagem que recebe o item
-- (ignorado na compra de personagem).
P[#P + 1] = {
	"gerivia_market_buy",
	[[
CREATE PROCEDURE `gerivia_market_buy`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_account INT UNSIGNED, IN p_player INT, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_status VARCHAR(16);
    DECLARE v_kind VARCHAR(16);
    DECLARE v_mode VARCHAR(8);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_price BIGINT UNSIGNED;
    DECLARE v_ends INT UNSIGNED;
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `kind`, `mode`, `currency`, `seller_account_id`, `price`, `ends_at`
        INTO v_status, v_kind, v_mode, v_currency, v_seller, v_price, v_ends
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 THEN
        CALL gerivia_market_fail(p_token, 'not_found', p_now);
        LEAVE proc;
    END IF;
    IF v_status <> 'active' OR v_ends <= p_now THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_mode <> 'fixed' THEN
        CALL gerivia_market_fail(p_token, 'is_auction', p_now);
        LEAVE proc;
    END IF;
    IF v_seller = p_account THEN
        CALL gerivia_market_fail(p_token, 'own_listing', p_now);
        LEAVE proc;
    END IF;
    IF v_currency = 'brl' AND (gerivia_market_trial_until(p_account) > p_now OR gerivia_market_trial_until(v_seller) > p_now) THEN
        CALL gerivia_market_fail(p_token, 'trial_restricted', p_now);
        LEAVE proc;
    END IF;
    IF v_currency = 'brl' THEN
        CALL gerivia_market_fail(p_token, 'pix_required', p_now);
        LEAVE proc;
    END IF;
    IF v_kind = 'item' THEN
        SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
        IF v_found = 0 OR v_owner <> p_account THEN
            CALL gerivia_market_fail(p_token, 'invalid', p_now);
            LEAVE proc;
        END IF;
    ELSE
        SET p_player = 0;
    END IF;
    CALL gerivia_wallet_try_debit(p_account, v_currency, v_price, 'compra', p_listing, p_now, v_ok);
    IF v_ok = 0 THEN
        CALL gerivia_market_fail(p_token, 'no_funds', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_market_settle(p_listing, p_account, p_player, v_price, p_now, 1);
    CALL gerivia_market_ok(p_token, p_listing, v_price, p_now);
END]],
}

-- PIX direto (08/12): reserva o anúncio em reais para quem vai pagar. Enquanto a reserva vale,
-- ninguém mais paga, o vendedor não cancela e o anúncio não expira. Repetir pela mesma conta
-- renova a reserva. amount = preço. p_player = personagem que recebe o item.
P[#P + 1] = {
	"gerivia_market_reserve",
	[[
CREATE PROCEDURE `gerivia_market_reserve`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_account INT UNSIGNED, IN p_player INT, IN p_until INT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_status VARCHAR(16);
    DECLARE v_kind VARCHAR(16);
    DECLARE v_mode VARCHAR(8);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_price BIGINT UNSIGNED;
    DECLARE v_ends INT UNSIGNED;
    DECLARE v_by INT UNSIGNED;
    DECLARE v_until INT UNSIGNED;
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `kind`, `mode`, `currency`, `seller_account_id`, `price`, `ends_at`, `reserved_by`, `reserved_until`
        INTO v_status, v_kind, v_mode, v_currency, v_seller, v_price, v_ends, v_by, v_until
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 THEN
        CALL gerivia_market_fail(p_token, 'not_found', p_now);
        LEAVE proc;
    END IF;
    IF v_status <> 'active' OR (v_ends <= p_now AND NOT (v_by = p_account AND v_until > p_now)) THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_currency <> 'brl' OR v_mode <> 'fixed' THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    IF v_seller = p_account THEN
        CALL gerivia_market_fail(p_token, 'own_listing', p_now);
        LEAVE proc;
    END IF;
    IF gerivia_market_cfg('brl_enabled') = 0 THEN
        CALL gerivia_market_fail(p_token, 'brl_disabled', p_now);
        LEAVE proc;
    END IF;
    IF gerivia_market_trial_until(p_account) > p_now OR gerivia_market_trial_until(v_seller) > p_now THEN
        CALL gerivia_market_fail(p_token, 'trial_restricted', p_now);
        LEAVE proc;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM `gerivia_market_sellers` WHERE `account_id` = v_seller) THEN
        CALL gerivia_market_fail(p_token, 'seller_unavailable', p_now);
        LEAVE proc;
    END IF;
    IF v_until > p_now AND v_by <> p_account THEN
        CALL gerivia_market_fail(p_token, 'reserved', p_now);
        LEAVE proc;
    END IF;
    IF v_kind = 'item' THEN
        SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
        IF v_found = 0 OR v_owner <> p_account THEN
            CALL gerivia_market_fail(p_token, 'invalid', p_now);
            LEAVE proc;
        END IF;
    ELSE
        SET p_player = 0;
    END IF;
    UPDATE `gerivia_market_listings` SET `reserved_by` = p_account, `reserved_player` = p_player, `reserved_until` = p_until
        WHERE `id` = p_listing;
    CALL gerivia_market_ok(p_token, p_listing, v_price, p_now);
END]],
}

-- PIX direto: pagamento aprovado. Conclui a venda sem passar pela carteira (o vendedor já recebeu
-- pelo split do Mercado Pago). p_ref = referência do pagamento: repetir com a mesma devolve 'ok'.
-- Falha (anúncio vendido/anulado, valor menor que o preço) => o site estorna o PIX.
P[#P + 1] = {
	"gerivia_market_buy_paid",
	[[
CREATE PROCEDURE `gerivia_market_buy_paid`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_account INT UNSIGNED, IN p_player INT, IN p_paid BIGINT UNSIGNED, IN p_ref VARCHAR(40), IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_status VARCHAR(16);
    DECLARE v_kind VARCHAR(16);
    DECLARE v_mode VARCHAR(8);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_price BIGINT UNSIGNED;
    DECLARE v_by INT UNSIGNED;
    DECLARE v_until INT UNSIGNED;
    DECLARE v_paid_ref VARCHAR(40);
    DECLARE v_buyer INT UNSIGNED;
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `kind`, `mode`, `currency`, `seller_account_id`, `price`, `reserved_by`, `reserved_until`, `paid_ref`, `buyer_account_id`
        INTO v_status, v_kind, v_mode, v_currency, v_seller, v_price, v_by, v_until, v_paid_ref, v_buyer
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 THEN
        CALL gerivia_market_fail(p_token, 'not_found', p_now);
        LEAVE proc;
    END IF;
    IF v_status = 'sold' AND v_paid_ref = p_ref AND p_ref <> '' AND v_buyer = p_account THEN
        CALL gerivia_market_ok(p_token, p_listing, v_price, p_now);
        LEAVE proc;
    END IF;
    IF v_status <> 'active' THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_currency <> 'brl' OR v_mode <> 'fixed' OR p_ref = '' OR v_seller = p_account THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    -- reservado para outra pessoa que ainda pode pagar: não passa na frente
    IF v_until > p_now AND v_by <> p_account THEN
        CALL gerivia_market_fail(p_token, 'reserved', p_now);
        LEAVE proc;
    END IF;
    IF p_paid < v_price THEN
        CALL gerivia_market_fail(p_token, 'price_changed', p_now);
        LEAVE proc;
    END IF;
    IF v_kind = 'item' THEN
        SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
        IF v_found = 0 OR v_owner <> p_account THEN
            CALL gerivia_market_fail(p_token, 'invalid', p_now);
            LEAVE proc;
        END IF;
    ELSE
        SET p_player = 0;
    END IF;
    UPDATE `gerivia_market_listings` SET `paid_ref` = p_ref, `reserved_until` = 0 WHERE `id` = p_listing;
    CALL gerivia_market_settle(p_listing, p_account, p_player, v_price, p_now, 0);
    CALL gerivia_market_ok(p_token, p_listing, v_price, p_now);
END]],
}

-- Lance em leilão. O valor sai da carteira na hora; o lance anterior volta para quem foi coberto.
P[#P + 1] = {
	"gerivia_market_bid",
	[[
CREATE PROCEDURE `gerivia_market_bid`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_account INT UNSIGNED, IN p_player INT, IN p_amount BIGINT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_status VARCHAR(16);
    DECLARE v_kind VARCHAR(16);
    DECLARE v_mode VARCHAR(8);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_price BIGINT UNSIGNED;
    DECLARE v_bid BIGINT UNSIGNED;
    DECLARE v_bidder INT UNSIGNED;
    DECLARE v_ends INT UNSIGNED;
    DECLARE v_min BIGINT UNSIGNED;
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `kind`, `mode`, `currency`, `seller_account_id`, `price`, `bid`, `bidder_account_id`, `ends_at`
        INTO v_status, v_kind, v_mode, v_currency, v_seller, v_price, v_bid, v_bidder, v_ends
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 THEN
        CALL gerivia_market_fail(p_token, 'not_found', p_now);
        LEAVE proc;
    END IF;
    IF v_status <> 'active' OR v_ends <= p_now THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_mode <> 'auction' THEN
        CALL gerivia_market_fail(p_token, 'not_auction', p_now);
        LEAVE proc;
    END IF;
    IF v_seller = p_account THEN
        CALL gerivia_market_fail(p_token, 'own_listing', p_now);
        LEAVE proc;
    END IF;
    IF v_bidder = p_account THEN
        CALL gerivia_market_fail(p_token, 'already_winning', p_now);
        LEAVE proc;
    END IF;
    IF v_currency = 'brl' AND (gerivia_market_trial_until(p_account) > p_now OR gerivia_market_trial_until(v_seller) > p_now) THEN
        CALL gerivia_market_fail(p_token, 'trial_restricted', p_now);
        LEAVE proc;
    END IF;
    IF v_currency = 'brl' THEN
        CALL gerivia_market_fail(p_token, 'pix_required', p_now);
        LEAVE proc;
    END IF;
    IF v_bid = 0 THEN
        SET v_min = v_price;
    ELSE
        SET v_min = v_bid + GREATEST(1, CEIL(v_bid * gerivia_market_cfg('bid_step_bp') / 10000));
    END IF;
    IF p_amount < v_min THEN
        INSERT INTO `gerivia_market_ops` (`token`, `result`, `listing_id`, `amount`, `created_at`) VALUES (p_token, 'bid_too_low', p_listing, v_min, p_now)
            ON DUPLICATE KEY UPDATE `result` = 'bid_too_low', `amount` = v_min;
        COMMIT;
        LEAVE proc;
    END IF;
    IF v_kind = 'item' THEN
        SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
        IF v_found = 0 OR v_owner <> p_account THEN
            CALL gerivia_market_fail(p_token, 'invalid', p_now);
            LEAVE proc;
        END IF;
    ELSE
        SET p_player = 0;
    END IF;
    CALL gerivia_wallet_try_debit(p_account, v_currency, p_amount, 'lance', p_listing, p_now, v_ok);
    IF v_ok = 0 THEN
        CALL gerivia_market_fail(p_token, 'no_funds', p_now);
        LEAVE proc;
    END IF;
    IF v_bid > 0 THEN
        CALL gerivia_wallet_credit(v_bidder, v_currency, v_bid, 'lance_coberto', p_listing, p_now);
    END IF;
    UPDATE `gerivia_market_listings`
        SET `bid` = p_amount, `bidder_account_id` = p_account, `bidder_player_id` = p_player, `bids` = `bids` + 1,
            `ends_at` = GREATEST(`ends_at`, p_now + gerivia_market_cfg('anti_snipe_sec'))
        WHERE `id` = p_listing;
    INSERT INTO `gerivia_market_bids` (`listing_id`, `account_id`, `player_id`, `amount`, `created_at`)
        VALUES (p_listing, p_account, p_player, p_amount, p_now);
    CALL gerivia_market_ok(p_token, p_listing, p_amount, p_now);
END]],
}

-- Fecha um anúncio sem venda (dentro da transação de quem chamou): item volta ao vendedor.
P[#P + 1] = {
	"gerivia_market_close_unsold",
	[[
CREATE PROCEDURE `gerivia_market_close_unsold`(IN p_listing INT UNSIGNED, IN p_status VARCHAR(16), IN p_now INT UNSIGNED)
BEGIN
    DECLARE v_kind VARCHAR(16);
    DECLARE v_player INT;
    DECLARE v_item INT UNSIGNED;
    DECLARE v_count INT UNSIGNED;
    DECLARE v_tier INT UNSIGNED;
    SELECT `kind`, `seller_player_id`, `item_id`, `item_count`, `item_tier` INTO v_kind, v_player, v_item, v_count, v_tier
        FROM `gerivia_market_listings` WHERE `id` = p_listing;
    UPDATE `gerivia_market_listings` SET `status` = p_status, `settled` = 1, `closed_at` = p_now WHERE `id` = p_listing;
    IF v_kind = 'item' THEN
        INSERT INTO `gerivia_market_deliveries` (`player_id`, `listing_id`, `kind`, `reason`, `item_id`, `amount`, `item_tier`, `created_at`)
            VALUES (v_player, p_listing, 'item', 'returned', v_item, v_count, v_tier, p_now);
    END IF;
END]],
}

P[#P + 1] = {
	"gerivia_market_cancel",
	[[
CREATE PROCEDURE `gerivia_market_cancel`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_account INT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_reserved INT UNSIGNED DEFAULT 0;
    DECLARE v_status VARCHAR(16);
    DECLARE v_seller INT UNSIGNED;
    DECLARE v_bid BIGINT UNSIGNED;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `seller_account_id`, `bid`, `reserved_until` INTO v_status, v_seller, v_bid, v_reserved
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 OR v_seller <> p_account THEN
        CALL gerivia_market_fail(p_token, 'not_found', p_now);
        LEAVE proc;
    END IF;
    IF v_status <> 'active' THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_bid > 0 THEN
        CALL gerivia_market_fail(p_token, 'has_bids', p_now);
        LEAVE proc;
    END IF;
    IF v_reserved > p_now THEN
        CALL gerivia_market_fail(p_token, 'reserved', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_market_close_unsold(p_listing, 'cancelled', p_now);
    CALL gerivia_market_ok(p_token, p_listing, 0, p_now);
END]],
}

-- Anula um anúncio ativo (personagem que entrou no jogo): devolve o lance e libera o item/personagem.
P[#P + 1] = {
	"gerivia_market_void",
	[[
CREATE PROCEDURE `gerivia_market_void`(IN p_token VARCHAR(40), IN p_listing INT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE v_status VARCHAR(16);
    DECLARE v_currency VARCHAR(4);
    DECLARE v_bid BIGINT UNSIGNED;
    DECLARE v_bidder INT UNSIGNED;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `status`, `currency`, `bid`, `bidder_account_id` INTO v_status, v_currency, v_bid, v_bidder
        FROM `gerivia_market_listings` WHERE `id` = p_listing FOR UPDATE;
    IF v_found = 0 OR v_status <> 'active' THEN
        CALL gerivia_market_fail(p_token, 'not_active', p_now);
        LEAVE proc;
    END IF;
    IF v_bid > 0 THEN
        CALL gerivia_wallet_credit(v_bidder, v_currency, v_bid, 'lance_devolvido', p_listing, p_now);
    END IF;
    CALL gerivia_market_close_unsold(p_listing, 'cancelled', p_now);
    CALL gerivia_market_ok(p_token, p_listing, 0, p_now);
END]],
}

-- Fecha anúncios vencidos: leilão com lance vira venda; o resto expira. Chamado pelo jogo a
-- cada poucos segundos e pelo site ao abrir o mercado (é seguro chamar dos dois lados).
P[#P + 1] = {
	"gerivia_market_close_expired",
	[[
CREATE PROCEDURE `gerivia_market_close_expired`(IN p_now INT UNSIGNED)
BEGIN
    DECLARE v_id INT UNSIGNED;
    DECLARE v_bid BIGINT UNSIGNED;
    DECLARE v_bidder INT UNSIGNED;
    DECLARE v_bidder_player INT;
    DECLARE v_n INT DEFAULT 0;
    DECLARE v_found TINYINT DEFAULT 1;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_found = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION ROLLBACK;
    loop_expired: LOOP
        SET v_found = 1;
        START TRANSACTION;
        SELECT `id`, `bid`, `bidder_account_id`, `bidder_player_id` INTO v_id, v_bid, v_bidder, v_bidder_player
            FROM `gerivia_market_listings` WHERE `status` = 'active' AND `ends_at` <= p_now AND `reserved_until` <= p_now
            ORDER BY `ends_at` LIMIT 1 FOR UPDATE SKIP LOCKED;
        IF v_found = 0 THEN
            COMMIT;
            LEAVE loop_expired;
        END IF;
        IF v_bid > 0 THEN
            CALL gerivia_market_settle(v_id, v_bidder, v_bidder_player, v_bid, p_now, 1);
        ELSE
            CALL gerivia_market_close_unsold(v_id, 'expired', p_now);
        END IF;
        COMMIT;
        SET v_n = v_n + 1;
        IF v_n >= 100 THEN
            LEAVE loop_expired;
        END IF;
    END LOOP;
    DELETE FROM `gerivia_market_ops` WHERE `created_at` < p_now - 86400;
END]],
}

-- Depósito na carteira (jogo: gold do banco; futuro: PIX confirmado).
P[#P + 1] = {
	"gerivia_wallet_deposit",
	[[
CREATE PROCEDURE `gerivia_wallet_deposit`(IN p_token VARCHAR(40), IN p_account INT UNSIGNED, IN p_currency VARCHAR(4), IN p_amount BIGINT UNSIGNED, IN p_kind VARCHAR(32), IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    IF p_amount = 0 OR p_currency NOT IN ('gold', 'brl') THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_wallet_credit(p_account, p_currency, p_amount, p_kind, 0, p_now);
    CALL gerivia_market_ok(p_token, 0, p_amount, p_now);
END]],
}

-- Saque da carteira. O jogo chama com o personagem online e põe o gold no banco dele.
P[#P + 1] = {
	"gerivia_wallet_withdraw",
	[[
CREATE PROCEDURE `gerivia_wallet_withdraw`(IN p_token VARCHAR(40), IN p_account INT UNSIGNED, IN p_currency VARCHAR(4), IN p_amount BIGINT UNSIGNED, IN p_kind VARCHAR(32), IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    CALL gerivia_wallet_try_debit(p_account, p_currency, p_amount, p_kind, 0, p_now, v_ok);
    IF v_ok = 0 THEN
        CALL gerivia_market_fail(p_token, 'no_funds', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_market_ok(p_token, 0, p_amount, p_now);
END]],
}

-- Saque de gold pelo site: sai da carteira e entra na fila de entrega do personagem
-- (o jogo põe no banco dele quando estiver online ou no próximo login).
P[#P + 1] = {
	"gerivia_wallet_to_player",
	[[
CREATE PROCEDURE `gerivia_wallet_to_player`(IN p_token VARCHAR(40), IN p_account INT UNSIGNED, IN p_player INT, IN p_amount BIGINT UNSIGNED, IN p_now INT UNSIGNED)
proc: BEGIN
    DECLARE v_owner INT UNSIGNED DEFAULT 0;
    DECLARE v_ok TINYINT DEFAULT 0;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_owner = 0;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION CALL gerivia_market_fail(p_token, 'error', p_now);
    START TRANSACTION;
    SELECT `account_id` INTO v_owner FROM `players` WHERE `id` = p_player;
    IF v_owner <> p_account OR p_amount = 0 THEN
        CALL gerivia_market_fail(p_token, 'invalid', p_now);
        LEAVE proc;
    END IF;
    CALL gerivia_wallet_try_debit(p_account, 'gold', p_amount, 'saque_personagem', 0, p_now, v_ok);
    IF v_ok = 0 THEN
        CALL gerivia_market_fail(p_token, 'no_funds', p_now);
        LEAVE proc;
    END IF;
    INSERT INTO `gerivia_market_deliveries` (`player_id`, `kind`, `reason`, `amount`, `created_at`)
        VALUES (p_player, 'gold', 'withdraw', p_amount, p_now);
    CALL gerivia_market_ok(p_token, 0, p_amount, p_now);
END]],
}

Gerivia.MarketSQL = { tables = T, procedures = P }

-- Cria/atualiza tudo. exec(sql) -> boolean. Usado pelo db_setup do jogo e pelos testes.
function Gerivia.MarketSQL.install(exec, log)
	local okAll = true
	for _, sql in ipairs(T) do
		if not exec(sql) then
			okAll = false
			if log then
				log("[Gerivia] Mercado: falha ao criar tabela: " .. sql:sub(1, 80))
			end
		end
	end
	for _, p in ipairs(P) do
		local kind = p[3] or "PROCEDURE"
		exec("DROP " .. kind .. " IF EXISTS `" .. p[1] .. "`")
		if not exec(p[2]) then
			okAll = false
			if log then
				log("[Gerivia] Mercado: falha ao criar " .. p[1])
			end
		end
	end
	return okAll
end
