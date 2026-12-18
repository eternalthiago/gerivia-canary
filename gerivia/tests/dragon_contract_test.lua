-- Contrato com o Gerivia Dragon (repositório gerivia-dragon, canary/data-dragon/scripts/dragon/bot.lua).
-- O Dragon roda este mesmo código e embrulha algumas funções do bot do Gerivia sem cópia. Se uma delas mudar de
-- nome, de tabela ou de parâmetros, o Dragon quebra sem erro no log. Este teste só lê o código (não carrega nada)
-- e falha antes disso: ao mudar algo daqui, ajuste também o bot.lua do Dragon.
-- Uso: luajit gerivia/tests/dragon_contract_test.lua [pasta data/scripts]
local root = arg[1] or "data/scripts"

local failures, checks = 0, 0
local function check(cond, msg)
	checks = checks + 1
	if not cond then
		failures = failures + 1
		print("FALHOU: " .. msg)
	end
end

local function read(path)
	local f = io.open(root .. "/" .. path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return s
end

local function plain(s)
	return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

-- arquivo, tabela global ligada ao nome local, e funções com os parâmetros que o Dragon usa
local CONTRACT = {
	{
		file = "gerivia/online_bot.lua",
		module = "local Bot = Gerivia.Bot",
		functions = {
			"function Bot.start(player, options)",
			"function Bot.stop(player, reason)",
			"function Bot.getSettings(player)",
			"function Bot.knownSpellWords(player)",
		},
	},
	{
		file = "gerivia/online_bot_presets.lua",
		module = "local Bot = Gerivia.Bot",
		functions = { "function Bot.preset(player, huntId)" },
	},
	{
		file = "gerivia/online_bot_hud.lua",
		module = "local Hud = Gerivia.BotHud",
		functions = { "function Hud.apply(player, key, value)" },
		-- chaves que o Dragon grava pelo Hud.apply (attackSpells vai como lista)
		contains = {
			'key == "healSpell"',
			'key == "healSpellAt"',
			'key == "attackSpells"',
			'key == "areaMinMonsters"',
			'key == "areaSpell"',
		},
	},
	{
		file = "gerivia/connection_guard.lua",
		module = "local Guard = Gerivia.ConnectionGuard",
		functions = { "function Guard.autoIdle(player)" },
	},
}

for _, c in ipairs(CONTRACT) do
	local src = read(c.file)
	check(src ~= nil, c.file .. ": arquivo não existe")
	if src then
		check(src:find(plain(c.module)) ~= nil, c.file .. ": falta '" .. c.module .. "'")
		for _, fn in ipairs(c.functions) do
			check(src:find(plain(fn)) ~= nil, c.file .. ": falta '" .. fn .. "' (o Dragon usa assim)")
		end
		for _, s in ipairs(c.contains or {}) do
			check(src:find(plain(s)) ~= nil, c.file .. ": Hud.apply não trata " .. s .. " (o Dragon grava essa chave)")
		end
	end
end

-- o Dragon desliga a hunt idle por Gerivia.Config.idle.enabled
local config = read("lib/gerivia_config.lua")
check(config ~= nil and config:find("idle = {%s*\n%s*enabled = ") ~= nil, "gerivia_config.lua: falta idle.enabled")

print(string.format("dragon_contract: %d verificações, %d falhas", checks, failures))
os.exit(failures == 0 and 0 or 1)
