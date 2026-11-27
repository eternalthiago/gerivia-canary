-- Gerivia: avisa o cliente web que o servidor vai reiniciar (publicação, manutenção).
-- O cliente só abre a tela "Conexão perdida" e tenta entrar de novo a cada 30 s quando
-- recebe este aviso; saídas de propósito (hunt idle offline, personagem no mercado) não
-- mandam nada e por isso não reconectam. Canal: extended opcode do HUD do bot (201),
-- mensagem {"t":"restart"} (ver gerivia/docs/bot-hud-protocolo.md).

local notice = GlobalEvent("GeriviaReconnectNotice")

function notice.onShutdown()
	if not (Gerivia and Gerivia.BotHud and Gerivia.BotHud.send) then
		return true
	end
	for _, player in ipairs(Game.getPlayers()) do
		pcall(Gerivia.BotHud.send, player, { t = "restart" })
	end
	return true
end

notice:register()
