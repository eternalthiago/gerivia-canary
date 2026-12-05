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

-- Resumo da volta (hunt idle, bot com o app fechado, conexão caída) numa janela própria do
-- cliente: {"t":"summary", ...} no canal do HUD do bot (online_bot_hud.lua). A janela do cliente
-- só existe depois que o HUD respondeu "hello", então o resumo fica guardado aqui e sai no
-- próximo hello (o servidor pede um logo em seguida), se o hello trouxer caps com "summary".
-- Hello sem essa caps: janela de texto só de leitura na hora; sem hello em waitMs, também. Formato: gerivia/docs/bot-hud-protocolo.md.
Gerivia.Summary = Gerivia.Summary or { pending = {} }
local S = Gerivia.Summary
S.waitMs = S.waitMs or 10000
S.seq = S.seq or 0

local function fallback(player, list)
	local texts = {}
	for _, e in ipairs(list) do
		texts[#texts + 1] = e.text
	end
	T.show(player, 2160, table.concat(texts, "\n\n"))
end

-- data: campos do resumo (kind, title, ...); text: o mesmo em texto, para o cliente sem HUD
function S.show(player, data, text)
	local pid = player:getId()
	S.seq = S.seq + 1
	local seq = S.seq
	local list = S.pending[pid] or {}
	list[#list + 1] = { data = data, text = text, seq = seq }
	S.pending[pid] = list
	local Hud = Gerivia.BotHud
	if Hud and Hud.send then
		Hud.send(player, { t = "hello", v = 1 }) -- o HUD responde "hello" e S.flush manda o resumo
	end
	addEvent(function()
		local p = Player(pid)
		local cur = S.pending[pid]
		if not (p and cur and cur[#cur] and cur[#cur].seq == seq) then
			return
		end
		S.pending[pid] = nil
		fallback(p, cur)
	end, S.waitMs)
end

-- chamado quando o HUD do cliente diz "hello"; caps = lista do hello. Só o cliente que traz
-- "summary" em caps tem a janela; cliente antigo também responde hello, mas ignora o summary:
-- para ele vai a janela de texto na hora.
function S.flush(player, caps)
	local pid = player:getId()
	local list = S.pending[pid]
	if not list then
		return
	end
	S.pending[pid] = nil
	local Hud = Gerivia.BotHud
	local canShow = false
	if type(caps) == "table" then
		for _, c in ipairs(caps) do
			if c == "summary" then
				canShow = true
			end
		end
	end
	if not canShow then
		return fallback(player, list)
	end
	local failed = {}
	for _, e in ipairs(list) do
		local msg = { t = "summary" }
		for k, v in pairs(e.data) do
			msg[k] = v
		end
		if not (Hud and Hud.send and Hud.send(player, msg)) then
			failed[#failed + 1] = e
		end
	end
	if #failed > 0 then
		fallback(player, failed)
	end
end

function S.clear(pid)
	S.pending[pid] = nil
end
