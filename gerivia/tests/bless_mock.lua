-- Teste da compra de bless pelo HUD/painel (lib/gerivia_bless.lua) com o Blessings do Canary de verdade
-- (data/libs/systems/blessing.lua) e o Player.removeMoneyBank de verdade (data/libs/functions/player.lua).
-- Uso: luajit gerivia/tests/bless_mock.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
local libs = root .. "/../libs"

local fails, checks = 0, 0
local function check(c, m)
	checks = checks + 1
	if not c then
		fails = fails + 1
		print("FALHOU: " .. m)
	end
end

-- API do Canary que o blessing.lua usa ---------------------------------------------------------
configKeys = { ADVENTURERSBLESSING_LEVEL = 1, SKULLED_DEATH_LOSE_STORE_ITEM = 2, BUY_BLESS_COMMAND_FEE = 3 }
local fee = 0
configManager = {
	getNumber = function(k) return k == configKeys.BUY_BLESS_COMMAND_FEE and fee or 21 end,
	getBoolean = function() return false end,
}
local retro = true
function IsRetroPVP() return retro end
logger = { debug = function() end, info = function() end, error = function() end }
local counters = {}
metrics = { addCounter = function(name, v) counters[#counters + 1] = v end }
TILESTATE_PROTECTIONZONE = 1
CONDITION_INFIGHT, CONDITIONID_DEFAULT = 1, 0
CONST_ME_POFF, CONST_ME_HOLYAREA = 1, 2
MESSAGE_TRADE = 1
local pzTile = false
function Tile() return { hasFlag = function(_, f) return f == TILESTATE_PROTECTIONZONE and pzTile end } end
Bank = {
	debit = function(p, amount)
		if p.bank < amount then return false end
		p.bank = p.bank - amount
		return true
	end,
}
Player = {}

-- funções de verdade, tiradas dos arquivos do Canary
local function realFunction(path, header)
	local f = assert(io.open(path, "r"))
	local s = f:read("*a")
	f:close()
	local a = assert(s:find(header, 1, true), header)
	local b = assert(s:find("\nend\n", a, true), header)
	assert(loadstring(s:sub(a, b + 4)))()
end
realFunction(libs .. "/functions/functions.lua", "function FormatNumber(")
realFunction(libs .. "/functions/player.lua", "function Player.removeMoneyBank(")
dofile(libs .. "/systems/blessing.lua")

Gerivia = {}
dofile(root .. "/lib/gerivia_bless.lua")
local B = Gerivia.Bless

local function newPlayer(o)
	local p = setmetatable({ level = o.level or 100, money = o.money or 0, bank = o.bank or 0, blessed = {}, msgs = {},
		pz = o.pz or false, fight = o.fight or false }, { __index = Player })
	function p:getLevel() return self.level end
	function p:getName() return "Teste" end
	function p:getPosition() return { sendMagicEffect = function() end } end
	function p:hasBlessing(id) return (self.blessed[id] or 0) > 0 end
	function p:addBlessing(id, n) self.blessed[id] = (self.blessed[id] or 0) + n end
	function p:getMoney() return self.money end
	function p:removeMoney(n) self.money = self.money - n return true end
	function p:getBankBalance() return self.bank end
	function p:setBankBalance(v) self.bank = v end
	function p:isPzLocked() return self.pz end
	function p:getCondition(t) if t == CONDITION_INFIGHT and self.fight then return {} end return nil end
	function p:sendCancelMessage(m) self.msgs[#self.msgs + 1] = m end
	function p:sendTextMessage(_, m) self.msgs[#self.msgs + 1] = m end
	return p
end

-- nível 100, retro-pvp (sem Twist of Fate): 5 bless normais (200*80) e 2 enhanced (260*80)
local full = 5 * 16000 + 2 * 20800
do
	local p = newPlayer({ bank = full })
	local q = B.quote(p)
	check(q and q.missing == 7 and q.cost == full, "preço de todas igual ao do Canary")
	local ok, text = B.buy(p)
	check(ok and text == B.TEXT.bought, "comprou: avisa que comprou")
	check(p.bank == 0 and B.quote(p).missing == 0, "comprou: tirou do banco e deu as 7 bless")
	local ok2, text2 = B.buy(p)
	check(ok2 and text2 == B.TEXT.already and p.bank == 0, "já tem todas: avisa e não cobra")
end

-- dinheiro: mochila + banco somam; falta = quanto falta
do
	local p = newPlayer({ money = 1000, bank = full - 1000 })
	local ok = B.buy(p)
	check(ok and p.money == 0 and p.bank == 0 and B.quote(p).missing == 0, "paga com mochila e banco juntos")
	local poor = newPlayer({ money = 100, bank = 900 })
	local ok2, text2 = B.buy(poor)
	check(not ok2 and text2 == string.format(B.TEXT.money, full - 1000, full), "sem dinheiro: diz quanto falta e o preço")
	check(poor.money == 100 and poor.bank == 900 and B.quote(poor).missing == 7, "sem dinheiro: não cobra nada")
end

-- combate: fora da área protegida recusa com o motivo; dentro dela compra
do
	local p = newPlayer({ bank = full, fight = true })
	local ok, text = B.buy(p)
	check(not ok and text == B.TEXT.battle and p.bank == full, "em combate: avisa o motivo e não cobra")
	p.fight, p.pz = false, true
	ok, text = B.buy(p)
	check(not ok and text == B.TEXT.battle, "com PZ travado: avisa o motivo")
	pzTile = true
	ok, text = B.buy(p)
	check(ok and text == B.TEXT.bought and p.bank == 0, "em área protegida compra mesmo com PZ travado")
	pzTile = false
end

-- parte das bless já compradas: só cobra as que faltam
do
	local p = newPlayer({ bank = full })
	p:addBlessing(2, 1)
	p:addBlessing(7, 1)
	local q = B.quote(p)
	check(q.missing == 5 and q.cost == full - 16000 - 20800, "só as que faltam entram no preço")
	B.buy(p)
	check(p.bank == 16000 + 20800 and B.quote(p).missing == 0, "cobra só as que faltam")
end

-- taxa do comando (BUY_BLESS_COMMAND_FEE) com valor quebrado: arredonda para cima ao conferir
do
	fee = 7
	local p = newPlayer({ level = 31, bank = 0 })
	local cost = B.quote(p).cost
	p.bank = math.floor(cost)
	check(cost ~= math.floor(cost), "taxa de 7% no nível 31 dá valor quebrado")
	local ok, text = B.buy(p)
	check(not ok and text:find("Faltam 1 gp", 1, true), "taxa quebrada: confere com o valor arredondado para cima")
	p.bank = math.ceil(cost)
	check(B.buy(p) and B.quote(p).missing == 0, "taxa quebrada: com o valor arredondado compra")
	fee = 0
end

-- servidor sem Blessings: avisa que está indisponível
do
	local saved = Blessings
	Blessings = nil
	local ok, text = B.buy(newPlayer({ bank = full }))
	check(not ok and text == B.TEXT.unavailable, "sem Blessings: indisponível")
	Blessings = saved
end

-- com Twist of Fate (mundo não retro): o preço inclui a de PvP, como o BuyAllBlesses cobra
do
	retro = false
	dofile(libs .. "/systems/blessing.lua")
	local p = newPlayer({ bank = 10 ^ 7 })
	local q = B.quote(p)
	check(q.missing == 8 and q.cost == full + Blessings.getPvpBlessingCost(100, true), "com Twist of Fate: preço inclui a de PvP")
	retro = true
end

print(string.format("%d/%d verificações da bless passaram", checks - fails, checks))
os.exit(fails == 0 and 0 or 1)
