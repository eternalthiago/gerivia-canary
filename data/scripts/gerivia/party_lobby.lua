-- Sala de espera da hunt em party (16/12, Thiago: "estilo os lol e outros jogos em grupo").
-- O assistente do cliente mostra em cartões: quem está na party (com o visual, nível e se já está
-- pronto), os amigos da lista VIP online para convidar e os mercenários. Cada membro confere o bot
-- dele no assistente e dá "Pronto" (party_ready); o líder vê tudo ao vivo ({"t":"party_lobby"}).
-- Quem decide é o servidor: convite só para amigo da lista VIP da conta do líder, online e fora da party.
-- o Canary não carrega os scripts em ordem: a tabela pode nascer aqui (party_hunt.lua usa a mesma)
Gerivia.PartyHunt = Gerivia.PartyHunt or { groups = {}, invites = {}, byMember = {} }
local P = Gerivia.PartyHunt
local Lobby = Gerivia.PartyLobby or { invitedAt = {} }
Gerivia.PartyLobby = Lobby

local VOC = { [1] = "Sorcerer", [2] = "Druid", [3] = "Paladin", [4] = "Knight", [9] = "Monk" }

local function vocName(p)
	local v = p:getVocation()
	local base = v and v.getBaseId and v:getBaseId() or 0
	return VOC[base] or "Sem vocação"
end

local function look(p)
	local o = p:getOutfit() or {}
	return { t = o.lookType or 0, h = o.lookHead or 0, b = o.lookBody or 0, l = o.lookLegs or 0, f = o.lookFeet or 0, a = o.lookAddons or 0 }
end

local function allowed(p)
	local Access = Gerivia.PartyAccess
	return not Access or Access.allowed(p)
end

local function card(p, extra)
	local out = { guid = p:getGuid(), name = p:getName(), level = p:getLevel(), voc = vocName(p), look = look(p), vip = p:isVip() }
	for k, v in pairs(extra or {}) do
		out[k] = v
	end
	return out
end

-- Amigos da lista VIP da conta, online, fora da party (até 12).
function Lobby.friends(player)
	local out = {}
	local inParty = {}
	for _, m in ipairs(P.partyMembers(player) or { player }) do
		inParty[m:getGuid()] = true
	end
	local res = db.storeQuery(string.format("SELECT `player_id` FROM `account_viplist` WHERE `account_id` = %d LIMIT 100", player:getAccountId()))
	if res then
		repeat
			local guid = Result.getNumber(res, "player_id")
			local f = Player(guid)
			if f and not inParty[guid] and #out < 12 then
				out[#out + 1] = card(f, { allowed = allowed(f), busy = f:getParty() ~= nil })
			end
		until not Result.next(res)
		Result.free(res)
	end
	table.sort(out, function(a, b) return a.level > b.level end)
	return out
end

function Lobby.isFriend(player, guid)
	local res = db.storeQuery(string.format("SELECT 1 FROM `account_viplist` WHERE `account_id` = %d AND `player_id` = %d", player:getAccountId(), guid))
	if res then
		Result.free(res)
		return true
	end
	return false
end

function Lobby.message(player)
	local party = player:getParty()
	local leader = party and party:getLeader() or player
	local inv = P.invites[leader:getGuid()]
	local members = {}
	for _, m in ipairs(P.partyMembers(player) or { player }) do
		-- quem chamou já está pronto (o líder deu "Chamar a party" depois de conferir o bot)
		local ready = inv and (m:getGuid() == leader:getGuid() or inv.answers[m:getGuid()])
		members[#members + 1] = card(m, {
			leader = m:getGuid() == leader:getGuid() or nil,
			ready = ready == true or nil,
			declined = ready == false or nil,
			role = P.ROLE_NAMES[P.role(m)],
		})
	end
	local B = Gerivia.Bot
	return {
		t = "party_lobby",
		leader = leader:getGuid(),
		isLeader = leader:getGuid() == player:getGuid(),
		members = members,
		friends = Lobby.friends(player),
		mercs = B and (tonumber(B.getSettings(player).mercs) or 0) ~= 0 or false,
		calling = inv ~= nil,
		started = P.groups[leader:getGuid()] ~= nil,
	}
end

function Lobby.send(player)
	local Hud = Gerivia.BotHud
	return Hud and Hud.send and Hud.send(player, Lobby.message(player))
end

-- Atualiza a sala de todos da party (quem está com o HUD).
function Lobby.push(leaderGuid)
	local leader = Player(leaderGuid)
	if not leader then
		return
	end
	for _, m in ipairs(P.partyMembers(leader) or { leader }) do
		Lobby.send(m)
	end
end

-- Líder convida um amigo da lista VIP: entra na party pelo convite (janela no jogo do amigo).
Lobby.INVITE_COOLDOWN = 30

function Lobby.invite(leader, guid)
	guid = tonumber(guid)
	local friend = guid and Player(guid)
	if not friend or not Lobby.isFriend(leader, guid) then
		return false, "Esse amigo não está online."
	end
	if not allowed(leader) or not allowed(friend) then
		return false, friend:getName() .. " ainda não pode entrar em hunt em party."
	end
	if P.invites[leader:getGuid()] or P.groups[leader:getGuid()] then
		return false, "A party já foi chamada para a hunt."
	end
	local key = leader:getGuid() .. ":" .. guid
	local last = Lobby.invitedAt[key]
	if last and os.time() - last < Lobby.INVITE_COOLDOWN then
		return false, "Convite já enviado para " .. friend:getName() .. ". Espere a resposta."
	end
	local party = leader:getParty()
	if party and party:getLeader():getGuid() ~= leader:getGuid() then
		return false, "Só o líder da party convida."
	end
	if friend:getParty() then
		return false, friend:getName() .. " já está em outra party."
	end
	if not party then
		party = Party(leader)
		if not party then
			return false, "Não deu para criar a party."
		end
	end
	party:addInvite(friend)
	Lobby.invitedAt[key] = os.time()
	local leaderGuid = leader:getGuid()
	local w = ModalWindow({ title = "Hunt em party", message = string.format("%s chamou você para a party de uma hunt em party.\nEntrar na party?", leader:getName()) })
	w:addButton("Entrar", function(p)
		local l = Player(leaderGuid)
		local pt = l and l:getParty()
		if not pt or p:getParty() then
			p:sendCancelMessage("O convite terminou.")
			return
		end
		pt:addMember(p)
		Lobby.push(leaderGuid)
	end)
	w:addButton("Agora não", function(p)
		Lobby.invitedAt[key] = nil
		local l = Player(leaderGuid)
		local pt = l and l:getParty()
		if pt and pt.removeInvite then
			pcall(function() pt:removeInvite(p) end)
		end
		if l then
			l:sendTextMessage(MESSAGE_EVENT_ADVANCE, p:getName() .. " não entrou na party agora.")
		end
	end)
	w:setDefaultEnterButton(1)
	w:setDefaultEscapeButton(2)
	w:sendToPlayer(friend)
	leader:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Convite enviado para " .. friend:getName() .. ".")
	return true
end

-- Ações do HUD (online_bot_hud.lua): lobby, lobby_invite, lobby_mercs.
function Lobby.handle(player, msg)
	local a = msg.a
	if a == "lobby_invite" then
		local ok, err = Lobby.invite(player, msg.guid)
		Lobby.send(player)
		return ok, err
	elseif a == "lobby_mercs" then
		if not player:isVip() then
			return false, "Mercenários são VIP."
		end
		local B = Gerivia.Bot
		local on = msg.v == true or msg.v == 1
		B.set(player, "mercs", on and 1 or 0)
		Lobby.send(player)
		return true
	end
	Lobby.send(player)
	return true
end

