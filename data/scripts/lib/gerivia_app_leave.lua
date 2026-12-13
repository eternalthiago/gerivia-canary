-- Gerivia: do bot direto para a hunt idle ou o treino offline pelo app (12/12/2026).
-- O personagem está no jogo com o bot ligado (muitas vezes sem cliente). Pelo app o jogador escolhe
-- "Trocar para hunt idle" ou "Trocar para treino offline": o bot desliga e o personagem sai do jogo
-- na hora, como no revezamento (sai mesmo com monstro atacando; com PZ de luta contra jogador, não).
--   hunt idle: idle_remote.lua (pedido do site em gerivia_idle_requests), que espera ele sair e parte;
--   treino:    app_remote.lua (pedido "train" em gerivia_bot_requests).

Gerivia = Gerivia or {}
Gerivia.AppLeave = Gerivia.AppLeave or { left = {} }
local A = Gerivia.AppLeave

-- Dá para tirar do jogo agora? Devolve ok, motivo.
function A.canLeave(player)
	local Bot = Gerivia.Bot
	local state = Bot and Bot.active and Bot.active[player:getId()]
	if not state or state.defense then
		return false, "O bot deste personagem está desligado."
	end
	if state.rotation then
		return false, "Este personagem está no revezamento. Use os botões do revezamento."
	end
	if player:isPzLocked() then
		return false, "O personagem lutou com outro jogador há pouco. Espere o PZ acabar e tente de novo."
	end
	return true
end

-- Desliga o bot e tira o personagem do jogo. kind = "idle" ou "training" (o cliente web não
-- reconecta e vai para o app). A saída é forçada: com cliente, remove(false) recusa em combate.
function A.leave(player, kind, reason)
	local ok, why = A.canLeave(player)
	if not ok then
		return false, why
	end
	Gerivia.Bot.stop(player, reason)
	if Gerivia.BotHud and Gerivia.BotHud.send and Gerivia.Training and Gerivia.Training.leaveNotice then
		pcall(Gerivia.BotHud.send, player, Gerivia.Training.leaveNotice(kind))
	end
	local pid = player:getId()
	A.left[player:getGuid()] = os.time()
	addEvent(function()
		local p = Player(pid)
		if p then
			p:remove()
		end
	end, 500)
	logger.info("[Gerivia] {} saiu do bot pelo app para {}", player:getName(), kind)
	return true
end

-- Saiu há pouco (o salvamento do logout pode não ter terminado): espere antes de carregar fora do jogo.
function A.justLeft(guid, seconds)
	local at = A.left[guid]
	if at and os.time() - at >= (seconds or 4) then
		A.left[guid] = nil
		return false
	end
	return at ~= nil
end
