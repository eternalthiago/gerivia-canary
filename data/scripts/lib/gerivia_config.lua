-- Gerivia: configuração central dos sistemas próprios do servidor.
-- Arquivo de biblioteca: o Canary carrega tudo em data/scripts/lib/ antes dos scripts.

Gerivia = Gerivia or {}

Gerivia.Config = {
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
			inviteSeconds = 60, -- tempo para os membros aceitarem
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

	-- App do celular (/app no site): bot ao vivo e controles (app_remote.lua)
	app = {
		enabled = true,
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
	},

	-- Desempenho para o MCP (server_stats.lua): online, bots e atraso do jogo a cada minuto
	stats = {
		enabled = true,
		seconds = 60,
		keepDays = 30,
	},
}
