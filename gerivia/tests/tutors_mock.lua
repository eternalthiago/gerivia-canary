-- Tutores da equipe: boas-vindas no templo, respostas pelo MCP e limpeza do texto.
-- Uso: luajit gerivia/tests/tutors_mock.lua data/scripts
local root = arg[1] or 'data/scripts'
logger = { info = function() end, error = function() end, warn = function() end }
TALKTYPE_SAY, TALKTYPE_PRIVATE_FROM, TALKTYPE_CHANNEL_O = 1, 4, 8
Gerivia = { Config = { tutors = { enabled = true, town = 'Thais', welcomeRadius = 8, welcomeEveryHours = 12, keepDays = 30, maxText = 255 } } }
dofile(root .. '/lib/gerivia_tutors.lua')
local T = Gerivia.Tutors
local checks = 0
local function check(v, m) checks = checks + 1; assert(v, m) end

-- mundo falso
local temple = { x = 100, y = 100, z = 7 }
function Position(x, y, z) return { x = x, y = y, z = z } end
function Town(name) return name == 'Thais' and { getTemplePosition = function() return temple end } or nil end
local players, said, pms, channel = {}, {}, {}, {}
local function mk(id, name, group, pos, ip)
	local p = { id = id, name = name, pos = pos, group = group, ip = ip or 1 }
	function p:getId() return self.id end
	function p:getGuid() return self.id end
	function p:getName() return self.name end
	function p:getPosition() return self.pos end
	function p:getIp() return self.ip end
	function p:getGroup() return { getId = function() return group end } end
	function p:say(text) said[#said + 1] = { by = self.name, text = text } end
	function p:sendPrivateMessage(from, text) pms[#pms + 1] = { to = self.name, from = from:getName(), text = text } end
	function p:resetIdleTime() self.idleReset = true end
	function p:teleportTo(pos) self.pos = pos end
	function p:getClosestFreePosition(pos) return pos end
	players[id] = p
	return p
end
function Player(id) return players[id] end
function sendChannelMessage(ch, _, text) channel[#channel + 1] = { ch = ch, text = text } end

-- banco falso
local tutorRows, replyRows, queries = { { id = 900 } }, {}, {}
local cur, curRows
db = {
	escapeString = function(v) return "'" .. tostring(v):gsub("'", "''") .. "'" end,
	query = function(q) queries[#queries + 1] = q return true end,
	asyncQuery = function(q) queries[#queries + 1] = q return true end,
	storeQuery = function(q)
		curRows = q:find('gerivia_tutor_replies', 1, true) and replyRows or tutorRows
		cur = 1
		return #curRows > 0 and 1 or false
	end,
}
Result = { getNumber = function(_, k) return curRows[cur][k] end, getString = function(_, k) return curRows[cur][k] end,
	next = function() cur = cur + 1 return curRows[cur] ~= nil end, free = function() end }

-- entra sem cliente e vai para perto do templo
local logged = 0
Game = { loginBotCharacter = function(id) logged = logged + 1 return mk(id, 'Tutor Gerivia', 2, { x = 0, y = 0, z = 0 }, 0) end }
T.keepOnline()
local tutor = players[900]
check(logged == 1 and tutor, 'tutor entra sem cliente')
check(T.nearTemple(tutor:getPosition(), temple), 'tutor fica no templo')
check(tutor.idleReset, 'tutor não cai por ficar parado')
T.keepOnline()
check(logged == 1, 'já online não entra de novo')

-- boas-vindas
local ana = mk(1, 'Ana', 1, { x = 103, y = 98, z = 7 })
check(T.welcome(1) == true and #said == 1, 'quem entra no templo ganha boas-vindas')
check(said[1].text:find('Ana', 1, true) and said[1].text:find('privado', 1, true), 'texto com o nome e o aviso do privado')
check(T.welcome(1) == false and #said == 1, 'não repete logo depois')
mk(2, 'Longe', 1, { x = 150, y = 100, z = 7 })
check(T.welcome(2) == false, 'longe do templo não')
mk(3, 'Andar', 1, { x = 100, y = 100, z = 6 })
check(T.welcome(3) == false, 'outro andar não')
mk(4, 'Bot', 1, { x = 100, y = 100, z = 7 }, 0)
check(T.welcome(4) == false, 'personagem sem cliente não')
check(T.welcome(900) == false, 'tutor não dá boas-vindas a si mesmo')
T.welcomed[1] = os.time() - 13 * 3600
check(T.welcome(1) == true, 'depois do intervalo dá de novo')

-- respostas
replyRows = {
	{ id = 1, tutor_id = 900, player_id = 1, channel = 'pm', text = 'Oi Ana!\nAbra o menu Caçar.' },
	{ id = 2, tutor_id = 900, player_id = 77, channel = 'pm', text = 'saiu' },
	{ id = 3, tutor_id = 900, player_id = 0, channel = 'help', text = 'Use o menu Bot.' },
	{ id = 4, tutor_id = 555, player_id = 1, channel = 'pm', text = 'tutor errado' },
	{ id = 5, tutor_id = 900, player_id = 0, channel = 'say', text = '   ' },
}
queries = {}
check(T.applyReplies() == 5, 'aplica as pendentes')
check(#pms == 1 and pms[1].to == 'Ana' and pms[1].from == 'Tutor Gerivia', 'privado chega do tutor')
check(pms[1].text == 'Oi Ana! Abra o menu Caçar.', 'quebra de linha vira espaço')
check(#channel == 1 and channel[1].ch == 7 and channel[1].text:find('^Tutor Gerivia: '), 'Help com o nome do tutor')
local function statusOf(id) for _, q in ipairs(queries) do if q:find('WHERE `id` = ' .. id .. '$') then return q end end end
check(statusOf(1):find("'done'"), 'pm done')
check(statusOf(2):find("'failed'") and statusOf(2):find('não está online'), 'jogador offline falha')
check(statusOf(4):find("'failed'") and statusOf(4):find('tutor'), 'tutor inexistente falha')
check(statusOf(5):find("'failed'") and statusOf(5):find('vazio'), 'texto vazio falha')

check(#T.cleanText(string.rep('a', 400)) == 255, 'texto cortado em 255')
check(T.cleanText(nil) == '', 'nil vira vazio')

-- limpeza a cada hora
queries = {}
T.lastCleanup = 0
check(T.cleanup(10 ^ 9) and #queries == 2 and queries[1]:find('created_at` < ' .. (10 ^ 9 - 30 * 86400), 1, true), 'apaga o que tem mais de 30 dias')
check(not T.cleanup(10 ^ 9 + 60), 'não limpa de novo antes de 1 h')

-- desligado não faz nada
Gerivia.Config.tutors.enabled = false
logged = 0; players[900] = nil
T.tick()
check(logged == 0, 'desligado não coloca tutor')
print(checks .. ' verificações dos tutores passaram')
