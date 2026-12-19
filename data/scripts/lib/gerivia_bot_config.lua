-- Gerivia: configuração do bot oficial (idle online).
-- Nomes de itens e preços seguem o datapack padrão; ajuste para o seu servidor.

Gerivia = Gerivia or {}

Gerivia.BotConfig = {
	enabled = true,
	unlimitedOnline = true, -- bot online sem limite de tempo, para todas as contas
	tickMs = 500, -- frequência do "cérebro" do bot
	idleTickMs = 1000, -- parado (zona protegida, pausado ou sem criatura por perto): pensa mais devagar
	-- Personagem sem cliente (revezamento, quem fechou o jogo): cura, poção e comida continuam a cada
	-- tickMs; alvo, ataque, movimento e loot a cada noClientFullMs. Com a vida perto do limite de cura
	-- volta tudo para tickMs. 0 desliga. (07/12/2026: desempenho com muitos bots)
	noClientFullMs = 1000,
	dailyMinutes = 180, -- limite diário para conta grátis
	vipDailyMinutes = 480, -- limite diário para VIP
	targetRangeX = 7,
	targetRangeY = 5,
	maxWaypoints = 30,
	maxAttackSpells = 3,
	-- runas que as regras de cura (healRules, kind "rune") usam no próprio personagem (09/12)
	healRunes = { "ultimate healing rune", "intense healing rune" },
	-- Depois de um reinício do servidor, o bot de quem estava caçando religa sozinho quando o
	-- personagem entra de novo (dentro deste prazo, em minutos; 0 desliga). VIP volta para a hunt privada.
	resumeAfterRestartMinutes = 120,
	resumeDelayMs = 3000,
	-- Conexão segura (celular em segundo plano, internet oscilando): ver lib/gerivia_connection_rules.lua.
	connection = {
		enabled = true,
		checkEveryMs = 1000,
		lostAfterMs = 12000, -- sem resposta ao ping por isso = conexão caída (o servidor manda ping a cada 5 s)
		autoIdle = true, -- sem bot e fora de combate: entra sozinho na hunt idle (melhor área para o nível)
		idleAfterSeconds = 120, -- ... depois de esperar o cliente por 2 min
		graceSeconds = 300, -- se a hunt idle não puder começar: espera o cliente por até 5 min e sai do jogo
		botMinutes = 30, -- com bot: o bot continua caçando por até 30 min sem o cliente
		noBotMinutes = 15, -- sem bot (ou depois do bot): no máximo 15 min segurado, mesmo em combate; depois sai
		defense = true, -- em combate sem bot: modo defesa (cura e revida no lugar, sem andar)
		defenseHealAt = 60, -- modo defesa sem cura configurada no bot: melhor poção de vida abaixo disso (%)
		defenseManaAt = 30, -- ... e melhor poção de mana abaixo disso (%)
		calmSeconds = 5, -- fora de combate por isso: o modo defesa termina
	},
	-- Runas que o bot pode usar sozinho no alvo (precisam estar na mochila;
	-- nível, magic level, vocação e cooldown são os do jogo).
	attackRunes = {
		"sudden death rune",
		"great fireball rune",
		"avalanche rune",
		"thunderstorm rune",
		"stone shower rune",
		"explosion rune",
		"icicle rune",
		"fireball rune",
		"holy missile rune",
		"heavy magic missile rune",
		"stalagmite rune",
	},
	potionCooldownMs = 1000,
	quickHealMs = 100, -- cura na hora do dano (GeriviaBotHurt): no máximo uma vez a cada isto
	-- Combate por vocação (ids base: 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk).
	-- chaseMode "auto": quem tem distância aqui mantém distância e recua (kita);
	-- as outras vocações perseguem o alvo.
	combat = {
		defaultDistance = { [1] = 3, [2] = 3, [3] = 4 },
		minDistance = 2,
		maxDistance = 5,
		approachSteps = 2, -- passos por ordem ao se aproximar (pouco, para reagir rápido)
		-- Recuo (manter distância): conferência extra entre dois ticks, para o próximo passo já estar
		-- na fila quando o anterior terminar (0 desliga), e quanto o passo na diagonal perde na nota
		-- (a diagonal demora 3x; 20 = um sqm de distância). 10/12/2026: mago andava e parava.
		kiteFollowMs = 250,
		kiteDiagonalPenalty = 12,
		kiteLinePenalty = 30, -- recuo: cada monstro de beam/onda que pega o quadrado (15/12)
		kiteSwitchExtra = 2, -- manter distância: alvo além da distância + isto e outro perto -> ataca o de perto
		kiteStayPenalty = 10, -- recuo: quanto ficar parado perde para um passo que não aproxima (encostado na parede)
		-- Magia de área: só é usada com pelo menos N criaturas neste raio (sqm) em volta do personagem.
		areaRadius = {
			["exori"] = 1,
			["exori gran"] = 1,
			["exori mas"] = 2,
			["exori min"] = 1,
			["exevo mas san"] = 3,
			["exevo gran mas flam"] = 5,
			["exevo gran mas vis"] = 5,
			["exevo gran mas frigo"] = 5,
			["exevo gran mas tera"] = 5,
		},
		defaultAreaRadius = 3,
		maxAreaMinMonsters = 8,
		-- Runa sem área (SD, icicle...): "usar com X+ bichos na tela". O assistente da hunt já
		-- sugere com este mínimo (07/12: SD gasta à toa com 1 ou 2 bichos).
		presetSingleRuneMin = 3,
		-- Padrão de "não usar com jogador na área" para magias e runas de área (cada uma pode mudar
		-- no painel). No modo Guerra os inimigos podem ser pegos; amigos, party e guild nunca.
		avoidPlayers = true,
		-- Modo "menor vida": troca de alvo só se outro monstro estiver pelo menos esses pontos de % mais fraco.
		lowestHpGap = 25,
		-- Modo "mais perto": a vida entra como distância extra (100% = +1,5 quadrado), então entre
		-- monstros a distâncias parecidas fica o de menor vida. Troca só se o outro ganhar por 0,75.
		nearestHpWeight = 1.5,
		nearestSwitchMargin = 0.75,
		-- alvo fugindo (vida abaixo do ponto em que o monstro foge, ou de chaseLowHp): o bot fica
		-- nele até matar e aceita ele até X quadrados além do alcance normal
		fleeExtraRange = 3,
		-- alvo fugindo atrás de campo (fogo, energia, veneno): o seguir nativo não pisa em campo;
		-- com a vida acima do modo seguro e de fieldWalkMinHp, anda fieldSteps passos por um caminho
		-- de até fieldMaxDist quadrados que aceita campo (campo custa fieldStepCost, chão 1)
		fieldWalkMinHp = 50,
		fieldMaxDist = 10,
		fieldSteps = 3,
		fieldStepCost = 4,
		fieldCheckMs = 600,
		-- Posição no combate (lineMode): intervalo mínimo entre passos para sair da linha.
		lineStepMs = 1200,
		-- Beam do mago (16/12): passo para enfileirar os monstros na reta do beam (só com o beam pronto,
		-- 2+ monstros na reta e o quadrado seguro). beamStep = false desliga; intervalo entre passos e
		-- quanto tempo o modo "na diagonal do alvo" deixa o mago na reta esperando o beam sair.
		beamStep = true,
		beamStepMs = 2500,
		beamHoldMs = 2000,
		beamRetryMs = 1000, -- sem quadrado bom: espera isso antes de procurar de novo
		-- 19/12: passo para a UE pegar mais monstros (Bot.areaStep). areaStep = false desliga.
		areaStep = true,
		areaStepMs = 2500,
		areaHoldMs = 1500, -- não recua antes da UE sair
		areaRetryMs = 1000,
		areaStepMinHp = 60, -- só com a vida acima disso (e do modo seguro)
	},
	-- Guerra (PvP), para todos os jogadores. As regras do jogo continuam valendo
	-- (modo seguro, zona protegida, tipo de mundo).
	war = {
		friendHealMs = 1000, -- intervalo entre curas de amigo
		paralyzeMs = 2000, -- intervalo entre tentativas de paralyze
		maxNames = 50, -- tamanho máximo de cada lista (amigos, inimigos, guilds)
		friendHealSpells = { "exura sio", "exura gran sio" },
		friendHealRunes = { "ultimate healing rune", "intense healing rune" },
		paralyzeRunes = { "paralyse rune" },
		wallRunes = { "magic wall rune", "wild growth rune" }, -- usadas entre você e o inimigo ao fugir
		wallMs = 2000, -- intervalo entre runas de parede
		antiPushMs = 1000, -- depois de ser empurrado, espera isto para voltar
	},
	-- Treino de mana: usa a magia escolhida quando a mana passar do valor (pontos ou %).
	manaTraining = {
		checkEveryMs = 1000,
	},
	spellAttemptMs = 1000,
	manaFirstAboveHp = 30, -- quem cura com magia e está sem mana para ela bebe poção de mana antes da de vida, se a vida estiver acima disso (%)
	potionWithSpellMana = 50, -- poção de vida junto com a magia só com mana acima disso (%)
	-- Economia de poções (05/12: o bot gastava ~82 gp de poção por ciclope).
	economy = {
		potionEmergencyPct = 35, -- abaixo disso a poção de vida vem antes da magia de cura
		idleManaDrop = 20, -- sem luta por perto, a poção de mana só abaixo de (limite - 20)%
		-- poção de mana só quando falta a média que ela recupera (não enche e desperdiça);
		-- poção maior que esse % da mana máxima fica sem a regra (pouca mana: a mana para curar vem antes)
		manaWasteMaxPct = 50,
		fightRadius = 7,
		-- vocação base -> pontos de % acima do limite da poção de mana que a magia de ataque
		-- de alvo único não gasta (knight, paladin, monk)
		keepManaVocations = { [3] = 10, [4] = 15, [9] = 10 },
		-- vocação base que cura com magia: só bebe poção de vida sem mana para a magia de cura
		-- (sorcerer e druid; 06/12: o Sorcerer gastava poção de vida com mana sobrando)
		spellHealVocations = { [1] = true, [2] = true },
	},
	pauseWhenPlayerNear = false, -- true: pausa o ataque se outro jogador (fora da party) aparecer na tela
	shareRespawn = true, -- divide o respawn: não ataca criatura que outro jogador está caçando

	-- Andar: rota gravada ou "explorar" (anda sozinho em volta de onde foi ligado)
	walk = {
		stepsPerOrder = 12, -- passos por ordem de caminhada (o boneco anda na velocidade normal)
		maxSearchDist = 40, -- distância máxima do cálculo de caminho
		exploreRadius = 8, -- raio padrão do modo explorar (sqm)
		maxExploreRadius = 15, -- maior raio que o jogador pode escolher
		stuckMs = 4000, -- parado esse tempo sem chegar: troca o destino
	},

	-- Revezamento de personagens da conta (bot_rotation.lua, gerivia/docs/revezamento-plano.md)
	rotation = {
		enabled = true,
		vipOnly = true,
		maxSlots = 5, -- personagens na fila
		minAboveTarget = 30, -- minutos de stamina acima do alvo para começar uma vez
		warnSeconds = 10, -- aviso ao cliente aberto antes de trocar
		switchGapMs = 400, -- no máximo uma troca de personagem a cada 400 ms no servidor todo
		resumeDelaySeconds = 120, -- depois de ligar o servidor, espera isso para retomar
		requestPollSeconds = 30, -- pedidos do site (pausar, parar...)
		maxHoursPerDay = 0, -- 0 = sem teto (decisão do Thiago, 28/11)
	},

	-- HUD do cliente web (canal "extended opcode", ver gerivia/docs/bot-hud-protocolo.md)
	hud = {
		enabled = true,
		opcode = 201,
		statusEveryMs = 1000, -- envio do status com o bot ligado
		maxMessagesPerSecond = 15, -- mensagens do cliente acima disso são ignoradas
		maxTargets = 30,
	},

	healthPotions = {
		["health potion"] = { 125, 175 },
		["strong health potion"] = { 250, 350 },
		["great health potion"] = { 425, 575 },
		["ultimate health potion"] = { 650, 850 },
		["supreme health potion"] = { 875, 1125 },
		-- spirit potions curam vida e mana (estão nas duas listas)
		["great spirit potion"] = { 250, 350 },
		["ultimate spirit potion"] = { 420, 580 },
	},
	-- Mesmas exigências da poção usada à mão (data/scripts/actions/items/potions.lua):
	-- nível mínimo e vocações (ids base: 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk; vazio = todas).
	potionRules = {
		["strong health potion"] = { level = 50, vocations = { 3, 4, 9 } },
		["great health potion"] = { level = 80, vocations = { 4 } },
		["ultimate health potion"] = { level = 130, vocations = { 4 } },
		["strong mana potion"] = { level = 50 },
		["great mana potion"] = { level = 80, vocations = { 1, 2, 3, 9 } },
		["ultimate mana potion"] = { level = 130, vocations = { 1, 2 } },
		["supreme health potion"] = { level = 200, vocations = { 4 } },
		["great spirit potion"] = { level = 80, vocations = { 3, 9 } },
		["ultimate spirit potion"] = { level = 130, vocations = { 3, 9 } },
	},
	manaPotions = {
		["mana potion"] = { 75, 125 },
		["strong mana potion"] = { 115, 185 },
		["great mana potion"] = { 150, 250 },
		["ultimate mana potion"] = { 425, 575 },
		["great spirit potion"] = { 100, 200 },
		["ultimate spirit potion"] = { 250, 350 },
	},

	-- Comer sozinho: o bot mantém o estômago cheio como um jogador. Sempre que a regeneração
	-- (comida) está abaixo de eatBelowSeconds e a próxima comida cabe no teto, come um item da
	-- mochila, na ordem desta lista (a melhor primeiro). seconds = o mesmo que a comida dá na mão
	-- (data/scripts/actions/items/foods.lua: valor x 12); say = o texto de quando se come na mão.
	eat = {
		enabled = true,
		checkEveryMs = 5000, -- de quanto em quanto tempo confere a regeneração
		eatAgainMs = 1500, -- depois de comer, espera isto para comer o próximo (enche o estômago em segundos)
		eatBelowSeconds = 1200, -- = maxSeconds: come sempre que couber (antes: só abaixo de 5 min)
		alertBelowSeconds = 300, -- avisa "acabou a comida" só quando faltar menos de 5 min
		maxSeconds = 1200, -- teto do jogo ("You are full.")
		foods = {
			{ id = 3583, name = "dragon ham", seconds = 720, say = "Chomp." },
			{ id = 3582, name = "ham", seconds = 360, say = "Chomp." },
			{ id = 3726, name = "orange mushroom", seconds = 360, say = "Munch." },
			{ id = 3725, name = "brown mushroom", seconds = 264, say = "Munch." },
			{ id = 3580, name = "northern pike", seconds = 204, say = "Munch." },
			{ id = 3577, name = "meat", seconds = 180, say = "Munch." },
			{ id = 3578, name = "fish", seconds = 144, say = "Munch." },
			{ id = 3586, name = "orange", seconds = 156, say = "Yum." },
			{ id = 3579, name = "salmon", seconds = 120, say = "Mmmm." },
			{ id = 3600, name = "bread", seconds = 120, say = "Crunch." },
			{ id = 3607, name = "cheese", seconds = 108, say = "Smack." },
			{ id = 3723, name = "white mushroom", seconds = 108, say = "Munch." },
			{ id = 3592, name = "grapes", seconds = 108, say = "Yum." },
			{ id = 3587, name = "banana", seconds = 96, say = "Yum." },
			{ id = 3602, name = "brown bread", seconds = 96, say = "Crunch." },
			{ id = 3585, name = "red apple", seconds = 72, say = "Yum." },
			{ id = 3596, name = "tomato", seconds = 72, say = "Munch." },
			{ id = 3584, name = "pear", seconds = 60, say = "Yum." },
			{ id = 3595, name = "carrot", seconds = 60, say = "Crunch." },
			{ id = 3724, name = "red mushroom", seconds = 48, say = "Munch." },
		},
	},

	alerts = {
		lowHealthPercent = 30, -- alerta de vida baixa
		lowSupplyCount = 10, -- alerta quando sobram poucas poções
		lowCapacity = 50, -- alerta de capacidade (oz)
		repeatSeconds = 30, -- intervalo mínimo entre alertas iguais na tela
		saveRepeatSeconds = 600, -- intervalo mínimo entre alertas iguais gravados no banco (0 = sem limite)
		saveToDatabase = true, -- grava em gerivia_alerts para o site mostrar/notificar
	},

	-- Suporte automático (online_bot_support.lua): haste, mana shield, curar paralyze e condições,
	-- buffs e anel/amuleto. Tudo opcional por personagem; o jogo valida mana, cooldown e vocação.
	-- loot por hunt e capacidade (online_bot_loot.lua)
	loot = {
		capReserveOz = 100, -- cap guardada além do peso da reposição
		capHysteresisOz = 50, -- volta ao loot normal com a cap esta folga acima da reserva
		lowCapMinGpPerOz = 20, -- com a cap baixa, só pega item que vale ao menos isto por oz
		checkMs = 3000,
		capSellEveryMs = 15000, -- VIP com a cap baixa: vende na hora, no máximo a cada 15 s
		foodCarryMaxSeconds = 1200, -- com 20 min de comida na mochila (~7 meat), para de pegar comida dos corpos (0 = sempre pega); 11/12: era 1 h, enchia a mochila
	},
	-- equipa o que cai na hunt (online_bot_loot.lua, 14/12): a lista de itens melhores que o
	-- equipado é montada uma vez ao ligar o bot; no drop só confere essa lista
	dropEquip = {
		enabled = true,
		maxDistance = 7, -- só pega do corpo a até esta distância (sqm, mesmo andar)
	},
	-- cavebot (online_bot_cavebot.lua): hunts salvas com trajeto, troca de andar e ida à cidade
	cavebot = {
		maxScripts = 10, -- hunts salvas por personagem
		maxWaypoints = 120, -- pontos por hunt (cabe no limite de 8 KB do JSON)
		stuckTicks = 12, -- ticks parado antes de pular o ponto
		maxSkips = 3, -- pontos pulados seguidos antes de parar o cavebot
		lureMinHealth = 50, -- no lure, ataca se a vida cair abaixo disto (%)
		npcRange = 4, -- distância do NPC nos pontos de venda/compra/depósito
		tradeForAll = true, -- vender/comprar no NPC indo até a cidade vale para todos (reposição remota segue VIP)
		-- assistentes do painel (falar com NPC, viajar, comprar, vender, banco)
		talkMs = 1500, -- intervalo entre as falas ao NPC
		maxLines = 6, -- falas por ponto "falar com NPC"
		maxLineLength = 30, -- letras por fala (e nome da cidade)
		maxBuyItems = 8, -- itens por ponto de compra
		maxSellItems = 20, -- itens por ponto de venda
		maxSellOptions = 30, -- itens da mochila que o painel oferece para vender
		maxWithdraw = 10000000, -- saque máximo por ponto (gp)
		maxBytes = 8000, -- tamanho máximo da hunt salva (Gerivia.fromJson lê até 8 KB)
	},
	support = {
		checkMs = 500, -- de quanto em quanto tempo confere
		attemptMs = 1000, -- depois de tentar uma magia de suporte, espera isto para a próxima
		hasteSpells = { "utani hur", "utani gran hur", "utani tempo hur", "utamo tempo san" },
		manaShieldSpell = "utamo vita",
		-- condição -> magia que cura (só usa se o personagem consegue)
		cures = {
			{ condition = "CONDITION_POISON", words = "exana pox", label = "veneno" },
			{ condition = "CONDITION_FIRE", words = "exana flam", label = "fogo" },
			{ condition = "CONDITION_ENERGY", words = "exana vis", label = "eletrificado" },
			{ condition = "CONDITION_BLEEDING", words = "exana kor", label = "sangramento" },
			{ condition = "CONDITION_CURSED", words = "exana mort", label = "maldição" },
		},
		-- buffs: magia e duração (s); recast quando acaba, só com monstro perto e fora da zona protegida
		buffs = {
			["utura"] = 60,
			["utura gran"] = 60,
			["utito tempo"] = 10,
			["utamo tempo"] = 13,
			["utito tempo san"] = 10,
		},
		maxBuffs = 3,
		-- anel e amuleto: os que o bot pode trocar sozinho (o "normal" e o de emergência por % de vida)
		rings = { "might ring", "life ring", "ring of healing", "energy ring", "time ring", "sword ring", "axe ring", "club ring", "power ring", "stealth ring", "dwarven ring", "prismatic ring", "ring of blue plasma", "ring of green plasma", "ring of red plasma" },
		amulets = { "stone skin amulet", "platinum amulet", "elven amulet", "protection amulet", "dragon necklace", "garlic necklace", "silver amulet", "strange talisman", "bronze amulet", "magma amulet", "glacier amulet", "lightning pendant", "terra amulet", "sacred tree amulet", "leviathan's amulet", "shockwave amulet", "prismatic necklace" },
		swapBackMargin = 15, -- volta ao normal com a vida X pontos acima do % de emergência
	},

	stop = {
		noSupplyAndHealthPercent = 40, -- para se acabar a poção e a vida estiver abaixo disso
		-- 10/12: sala privada forte demais (Lac, nível 84 de brass, morreu 3 vezes em lobisomens em
		-- menos de 15 s cada). Nos primeiros segundos na sala, se a vida cair abaixo disso, o bot
		-- tira o personagem da sala (templo) e desliga.
		escapeWindowSeconds = 60,
		escapeHealthPercent = 40,
		-- Morreu (ou fugiu) numa hunt privada: o bot não entra de novo nela por esse tempo.
		privateDeathBlockMinutes = 30,
		-- Fugiu (vida caiu rápido, sem morrer): bloqueio menor. Baixar a dificuldade libera na hora.
		privateEscapeBlockMinutes = 5,
		minCapacity = 5, -- para se a capacidade acabar
	},

	-- Benefícios VIP: vender loot escolhido e repor supplies sem sair da hunt
	-- espaço na mochila (15/12): VIP compra backpack pelo banco antes de lotar; sem VIP recebe aviso
	bag = {
		enabled = true,
		minFreeSlots = 3, -- com 3 ou menos espaços livres
		itemId = 2854, -- backpack (20 espaços)
		price = 20,
		maxPerSession = 3,
		capMargin = 50, -- oz livres além do mínimo; abaixo disso o problema é peso
		checkMs = 10000,
	},
	vip = {
		autoSell = true,
		autoRefill = true,
		serviceEveryMs = 60000, -- a cada quanto tempo vende/repõe
		refillCheckMs = 5000, -- confere com esta frequência se algum item da reposição está acabando
		refillLowPercent = 40, -- abaixo de 40% do alvo repõe na hora, sem esperar o ciclo (0 desliga)
		maxRefillPerItem = 500,
		-- Compra automática (VIP): itens que o bot pode comprar, na ordem do menu.
		-- Preço por unidade, cobrado do banco. O bot só compra o que o personagem
		-- consegue usar: poções seguem potionRules; runas e munição usam level,
		-- magLevel e vocations (ids base: 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk)
		-- iguais aos de data/scripts/runes e data/items/items.xml.
		supplyCatalog = {
			{ item = "health potion", price = 50, category = "potion" },
			{ item = "strong health potion", price = 100, category = "potion" },
			{ item = "great health potion", price = 190, category = "potion" },
			{ item = "ultimate health potion", price = 310, category = "potion" },
			{ item = "supreme health potion", price = 625, category = "potion" },
			{ item = "mana potion", price = 56, category = "potion" },
			{ item = "strong mana potion", price = 93, category = "potion" },
			{ item = "great mana potion", price = 144, category = "potion" },
			{ item = "ultimate mana potion", price = 438, category = "potion" },
			{ item = "great spirit potion", price = 228, category = "potion" },
			{ item = "ultimate spirit potion", price = 438, category = "potion" },

			{ item = "ham", price = 8, category = "food" },
			{ item = "meat", price = 5, category = "food" },
			{ item = "brown mushroom", price = 10, category = "food" },

			{ item = "intense healing rune", price = 95, category = "rune", level = 15, magLevel = 1 },
			{ item = "ultimate healing rune", price = 175, category = "rune", level = 24, magLevel = 4 },
			{ item = "heavy magic missile rune", price = 12, category = "rune", level = 25, magLevel = 3 },
			{ item = "stalagmite rune", price = 12, category = "rune", level = 24, magLevel = 3 },
			{ item = "holy missile rune", price = 16, category = "rune", level = 27, magLevel = 4, vocations = { 3 } },
			{ item = "fireball rune", price = 30, category = "rune", level = 27, magLevel = 4 },
			{ item = "icicle rune", price = 30, category = "rune", level = 28, magLevel = 4 },
			{ item = "stone shower rune", price = 37, category = "rune", level = 28, magLevel = 4 },
			{ item = "thunderstorm rune", price = 47, category = "rune", level = 28, magLevel = 4 },
			{ item = "great fireball rune", price = 57, category = "rune", level = 30, magLevel = 4 },
			{ item = "avalanche rune", price = 57, category = "rune", level = 30, magLevel = 4 },
			{ item = "explosion rune", price = 31, category = "rune", level = 31, magLevel = 6 },
			{ item = "magic wall rune", price = 116, category = "rune", level = 32, magLevel = 9 },
			{ item = "sudden death rune", price = 135, category = "rune", level = 45, magLevel = 15 },
			{ item = "paralyse rune", price = 700, category = "rune", level = 54, magLevel = 18, vocations = { 2 } },

			{ item = "spear", price = 9, category = "ammo" },
			{ item = "royal spear", price = 15, category = "ammo", level = 25 },
			{ item = "enchanted spear", price = 30, category = "ammo", level = 42 },
			{ item = "arrow", price = 3, category = "ammo", vocations = { 3 } },
			{ item = "sniper arrow", price = 5, category = "ammo", level = 20, vocations = { 3 } },
			{ item = "tarsal arrow", price = 6, category = "ammo", level = 30, vocations = { 3 } },
			{ item = "onyx arrow", price = 7, category = "ammo", level = 40, vocations = { 3 } },
			{ item = "crystalline arrow", price = 20, category = "ammo", level = 90, vocations = { 3 } },
			{ item = "bolt", price = 4, category = "ammo", vocations = { 3 } },
			{ item = "piercing bolt", price = 5, category = "ammo", level = 30, vocations = { 3 } },
			{ item = "vortex bolt", price = 6, category = "ammo", level = 40, vocations = { 3 } },
			{ item = "power bolt", price = 7, category = "ammo", level = 55, vocations = { 3 } },
			{ item = "drill bolt", price = 12, category = "ammo", level = 70, vocations = { 3 } },
			{ item = "prismatic bolt", price = 20, category = "ammo", level = 90, vocations = { 3 } },
			-- presetSkip: o assistente da hunt não sugere (07/12: cara e quebra muito; a spear rende mais)
			{ item = "throwing star", price = 42, category = "ammo", vocations = { 3 }, presetSkip = true },
			{ item = "assassin star", price = 100, category = "ammo", level = 80, vocations = { 3 } },
		},
		-- Venda automática (VIP): o bot vende qualquer item que algum NPC do mapa compra,
		-- pelo maior preço entre esses NPCs (tabela gerada em gerivia_bot_sell_prices.lua
		-- por gerivia/tools/gerar_precos_venda.py; rode o script de novo se mudar NPC).
		-- O dinheiro vai para o banco. Ajustes à mão, por nome do item (minúsculo):
		--   número = troca o preço (vale até para item que nenhum NPC compra)
		--   false  = o bot nunca vende (item raro, de evento, que o jogador deveria guardar)
		-- O bot também nunca paga mais que o preço do mesmo item em supplyCatalog.
		sellOverrides = {
			-- preços que já valiam antes da tabela dos NPCs (mantidos para não mudar a economia de quem já usa)
			["cyclops trophy"] = 500,
			["time ring"] = 2000,
			-- exemplos: ["morshabaal's brain"] = false, ["gold ingot"] = 4000,
		},
		maxSellSearch = 40, -- resultados por busca do HUD
		maxSellBackpack = 100, -- itens da mochila que o HUD recebe
		maxSellList = 200, -- itens nas listas "vender" e "não vender"
	},
}

-- Preço por nome (usado pelo HUD, menus e site); vem do catálogo acima.
do
	local vip = Gerivia.BotConfig.vip
	vip.supplyPrices = {}
	for _, e in ipairs(vip.supplyCatalog) do
		vip.supplyPrices[e.item] = e.price
	end
end
