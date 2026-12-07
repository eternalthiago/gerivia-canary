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
	},
	-- Quem usa runa de ataque no preset (knight e monk ficam sem).
	runeVocations = { [1] = true, [2] = true, [3] = true },
	-- Munição no preset (07/12, pedido do Thiago): pela arma na mão (arco: flecha, besta: bolt,
	-- sem os dois: spear/estrela), a de mais dano para o nível e os monstros da hunt. Vai para a
	-- reposição automática (VIP) no lugar da munição antiga, com ammoRefillMult x a quantidade das poções.
	ammoVocations = { [3] = true },
	ammoRefillMult = 3,

	-- Cura: % de vida para a magia e para a poção, % de mana para a poção de mana.
	heal = {
		-- 05/12: poção mais baixa (a magia cura antes; poção é para emergência)
		[1] = { spell = 85, potion = 40, mana = 45 },
		[2] = { spell = 85, potion = 40, mana = 45 },
		[3] = { spell = 80, potion = 45, mana = 35 },
		[4] = { spell = 85, potion = 45, mana = 20 },
		[9] = { spell = 80, potion = 45, mana = 30 },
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
		noWaste = 0.5, -- a magia entra quando falta pelo menos metade do que ela cura
		emergencyRatio = 1.25, -- a magia forte só entra se curar 25% mais que a principal
		lightMinPct = 10, -- a magia leve precisa curar pelo menos 10% da vida
		mainMin = 55, mainMax = 90, lightMax = 92,
		emergencyMin = 25, emergencyMax = 60, gap = 10, -- emergência pelo menos 10 pontos abaixo da principal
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
	manaMarginPct = 5,
	-- Hunt "puxada" para o nível (personagem até X níveis acima do mínimo): cura mais cedo.
	hardMargin = 15,
	hardExtra = 10,
	maxPercent = 90,

	-- Mínimo de monstros na área para a magia de área.
	areaMin = { [1] = 3, [2] = 3, [3] = 3, [4] = 2, [9] = 2 },
	-- Hunt com poucos pontos de monstro (spawnPoints <= 3): um a menos.
	-- Magias de ataque no preset (no máximo maxAttackSpells do bot).
	maxSingle = 3,
	-- Magia que perde mais que isso para o monstro (resistência) só entra se não houver outra.
	minElementFactor = 0.5,
}
