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

ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `rotation` tinyint(1) NOT NULL DEFAULT 0;
ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `private_hunt` varchar(64) NULL;
ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `difficulty` varchar(16) NULL;

-- App do celular (app_remote.lua): estado do bot ao vivo (a cada 15 s) e pedidos do app.
CREATE TABLE IF NOT EXISTS `gerivia_bot_live` (
    `player_id` int(11) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `paused` tinyint(1) NOT NULL DEFAULT 0,
    `data` text NOT NULL,
    CONSTRAINT `gerivia_bot_live_pk` PRIMARY KEY (`player_id`),
    INDEX `gerivia_bot_live_account` (`account_id`),
    CONSTRAINT `gerivia_bot_live_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_bot_requests` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `account_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `action` enum('start','pause','resume','stop','train') NOT NULL,
    `skill` varchar(16) NULL,
    `status` enum('pending','done','failed') NOT NULL DEFAULT 'pending',
    `message` varchar(500) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL,
    `done_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_bot_requests_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_bot_requests_status` (`status`, `id`),
    INDEX `gerivia_bot_requests_player` (`player_id`, `id`),
    CONSTRAINT `gerivia_bot_requests_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Revezamento de personagens no bot (data/scripts/gerivia/bot_rotation.lua).
CREATE TABLE IF NOT EXISTS `gerivia_bot_rotation` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `status` enum('off','running','paused','done') NOT NULL DEFAULT 'off',
    `current_player_id` int(11) NULL DEFAULT NULL,
    `turn_started_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `turn_target_stamina` int(11) NOT NULL DEFAULT 0,
    `loop` tinyint(1) NOT NULL DEFAULT 1,
    `on_death` enum('skip','stop') NOT NULL DEFAULT 'skip',
    `pause_reason` varchar(100) NOT NULL DEFAULT '',
    `request` enum('','pause','resume','stop','skip') NOT NULL DEFAULT '',
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_bot_rotation_pk` PRIMARY KEY (`account_id`),
    INDEX `gerivia_bot_rotation_status` (`status`),
    CONSTRAINT `gerivia_bot_rotation_account_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_bot_rotation_slots` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `position` tinyint(3) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `enabled` tinyint(1) NOT NULL DEFAULT 1,
    `stamina_mode` enum('spend','floor') NOT NULL DEFAULT 'floor',
    `stamina_minutes` int(11) NOT NULL DEFAULT 2340,
    `hunt` varchar(40) NOT NULL DEFAULT 'here',
    `state` varchar(20) NOT NULL DEFAULT 'waiting',
    `state_reason` varchar(100) NOT NULL DEFAULT '',
    `last_turn_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_bot_rotation_slots_pk` PRIMARY KEY (`account_id`, `position`),
    UNIQUE INDEX `gerivia_bot_rotation_slots_player` (`player_id`),
    CONSTRAINT `gerivia_bot_rotation_slots_account_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE,
    CONSTRAINT `gerivia_bot_rotation_slots_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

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

-- Eventos de hunt: semanais (gravados pelo servidor) e avulsos (criados no site).
CREATE TABLE IF NOT EXISTS `gerivia_events` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `source` enum('weekly','admin') NOT NULL DEFAULT 'admin',
    `event_key` varchar(32) NOT NULL DEFAULT '',
    `name` varchar(80) NOT NULL,
    `starts_at` int(11) UNSIGNED NOT NULL,
    `ends_at` int(11) UNSIGNED NOT NULL,
    `xp_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `loot_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `cancelled` tinyint(1) NOT NULL DEFAULT 0,
    `created_by` varchar(64) NULL,
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_events_pk` PRIMARY KEY (`id`),
    UNIQUE INDEX `gerivia_events_occurrence` (`source`, `event_key`, `starts_at`),
    INDEX `gerivia_events_time` (`ends_at`, `starts_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Hunt idle em grupo.
CREATE TABLE IF NOT EXISTS `gerivia_group_hunts` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `leader_id` int(11) NOT NULL,
    `guild_id` int(11) NOT NULL DEFAULT 0,
    `area_id` varchar(32) NOT NULL,
    `hours` tinyint(3) UNSIGNED NOT NULL,
    `members` tinyint(3) UNSIGNED NOT NULL,
    `xp_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `loot_percent` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `started_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_group_hunts_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_group_hunts_guild` (`guild_id`, `started_at`),
    INDEX `gerivia_group_hunts_started` (`started_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_group_hunt_members` (
    `group_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    CONSTRAINT `gerivia_group_hunt_members_pk` PRIMARY KEY (`group_id`, `player_id`),
    INDEX `gerivia_group_hunt_members_player` (`player_id`),
    CONSTRAINT `gerivia_group_hunt_members_group_fk` FOREIGN KEY (`group_id`) REFERENCES `gerivia_group_hunts` (`id`) ON DELETE CASCADE,
    CONSTRAINT `gerivia_group_hunt_members_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Ingressos de uso unico do site para entrar no cliente web ja logado.
-- id = sha256 (hex) do codigo; o codigo em si nunca fica no banco.
CREATE TABLE IF NOT EXISTS `gerivia_web_tickets` (
    `id` char(64) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    `expires` int(11) UNSIGNED NOT NULL,
    `used_at` int(11) UNSIGNED NULL DEFAULT NULL,
    `claim` int(11) UNSIGNED NULL DEFAULT NULL,
    CONSTRAINT `gerivia_web_tickets_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_web_tickets_account` (`account_id`),
    INDEX `gerivia_web_tickets_expires` (`expires`),
    CONSTRAINT `gerivia_web_tickets_account_fk` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Premiações: melhores do dia e da semana e marcos de 100 níveis (data/scripts/gerivia/awards.lua).
CREATE TABLE IF NOT EXISTS `gerivia_award_snapshots` (
    `day_key` int(11) NOT NULL,
    `player_id` int(11) NOT NULL,
    `level` int(11) UNSIGNED NOT NULL,
    `experience` bigint(20) UNSIGNED NOT NULL,
    `maglevel` int(11) UNSIGNED NOT NULL,
    `skill_fist` int(11) UNSIGNED NOT NULL,
    `skill_club` int(11) UNSIGNED NOT NULL,
    `skill_sword` int(11) UNSIGNED NOT NULL,
    `skill_axe` int(11) UNSIGNED NOT NULL,
    `skill_dist` int(11) UNSIGNED NOT NULL,
    `skill_shielding` int(11) UNSIGNED NOT NULL,
    `taken_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_snapshots_pk` PRIMARY KEY (`day_key`, `player_id`),
    INDEX `gerivia_award_snapshots_player` (`player_id`, `day_key`),
    CONSTRAINT `gerivia_award_snapshots_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_award_periods` (
    `scope` enum('snapshot','daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `starts_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `ends_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `closed_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_periods_pk` PRIMARY KEY (`scope`, `period_key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_award_winners` (
    `scope` enum('daily','weekly') NOT NULL,
    `period_key` int(11) NOT NULL,
    `category` varchar(16) NOT NULL,
    `band` varchar(8) NOT NULL DEFAULT '',
    `place` tinyint(3) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `player_name` varchar(255) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `value` bigint(20) NOT NULL,
    `title` varchar(64) NOT NULL DEFAULT '',
    `prize` varchar(32) NOT NULL DEFAULT '',
    `title_until` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL,
    `notified` tinyint(1) NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_award_winners_pk` PRIMARY KEY (`scope`, `period_key`, `category`, `band`, `place`),
    INDEX `gerivia_award_winners_player` (`player_id`, `title_until`),
    INDEX `gerivia_award_winners_created` (`created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_award_seen` (
    `player_id` int(11) NOT NULL,
    `first_seen` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_award_seen_pk` PRIMARY KEY (`player_id`),
    CONSTRAINT `gerivia_award_seen_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_award_excluded` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    CONSTRAINT `gerivia_award_excluded_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Contas de teste (lançamento 11/12/2026): entram antes da abertura e ficam fora de rankings,
-- premiações, torneio e da contagem de online. Marcar: INSERT INTO gerivia_contas_teste (account_id, note) VALUES (...).
CREATE TABLE IF NOT EXISTS `gerivia_contas_teste` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_contas_teste_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Convidados da hunt em party na fase de teste (data/scripts/lib/gerivia_party_access.lua)
CREATE TABLE IF NOT EXISTS `gerivia_party_convidados` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_party_convidados_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_milestones` (
    `player_id` int(11) NOT NULL,
    `level` int(11) UNSIGNED NOT NULL,
    `player_name` varchar(255) NOT NULL,
    `title` varchar(64) NOT NULL,
    `reached_at` int(11) UNSIGNED NOT NULL,
    `prize` varchar(255) NOT NULL DEFAULT '',
    CONSTRAINT `gerivia_milestones_pk` PRIMARY KEY (`player_id`, `level`),
    INDEX `gerivia_milestones_time` (`reached_at`),
    CONSTRAINT `gerivia_milestones_player_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Pedidos da equipe pelo MCP (admin_remote.lua) e desempenho a cada minuto (server_stats.lua)
CREATE TABLE IF NOT EXISTS `gerivia_admin_requests` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `action` enum('temple','delete','kick','ban','unban','broadcast','gold') NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `player_id` int(11) NOT NULL DEFAULT 0,
    `amount` bigint(20) NOT NULL DEFAULT 0,
    `text` varchar(500) NOT NULL DEFAULT '',
    `requested_by` varchar(64) NOT NULL DEFAULT '',
    `status` enum('pending','done','failed') NOT NULL DEFAULT 'pending',
    `message` varchar(500) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL,
    `done_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_admin_requests_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_admin_requests_status` (`status`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_server_stats` (
    `t` int(11) UNSIGNED NOT NULL,
    `online` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `bots` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `monsters` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `lag_avg_ms` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `lag_max_ms` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_server_stats_pk` PRIMARY KEY (`t`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Outfits e montarias da Loja Gerivia (o portal enfileira; cosmetics_shop.lua entrega).
CREATE TABLE IF NOT EXISTS `gerivia_cosmetic_deliveries` (
    `id` int NOT NULL AUTO_INCREMENT PRIMARY KEY,
    `account_id` int unsigned NOT NULL,
    `player_id` int NOT NULL,
    `product_id` varchar(32) NOT NULL,
    `ref` varchar(96) NOT NULL,
    `status` enum('pending','delivered') NOT NULL DEFAULT 'pending',
    `created_at` int unsigned NOT NULL,
    `delivered_at` int unsigned NOT NULL DEFAULT 0,
    UNIQUE KEY `cosmetic_purchase_ref` (`account_id`,`ref`),
    INDEX `cosmetic_pending` (`status`,`player_id`,`account_id`),
    CONSTRAINT `cosmetic_delivery_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Alianças entre guildas (data/scripts/lib/gerivia_guild.lua)
CREATE TABLE IF NOT EXISTS `gerivia_guild_alliances` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `guild1` int(11) NOT NULL,
    `guild2` int(11) NOT NULL,
    `status` tinyint(1) UNSIGNED NOT NULL DEFAULT 0,
    `created_by` int(11) NOT NULL DEFAULT 0,
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `started` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `ended` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_guild_alliances_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_guild_alliances_g1` (`guild1`, `status`),
    INDEX `gerivia_guild_alliances_g2` (`guild2`, `status`),
    CONSTRAINT `gerivia_guild_alliances_g1_fk` FOREIGN KEY (`guild1`) REFERENCES `guilds` (`id`) ON DELETE CASCADE,
    CONSTRAINT `gerivia_guild_alliances_g2_fk` FOREIGN KEY (`guild2`) REFERENCES `guilds` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Corridas de nível: os primeiros a chegar ao nível depois da abertura (um por conta em cada corrida).
CREATE TABLE IF NOT EXISTS `gerivia_level_race` (
    `level` smallint(5) UNSIGNED NOT NULL,
    `position` tinyint(3) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `player_name` varchar(255) NOT NULL,
    `prize` varchar(255) NOT NULL DEFAULT '',
    `reached_at` int(11) UNSIGNED NOT NULL,
    CONSTRAINT `gerivia_level_race_pk` PRIMARY KEY (`level`, `position`),
    UNIQUE KEY `gerivia_level_race_player` (`level`, `player_id`),
    UNIQUE KEY `gerivia_level_race_account` (`level`, `account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Prêmios do voto no TopIdle (o portal enfileira; vote_rewards.lua entrega).
CREATE TABLE IF NOT EXISTS `gerivia_vote_rewards` (
    `id` int NOT NULL AUTO_INCREMENT PRIMARY KEY,
    `account_id` int unsigned NOT NULL,
    `player_id` int NOT NULL,
    `kind` varchar(16) NOT NULL,
    `ref` varchar(96) NOT NULL,
    `status` enum('pending','delivered') NOT NULL DEFAULT 'pending',
    `created_at` int unsigned NOT NULL,
    `delivered_at` int unsigned NOT NULL DEFAULT 0,
    UNIQUE KEY `vote_reward_ref` (`account_id`,`ref`),
    INDEX `vote_reward_pending` (`status`,`player_id`,`account_id`),
    CONSTRAINT `vote_reward_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Hora do último voto no TopIdle da conta (o site grava; vote_notice.lua mostra o aviso "vote hoje").
CREATE TABLE IF NOT EXISTS `gerivia_vote_last` (
    `account_id` int unsigned NOT NULL PRIMARY KEY,
    `voted_at` int unsigned NOT NULL DEFAULT 0,
    CONSTRAINT `vote_last_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Nível das hunts trocado pela equipe sem publicar (lib/gerivia_hunt_levels.lua; o site grava pelo MCP).
CREATE TABLE IF NOT EXISTS `gerivia_hunt_levels` (
    `hunt_id` varchar(64) NOT NULL PRIMARY KEY,
    `name` varchar(96) NOT NULL DEFAULT '',
    `base_level` int unsigned NOT NULL DEFAULT 0,
    `current_level` int unsigned NOT NULL DEFAULT 0,
    `min_level` int unsigned NULL,
    `updated_at` int unsigned NOT NULL DEFAULT 0,
    `updated_by` varchar(64) NOT NULL DEFAULT ''
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Tutores da equipe: mensagens dos jogadores (privado e canal Help) e respostas pelo MCP (lib/gerivia_tutors.lua).
CREATE TABLE IF NOT EXISTS `gerivia_tutor_messages` (
    `id` int unsigned NOT NULL AUTO_INCREMENT PRIMARY KEY,
    `tutor_id` int NOT NULL DEFAULT 0,
    `player_id` int NOT NULL DEFAULT 0,
    `player_name` varchar(64) NOT NULL DEFAULT '',
    `channel` enum('pm','help') NOT NULL DEFAULT 'pm',
    `text` varchar(255) NOT NULL DEFAULT '',
    `status` enum('new','answered','ignored') NOT NULL DEFAULT 'new',
    `created_at` int unsigned NOT NULL,
    INDEX `gerivia_tutor_messages_status` (`status`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_tutor_replies` (
    `id` int unsigned NOT NULL AUTO_INCREMENT PRIMARY KEY,
    `message_id` int unsigned NOT NULL DEFAULT 0,
    `tutor_id` int NOT NULL DEFAULT 0,
    `player_id` int NOT NULL DEFAULT 0,
    `channel` enum('pm','help','say') NOT NULL DEFAULT 'pm',
    `text` varchar(255) NOT NULL DEFAULT '',
    `requested_by` varchar(64) NOT NULL DEFAULT '',
    `status` enum('pending','done','failed') NOT NULL DEFAULT 'pending',
    `message` varchar(255) NOT NULL DEFAULT '',
    `created_at` int unsigned NOT NULL,
    `done_at` int unsigned NOT NULL DEFAULT 0,
    INDEX `gerivia_tutor_replies_status` (`status`, `id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Configuração do bot pela equipe (/admin/personagens no site, online_bot_admin.lua)
CREATE TABLE IF NOT EXISTS `gerivia_bot_admin_requests` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `player_id` int(11) NOT NULL,
    `action` enum('read','edit','observe') NOT NULL DEFAULT 'edit',
    `changes` text NULL,
    `requested_by` varchar(64) NOT NULL DEFAULT '',
    `status` enum('pending','done','failed') NOT NULL DEFAULT 'pending',
    `message` varchar(500) NOT NULL DEFAULT '',
    `before_json` mediumtext NULL,
    `after_json` mediumtext NULL,
    `created_at` int(11) UNSIGNED NOT NULL,
    `done_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_bot_admin_requests_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_bot_admin_requests_status` (`status`, `id`),
    INDEX `gerivia_bot_admin_requests_player` (`player_id`, `id`),
    CONSTRAINT `gerivia_bot_admin_requests_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `gerivia_bot_settings_snapshot` (
    `player_id` int(11) NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `data` mediumtext NOT NULL,
    CONSTRAINT `gerivia_bot_settings_snapshot_pk` PRIMARY KEY (`player_id`),
    CONSTRAINT `gerivia_bot_settings_snapshot_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Visão ao vivo do admin (/admin/personagens): o site marca quem está olhando, o servidor grava o mapinha.
CREATE TABLE IF NOT EXISTS `gerivia_bot_admin_watch` (
    `player_id` int(11) NOT NULL,
    `until_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `data` mediumtext NULL,
    CONSTRAINT `gerivia_bot_admin_watch_pk` PRIMARY KEY (`player_id`),
    INDEX `gerivia_bot_admin_watch_until` (`until_at`),
    CONSTRAINT `gerivia_bot_admin_watch_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
