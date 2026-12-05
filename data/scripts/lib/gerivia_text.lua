-- Gerivia: janelas de texto só de leitura (resumo do idle, do bot, da conexão).
--
-- O cliente converte texto UTF-8 para Latin-1 ao receber (inputmessage.cpp do gerivia-webclient).
-- Numa janela de texto o servidor manda o tamanho máximo = bytes do texto; depois da conversão o
-- texto fica menor que esse tamanho e o cliente abre a janela como "Editar texto" (Ok/Cancelar).
-- Mandando o texto já em Latin-1, o tamanho bate e a janela abre só para ler.
Gerivia = Gerivia or {}
Gerivia.Text = Gerivia.Text or {}
local T = Gerivia.Text

-- UTF-8 -> Latin-1 (caracteres fora do Latin-1 viram "?"; texto inválido fica como está)
function T.latin1(s)
	s = tostring(s or "")
	if not s:find("[\128-\255]") then
		return s
	end
	local out, i, n = {}, 1, #s
	local function cont(j)
		local b = s:byte(j)
		return b and b >= 0x80 and b <= 0xBF
	end
	while i <= n do
		local c = s:byte(i)
		if c < 0x80 then
			out[#out + 1] = string.char(c)
			i = i + 1
		elseif c >= 0xC2 and c <= 0xDF and cont(i + 1) then
			local cp = (c - 0xC0) * 64 + (s:byte(i + 1) - 0x80)
			out[#out + 1] = cp <= 0xFF and string.char(cp) or "?"
			i = i + 2
		elseif c >= 0xE0 and c <= 0xEF and cont(i + 1) and cont(i + 2) then
			out[#out + 1] = "?"
			i = i + 3
		elseif c >= 0xF0 and c <= 0xF4 and cont(i + 1) and cont(i + 2) and cont(i + 3) then
			out[#out + 1] = "?"
			i = i + 4
		else
			return s -- não é UTF-8: já está em Latin-1
		end
	end
	return table.concat(out)
end

-- Janela no meio da tela, só para ler.
function T.show(player, itemId, text)
	return player:showTextDialog(itemId or 2160, T.latin1(text), false)
end
