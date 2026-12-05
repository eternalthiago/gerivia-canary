-- Gerivia: alarmes do bot (pedido do Thiago, 05/12/2026, comparação com ElfBot/MageBot).
-- O servidor guarda quais avisos tocam som, vibram e viram notificação (o cliente web faz o som,
-- a vibração e a notificação do navegador) e o que fazer quando aparece outro jogador
-- (playerNearAction: none, pause ou stop; a regra fica no Bot.tick). Fora do jogo os avisos
-- já vão para o Discord do jogador (site, /conta/avisos).

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

-- avisos que o jogador pode escolher (o servidor manda o "kind" junto com o texto)
Bot.ALARM_KINDS = {
	{ id = "death", label = "Morte" },
	{ id = "stop", label = "Bot desligou" },
	{ id = "low-health", label = "Vida baixa" },
	{ id = "low-supply", label = "Poucas poções" },
	{ id = "no-food", label = "Acabou a comida" },
	{ id = "no-rune", label = "Acabou a runa" },
	{ id = "low-capacity", label = "Capacidade baixa" },
	{ id = "player-near", label = "Jogador por perto" },
	{ id = "enemy", label = "Inimigo na tela (guerra)" },
	{ id = "route-blocked", label = "Rota bloqueada" },
	{ id = "cavebot", label = "Cavebot (cidade, reposição)" },
	{ id = "rune-maker", label = "Runemaker (sem runa em branco ou alma)" },
}

local function validKind(k)
	for _, a in ipairs(Bot.ALARM_KINDS) do
		if a.id == k then
			return true
		end
	end
	return false
end

Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.alarms = {
	keys = { playerNearAction = true, alarmKinds = true, alarmSound = true, alarmVibrate = true, alarmNotify = true },
	settings = function(player, s)
		return {
			playerNearAction = s.playerNearAction or "none",
			alarmKinds = Bot.split(s.alarmKinds),
			alarmSound = (tonumber(s.alarmSound) or 0) ~= 0,
			alarmVibrate = (tonumber(s.alarmVibrate) or 0) ~= 0,
			alarmNotify = (tonumber(s.alarmNotify) or 0) ~= 0,
		}
	end,
	options = function()
		return { alarmKindList = Bot.ALARM_KINDS, playerNearActions = { "none", "pause", "stop" } }
	end,
	apply = function(player, key, value)
		if key == "playerNearAction" then
			if value ~= "none" and value ~= "pause" and value ~= "stop" then
				return false, "Opção inválida."
			end
			Bot.set(player, key, value)
		elseif key == "alarmKinds" then
			if type(value) ~= "table" or #value > #Bot.ALARM_KINDS then
				return false, "Lista inválida."
			end
			local out = {}
			for _, k in ipairs(value) do
				if type(k) ~= "string" or not validKind(k) then
					return false, "Aviso desconhecido."
				end
				out[#out + 1] = k
			end
			Bot.set(player, key, table.concat(out, ";"))
		else
			if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
				return false, "Valor inválido."
			end
			Bot.set(player, key, (value == true or value == 1) and 1 or 0)
		end
		return true
	end,
}
