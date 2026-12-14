-- Teste: luajit gerivia/tests/restart_notice_mock.lua (na pasta do gerivia-server)
-- O gerivia-deploy cria /tmp/gerivia-reiniciando antes de parar o Canary; o globalevent avisa todos
-- os clientes ({"t":"restart","why":"update"}, opcode 201) uma vez e apaga o arquivo.
local handlers = {}
function GlobalEvent(name) local g = { name = name } function g:interval(ms) self.ms = ms end
  function g:register() handlers[self.name] = self end return g end
local sent = {}
Gerivia = { BotHud = { send = function(p, m) sent[#sent + 1] = p.name .. ":" .. m.t .. ":" .. tostring(m.why) end } }
local players = { { name = "a" }, { name = "b" } }
Game = { getPlayers = function() return players end }
local logs = {}
logger = { info = function(fmt, ...) logs[#logs + 1] = fmt end }
dofile("data/scripts/gerivia/reconnect_notice.lua")
local ahead, shut = handlers.GeriviaRestartAhead, handlers.GeriviaReconnectNotice
assert(ahead and ahead.ms == 1000 and shut and shut.onShutdown, "registra os dois eventos")
local file = Gerivia.RestartNotice.file
os.remove(file)
ahead.onThink(1000)
assert(#sent == 0, "sem arquivo: nada")
local f = assert(io.open(file, "w")) f:write("update\n") f:close()
ahead.onThink(1000)
assert(#sent == 2 and sent[1] == "a:restart:update" and sent[2] == "b:restart:update", table.concat(sent, ","))
assert(io.open(file, "r") == nil, "apaga o arquivo")
ahead.onThink(1000)
assert(#sent == 2, "avisa uma vez")
local realTime = os.time
local now = realTime()
os.time = function() return now end
f = assert(io.open(file, "w")) f:close()
ahead.onThink(1000)
assert(#sent == 2, "arquivo de novo logo depois (não apagou): não repete")
now = now + 61
f = assert(io.open(file, "w")) f:write("$(rm -rf)\n") f:close()
ahead.onThink(1000)
assert(sent[3] == "a:restart:update", "motivo estranho vira update: " .. tostring(sent[3]))
now = now + 61
f = assert(io.open(file, "w")) f:close()
ahead.onThink(1000)
assert(sent[5] == "a:restart:update", "arquivo vazio: update")
Gerivia.BotHud.send = function() error("cliente sem OTClient") end
now = now + 61
f = assert(io.open(file, "w")) f:close()
ahead.onThink(1000)
assert(io.open(file, "r") == nil, "erro no envio não trava")
Gerivia.BotHud.send = function(p, m) sent[#sent + 1] = p.name .. ":" .. m.t .. ":" .. tostring(m.why) end
os.time = realTime
shut.onShutdown()
assert(sent[#sent] == "b:restart:nil", "onShutdown continua avisando")
print("ok: " .. #sent .. " avisos")
