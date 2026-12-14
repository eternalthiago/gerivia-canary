-- Gerivia: presets de cura e ataque que o bot sugere por vocação, nível e hunt.
-- A lógica fica em data/scripts/gerivia/online_bot_presets.lua. Aqui só os dados:
-- magias de cada vocação (as melhores primeiro), força de cada uma (tier) e elemento.
-- O bot só sugere o que o personagem consegue usar agora (nível, vocação, VIP, magic level).
--
-- tier: força aproximada (1 fraca ... 6 a mais forte). O elemento entra na conta: contra um
-- monstro que resiste 50% ao fogo, uma magia de fogo vale metade.
-- Vocações (id base): 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk.

Gerivia = Gerivia or {}

Gerivia.BotPresets = {
	-- Magias de cura (só em si mesmo), da melhor para a pior.
	healSpells = {
		[1] = { "exura max vita", "exura vita", "exura gran", "exura", "exura infir" },
		[2] = { "exura max vita", "exura vita", "exura gran", "exura", "exura infir" },
		[3] = { "exura gran san", "exura san", "exura gran", "exura", "exura infir" },
		[4] = { "exura med ico", "exura gran ico", "exura ico", "exura infir ico" },
		[9] = { "exura gran tio", "exura gran", "exura", "exura infir" },
	},

	-- Cura em camadas (05/12, pedido do Thiago): magia leve com a vida um pouco baixa e a
	-- forte (a melhor de healSpells) mais embaixo. Ex.: exura gran 85% e exura vita 45%;
	-- knight exura ico 85% e exura gran ico 50%.
	lightHealSpells = {
		[1] = { "exura gran", "exura", "exura infir" },
		[2] = { "exura gran", "exura", "exura infir" },
		[3] = { "exura san", "exura gran", "exura", "exura infir" },
		[4] = { "exura ico", "exura infir ico" },
		[9] = { "exura gran", "exura", "exura infir" },
	},

	-- Magias de ataque num alvo só.
	single = {
		[1] = {
			{ w = "exori max vis", tier = 6, el = "energy" },
			{ w = "exori max flam", tier = 6, el = "fire" },
			{ w = "exori gran vis", tier = 5, el = "energy" },
			{ w = "exori gran flam", tier = 5, el = "fire" },
			{ w = "exori amp vis", tier = 4, el = "energy" },
			{ w = "exori mort", tier = 3, el = "death" },
			{ w = "exori vis", tier = 2.4, el = "energy" },
			{ w = "exori flam", tier = 2.3, el = "fire" },
			{ w = "exori frigo", tier = 2.2, el = "ice" },
			{ w = "exori tera", tier = 2.1, el = "earth" },
			{ w = "exori min flam", tier = 1.5, el = "fire" },
			{ w = "exori infir vis", tier = 1, el = "energy" },
		},
		[2] = {
			{ w = "exori max frigo", tier = 6, el = "ice" },
			{ w = "exori max tera", tier = 6, el = "earth" },
			{ w = "exori gran frigo", tier = 5, el = "ice" },
			{ w = "exori gran tera", tier = 5, el = "earth" },
			{ w = "exori frigo", tier = 2.4, el = "ice" },
			{ w = "exori tera", tier = 2.3, el = "earth" },
			{ w = "exori moe ico", tier = 2.2, el = "physical" },
			{ w = "exori flam", tier = 2.1, el = "fire" },
			{ w = "exori vis", tier = 2.1, el = "energy" },
			{ w = "exori min flam", tier = 1.5, el = "fire" },
			{ w = "exori infir tera", tier = 1, el = "earth" },
		},
		[3] = {
			{ w = "exori gran con", tier = 4.5, el = "physical" },
			{ w = "exori san", tier = 3.2, el = "holy" },
			{ w = "exori con", tier = 3, el = "physical" },
			{ w = "exori infir con", tier = 1, el = "physical" },
		},
		[4] = {
			{ w = "exori amp kor", tier = 6, el = "physical" },
			{ w = "exori gran ico", tier = 5, el = "physical" },
			{ w = "exori ico", tier = 3, el = "physical" },
			{ w = "exori hur", tier = 2.8, el = "physical" },
		},
		[9] = {
			{ w = "exori gran nia", tier = 5.2, el = "physical" },
			{ w = "exori gran pug", tier = 5, el = "physical" },
			{ w = "exori amp pug", tier = 3.2, el = "physical" },
			{ w = "exori nia", tier = 3, el = "physical" },
			{ w = "exori pug", tier = 2.8, el = "physical" },
			{ w = "exori infir nia", tier = 1.2, el = "physical" },
			{ w = "exori infir pug", tier = 1, el = "physical" },
		},
	},

	-- Magias de área (usadas só com vários monstros perto).
	area = {
		[1] = {
			{ w = "exevo max mort", tier = 6, el = "death" },
			{ w = "exevo gran mas vis", tier = 5, el = "energy" },
			{ w = "exevo gran mas flam", tier = 5, el = "fire" },
			{ w = "exevo gran vis lux", tier = 3.5, el = "energy" },
			{ w = "exevo gran flam hur", tier = 3.4, el = "fire" },
			{ w = "exevo vis hur", tier = 3.3, el = "energy" },
			{ w = "exevo vis lux", tier = 2.5, el = "energy" },
			{ w = "exevo flam hur", tier = 2.2, el = "fire" },
			{ w = "exevo infir flam hur", tier = 1, el = "fire" },
		},
		[2] = {
			{ w = "exevo ulus frigo", tier = 6, el = "ice" },
			{ w = "exevo ulus tera", tier = 6, el = "earth" },
			{ w = "exevo gran mas frigo", tier = 5, el = "ice" },
			{ w = "exevo gran mas tera", tier = 5, el = "earth" },
			{ w = "exevo gran frigo hur", tier = 3.5, el = "ice" },
			{ w = "exevo tera hur", tier = 3.3, el = "earth" },
			{ w = "exevo frigo hur", tier = 2.2, el = "ice" },
			{ w = "exevo infir frigo hur", tier = 1, el = "ice" },
		},
		[3] = {
			{ w = "exevo tempo mas san", tier = 6, el = "holy" },
			{ w = "exevo mas san", tier = 4, el = "holy" },
		},
		[4] = {
			{ w = "exori gran", tier = 5, el = "physical" },
			{ w = "exori", tier = 4, el = "physical" },
			{ w = "exori mas", tier = 3.8, el = "physical" },
			{ w = "exori min", tier = 3.5, el = "physical" },
			{ w = "exori infir min", tier = 1, el = "physical" },
		},
		[9] = {
			{ w = "exori gran mas pug", tier = 5, el = "physical" },
			{ w = "exori mas nia", tier = 4, el = "physical" },
			{ w = "exori med pug", tier = 3.8, el = "physical" },
			{ w = "exori mas pug", tier = 3.2, el = "physical" },
		},
	},

	-- Runas usadas no alvo (attackRune). Só entram se o personagem consegue usar
	-- (nível, magic level e vocação do catálogo do bot).
	runes = {
		{ name = "sudden death rune", tier = 5, el = "death" },
		{ name = "holy missile rune", tier = 3.5, el = "holy" },
		{ name = "icicle rune", tier = 3, el = "ice" },
		{ name = "stalagmite rune", tier = 3, el = "earth" },
		{ name = "fireball rune", tier = 2.8, el = "fire" },
		{ name = "heavy magic missile rune", tier = 2.8, el = "energy" },
		-- 08/12 (Thiago): "a vantagem da runa é atacar em área". As de área vêm antes; a de alvo
		-- único só entra para quem tem menos de singleRuneMaxSpells magias de ataque.
		{ name = "avalanche rune", tier = 3, el = "ice", area = true },
		{ name = "great fireball rune", tier = 3, el = "fire", area = true },
		{ name = "thunderstorm rune", tier = 3, el = "energy", area = true },
		{ name = "stone shower rune", tier = 3, el = "earth", area = true },
	},
	singleRuneMaxSpells = 1,
	-- Quem usa runa de ataque no preset (knight e monk ficam sem).
	runeVocations = { [1] = true, [2] = true, [3] = true },
	-- Munição no preset (07/12, pedido do Thiago): pela arma na mão (arco: flecha, besta: bolt,
	-- sem os dois: spear/estrela), a de mais dano para o nível e os monstros da hunt. Vai para a
	-- reposição automática (VIP) no lugar da munição antiga, com ammoRefillMult x a quantidade das poções.
	ammoVocations = { [3] = true },
	ammoRefillMult = 3,
	-- comida (09/12): hunt cujos monstros não dropam comida ganha este item na reposição sugerida
	foodRefillItem = "brown mushroom",
	foodRefillQty = 10, -- 0 desliga

	-- Cura: % de vida para a magia e para a poção, % de mana para a poção de mana.
	heal = {
		-- 05/12: poção mais baixa (a magia cura antes; poção é para emergência)
		-- 08/12 (Thiago: "as sugestões de cura estão muito altas"): poção em ~35%; a mana entra em
		-- 50% ou mais (ver manaMath), por isso o mana daqui é só o mínimo da vocação.
		[1] = { spell = 85, potion = 35, mana = 50 },
		[2] = { spell = 85, potion = 35, mana = 50 },
		[3] = { spell = 80, potion = 35, mana = 50 },
		[4] = { spell = 85, potion = 35, mana = 50 },
		[9] = { spell = 80, potion = 35, mana = 50 },
	},
	-- % de vida da magia forte (a leve usa heal[voc].spell).
	heavyHeal = { [1] = 45, [2] = 45, [3] = 50, [4] = 55, [9] = 50 },
	-- Cura calculada (06/12, pedido do Thiago): as fórmulas das magias de cura
	-- (data/scripts/spells/healing) e o dano dos monstros da hunt decidem qual magia entra e com
	-- que % de vida. cura = lv * nível + ml[1] * magic level + ml[2] (mínimo e máximo).
	-- cooldownMs: magia de recarga longa só serve de emergência.
	healFormulas = {
		["exura infir"] = { lv = 0, min = { 0.1614, 8 }, max = { 0.2468, 15 } },
		["exura"] = { lv = 0.2, min = { 1.4, 8 }, max = { 1.795, 11 } },
		["exura gran"] = { lv = 0.2, min = { 3.184, 20 }, max = { 5.59, 35 } },
		["exura vita"] = { lv = 0.2, min = { 6.8, 42 }, max = { 12.9, 90 } },
		["exura max vita"] = { lv = 0.28, min = { 12.908, 61.6 }, max = { 15.106, 110.6 } },
		["exura san"] = { lv = 0.2, min = { 7.22, 44 }, max = { 12.79, 79 } },
		["exura gran san"] = { lv = 0.2, min = { 12, 75 }, max = { 20, 125 } },
		["exura infir ico"] = { lv = 0.2, min = { 1.795, 0 }, max = { 1.795, 5 } },
		["exura ico"] = { lv = 0.2, min = { 4, 25 }, max = { 7.95, 51 } },
		["exura gran ico"] = { lv = 0.2, min = { 70, 438 }, max = { 92, 544 }, cooldownMs = 600000 },
		["exura med ico"] = { lv = 0.4, min = { 8, 50 }, max = { 15.9, 102 } },
		["exura gran tio"] = { lv = 0.2, min = { 7.22, 44 }, max = { 12.79, 79 } },
	},
	healMath = {
		attackers = 2, -- monstros batendo ao mesmo tempo (hunt puxada: +1)
		-- 08/12: a magia entra quando falta 80% do que ela cura (antes 50%: metade da cura se perdia
		-- e exura san ficava em 90%). Limite = 100 - 0,8 x cura em % da vida.
		noWaste = 0.8,
		-- exceção do Thiago: mago (sorcerer/druid) com a cura leve barata mantém a vida cheia,
		-- porque tem pouca vida: noWaste 0,5 e teto mageLightMax.
		mageLight = { ["exura"] = true, ["exura infir"] = true },
		mageLightNoWaste = 0.5, mageLightMax = 90,
		emergencyRatio = 1.25, -- a magia forte só entra se curar 25% mais que a principal
		lightMinPct = 10, -- a magia leve precisa curar pelo menos 10% da vida
		mainMin = 55, mainMax = 80, lightMax = 85,
		emergencyMin = 25, emergencyMax = 50, gap = 10, -- emergência pelo menos 10 pontos abaixo da principal
		potionMin = 25, -- poção de vida nunca abaixo disso (poção grande para pouca vida)
		dangerNotePct = 60, -- avisa quando um turno ruim tira mais que isso da vida
	},
	-- Assistente da hunt (06/12): quanto repor quando a poção/runa usada não está na reposição,
	-- e a folga de mana acima do que a cura + um ataque gastam.
	refillDefault = 100,
	-- quanto repor de cada poção/runa pelo nível (07/12: nível 8 recebia 100 health potions);
	-- e no máximo refillBudgetPct% do gold (banco + mochila) e refillCapPct% do cap livre no total.
	refillByLevel = { { 20, 15 }, { 50, 40 }, { 100, 70 } }, -- { nível abaixo de, quantidade }; acima: refillDefault
	refillBudgetPct = 40,
	refillCapPct = 50,
	refillMin = 5,
	-- Hunt com beam/onda: estas vocações ficam na diagonal do alvo (lineMode "always");
	-- as outras só saem da linha ("beam"). 1 sorcerer, 2 druid, 3 paladin.
	diagonalVocations = { [1] = true, [2] = true, [3] = true },
	-- 11/12 (Thiago): magos no modo defesa. Magia, wand e rod dão o mesmo dano em qualquer modo;
	-- a defesa só bloqueia melhor os golpes de perto. Para os outros, defesa tira dano da arma.
	defensiveVocations = { [1] = true, [2] = true },
	manaMarginPct = 5,
	-- Hunt "puxada" para o nível (personagem até X níveis acima do mínimo): cura mais cedo.
	hardMargin = 15,
	hardExtra = 5,
	maxPercent = 80,
	-- Poção de mana (08/12, Thiago): "sempre acima de 50%, desde que a poção não deixe a mana em
	-- 100%" e "sem deixar sem mana para curar". manaAt = min(max(min, base), 100 - cura da poção em %),
	-- mas nunca abaixo da mana de healCasts magias principais + 1 de emergência (e de cura + ataque).
	manaMath = { min = 50, healCasts = 2, max = 95 },

	-- Mínimo de monstros na área para a magia de área.
	areaMin = { [1] = 3, [2] = 3, [3] = 3, [4] = 2, [9] = 2 },
	-- Hunt com poucos pontos de monstro (spawnPoints <= 3): um a menos.
	-- Magias de ataque no preset (no máximo maxAttackSpells do bot).
	maxSingle = 3,
	-- Magia que perde mais que isso para o monstro (resistência) só entra se não houver outra.
	minElementFactor = 0.5,
	-- Equipamento de loja no assistente da hunt (14/12, Thiago: "sugerir wands, rods novas
	-- conforme o personagem avança de level; para VIP, trocar ao entrar na hunt").
	-- O assistente sugere a melhor da lista para o nível e os monstros da hunt (dano médio x
	-- quanto do elemento chega neles). VIP compra (mochila + banco), equipa e guarda a antiga.
	-- id, nome, nível, preço da loja (Nelly/Rabaz), dano (de/até, items.xml), elemento.
	-- Fase 2 (paladino/knight) fica com enabled = false até ter a lista conferida.
	gear = {
		minGainPct = 10, -- só sugere se bater pelo menos isso a mais que a equipada
		[1] = { enabled = true, kind = "wand", label = "wand", items = {
			{ id = 3074, name = "wand of vortex", level = 6, price = 500, min = 8, max = 18, el = "energy" },
			{ id = 3075, name = "wand of dragonbreath", level = 13, price = 1000, min = 13, max = 25, el = "fire" },
			{ id = 3072, name = "wand of decay", level = 19, price = 5000, min = 23, max = 37, el = "death" },
			{ id = 8093, name = "wand of draconia", level = 22, price = 7500, min = 23, max = 37, el = "fire" },
			{ id = 3073, name = "wand of cosmic energy", level = 26, price = 10000, min = 37, max = 53, el = "energy" },
			{ id = 3071, name = "wand of inferno", level = 33, price = 15000, min = 56, max = 74, el = "fire" },
			{ id = 8092, name = "wand of starstorm", level = 37, price = 18000, min = 56, max = 74, el = "energy" },
			{ id = 8094, name = "wand of voodoo", level = 42, price = 22000, min = 56, max = 74, el = "death" },
		} },
		[2] = { enabled = true, kind = "wand", label = "rod", items = {
			{ id = 3066, name = "snakebite rod", level = 6, price = 500, min = 8, max = 18, el = "earth" },
			{ id = 3070, name = "moonlight rod", level = 13, price = 1000, min = 13, max = 25, el = "ice" },
			{ id = 3069, name = "necrotic rod", level = 19, price = 5000, min = 23, max = 37, el = "death" },
			{ id = 8083, name = "northwind rod", level = 22, price = 7500, min = 23, max = 37, el = "ice" },
			{ id = 3065, name = "terra rod", level = 26, price = 10000, min = 37, max = 53, el = "earth" },
			{ id = 3067, name = "hailstorm rod", level = 33, price = 15000, min = 56, max = 74, el = "ice" },
			{ id = 8084, name = "springsprout rod", level = 37, price = 18000, min = 56, max = 74, el = "earth" },
			{ id = 8082, name = "underworld rod", level = 42, price = 22000, min = 56, max = 74, el = "death" },
		} },
		-- fase 2: arma de distância (paladino) e corpo a corpo (knight); preencher e conferir antes
		[3] = { enabled = false, kind = "distance", label = "arma de distância", items = {} },
		[4] = { enabled = false, kind = "melee", label = "arma", items = {} },
	},
}
