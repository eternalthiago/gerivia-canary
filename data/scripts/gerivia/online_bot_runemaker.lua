-- Gerivia: runemaker no treino de mana (pedido do Thiago, 05/12/2026, comparação com ElfBot/MageBot).
-- Quando a magia do treino é de fazer runa (ex.: adori gran mort), o bot confere a runa em branco
-- e a alma antes de lançar. Sem runa em branco e com runeBlankAuto ligado, faz a runa em branco
-- (adori blank) primeiro. Sem nada disso, avisa uma vez e espera (não gasta mana à toa).

Gerivia = Gerivia or {}
Gerivia.Bot = Gerivia.Bot or { active = {} }
local Bot = Gerivia.Bot

local BLANK_RUNE = 3147
local BLANK_WORDS = "adori blank"

-- magia de conjurar runa: grupo "support" e palavras "ad..." (adori, adevo, adana, adura, adito, adeta)
function Bot.isRuneSpell(words)
	return type(words) == "string" and words:sub(1, 2) == "ad" and words ~= BLANK_WORDS
end

local function soulOf(words)
	local sp = Spell(words)
	local ok, n = pcall(function()
		return sp and sp:soul() or 0
	end)
	return ok and tonumber(n) or 0
end

local function soul(player)
	return player.getSoul and player:getSoul() or 100
end

-- devolve as palavras a lançar agora (a runa, a runa em branco) ou nil para esperar
function Bot.runeMakerWords(player, state, s)
	local words = s.trainSpell
	if not Bot.isRuneSpell(words) then
		return words
	end
	if soul(player) < soulOf(words) then
		Bot.alert(player, "rune-maker", "Runemaker: falta alma para " .. words .. ". Descanse para recuperar.", state)
		return nil
	end
	if player:getItemCount(BLANK_RUNE) > 0 then
		return words
	end
	if (tonumber(s.runeBlankAuto) or 0) ~= 0 and Bot.canUseSpell(player, BLANK_WORDS) and soul(player) >= soulOf(BLANK_WORDS) + soulOf(words) then
		return BLANK_WORDS
	end
	Bot.alert(player, "rune-maker", "Runemaker: acabaram as runas em branco.", state)
	return nil
end

Gerivia.BotHud = Gerivia.BotHud or { clients = {}, rate = {}, rotationOpen = {} }
Gerivia.BotHud.extra = Gerivia.BotHud.extra or {}
Gerivia.BotHud.extra.runemaker = {
	keys = { runeBlankAuto = true },
	settings = function(player, s)
		return {
			runeBlankAuto = (tonumber(s.runeBlankAuto) or 0) ~= 0,
			blankRunes = player:getItemCount(BLANK_RUNE),
			soul = soul(player),
			trainIsRune = Bot.isRuneSpell(s.trainSpell),
		}
	end,
	apply = function(player, key, value)
		if value ~= true and value ~= false and value ~= 0 and value ~= 1 then
			return false, "Valor inválido."
		end
		Bot.set(player, key, (value == true or value == 1) and 1 or 0)
		return true
	end,
}
