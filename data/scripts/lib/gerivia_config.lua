-- Gerivia: configuração central dos sistemas próprios do servidor.
-- Arquivo de biblioteca: o Canary carrega tudo em data/scripts/lib/ antes dos scripts.

Gerivia = Gerivia or {}

Gerivia.Config = {
	-- Party de mercenários do bot, incluída no VIP (mercenaries.lua, 14/12). Força = { base, por nível }.
	mercs = {
		enabled = true,
		levelBelow = 15, -- com mercenários a hunt dedicada aceita até 15 níveis abaixo do mínimo
		-- 18/12: a XP é dividida como numa party, cada mercenário conta como um jogador (M.xpFactor)
		goldCutPct = 20, -- parte do ouro ganho na hunt (some do jogo)
		-- 19/12 (Thiago: "os monstros não deveriam ir 100% só pro knight, como uma hunt normal"): o
		-- tanque provoca como um exeta res: a cada tauntMs, só quem está até tauntRange sqm dele e com
		-- tauntChance%; os outros seguem no alvo que escolheram (paladino, magos)
		tauntMs = 2000,
		tauntRange = 2,
		tauntChance = 70,
		hitMs = 1000, -- 16/12 ("os mercenarios não estão atacando"): um golpe por segundo (antes 2 s)
		healMs = 2000,
		healAt = 90, -- sio em quem estiver abaixo de 90% da vida (antes 70%)
		sioMs = 1000, -- um sio por segundo (antes um a cada 2 s, junto com a regeneração)
		masAt = 60, -- cura em área (metade do sio em todos) com 2+ abaixo disso
		masMs = 2000,
		strikeMs = 2000, -- strike da druida, recarga própria (não disputa com a cura)
		strikeRange = 6,
		-- 18/12 ("ele tem runas, ataca também?"): runa de área da druida (avalanche/stone shower)
		-- em todos os monstros até runeRadius sqm do alvo, com runeMinMonsters ou mais juntos
		runeMs = 4000,
		runeRadius = 2,
		runeMinMonsters = 2,
		-- 19/12: beam da druida e do feiticeiro com beamMinMonsters+ na reta (até beamLength sqm), só se o
		-- alvo resiste menos que beamMaxResist% ao elemento
		beamMs = 4000,
		beamLength = 5,
		beamMinMonsters = 2,
		beamMaxResist = 50,
		-- 18/12 ("o knight da exori, exori gran também?"): exori com exoriMinMonsters+ colados no tanque;
		-- exori gran (mais forte) com exoriGranMinMonsters+, recarga própria
		exoriMs = 4000,
		exoriMinMonsters = 2,
		exoriGranMs = 8000,
		exoriGranMinMonsters = 3,
		-- 16/12 (Thiago: "melhorar os mercenários como se estivessem com itens Gerivia"): vida +25%,
		-- dano +20% (arma Gerivia), armadura/defesa do set Gerivia da vocação e regeneração das botas
		tank = { hp = { 1000, 38 }, dmgMin = { 20, 1.2 }, dmgMax = { 40, 2.4 }, exoriMin = { 20, 1.2 }, exoriMax = { 40, 2.4 }, exoriGranMin = { 35, 2.1 }, exoriGranMax = { 70, 4.2 }, armor = 42, defense = 44 }, -- set de knight
		-- 16/12 (Thiago: "precisa sempre ter um druid dando sio"; "não curava o knight e nem ela
		-- direito"): a curandeira virou druida. Sio forte a cada sioMs em quem tiver a menor vida
		-- (jogador ou mercenário) abaixo de sioAt, e cura em área quando 2+ estão abaixo de masAt.
		-- 16/12 ("analise tambem pq o druid nao ataca"): sem ninguém para curar, solta strike
		healer = { hp = { 600, 18 }, healMin = { 100, 5 }, healMax = { 150, 7.5 }, dmgMin = { 20, 1.2 }, dmgMax = { 40, 2.4 }, runeMin = { 15, 0.9 }, runeMax = { 30, 1.8 }, beamMin = { 25, 1.5 }, beamMax = { 50, 3.0 }, armor = 26, defense = 20 }, -- manto, chapéu e saia
		damage = { hp = { 500, 15 }, dmgMin = { 40, 2.4 }, dmgMax = { 80, 4.8 }, armor = 42, defense = 20 }, -- set de paladino
		-- 18/12 ("vamos colocar as 4 profissões"): feiticeiro, strike de fogo/energia/morte e runa de área
		mage = { hp = { 450, 13 }, dmgMin = { 50, 3.0 }, dmgMax = { 100, 6.0 }, runeMin = { 20, 1.2 }, runeMax = { 40, 2.4 }, beamMin = { 35, 2.1 }, beamMax = { 70, 4.2 }, armor = 26, defense = 20 },
		regenPct = 2, -- botas: recupera 2% da vida máxima a cada healMs (2 s)
		-- 16/12 (Thiago: "deveria sempre ter um druid também"): mercenário que morre volta depois
		-- desse tempo, perto do dono (a curandeira morria e a hunt seguia sem cura)
		respawnSeconds = 20,
	},
	-- Hunt em party com o bot online (party_hunt.lua, 14/12)
	party = {
		enabled = true,
		-- quem usa (hunt em party e mercenários): "convidados" = equipe, contas de teste e
		-- gerivia_party_convidados (fase de teste, 15/12); "todos" libera para todo mundo
		access = "todos",
		-- quem cai (conexão) ou morre vira um mercenário do mesmo papel e a party continua (15/12)
		replaceWithMerc = true,
		inviteSeconds = 30,
		minMembers = 2,
		soloWithMercs = true, -- 15/12: VIP com mercenários ligados entra sozinho (eles fazem os outros papéis)
		-- 16/12: com os mercenários ligados e sem party de jogadores, ligar o bot numa hunt dedicada
		-- (menu normal) já entra no modo hunt em party (formação, papéis); false = hunt solo com summons
		autoSoloWithMercs = true,
		escapeHealthPercent = 20, -- saída de emergência ao entrar na sala (solo: bot.stop.escapeHealthPercent)
		regroupMaxDistance = 40, -- membro sem o líder na tela anda até ele (até essa distância)
		maxMembers = 4,
		-- monstros na sala: base da dificuldade x (1 + extraPerMember x (membros - 1)), até o total de pontos
		extraPerMember = 0.6,
		guardMaxWalk = 3, -- sozinho com mercenários: só vai para o lugar ao lado do tanque se está a até 3 sqm
		guardShotRange = 5, -- e se o alvo fica a até 5 sqm do lugar (tiro limpo)
		mercTankLeash = 3, -- sem tanque jogador: quem não é tanque fica até 3 sqm do Mercenário Tanque
		-- 19/12: 14 lotou a sala ("o respawn que diz 4 bichos está lotado, os bots não dão conta"): volta
		-- a 8; com o renascimento em 5 s a sala fica com 5 a 8 o tempo todo (o pedido do Thiago)
		maxMonsters = 8, -- teto na sala da party, em qualquer dificuldade (o tanque segura até isso)
		-- 15/12: teto menor por hunt (no Portão do Inferno, com 8, o tanque nível 260 morria em 3 min)
		maxMonstersHunt = { party_inferno = 5 },
		respawnSeconds = 5, -- na sala da party o monstro morto volta em 5 s (solo: 30 s)
		-- knight: exeta res quando um monstro à vista ataca outro membro
		challengeSpell = "exeta res",
		challengeVocations = { [8] = true }, -- exeta res é só do Elite Knight
		maxSpread = 3, -- o líder para de andar a rota se alguém ficou a mais que isso
		stackSpread = 3, -- 14/12: cada um caça do jeito da vocação (kite, distância), sem colar no tanque
		challengeMs = 2000,
		dodgeMinHp = 50, -- mago passa por dentro do tanque só com vida acima disso
		dodgeMaxAttackers = 2, -- ... e com no máximo esses monstros nele (senão é risco de combo)
		dodgeMaxDistance = 7, -- mago: até 7 do tanque vai para o lado esquerdo dele com o monstro
		dodgeMaxDistancePaladin = 7, -- paladino: até 7
		dodgeMs = 3000,
		friendEmergencyAt = 35, -- emergência: qualquer membro cura o outro abaixo disso (runa de cura)
		monkHelpHealerAt = 50,
		-- 15/12 (Thiago): druida e feiticeiro levam UH; com mana abaixo de runeHealManaAt curam com ela
		mageFriendRune = "ultimate healing rune", mageFriendRuneQty = 30, runeHealManaAt = 40, -- 15/12: com druida, o monge cura o druida com exura tio sio abaixo disso
		friendRunes = { "ultimate healing rune", "intense healing rune" },
		pullMaxDistance = 2, -- segurando: o tanque dá um passo até o monstro que está num membro
		-- 15/12: monstro preso num mago por 2,5 s: o tanque vai buscar (até 7 quadrados, com 40%+ de vida)
		tankRescueMs = 2500, tankRescueDistance = 7, tankRescueMinHp = 40,
		-- formação na sala de party (sem barreira): caça de party "manual" (14/12, Thiago)
		frontMinDx = 4, -- monstros nascem a partir de 4 quadrados à direita da entrada (longe dos magos)
		tankFront = 3, -- ponto onde o tanque segura: 3 quadrados à frente da entrada
		formationRow = 2, -- paladino e magos 2 linhas abaixo do tanque (fora da onda/sopro)
		mageSlotBack = 4, -- primeiro mago 4 à esquerda do tanque
		mageGap = 2, -- segundo mago mais 2 à esquerda
		paladinBack = 2, -- paladino 2 atrás do ponto do tanque (pega o monstro que passar)
		-- monge: colado no tanque, 1 abaixo dele, parado no lugar; só bate no que encosta nele ou no
		-- tanque. Avançando atrás dos monstros ele morria no Inferno (14/12, Thiago)
		monkBack = 0,
		monkSide = 1,
		rescueMax = 8, -- monstro num mago a até 8 quadrados: paladino e monge vão até ele
		mageBack = 2, -- druida e feiticeiro 2 atrás e 2 ao lado do tanque (diagonal), um de cada lado
		lureCount = 4, -- o tanque busca monstros e volta quando tem esses atrás dele
		lureMaxDistance = 14, -- vai buscar até 14 do ponto e volta (14/12, Thiago: "ir pra frente puxar mais bixos")
		lureReturnHp = 60, -- ... ou quando a vida cai abaixo disso
		lureIdleMs = 1000, -- parado sem monstro por esse tempo: vai buscar
		lureSeek = 14, -- busca monstro até 14 do ponto (a sala de party tem 37x29); sem nenhum, a party anda
		threatRadius = 2, -- monstro a até 2 de paladino/magos vem antes do de pouca vida
		focusAt = 40, -- monstro abaixo disso de vida: todos atacam ele
		-- ordem: avalanche primeiro (dragões são imunes a fogo); great fireball por último
		-- runa de área por hunt de party (só estas; sem nenhuma na mochila, usa a lista geral)
		partyHuntRunes = {
			party_dragoes = { "avalanche rune", "thunderstorm rune", "stone shower rune" }, -- dragão: imune a fogo
			party_cripta = { "great fireball rune", "thunderstorm rune" }, -- mortos-vivos: fogo
			party_vale = { "thunderstorm rune", "great fireball rune", "avalanche rune" },
			party_inferno = { "avalanche rune", "thunderstorm rune" }, -- demônios: gelo, nunca fogo
		},
		partyAreaRunes = { "avalanche rune", "thunderstorm rune", "stone shower rune", "great fireball rune" },
		partyHaste = "utani hur",
		mageKeepDistance = 3, -- magos a 3 dos monstros (alcance do exori vis/tera)
		partyManaAt = 70, -- todos bebem poção de mana abaixo de 70%
		partyMageManaAt = 85, -- 15/12 (Thiago): druida e feiticeiro acima de 85% (a mana segura o utamo vita)
		hitHoldMs = 2000, -- com monstro em mim: 2 s sem recuar para longe da party
		regroupAtTankMs = 4000, -- tanque longe do ponto por 4 s: o ponto vai até ele e a party acompanha
		anchorSlack = 1, -- o ponto da party não passa de 1 quadrado à direita do ponto inicial (lado dos spawns)
		tankLeash = 2, -- o tanque segura até 2 do ponto da party; mais longe, para de perseguir e volta
		slotLeash = 1, -- sempre que puder volta para o lugar na formação (folga de 1)
		lureMin = 3, -- com menos que isso de monstros no tanque, ele vai buscar mais
		fleeChaseMax = 8, -- paladino persegue monstro fugindo até 8 do ponto da party
		advanceStep = 6, -- a party anda até 6 quadrados por vez pela rota
		-- druid/sorcerer atacado com a vida caindo: utamo vita
		shieldSpell = "utamo vita",
		shieldAtHp = 60,
		shieldMs = 10000,
		-- hunts em que os magos mantêm o utamo vita sempre ligado (dano alto demais para curar só com vida)
		shieldHunts = { party_cripta = true, party_vale = true, party_inferno = true }, -- utamo vita ligado na entrada dessas hunts (magos com pouca vida morrem na entrada)
		shieldWhenTargeted = true, -- 15/12: monstro mirando o mago liga o utamo vita na hora
		shieldEntrySeconds = 60, -- 15/12: depois disso, só quando o mago apanha com a vida abaixo de shieldAtHp
		-- curandeiro
		healerHealAt = 80, -- 14/12 (Thiago): exura sio sempre acima de 70%; quem fica na frente a partir de 80%
		requireDruid = true, -- toda party precisa de druida (é ele que cura)
		fundMin = 10000, -- caixa da party: banco abaixo disso recebe do ganho de outro membro...
		fundTopUp = 30000, -- ...até ficar com isso (o resultado de cada um não muda)
		lootRange = 7,
		-- monstros de beam (0 = só a linha) e de onda (1 = cone): quem fica atrás sai da linha deles
		beamMonsters = { ["serpent spawn"] = 0, ["grim reaper"] = 0, ["undead dragon"] = 1, ["dragon"] = 1, ["dragon lord"] = 1,
			["frost dragon"] = 1, ["hydra"] = 1, ["ghastly dragon"] = 1 },
		beamRange = 8, beamDodge = 2,
		-- UE: druida/feiticeiro chega perto do tanque e solta a magia de área forte do assistente
		ueMin = 4, ueRadius = 4, uePartyHp = 70, ueManaPct = 30, ueHealerManaPct = 50, ueEveryMs = 4000,
		ueApproachMs = 4000, ueSpotBack = 2, -- quem recolhe (monge/paladino) pega o corpo até 7 quadrados dele
		healerOthersAt = 70, -- os outros (magos) a partir de 70%
		healerSpell = "exura sio",
		-- party sem druida: o monge cura o tanque com a magia dele a partir de noHealerTankAt; os outros com runa a partir de noHealerHelpAt
		monkFriendSpell = "exura tio sio", noHealerTankAt = 70, noHealerHelpAt = 50,
		-- divisão: só entra quem atacou ou curou nos últimos N segundos antes do fim
		activeSeconds = 300,
		-- Barreira de field (14/12): na hunt em que nenhum monstro atravessa um tipo de field, a party
		-- fica parada em volta do líder e os magos jogam bombas desse field a barrierDistance quadrados
		-- do líder, no caminho de quem vem. Os monstros de perto não passam e apanham de dentro.
		barrier = {
			enabled = true,
			distance = 4,
			bombMs = 2000,
			-- ordem de preferência: runa e o field que ela cria (o MonsterType diz quem atravessa)
			runes = {
				{ id = 3192, name = "fire bomb rune", field = "fire" },
				{ id = 3149, name = "energy bomb rune", field = "energy" },
				{ id = 3173, name = "poison bomb rune", field = "poison" },
			},
		},
	},
	-- Natal (14/12): enquanto a época "natal" das hunts dedicadas está ativa (01/12 a 06/01),
	-- todo monstro morto por jogador (bot ou na mão; não invocação) pode deixar um embrulho de
	-- Natal no corpo. Parte dos presentes vem com um boost guardado na conta.
	natal = {
		enabled = true,
		season = "natal",
		presentChance = 0.006, -- por abate (~1 a cada 170)
		bundles = { 6506, 6507, 6508 }, -- red, blue e green christmas bundle (abrem com itens de Natal)
		boostShare = 0.15, -- dos presentes, quantos também dão o boost
		boostProduct = "xp_30",
	},
	-- Loot automático: liga para todo jogador novo (exige autoLoot = true no config.lua)
	autoLootDefaultOn = true,

	idle = {
		enabled = true,
		maxSessionHours = 12, -- teto de uma sessão para conta grátis
		vipMaxSessionHours = 24, -- teto de uma sessão para conta VIP
		minMinutes = 10, -- hunts mais curtas que isso são canceladas com reembolso total
		idleFactor = 0.5, -- fator k: fração do ritmo de um jogador ativo (05/12/2026: 0,4 -> 0,5)
		rareChanceMultiplier = 0.5, -- itens raros caem com metade da chance no idle
		exactRollMaxKills = 500, -- acima disso o loot usa aproximação estatística
		retreatEfficiency = 0.5, -- abaixo dessa eficiência existe risco de recuo
		retreatSlope = 1.6, -- chance de recuo = (retreatEfficiency - E) * retreatSlope
		-- Idle automático (conexão caída): só áreas em que o personagem aguenta de verdade, porque o
		-- jogador costuma levar o bot para a mesma área depois (10/12). Nível e equipamento contam
		-- separado: nível alto não compensa equipamento fraco.
		autoMinLevelRatio = 0.9, -- nível >= 90% do recomendado
		autoMinGearRatio = 0.6, -- equipamento >= 60% do recomendado
		maxActiveHuntsPerIp = 2, -- contas com hunt idle ativa por IP
		maxActivePerAccount = 1, -- personagens da mesma conta em hunt idle ao mesmo tempo (conta grátis)
		vipMaxActivePerAccount = 0, -- conta VIP: 0 = todos os personagens (decisão do Thiago, 05/12)
		-- Hunt idle pelo site/app com o personagem fora do jogo (idle_remote.lua)
		remote = {
			enabled = true,
			pollSeconds = 5, -- de quanto em quanto tempo o servidor lê os pedidos do site
			maxPerTick = 20, -- pedidos atendidos por rodada
			expireSeconds = 600, -- pedido pendente mais velho que isso é recusado
		},
		minLevel = 8, -- nível mínimo para usar o idle
		-- Hunt idle em grupo: o líder da party chama, cada membro aceita no próprio menu.
		group = {
			enabled = true,
			minMembers = 2,
			maxMembers = 4,
			xpPerExtraMember = 10, -- +10% de XP por membro além do líder (4 pessoas = +30%)
			lootPerExtraMember = 5, -- +5% na chance de loot por membro além do líder
			sameGuildXp = 5, -- +5% de XP a mais se todos forem da mesma guilda
			inviteSeconds = 120, -- tempo para os membros passarem pelo assistente da hunt e aceitarem
		},
	},

	-- Bônus de boas-vindas. Leitura atual: vale para os primeiros 7 dias de cada CONTA nova.
	newbie = {
		enabled = true,
		days = 7,
		xpBonus = 0.50, -- +50% de XP (hunt ativa e idle)
		lootBonus = 0.20, -- 20% de chance de uma rolagem extra de loot (ativa); +20% na chance (idle)
		welcomeVipDays = 1, -- 24h de VIP grátis no primeiro login da conta
	},

	-- Economia (aprovada pelo Thiago em 05/12/2026): servidor de dinheiro rápido.
	-- XP está em stages x3 a x10; com loot x1 o gold não acompanhava o nível.
	economy = {
		goldMultiplier = 3, -- moedas dos monstros (online, via eventcallback, e idle)
		idleItemMultiplier = 2, -- chance de itens no idle (no online quem faz isso é rateLoot = 2 no config.lua)
		startingGold = 20000, -- gp no banco no primeiro login de um personagem novo
		startingGoldPerAccount = 3, -- quantos personagens por conta ganham o dinheiro inicial
		-- prêmios de missões: rewardGold * (1 + nível / rewardLevelDivisor)
		rewardLevelDivisor = 50,
	},

	vip = {
		idleXpBonus = 0.10, -- +10% de XP no idle para VIP (no ativo, use vipBonusExp = 10 no config.lua)
	},

	-- Stamina recuperada fora do jogo (gerivia_stamina.lua, aprovado pelo Thiago em 16/12/2026):
	-- segundos fora para 1 min de stamina até 39 h; a faixa verde vai na metade do ritmo.
	-- Sem VIP igual ao Tibia (180 = 1 para 3); VIP 60 = 1 para 1.
	stamina = {
		normalSeconds = 180,
		vipSeconds = 60,
	},

	-- Treino offline pelo painel (training.lua / gerivia_training.lua, 09/12/2026): o VIP escolhe a
	-- skill no painel e sai para treinar, sem ir até as estátuas. Sem VIP, só as estátuas.
	training = {
		enabled = true,
		vipOnly = true,
	},

	-- Aviso de VIP acabando (vip_notice.lua, opcode 205; aprovado pelo Thiago em 08/12/2026).
	-- Cada faixa aparece uma vez por conta (por data de fim do VIP). O VIP de boas-vindas só avisa na
	-- última faixa. Planos e preços iguais aos do site (config do mundo, vip.plans): mudou lá, muda aqui.
	vipNotice = {
		enabled = true,
		opcode = 205,
		bands = {
			{ id = "3d", seconds = 3 * 86400 },
			{ id = "1d", seconds = 86400 },
			{ id = "6h", seconds = 6 * 3600 },
		},
		trialBand = "6h",
		expiredDays = 7, -- avisa uma vez no login até 7 dias depois do fim
		firstCheckSeconds = 10, -- espera depois do login antes de mostrar
		tickSeconds = 20,
		watchMinutes = 30, -- depois de abrir o pagamento, confere o banco a cada volta até 30 min
		recheckSeconds = 300, -- perto do fim do VIP, confere o banco a cada 5 min (pagou depois, ou pelo site)
		maxMessagesPerSecond = 3,
		renewUrl = "https://gerivia.com/vip/renovar",
		plans = {
			{ id = "vip-30", name = "1 mês", days = 30, priceCents = 999 },
			{ id = "vip-90", name = "3 meses", days = 90, priceCents = 2690, tag = "Mais escolhido", default = true },
			{ id = "vip-365", name = "12 meses", days = 365, priceCents = 8990, tag = "Melhor preço" },
		},
		benefits = {
			"+10% de XP e hunt idle de até 24 h",
			"Bot vende o loot e repõe sem sair da hunt",
			"Sala privada do bot",
		},
	},

	-- Aviso "vote hoje" no cliente web (vote_notice.lua, opcode 206, 11/12/2026): faixa com o botão Votar
	-- para quem não votou no TopIdle nas últimas 24 h (o TopIdle grátis libera 1 voto por dia). O site grava
	-- a hora do último voto da conta em gerivia_vote_last; o servidor lê no login e de tempos em tempos.
	-- 14/12: HUD de GM no cliente (gerivia/gm_hud.lua, lib/gerivia_gm.lua)
	gmHud = {
		enabled = true,
		opcode = 207,
		maxMessagesPerSecond = 4,
	},
	-- 18/12: ingresso do cliente web renovado enquanto ele está no jogo (gerivia/web_ticket_renew.lua).
	-- O ingresso do site vale no máximo 24 h desde que foi criado; o cliente aberto há mais tempo não
	-- reconectava depois de reiniciar o servidor ("senha expirada").
	webTicketRenew = {
		enabled = true,
		opcode = 208,
		everySeconds = 4 * 3600, -- ingresso novo a cada 4 h com o personagem no jogo
		validSeconds = 24 * 3600, -- cada ingresso novo vale 24 h (mesmo teto do ingresso do site)
		minGapSeconds = 600, -- no máximo um ingresso a cada 10 min por personagem (pedido repetido)
		tickSeconds = 60,
	},
	voteNotice = {
		enabled = true,
		opcode = 206,
		windowSeconds = 24 * 3600, -- votou há menos que isso: sem aviso
		firstCheckSeconds = 15, -- espera depois do login antes de mostrar
		recheckSeconds = 600, -- confere o banco a cada 10 min
		watchSeconds = 20, -- depois de clicar em Votar, confere a cada 20 s...
		watchMinutes = 15, -- ...por 15 min
		snoozeSeconds = 3 * 3600, -- fechou no X: volta depois de 3 h
		tickSeconds = 20,
		maxMessagesPerSecond = 3,
		url = "https://gerivia.com/votar",
	},

	-- App do celular (/app no site): bot ao vivo e controles (app_remote.lua)
	app = {
		enabled = true,
		-- 09/12: ao sair de propósito para a hunt idle ou o treino offline, o cliente web vai para cá
		-- (onde o jogador acompanha o personagem) em vez de voltar à lista de personagens
		url = "https://gerivia.com/app",
		redirectOnLeave = true,
		liveSeconds = 15, -- de quanto em quanto tempo grava o estado do bot para o app
		pollSeconds = 5, -- de quanto em quanto tempo lê os pedidos do app
		maxPerTick = 30, -- pedidos atendidos por rodada
		expireSeconds = 120, -- pedido pendente mais velho que isso é recusado
		-- ligar o bot pelo app só com o personagem já no jogo (07/12/2026)
	},

	-- Pedidos da equipe pelo MCP do site (admin_remote.lua): templo, apagar, expulsar, banir, aviso, ouro
	admin = {
		enabled = true,
		pollSeconds = 5,
		maxPerTick = 20,
		expireSeconds = 120,
		maxGold = 1000000, -- ouro por pedido (compensação)
		maxText = 200, -- aviso no jogo
		-- configuração do bot pelo site (online_bot_admin.lua): retrato regravado até N s depois de mudar
		snapshotSeconds = 30,
		-- visão ao vivo do admin: mapinha de quem a equipe está olhando a cada N s (até maxWatch por vez)
		watchSeconds = 2,
		maxWatch = 10,
	},

	-- Desempenho para o MCP (server_stats.lua): online, bots e atraso do jogo a cada minuto
	stats = {
		enabled = true,
		seconds = 60,
		keepDays = 30,
	},

	-- Corridas de nível (level_race.lua, lib/gerivia_level_race.lua): os primeiros a chegar ao nível
	-- depois da abertura (geriviaLaunchAt) ganham o prêmio; um por conta em cada corrida. Equipe,
	-- contas de teste e quem já tinha o nível antes da abertura ficam fora. Entrega pela fila durável
	-- da loja (gerivia_equipment_deliveries), ref "<ref>-<produto>".
	levelRace = {
		enabled = true,
		maxPublicGroupId = 1, -- GMs e tutores ficam fora
		preLaunchStorage = 950601, -- maior nível visto antes da abertura
		races = {
			{ level = 100, winners = 5, ref = "premio-lvl100", products = { "boots_gerivia" } }, -- Botas da Vitalidade Gerivia
			{ level = 200, winners = 1, ref = "premio-lvl200", set = "gerivia" }, -- set Gerivia completo da vocação
		},
		-- 17/12: a Backpack Gerivia entra no set (a Eternal Lyst ganhou o 200 sem ela).
		-- Peças de cada set por vocação base (igual aos kits Gerivia do site, src/shop/kits.js).
		-- Lista dentro da lista = escolhe pela maior skill (knight: espada, machado ou martelo).
		sets = {
			[4] = { { "sword", "axe", "club" }, "helmet", "armor", "legs", "shield", "boots", "backpack" }, -- Knight
			[3] = { "bow", "helmet", "armor", "legs", "boots", "backpack" }, -- Paladin
			[1] = { "wand", "hat", "robe", "kilt", "shield", "boots", "backpack" }, -- Sorcerer
			[2] = { "rod", "hat", "robe", "kilt", "shield", "boots", "backpack" }, -- Druid
			[9] = { "fist", "helmet", "oyoroi", "legs", "boots", "backpack" }, -- Monk
		},
	},
	-- Prêmio do voto no TopIdle: o site sorteia e enfileira "supply"; o jogo escolhe os itens
	-- pela vocação base e pelo nível na hora de entregar (gerivia_vote_rewards.lua).
	-- Cada linha: nível mínimo e { id do item, quantidade }. Vale a maior linha <= nível.
	-- Nível mínimo das hunts trocado pela equipe (MCP hunt_nivel), sem publicar: o servidor lê a tabela
	-- gerivia_hunt_levels a cada pollSeconds. Vale para bot, sala privada e hunt idle gerada da hunt.
	huntLevels = { pollSeconds = 60, min = 1, max = 2000 },

	-- Tutores da equipe (grupo 2, gerivia_tutors.lua): ficam online sem cliente no templo de Thais,
	-- dão boas-vindas a quem entra ali e respondem pelo MCP do site (mensagem privada e canal Help).
	tutors = {
		enabled = true,
		pollSeconds = 5, -- confere se estão online, aplica as respostas pendentes
		town = "Thais",
		welcomeRadius = 8, -- quem entra até essa distância do templo ganha as boas-vindas
		welcomeDelayMs = 2500,
		welcomeEveryHours = 12, -- a mesma pessoa no máximo uma vez nesse intervalo
		keepDays = 30, -- mensagens e respostas mais velhas são apagadas
		maxText = 255,
	},

	voteRewards = {
		receiptStorage = 950602,
		supplies = {
			[0] = { -- sem vocação
				{ 1, { { 266, 30 }, { 268, 30 } } },
			},
			[1] = { -- Sorcerer
				{ 1, { { 268, 50 } } },
				{ 30, { { 268, 50 }, { 3191, 30 } } },
				{ 45, { { 268, 50 }, { 3155, 30 } } },
				{ 50, { { 237, 50 }, { 3155, 30 } } },
				{ 80, { { 238, 50 }, { 3155, 30 } } },
				{ 130, { { 23373, 50 }, { 3155, 30 } } },
			},
			[2] = { -- Druid
				{ 1, { { 268, 50 } } },
				{ 24, { { 268, 50 }, { 3160, 20 } } },
				{ 30, { { 268, 50 }, { 3160, 20 }, { 3161, 30 } } },
				{ 50, { { 237, 50 }, { 3160, 20 }, { 3161, 30 } } },
				{ 80, { { 238, 50 }, { 3160, 20 }, { 3161, 30 } } },
				{ 130, { { 23373, 50 }, { 3160, 20 }, { 3161, 30 } } },
			},
			[3] = { -- Paladin
				{ 1, { { 266, 30 }, { 268, 30 } } },
				{ 50, { { 236, 30 }, { 237, 30 } } },
				{ 80, { { 7642, 40 }, { 238, 20 } } },
				{ 130, { { 23374, 40 }, { 238, 20 } } },
			},
			[4] = { -- Knight
				{ 1, { { 266, 50 }, { 268, 20 } } },
				{ 50, { { 236, 50 }, { 237, 20 } } },
				{ 80, { { 239, 50 }, { 237, 20 } } },
				{ 130, { { 7643, 50 }, { 237, 20 } } },
				{ 200, { { 23375, 50 }, { 237, 20 } } },
			},
			[9] = { -- Monk
				{ 1, { { 266, 30 }, { 268, 30 } } },
				{ 50, { { 236, 30 }, { 237, 30 } } },
				{ 80, { { 7642, 40 }, { 238, 20 } } },
				{ 130, { { 23374, 40 }, { 238, 20 } } },
			},
		},
	},
}

-- Mana mínima na hunt em party pela vocação base (1 sorcerer, 2 druid: partyMageManaAt; outros: partyManaAt).
function Gerivia.partyManaAt(base)
	local c = Gerivia.Config and Gerivia.Config.party or {}
	if (base == 1 or base == 2) and c.partyMageManaAt then
		return c.partyMageManaAt
	end
	return c.partyManaAt or 70
end
