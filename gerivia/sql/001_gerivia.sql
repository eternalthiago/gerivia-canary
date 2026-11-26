-- Gerivia: tabelas próprias. Rodar depois do schema.sql do Canary.

CREATE TABLE IF NOT EXISTS `idle_hunts` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `player_id` int(11) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `area_id` varchar(32) NOT NULL,
    `started_at` int(11) UNSIGNED NOT NULL,
    `max_seconds` int(11) UNSIGNED NOT NULL,
    `supplies_cost` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `rng_seed` int(11) UNSIGNED NOT NULL,
    `ip` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `snapshot` text NOT NULL,
    `status` enum('active','done','cancelled') NOT NULL DEFAULT 'active',
    `finished_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `result` text NULL,
    CONSTRAINT `idle_hunts_pk` PRIMARY KEY (`id`),
    INDEX `idle_hunts_player_status` (`player_id`, `status`),
    INDEX `idle_hunts_account_status` (`account_id`, `status`),
    INDEX `idle_hunts_ip_status` (`ip`, `status`),
    CONSTRAINT `idle_hunts_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Alertas do bot (vida baixa, supply, capacidade, jogador perto, morte, fim) para o site.
CREATE TABLE IF NOT EXISTS `gerivia_alerts` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `player_id` int(11) NOT NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    `kind` varchar(32) NOT NULL,
    `message` varchar(255) NOT NULL,
    `seen` tinyint(1) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_alerts_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_alerts_player_time` (`player_id`, `created_at`),
    CONSTRAINT `gerivia_alerts_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Sessões do bot online (para o site mostrar o bot ligado e o histórico).
CREATE TABLE IF NOT EXISTS `gerivia_bot_sessions` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `player_id` int(11) NOT NULL,
    `started_at` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `ended_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `status` enum('running','stopped') NOT NULL DEFAULT 'running',
    `stop_reason` varchar(64) NULL,
    `xp` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `potions_used` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `kills` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `loot_value` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `supplies_spent` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `private_room` tinyint(1) NOT NULL DEFAULT 0,
    `settings` text NULL,
    CONSTRAINT `gerivia_bot_sessions_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_bot_sessions_player_status` (`player_id`, `status`),
    INDEX `gerivia_bot_sessions_player_started` (`player_id`, `started_at`),
    CONSTRAINT `gerivia_bot_sessions_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Conquistas (catálogo copiado do Lua na inicialização e conquistas de cada personagem).
CREATE TABLE IF NOT EXISTS `gerivia_achievement_defs` (
    `id` varchar(32) NOT NULL,
    `category` varchar(16) NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `points` int(11) UNSIGNED NOT NULL,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward` varchar(255) NOT NULL DEFAULT '',
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_achievement_defs_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gerivia_achievements` (
    `player_id` int(11) NOT NULL,
    `achievement_id` varchar(32) NOT NULL,
    `unlocked_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_achievements_pk` PRIMARY KEY (`player_id`, `achievement_id`),
    INDEX `gerivia_achievements_id` (`achievement_id`),
    INDEX `gerivia_achievements_time` (`unlocked_at`),
    CONSTRAINT `gerivia_achievements_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Missões diárias e semanais (catálogo copiado do Lua, contadores do jogo e progresso de cada personagem).
CREATE TABLE IF NOT EXISTS `gerivia_mission_defs` (
    `id` varchar(32) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward_xp_percent` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `always` tinyint(1) NOT NULL DEFAULT 0,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_defs_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gerivia_mission_counters` (
    `player_id` int(11) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `stat` varchar(32) NOT NULL,
    `value` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_counters_pk` PRIMARY KEY (`player_id`, `scope`, `period_key`, `stat`),
    CONSTRAINT `gerivia_mission_counters_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS `gerivia_mission_status` (
    `player_id` int(11) NOT NULL,
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `mission_id` varchar(32) NOT NULL,
    `progress` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `goal` bigint(20) UNSIGNED NOT NULL,
    `period_end` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `claimed_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `reward_gold` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `reward_xp` bigint(20) UNSIGNED NOT NULL DEFAULT 0,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_mission_status_pk` PRIMARY KEY (`player_id`, `scope`, `period_key`, `mission_id`),
    INDEX `gerivia_mission_status_period` (`scope`, `period_key`),
    INDEX `gerivia_mission_status_claimed` (`claimed_at`),
    CONSTRAINT `gerivia_mission_status_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Boosts (loja e conquistas): catálogo copiado do Lua e boosts guardados por conta.
CREATE TABLE IF NOT EXISTS `gerivia_boost_products` (
    `id` varchar(32) NOT NULL,
    `kind` varchar(16) NOT NULL,
    `name` varchar(64) NOT NULL,
    `description` varchar(255) NOT NULL,
    `sort` int(11) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_boost_products_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Visão para o painel de GM: XP e ouro gerados pelo idle por dia.
CREATE OR REPLACE VIEW `idle_daily_economy` AS
SELECT
    DATE(FROM_UNIXTIME(`finished_at`)) AS `day`,
    COUNT(*) AS `hunts`,
    SUM(CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.xp')) AS UNSIGNED)) AS `xp`,
    SUM(CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.gold')) AS UNSIGNED)) AS `gold`,
    SUM(CAST(JSON_UNQUOTE(JSON_EXTRACT(`result`, '$.itemsValue')) AS UNSIGNED)) AS `items_value`
FROM `idle_hunts`
WHERE `status` = 'done'
GROUP BY `day`;
