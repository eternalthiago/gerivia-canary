-- Gerivia: tutores da equipe (grupo 2) online sem cliente, com respostas pelo MCP do site.
--   * Ficam no templo da cidade configurada (Gerivia.Config.tutors.town), entram pelo caminho do
--     revezamento (Game.loginBotCharacter) e não caem por ping nem por ficar parados.
--   * Quem entra no jogo perto do templo recebe boas-vindas de um tutor (uma vez a cada X horas).
--   * Mensagem privada para o tutor: o C++ (Game::playerSpeakTo) grava em gerivia_tutor_messages.
--     Canal Help: help.lua grava também (channel = 'help').
--   * O site grava a resposta em gerivia_tutor_replies; aqui ela vai para o jogador (privado),
--     para o canal Help ou é dita em voz alta (say), e volta com status.
Gerivia = Gerivia or {}
local T = Gerivia.Tutors or {}
Gerivia.Tutors = T

T.welcomed = T.welcomed or {} -- guid -> os.time() da última boas-vindas
T.CHANNEL_HELP = 7

local function cfg()
	return (Gerivia.Config and Gerivia.Config.tutors) or {}
end

local function now()
	return os.time()
end

-- Texto de fora vira uma linha só, sem caracteres de controle, até maxText.
function T.cleanText(text)
	if type(text) ~= "string" then
		return ""
	end
	local s = text:gsub("[%c]", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	local max = cfg().maxText or 255
	if #s > max then
		s = s:sub(1, max)
	end
	return s
end

function T.welcomeText(name)
	return string.format("Bem-vindo ao Gerivia, %s! Qualquer dúvida, me chame no privado. (Questions? Send me a private message.)", name)
end

-- Personagens do grupo Tutor (ids), pelo banco.
function T.tutorIds()
	local ids = {}
	local r = db.storeQuery("SELECT `id` FROM `players` WHERE `group_id` = 2 AND `deletion` = 0 ORDER BY `id`")
	if r then
		repeat
			ids[#ids + 1] = Result.getNumber(r, "id")
		until not Result.next(r)
		Result.free(r)
	end
	return ids
end

function T.isTutor(player)
	local g = player and player:getGroup()
	return g and g:getId() == 2 or false
end

function T.townTemple()
	local name = cfg().town or "Thais"
	local town = Town(name)
	return town and town:getTemplePosition() or nil
end

-- true quando a posição está no raio das boas-vindas do templo.
function T.nearTemple(pos, temple, radius)
	if not pos or not temple then
		return false
	end
	radius = radius or cfg().welcomeRadius or 8
	return pos.z == temple.z and math.abs(pos.x - temple.x) <= radius and math.abs(pos.y - temple.y) <= radius
end

-- Pode dar boas-vindas a este guid agora? Marca a hora quando sim.
function T.shouldWelcome(guid, t)
	t = t or now()
	local every = (cfg().welcomeEveryHours or 12) * 3600
	local last = T.welcomed[guid]
	if last and t - last < every then
		return false
	end
	T.welcomed[guid] = t
	return true
end

function T.onlineTutors()
	local out = {}
	for _, id in ipairs(T.tutorIds()) do
		local p = Player(id)
		if p then
			out[#out + 1] = p
		end
	end
	return out
end

-- Põe no mundo os tutores que não estão e os mantém ativos (sem kick por ficar parado).
function T.keepOnline()
	local temple = T.townTemple()
	for i, id in ipairs(T.tutorIds()) do
		local p = Player(id)
		if not p and Game.loginBotCharacter then
			local err
			p, err = Game.loginBotCharacter(id)
			if not p then
				logger.warn("[Gerivia] tutor {} não entrou: {}", id, tostring(err))
			elseif temple then
				local spot = Position(temple.x + (i % 2 == 1 and -2 or 2), temple.y + math.floor((i - 1) / 2), temple.z)
				local free = p.getClosestFreePosition and p:getClosestFreePosition(spot, 2) or spot
				if free and free.x and free.x ~= 0 then
					p:teleportTo(free)
				end
			end
		end
		if p and p.resetIdleTime then
			p:resetIdleTime()
		end
	end
end

-- Boas-vindas de quem entra perto do templo (chamado no onLogin, com atraso).
function T.welcome(playerId)
	local player = Player(playerId)
	if not player or T.isTutor(player) or player:getIp() == 0 then
		return false
	end
	local temple = T.townTemple()
	if not T.nearTemple(player:getPosition(), temple) then
		return false
	end
	local speaker
	for _, t in ipairs(T.onlineTutors()) do
		if T.nearTemple(t:getPosition(), temple) then
			speaker = t
			break
		end
	end
	if not speaker or not T.shouldWelcome(player:getGuid()) then
		return false
	end
	speaker:say(T.welcomeText(player:getName()), TALKTYPE_SAY)
	return true
end

local function finish(id, status, message)
	db.query(string.format("UPDATE `gerivia_tutor_replies` SET `status` = %s, `message` = %s, `done_at` = %d WHERE `id` = %d", db.escapeString(status), db.escapeString(message), now(), id))
end

-- Aplica uma resposta. Devolve status, mensagem.
function T.deliver(row)
	local text = T.cleanText(row.text)
	if text == "" then
		return "failed", "texto vazio"
	end
	local tutor = Player(row.tutorId)
	if not tutor or not T.isTutor(tutor) then
		return "failed", "tutor não está no jogo"
	end
	if row.channel == "help" then
		sendChannelMessage(T.CHANNEL_HELP, TALKTYPE_CHANNEL_O, tutor:getName() .. ": " .. text)
		return "done", "enviada no canal Help"
	end
	if row.channel == "say" then
		tutor:say(text, TALKTYPE_SAY)
		return "done", "dita no templo"
	end
	local target = Player(row.playerId)
	if not target then
		return "failed", "jogador não está online"
	end
	target:sendPrivateMessage(tutor, text, TALKTYPE_PRIVATE_FROM)
	return "done", "enviada no privado de " .. target:getName()
end

function T.applyReplies()
	local r = db.storeQuery("SELECT `id`, `tutor_id`, `player_id`, `channel`, `text` FROM `gerivia_tutor_replies` WHERE `status` = 'pending' ORDER BY `id` LIMIT 20")
	if not r then
		return 0
	end
	local rows = {}
	repeat
		rows[#rows + 1] = {
			id = Result.getNumber(r, "id"),
			tutorId = Result.getNumber(r, "tutor_id"),
			playerId = Result.getNumber(r, "player_id"),
			channel = Result.getString(r, "channel"),
			text = Result.getString(r, "text"),
		}
	until not Result.next(r)
	Result.free(r)
	for _, row in ipairs(rows) do
		local ok, status, message = pcall(T.deliver, row)
		if not ok then
			status, message = "failed", "erro ao enviar"
			logger.error("[Gerivia] tutor resposta {}: {}", row.id, tostring(status))
		end
		finish(row.id, status, message)
	end
	return #rows
end

T.lastCleanup = T.lastCleanup or 0
function T.cleanup(t)
	t = t or now()
	if t - T.lastCleanup < 3600 then
		return false
	end
	T.lastCleanup = t
	local before = t - (cfg().keepDays or 30) * 86400
	db.asyncQuery(string.format("DELETE FROM `gerivia_tutor_messages` WHERE `created_at` < %d", before))
	db.asyncQuery(string.format("DELETE FROM `gerivia_tutor_replies` WHERE `created_at` < %d", before))
	return true
end

function T.tick()
	if cfg().enabled == false then
		return
	end
	T.keepOnline()
	T.applyReplies()
	T.cleanup()
end

return T
