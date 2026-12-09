-- Gerivia: tutorial guiado (primeiros passos) para personagens novos.
-- Lista de passos e regras puras. O que detecta cada passo, paga e mostra as janelas fica em
-- data/scripts/gerivia/tutorial.lua.
--
-- Os passos podem ser cumpridos em qualquer ordem; a janela sempre mostra o primeiro que falta.
-- Cada passo dá um pouco de gold no banco; ao terminar todos, a CONTA ganha um boost (uma vez por conta).

Gerivia = Gerivia or {}
Gerivia.Tutorial = Gerivia.Tutorial or {}
local Tu = Gerivia.Tutorial

Tu.Config = {
	enabled = true,
	maxLevelToStart = 30, -- personagens acima disso, que já existiam antes do tutorial, não recebem
	killsGoal = 10,
	checkSeconds = 10, -- de quanto em quanto tempo confere os passos de quem está no tutorial
	finalBoost = "xp_30", -- id de Gerivia.Boosts.Products (uma vez por conta)
	finalGold = 15000, -- 05/12/2026: era 2.000
	maxPublicGroupId = 1,
}

Tu.Steps = {
	{
		id = "menu",
		name = "Abrir o painel",
		text = "Quase tudo no Gerivia fica no menu no alto da tela. Abra qualquer opção dele, por exemplo Herói > Missões e prêmios (no celular, na aba Mais).",
		gold = 2000,
	},
	{
		id = "kills",
		name = "Primeira caçada",
		text = "Derrote %d criaturas. Ataque com um clique na criatura (ou na lista de batalha). O loot vai sozinho para a mochila.",
		gold = 3000,
	},
	{
		id = "claim",
		name = "Primeiro prêmio",
		text = "No painel Gerivia, abra Missões ou Tasks de caça e resgate um prêmio. A missão Presença já está cumprida: é só resgatar.",
		gold = 3000,
	},
	{
		id = "bot",
		name = "Ligar o bot",
		text = "No painel do bot, escolha uma poção ou magia de cura e toque em Ligar. O bot caça por você com o personagem online.",
		gold = 5000,
	},
	{
		id = "idle",
		name = "Primeira hunt idle",
		text = "No painel Gerivia, abra Hunts idle, escolha uma área e as horas. Você sai do jogo e o personagem caça sozinho. Ao voltar, chega o relatório com XP, gold e itens.",
		gold = 5000,
	},
}

function Tu.step(id)
	for i, s in ipairs(Tu.Steps) do
		if s.id == id then
			return s, i
		end
	end
	return nil
end

-- Texto do passo (com a meta de abates).
function Tu.text(s)
	if s.id == "kills" then
		return string.format(s.text, Tu.Config.killsGoal)
	end
	return s.text
end

-- done = { [id] = true }. Devolve o primeiro passo que falta (ou nil) e quantos já foram.
function Tu.current(done)
	local count = 0
	local first
	for _, s in ipairs(Tu.Steps) do
		if done[s.id] then
			count = count + 1
		elseif not first then
			first = s
		end
	end
	return first, count
end

function Tu.progressText(done)
	local _, count = Tu.current(done)
	return string.format("%d de %d", count, #Tu.Steps)
end
