-- Gerivia: cria as tabelas próprias na inicialização, sem mexer nas migrations do Canary
-- (evita conflito de numeração quando o Canary oficial for atualizado).

local setup = GlobalEvent("GeriviaDatabaseSetup")

function setup.onStartup()
	local ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela idle_hunts")
	end
	ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_alerts")
	end
	ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_bot_sessions")
	end
	db.query("ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `rotation` tinyint(1) NOT NULL DEFAULT 0")
	-- hunt privada e dificuldade da sessão (MCP hunts_problemas)
	db.query("ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `private_hunt` varchar(64) NULL")
	db.query("ALTER TABLE `gerivia_bot_sessions` ADD COLUMN IF NOT EXISTS `difficulty` varchar(16) NULL")
	-- 12/12: treino offline pelo app direto do bot (app_remote.lua)
	db.query("ALTER TABLE `gerivia_bot_requests` MODIFY `action` enum('start','pause','resume','stop','train') NOT NULL")
	db.query("ALTER TABLE `gerivia_bot_requests` ADD COLUMN IF NOT EXISTS `skill` varchar(16) NULL")
	-- Revezamento de personagens no bot (bot_rotation.lua)
	ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_bot_rotation")
	end
	ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_bot_rotation_slots")
	end
	-- Ingressos do site para entrar no cliente web já logado (o site também cria a tabela).
	ok = db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	if not ok then
		logger.error("[Gerivia] Falha ao criar a tabela gerivia_web_tickets")
	end
	db.query(string.format("DELETE FROM `gerivia_web_tickets` WHERE `expires` < %d", os.time() - 86400))
	-- LGPD: o IP da hunt idle só serve para o limite por conexão; some 6 meses depois do fim.
	db.query(string.format("UPDATE `idle_hunts` SET `ip` = 0 WHERE `ip` <> 0 AND `status` <> 'active' AND `finished_at` < %d", os.time() - 180 * 86400))
	-- Mercado (bazar): tabelas e procedures usadas pelo jogo e pelo site.
	if not Gerivia.MarketSQL.install(db.query, function(m)
		logger.error(m)
	end) then
		logger.error("[Gerivia] Mercado: instalação incompleta; veja os erros acima")
	end
	-- Ninguém está online logo depois de ligar o servidor.
	db.query("DELETE FROM `gerivia_online`")

	-- Sessões que ficaram abertas quando o servidor caiu ou reiniciou.
	db.query(string.format("UPDATE `gerivia_bot_sessions` SET `status` = 'stopped', `ended_at` = `updated_at`, `stop_reason` = 'restart' WHERE `status` = 'running' AND `updated_at` <= %d", os.time()))
	-- Hunt idle pelo site/app (idle_remote.lua): pedidos, áreas publicadas e estimativas por personagem
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_idle_requests` (
    `id` int(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `account_id` int(11) UNSIGNED NOT NULL,
    `player_id` int(11) NOT NULL,
    `action` enum('start','stop') NOT NULL,
    `area_id` varchar(32) NOT NULL DEFAULT '',
    `hours` tinyint(3) UNSIGNED NOT NULL DEFAULT 0,
    `status` enum('pending','done','failed') NOT NULL DEFAULT 'pending',
    `message` varchar(500) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL,
    `done_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_idle_requests_pk` PRIMARY KEY (`id`),
    INDEX `gerivia_idle_requests_status` (`status`, `id`),
    INDEX `gerivia_idle_requests_player` (`player_id`, `id`),
    CONSTRAINT `gerivia_idle_requests_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_idle_areas` (
    `id` varchar(32) NOT NULL,
    `sort` int(11) NOT NULL DEFAULT 0,
    `name` varchar(100) NOT NULL,
    `min_level` int(11) NOT NULL DEFAULT 0,
    `rec_level` int(11) NOT NULL DEFAULT 0,
    `supplies_per_hour` int(11) NOT NULL DEFAULT 0,
    `creatures` varchar(255) NOT NULL DEFAULT '',
    CONSTRAINT `gerivia_idle_areas_pk` PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_idle_estimates` (
    `player_id` int(11) NOT NULL,
    `area_id` varchar(32) NOT NULL,
    `efficiency` int(11) NOT NULL DEFAULT 0,
    `xp_hour` bigint(20) NOT NULL DEFAULT 0,
    `gold_hour` bigint(20) NOT NULL DEFAULT 0,
    `items_hour` bigint(20) NOT NULL DEFAULT 0,
    `risky` tinyint(1) NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_idle_estimates_pk` PRIMARY KEY (`player_id`, `area_id`),
    CONSTRAINT `gerivia_idle_estimates_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]])
	-- App do celular (app_remote.lua): estado do bot ao vivo e pedidos (pausar, continuar, parar, ligar)
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_bot_live` (
    `player_id` int(11) NOT NULL,
    `account_id` int(11) UNSIGNED NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `paused` tinyint(1) NOT NULL DEFAULT 0,
    `data` text NOT NULL,
    CONSTRAINT `gerivia_bot_live_pk` PRIMARY KEY (`player_id`),
    INDEX `gerivia_bot_live_account` (`account_id`),
    CONSTRAINT `gerivia_bot_live_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_server_stats` (
    `t` int(11) UNSIGNED NOT NULL,
    `online` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `bots` smallint(5) UNSIGNED NOT NULL DEFAULT 0,
    `monsters` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `lag_avg_ms` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `lag_max_ms` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_server_stats_pk` PRIMARY KEY (`t`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_contas_teste` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_contas_teste_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Convidados da hunt em party na fase de teste (lib/gerivia_party_access.lua)
	db.query([[CREATE TABLE IF NOT EXISTS `gerivia_party_convidados` (
    `account_id` int(11) UNSIGNED NOT NULL,
    `note` varchar(100) NOT NULL DEFAULT '',
    `created_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    CONSTRAINT `gerivia_party_convidados_pk` PRIMARY KEY (`account_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Corridas de nível: os primeiros depois da abertura (lib/gerivia_level_race.lua)
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Alianças entre guildas (data/scripts/lib/gerivia_guild.lua)
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Prêmios do voto no TopIdle (data/scripts/lib/gerivia_vote_rewards.lua)
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Hora do último voto no TopIdle (o site grava; gerivia/vote_notice.lua)
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_vote_last` (
    `account_id` int unsigned NOT NULL PRIMARY KEY,
    `voted_at` int unsigned NOT NULL DEFAULT 0,
    CONSTRAINT `vote_last_account` FOREIGN KEY (`account_id`) REFERENCES `accounts` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Nível das hunts trocado pela equipe (lib/gerivia_hunt_levels.lua)
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_hunt_levels` (
    `hunt_id` varchar(64) NOT NULL PRIMARY KEY,
    `name` varchar(96) NOT NULL DEFAULT '',
    `base_level` int unsigned NOT NULL DEFAULT 0,
    `current_level` int unsigned NOT NULL DEFAULT 0,
    `min_level` int unsigned NULL,
    `updated_at` int unsigned NOT NULL DEFAULT 0,
    `updated_by` varchar(64) NOT NULL DEFAULT ''
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Tutores da equipe: mensagens dos jogadores e respostas pelo MCP (lib/gerivia_tutors.lua)
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- Configuração do bot pela equipe (/admin/personagens no site, online_bot_admin.lua):
	-- pedidos de leitura/edição e o retrato da configuração de cada personagem
	db.query([[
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
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_bot_settings_snapshot` (
    `player_id` int(11) NOT NULL,
    `updated_at` int(11) UNSIGNED NOT NULL,
    `data` mediumtext NOT NULL,
    CONSTRAINT `gerivia_bot_settings_snapshot_pk` PRIMARY KEY (`player_id`),
    CONSTRAINT `gerivia_bot_settings_snapshot_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	-- visão ao vivo do admin: o site marca quem está olhando (until_at), o servidor grava o mapinha
	db.query([[
CREATE TABLE IF NOT EXISTS `gerivia_bot_admin_watch` (
    `player_id` int(11) NOT NULL,
    `until_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` int(11) UNSIGNED NOT NULL DEFAULT 0,
    `data` mediumtext NULL,
    CONSTRAINT `gerivia_bot_admin_watch_pk` PRIMARY KEY (`player_id`),
    INDEX `gerivia_bot_admin_watch_until` (`until_at`),
    CONSTRAINT `gerivia_bot_admin_watch_players_fk` FOREIGN KEY (`player_id`) REFERENCES `players` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci]])
	return true
end

setup:register()
