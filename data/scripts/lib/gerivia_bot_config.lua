-- Gerivia: configuração do bot oficial (idle online).
-- Nomes de itens e preços seguem o datapack padrão; ajuste para o seu servidor.

Gerivia = Gerivia or {}

Gerivia.BotConfig = {
	enabled = true,
	tickMs = 500, -- frequência do "cérebro" do bot
	dailyMinutes = 180, -- limite diário para conta grátis
	vipDailyMinutes = 480, -- limite diário para VIP
	targetRangeX = 7,
	targetRangeY = 5,
	maxWaypoints = 30,
	maxAttackSpells = 3,
	potionCooldownMs = 1000,
	spellAttemptMs = 1000,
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
	},
	manaPotions = {
		["mana potion"] = { 75, 125 },
		["strong mana potion"] = { 115, 185 },
		["great mana potion"] = { 150, 250 },
		["ultimate mana potion"] = { 425, 575 },
	},

	alerts = {
		lowHealthPercent = 30, -- alerta de vida baixa
		lowSupplyCount = 10, -- alerta quando sobram poucas poções
		lowCapacity = 50, -- alerta de capacidade (oz)
		repeatSeconds = 30, -- intervalo mínimo entre alertas iguais na tela
		saveRepeatSeconds = 600, -- intervalo mínimo entre alertas iguais gravados no banco (0 = sem limite)
		saveToDatabase = true, -- grava em gerivia_alerts para o site mostrar/notificar
	},

	stop = {
		noSupplyAndHealthPercent = 40, -- para se acabar a poção e a vida estiver abaixo disso
		minCapacity = 5, -- para se a capacidade acabar
	},

	-- Benefícios VIP: vender loot escolhido e repor supplies sem sair da hunt
	vip = {
		autoSell = true,
		autoRefill = true,
		serviceEveryMs = 60000, -- a cada quanto tempo vende/repõe
		maxRefillPerItem = 500,
		-- Preço de compra das poções (cobrado do banco)
		supplyPrices = {
			["health potion"] = 50,
			["strong health potion"] = 100,
			["great health potion"] = 190,
			["ultimate health potion"] = 310,
			["mana potion"] = 56,
			["strong mana potion"] = 93,
			["great mana potion"] = 144,
			["ultimate mana potion"] = 438,
		},
		-- Preço de venda dos itens que o jogador pode escolher vender (pago no banco).
		-- Só itens desta lista podem ser vendidos pelo bot.
		sellPrices = {
			["battle shield"] = 95,
			["bear paw"] = 100,
			["brass helmet"] = 30,
			["bronze amulet"] = 50,
			["carrion worm fang"] = 35,
			["chain armor"] = 70,
			["club ring"] = 100,
			["cyclops toe"] = 55,
			["cyclops trophy"] = 500,
			["dark helmet"] = 250,
			["double axe"] = 260,
			["dragon hammer"] = 2000,
			["dragon shield"] = 4000,
			["dragon's tail"] = 100,
			["dragonbone staff"] = 3000,
			["green dragon leather"] = 100,
			["green dragon scale"] = 100,
			["halberd"] = 400,
			["knight armor"] = 5000,
			["knight legs"] = 5000,
			["legion helmet"] = 22,
			["lightning headband"] = 2500,
			["mace"] = 30,
			["minotaur horn"] = 75,
			["minotaur leather"] = 80,
			["orc leather"] = 30,
			["plate armor"] = 400,
			["plate legs"] = 115,
			["plate shield"] = 45,
			["platinum amulet"] = 2500,
			["small diamond"] = 300,
			["spider silk"] = 100,
			["steel helmet"] = 293,
			["steel shield"] = 80,
			["sword"] = 25,
			["time ring"] = 2000,
			["two handed sword"] = 450,
			["wand of inferno"] = 3000,
			["wolf paw"] = 70,
		},
	},
}
