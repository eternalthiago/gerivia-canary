-- Reset dos personagens das contas de teste (gerivia_contas_teste) para o início do jogo.
--
-- O que faz, para cada personagem comum (group_id = 1) dessas contas:
--   * nível 8, experiência do nível 8, vida/mana/capacidade de nível 8, soul 100, stamina cheia;
--   * skills 10 e magic level 0, sem progresso;
--   * volta para o templo da cidade (posição 0,0,0);
--   * os itens equipados (menos a mochila) vão para a caixa de entrada do depot, com o que tiver dentro;
--   * equipa os itens iniciais da vocação (os mesmos de send_first_items.lua);
--   * se não tiver mochila, ganha uma vazia.
-- Mantém: vocação (promoção), mochila e o que tem nela, depot, banco, casas, VIP, outfits, magias.
--
-- Só roda com todos esses personagens offline e sem hunt idle ativa; senão para sem mudar nada.
-- Rodar com o servidor ligado (ninguém dessas contas online):
--   docker exec -i <container do banco> mariadb -u<usuario> -p<senha> <banco> < reset-contas-teste.sql
-- Confere sem mudar nada: troque o COMMIT do fim por ROLLBACK.

DELIMITER //
BEGIN NOT ATOMIC
	DECLARE online_count INT DEFAULT 0;
	DECLARE idle_count INT DEFAULT 0;

	DROP TEMPORARY TABLE IF EXISTS reset_alvo;
	CREATE TEMPORARY TABLE reset_alvo (player_id INT PRIMARY KEY, base_voc INT NOT NULL);
	INSERT INTO reset_alvo (player_id, base_voc)
	SELECT p.id, CASE p.vocation WHEN 5 THEN 1 WHEN 6 THEN 2 WHEN 7 THEN 3 WHEN 8 THEN 4 WHEN 10 THEN 9 ELSE p.vocation END
	  FROM players p JOIN gerivia_contas_teste t ON t.account_id = p.account_id
	 WHERE p.group_id = 1 AND p.deletion = 0;

	SELECT COUNT(*) INTO online_count FROM players_online po JOIN reset_alvo r ON r.player_id = po.player_id;
	IF online_count > 0 THEN
		SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ha personagem de conta de teste online: deslogue todos antes do reset.';
	END IF;

	SELECT COUNT(*) INTO idle_count FROM idle_hunts ih JOIN reset_alvo r ON r.player_id = ih.player_id WHERE ih.status = 'active';
	IF idle_count > 0 THEN
		SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ha hunt idle ativa em conta de teste: encerre antes do reset.';
	END IF;

	START TRANSACTION;

	-- Itens equipados (slots 1-10, menos a mochila no 3) e tudo dentro deles (ex.: aljava).
	DROP TEMPORARY TABLE IF EXISTS reset_mover;
	CREATE TEMPORARY TABLE reset_mover AS
	WITH RECURSIVE arvore AS (
		SELECT i.player_id, i.pid, i.sid, i.itemtype, i.count, i.attributes, 1 AS topo
		  FROM player_items i JOIN reset_alvo r ON r.player_id = i.player_id
		 WHERE i.pid BETWEEN 1 AND 10 AND i.pid <> 3
		UNION ALL
		SELECT c.player_id, c.pid, c.sid, c.itemtype, c.count, c.attributes, 0
		  FROM player_items c JOIN arvore a ON a.player_id = c.player_id AND c.pid = a.sid
	)
	SELECT a.*, ROW_NUMBER() OVER (PARTITION BY a.player_id ORDER BY a.sid) AS ordem,
	       COALESCE((SELECT MAX(b.sid) FROM player_inboxitems b WHERE b.player_id = a.player_id), 100) AS base_sid
	  FROM arvore a;

	-- Na caixa de entrada: itens do topo com pid 0; o que estava dentro aponta para o novo sid do pai.
	-- A ordem dos sids é mantida, então o pai sempre tem sid menor que os filhos (o loader exige isso).
	INSERT INTO player_inboxitems (player_id, pid, sid, itemtype, count, attributes)
	SELECT m.player_id,
	       IF(m.topo = 1, 0, (SELECT p.base_sid + p.ordem FROM reset_mover p WHERE p.player_id = m.player_id AND p.sid = m.pid)),
	       m.base_sid + m.ordem, m.itemtype, m.count, m.attributes
	  FROM reset_mover m;

	DELETE i FROM player_items i JOIN reset_mover m ON m.player_id = i.player_id AND m.sid = i.sid;

	-- Itens iniciais por vocação base (send_first_items.lua). slot: 1 cabeça, 2 colar, 4 armadura,
	-- 5 mão direita (escudo/livro), 6 mão esquerda (arma), 7 pernas, 8 pés.
	DROP TEMPORARY TABLE IF EXISTS reset_kit;
	CREATE TEMPORARY TABLE reset_kit (base_voc INT, slot INT, itemtype INT);
	INSERT INTO reset_kit VALUES
		(1, 5, 3059), (1, 6, 3074), (1, 4, 7991), (1, 1, 7992), (1, 7, 3362), (1, 8, 3552), (1, 2, 3572),
		(2, 5, 3059), (2, 6, 3066), (2, 4, 7991), (2, 1, 7992), (2, 7, 3362), (2, 8, 3552), (2, 2, 3572),
		(3, 5, 3425), (3, 6, 3277), (3, 4, 3571), (3, 7, 8095), (3, 8, 3552), (3, 2, 3572), (3, 1, 3374),
		(4, 5, 3425), (4, 6, 7773), (4, 4, 3359), (4, 1, 3354), (4, 7, 3372), (4, 8, 3552), (4, 2, 3572),
		(9, 6, 50171), (9, 4, 3359), (9, 1, 3354), (9, 7, 3372), (9, 8, 3552), (9, 2, 3572);

	-- Mochila vazia para quem não tem (slot 3).
	INSERT INTO reset_kit
	SELECT r.base_voc, 3, 2854 FROM reset_alvo r
	 WHERE NOT EXISTS (SELECT 1 FROM player_items i WHERE i.player_id = r.player_id AND i.pid = 3)
	 GROUP BY r.base_voc;

	INSERT INTO player_items (player_id, pid, sid, itemtype, count, attributes)
	SELECT r.player_id, k.slot,
	       COALESCE((SELECT MAX(i.sid) FROM player_items i WHERE i.player_id = r.player_id), 100)
	         + ROW_NUMBER() OVER (PARTITION BY r.player_id ORDER BY k.slot),
	       k.itemtype, 1, ''
	  FROM reset_alvo r JOIN reset_kit k ON k.base_voc = r.base_voc
	 WHERE k.slot <> 3 OR NOT EXISTS (SELECT 1 FROM player_items i WHERE i.player_id = r.player_id AND i.pid = 3);

	-- Nível, vida, mana, skills e posição.
	UPDATE players p JOIN reset_alvo r ON r.player_id = p.id SET
		p.level = 8, p.experience = 4200,
		p.health = 185, p.healthmax = 185, p.mana = 40, p.manamax = 40, p.cap = 470,
		p.soul = 100, p.stamina = 2520,
		p.maglevel = 0, p.manaspent = 0,
		p.skill_fist = 10, p.skill_fist_tries = 0,
		p.skill_club = 10, p.skill_club_tries = 0,
		p.skill_sword = 10, p.skill_sword_tries = 0,
		p.skill_axe = 10, p.skill_axe_tries = 0,
		p.skill_dist = 10, p.skill_dist_tries = 0,
		p.skill_shielding = 10, p.skill_shielding_tries = 0,
		p.skill_fishing = 10, p.skill_fishing_tries = 0,
		p.posx = 0, p.posy = 0, p.posz = 0;

	SELECT p.name, p.level, p.vocation,
	       (SELECT COUNT(*) FROM reset_mover m WHERE m.player_id = p.id) AS itens_para_inbox,
	       (SELECT COUNT(*) FROM player_items i WHERE i.player_id = p.id AND i.pid BETWEEN 1 AND 10) AS equipados
	  FROM players p JOIN reset_alvo r ON r.player_id = p.id ORDER BY p.account_id, p.name;

	COMMIT;
END//
DELIMITER ;
