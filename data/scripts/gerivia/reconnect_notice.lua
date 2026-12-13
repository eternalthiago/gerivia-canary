-- Gerivia: avisa o cliente web que o servidor vai reiniciar (publicação, manutenção).
-- Canal: extended opcode do HUD do bot (201), mensagem {"t":"restart"} (ver gerivia/docs/bot-hud-protocolo.md).
-- O cliente que recebe o aviso mostra "Servidor sendo atualizado, reconectando..." e tenta entrar de novo
-- sozinho a cada poucos segundos até o servidor voltar; saídas de propósito (hunt idle offline, mercado,
-- login em outro aparelho) não mandam isto e por isso não reconectam.
--
-- Dois momentos:
-- 1) Antes de parar: o gerivia-deploy cria o arquivo RESTART_FILE dentro do container (docker exec) e
--    espera alguns segundos antes do SIGUSR1/docker stop. Este globalevent vê o arquivo em até 1 s, manda
--    {"t":"restart","why":"update"} para todos e apaga o arquivo. É o aviso que chega de verdade.
-- 2) onShutdown: o Canary tira os jogadores no mesmo tick, então essa mensagem quase sempre se perde;
--    fica só como reforço para reinícios que não passam pelo gerivia-deploy.

local RESTART_FILE = "/tmp/gerivia-reiniciando"
local CHECK_MS = 1000
local RESEND_AFTER_S = 60 -- se o arquivo não puder ser apagado, não repete o aviso a cada segundo
local lastSentAt = 0

local function sendAll(msg)
	if not (Gerivia and Gerivia.BotHud and Gerivia.BotHud.send) then
		return 0
	end
	local n = 0
	for _, player in ipairs(Game.getPlayers()) do
		if pcall(Gerivia.BotHud.send, player, msg) then
			n = n + 1
		end
	end
	return n
end

-- lê e apaga o pedido de aviso; devolve o motivo ("update" por padrão) ou nil se não há pedido
local function takeRequest()
	local f = io.open(RESTART_FILE, "r")
	if not f then
		return nil
	end
	local why = (f:read("*l") or ""):match("^%s*(%a+)") or "update"
	f:close()
	os.remove(RESTART_FILE)
	if why ~= "update" and why ~= "restart" then
		why = "update"
	end
	return why
end

local ahead = GlobalEvent("GeriviaRestartAhead")

function ahead.onThink(interval)
	local why = takeRequest()
	if why and os.time() - lastSentAt >= RESEND_AFTER_S then
		lastSentAt = os.time()
		local n = sendAll({ t = "restart", why = why })
		if logger then
			logger.info("[Gerivia] aviso de reinicio ({}) enviado para {} jogador(es)", why, n)
		end
	end
	return true
end

ahead:interval(CHECK_MS)
ahead:register()

local notice = GlobalEvent("GeriviaReconnectNotice")

function notice.onShutdown()
	sendAll({ t = "restart" })
	return true
end

notice:register()

-- para os testes
Gerivia = Gerivia or {}
Gerivia.RestartNotice = { file = RESTART_FILE, take = takeRequest }
