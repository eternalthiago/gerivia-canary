-- Gerivia: HUD de GM no cliente (opcode 207, 14/12/2026).
-- O servidor manda ao cliente a lista de comandos de GM que a conta pode usar, com o que cada um faz e
-- os campos; o cliente desenha botões e manda o comando como fala ("/goto Nome"). Nada novo de poder:
-- quem decide se o comando roda continua sendo a talkaction (tipo de conta, talkaction.cpp).
-- Formato das mensagens: gerivia/docs/gm-hud-protocolo.md

Gerivia = Gerivia or {}
Gerivia.GmHud = Gerivia.GmHud or {}
local G = Gerivia.GmHud

G.PROTOCOL_VERSION = 1

-- Nível mínimo da conta (ACCOUNT_TYPE_*): 4 = gamemaster, 6 = god.
local GM, GOD = 4, 6

-- Campos: player = nome de jogador online (lista), text, number, town.
-- confirm = pede confirmação antes de mandar. Os campos vão separados por ", " depois do comando.
G.COMMANDS = {
	{ group = "Observar", items = {
		{ id = "ghost", cmd = "/ghost", label = "Invisível (liga/desliga)", help = "Fica invisível para os jogadores. Use antes de ir até alguém.", min = GM },
		{ id = "goto", cmd = "/goto", label = "Ir até", help = "Teleporta você para o lado do jogador (ou monstro/NPC pelo nome).", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "info", cmd = "/info", label = "Ficha", help = "Nível, vocação, conta, IP e posição do jogador.", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "spy", cmd = "/spy", label = "Ver itens", help = "Lista os itens equipados e da mochila do jogador.", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "bless", cmd = "/bless", label = "Blessings", help = "Quais blessings o jogador tem.", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "mc", cmd = "/mc", label = "Mesmo IP", help = "Jogadores online no mesmo IP. No navegador todos saem com o IP da ponte.", min = GM },
		{ id = "pos", cmd = "/pos", label = "Minha posição", help = "Mostra sua posição (x, y, andar).", min = GM },
		{ id = "countmonsters", cmd = "/countmonsters", label = "Contar monstros", help = "Quantos monstros há no mundo.", min = GM },
	} },
	{ group = "Mover", items = {
		{ id = "bring", cmd = "/c", label = "Puxar até mim", help = "Traz o jogador (ou criatura) para o seu lado.", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "temple", cmd = "/t", label = "Mandar ao templo", help = "Leva o jogador para o templo da cidade dele.", min = GM, args = { { k = "player", label = "Jogador" } } },
		{ id = "town", cmd = "/town", label = "Ir para cidade", help = "Teleporta você para o templo da cidade (nome ou número).", min = GM, args = { { k = "text", label = "Cidade" } } },
		{ id = "up", cmd = "/up", label = "Subir andar", help = "Sobe um andar onde você está.", min = GM },
		{ id = "down", cmd = "/down", label = "Descer andar", help = "Desce um andar onde você está.", min = GM },
		{ id = "skip", cmd = "/a", label = "Andar N quadrados", help = "Anda N quadrados para a frente, atravessando paredes.", min = GM, args = { { k = "number", label = "Quadrados" } } },
	} },
	{ group = "Punir", items = {
		{ id = "kick", cmd = "/kick", label = "Tirar do jogo", help = "Desconecta o jogador. Ele pode entrar de novo.", min = GM, confirm = true, args = { { k = "player", label = "Jogador" } } },
		{ id = "ban", cmd = "/ban", label = "Banir conta", help = "Bane a conta do jogador por N dias. Nunca bana por IP: pega todo mundo do navegador.", min = GM, confirm = true, args = { { k = "player", label = "Jogador" }, { k = "number", label = "Dias" }, { k = "text", label = "Motivo" } } },
		{ id = "unban", cmd = "/unban", label = "Tirar ban", help = "Remove o ban da conta do jogador.", min = GM, confirm = true, args = { { k = "text", label = "Nome do personagem" } } },
	} },
	{ group = "Avisos", items = {
		{ id = "broadcast", cmd = "/b", label = "Aviso para todos", help = "Mensagem em vermelho no meio da tela de todos os jogadores online.", min = GM, confirm = true, args = { { k = "text", label = "Mensagem" } } },
	} },
	{ group = "Criar (god)", items = {
		{ id = "item", cmd = "/i", label = "Criar item", help = "Cria um item na sua mochila (id é melhor que nome).", min = GOD, args = { { k = "text", label = "Id ou nome" }, { k = "number", label = "Quantidade" } } },
		{ id = "money", cmd = "/addmoney", label = "Dar dinheiro", help = "Coloca gold no banco do jogador.", min = GOD, confirm = true, args = { { k = "player", label = "Jogador" }, { k = "number", label = "Gold" } } },
		{ id = "skill", cmd = "/addskill", label = "Dar skill/nível", help = "Sobe skill, 'level' ou 'magic' do jogador.", min = GOD, confirm = true, args = { { k = "player", label = "Jogador" }, { k = "text", label = "Skill" }, { k = "number", label = "Quanto" } } },
		{ id = "summon", cmd = "/m", label = "Criar monstro", help = "Cria o monstro do seu lado.", min = GOD, args = { { k = "text", label = "Monstro" } } },
		{ id = "npc", cmd = "/n", label = "Criar NPC", help = "Cria o NPC do seu lado.", min = GOD, args = { { k = "text", label = "NPC" } } },
		{ id = "remove", cmd = "/r", label = "Apagar o que está na frente", help = "Remove a criatura ou o item no quadrado à sua frente.", min = GOD, confirm = true },
		{ id = "raid", cmd = "/raid", label = "Começar raid", help = "Começa a raid pelo nome.", min = GOD, confirm = true, args = { { k = "text", label = "Raid" } } },
	} },
	{ group = "Servidor (god)", items = {
		{ id = "save", cmd = "/save", label = "Salvar o mundo", help = "Grava todos os jogadores e casas agora.", min = GOD },
		{ id = "clean", cmd = "/clean", label = "Limpar o chão", help = "Apaga os itens jogados no chão do mapa.", min = GOD, confirm = true },
	} },
}

function G.accountType(player)
	return player.getAccountType and player:getAccountType() or 0
end

function G.isGm(player)
	return G.accountType(player) >= GM
end

-- Comandos que a conta pode usar, no formato que vai para o cliente.
function G.catalog(player)
	local t = G.accountType(player)
	local out = {}
	for _, g in ipairs(G.COMMANDS) do
		local items = {}
		for _, c in ipairs(g.items) do
			if t >= c.min then
				items[#items + 1] = { id = c.id, cmd = c.cmd, label = c.label, help = c.help, confirm = c.confirm or nil, args = c.args }
			end
		end
		if #items > 0 then
			out[#out + 1] = { group = g.group, items = items }
		end
	end
	return out
end

-- Jogadores online para escolher nos campos (sem GMs invisíveis). Nome, nível, vocação.
function G.players(viewer)
	local list = {}
	for _, p in ipairs(Game.getPlayers()) do
		if p:getId() ~= viewer:getId() and not (p:isInGhostMode() and G.accountType(p) >= GM) then
			local voc = p:getVocation()
			list[#list + 1] = { n = p:getName(), l = p:getLevel(), v = voc and voc:getName() or "" }
		end
	end
	table.sort(list, function(a, b) return a.n:lower() < b.n:lower() end)
	return list
end

function G.state(player)
	local pos = player:getPosition()
	return { t = "state", ghost = player:isInGhostMode() and true or false, x = pos.x, y = pos.y, z = pos.z, online = #Game.getPlayers() }
end
