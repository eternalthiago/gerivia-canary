-- Teste: luajit gerivia/tests/idle_kick_notice_mock.lua (na pasta do gerivia-server)
local handler
function GlobalEvent() local g = {} function g:interval() end function g:register() handler = self end return g end
configKeys = { KICK_AFTER_MINUTES = 1 }; configManager = { getNumber = function() return 15 end }
local sent = {}
Gerivia = { BotHud = { send = function(p, m) sent[#sent + 1] = p.name .. ":" .. m.t end } }
local function P(id, name, idle, gm) return { id = id, name = name, idle = idle, getId = function(s) return s.id end,
  getIdleTime = function(s) return s.idle end, getGroup = function(s) return { getAccess = function() return gm end } end } end
local a, g, b = P(1, "parado", 0, false), P(2, "gm", 0, true), P(3, "ativo", 0, false)
local players = { a, g, b }
Game = { getPlayers = function() return players end }
dofile("data/scripts/gerivia/idle_kick_notice.lua")
local kick = 16 * 60000
local function run() handler.onThink(2000) end
a.idle = kick - 20000; g.idle = kick - 1000; b.idle = 30000; run()
assert(#sent == 0, "cedo demais: " .. table.concat(sent, ","))
a.idle = kick - 5000; run(); run()
assert(#sent == 1 and sent[1] == "parado:noreconnect", "avisa uma vez: " .. table.concat(sent, ","))
a.idle = 1000; run(); a.idle = kick - 3000; run()
assert(#sent == 2, "novo periodo parado avisa de novo")
players = { b }; run(); players = { a, g, b }; a.idle = kick - 2000; run()
assert(#sent == 3, "saiu e entrou: avisa de novo")
print("ok: " .. table.concat(sent, ", "))
