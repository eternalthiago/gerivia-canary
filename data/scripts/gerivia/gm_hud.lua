-- Gerivia: HUD de GM no cliente (opcode 207, 14/12/2026). Regras e lista em lib/gerivia_gm.lua.
-- Só conta de GM (tipo >= gamemaster) recebe algo; mensagem de outra conta é ignorada.
-- Formato das mensagens: gerivia/docs/gm-hud-protocolo.md

local G = Gerivia.GmHud
local rate = {}

local function cfg()
	return Gerivia.Config.gmHud
end

function G.send(player, msg)
	if not cfg().enabled or not player.sendExtendedOpcode then
		return false
	end
	return player:sendExtendedOpcode(cfg().opcode, Gerivia.toJson(msg))
end

local function allowed(player)
	local id, second = player:getId(), os.time()
	local r = rate[id]
	if not r or r.second ~= second then
		r = { second = second, count = 0 }
		rate[id] = r
	end
	r.count = r.count + 1
	return r.count <= cfg().maxMessagesPerSecond
end

-- Mensagens do cliente: hello (pede a lista), players (jogadores online), state (invisível e posição).
function G.handle(player, buffer)
	if not cfg().enabled or not G.isGm(player) or not allowed(player) then
		return
	end
	local msg = Gerivia.fromJson(buffer)
	if type(msg) ~= "table" or type(msg.a) ~= "string" then
		return
	end
	if msg.a == "hello" then
		G.send(player, { t = "catalog", v = G.PROTOCOL_VERSION, groups = G.catalog(player) })
		G.send(player, G.state(player))
	elseif msg.a == "players" then
		G.send(player, { t = "players", list = G.players(player) })
	elseif msg.a == "state" then
		G.send(player, G.state(player))
	end
end

local opcodeEvent = CreatureEvent("GeriviaGmHud")
function opcodeEvent.onExtendedOpcode(player, opcode, buffer)
	if opcode == cfg().opcode then
		G.handle(player, buffer)
	end
end
opcodeEvent:register()

local login = CreatureEvent("GeriviaGmHudLogin")
function login.onLogin(player)
	if G.isGm(player) then
		player:registerEvent("GeriviaGmHud")
		G.send(player, { t = "hello", v = G.PROTOCOL_VERSION })
	end
	return true
end
login:register()

local logout = CreatureEvent("GeriviaGmHudLogout")
function logout.onLogout(player)
	rate[player:getId()] = nil
	return true
end
logout:register()
