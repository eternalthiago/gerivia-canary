-- Teste das regras do revezamento de personagens (lib/gerivia_bot_rotation.lua).
-- Uso: luajit gerivia/tests/rotation_test.lua <pasta data/scripts>
local root = arg[1] or "data/scripts"
dofile(root .. "/lib/gerivia_bot_rotation.lua")
local R = Gerivia.RotationRules
local ok, fail = 0, 0
local function check(cond, name)
	if cond then ok = ok + 1 else fail = fail + 1; print("FALHOU: " .. name) end
end

-- stamina offline (igual ao regenerate_stamina.lua)
local t0 = 1000000
check(R.staminaAfterOffline(2000, t0, t0 + 500) == 2000, "menos de 10 min offline: nada")
check(R.staminaAfterOffline(2000, t0, t0 + 600 + 180 * 60) == 2060, "3 min por minuto depois de 10 min")
check(R.staminaAfterOffline(2300, t0, t0 + 600 + 180 * 40 + 360 * 60) == 2400, "verde: 6 min por minuto")
check(R.staminaAfterOffline(2500, t0, t0 + 86400 * 5) == 2520, "teto 42h")
check(R.staminaAfterOffline(1500, 0, t0) == 1500, "nunca deslogou: igual")

-- alvo da vez
check(R.turnTarget({ mode = "spend", minutes = 180 }, 2400) == 2220, "gastar 3h")
check(R.turnTarget({ mode = "floor", minutes = 2340 }, 2400) == 2340, "até 39h")
check(R.turnTarget({ mode = "spend", minutes = 600 }, 300) == 0, "gastar mais do que tem: até 0")
check(R.canTurn({ mode = "floor", minutes = 2340 }, 2369, 30) == false, "29 min acima: não começa")
check(R.canTurn({ mode = "floor", minutes = 2340 }, 2370, 30) == true, "30 min acima: começa")
check(R.canTurn({ mode = "spend", minutes = 60 }, 20, 30) == false, "gastar 1h com 20 min: não")

-- próxima vez
local function slots()
	return {
		{ position = 1, id = 11, enabled = true, mode = "floor", minutes = 2340 },
		{ position = 2, id = 12, enabled = true, mode = "spend", minutes = 120 },
		{ position = 3, id = 13, enabled = false, mode = "floor", minutes = 2340 },
		{ position = 4, id = 14, enabled = true, mode = "floor", minutes = 2340, state = "dead" },
		{ position = 5, id = 15, enabled = true, mode = "floor", minutes = 2340 },
	}
end
local st = { [11] = 2500, [12] = 2500, [13] = 2500, [14] = 2500, [15] = 2500 }
local function staminaOf(s) return st[s.id] end
local s = slots()
check(R.nextSlot(s, nil, true, staminaOf, 30).id == 11, "começa no primeiro")
check(R.nextSlot(s, 1, true, staminaOf, 30).id == 12, "depois do 1 vem o 2")
check(R.nextSlot(s, 2, true, staminaOf, 30).id == 15, "pula desligado e morto")
check(R.nextSlot(s, 5, true, staminaOf, 30).id == 11, "repetir: volta ao primeiro")
check(R.nextSlot(s, 5, false, staminaOf, 30) == nil, "sem repetir: termina no último")
st[11] = 2350
check(R.nextSlot(s, 5, true, staminaOf, 30).id == 12, "primeiro sem stamina: o próximo")
s[2].ready = false
check(R.nextSlot(s, 5, true, staminaOf, 30).id == 15, "sem cura configurada: pulado")
st[15] = 2300
local none, why = R.nextSlot(s, 5, true, staminaOf, 30)
check(none == nil and why:find("stamina"), "ninguém com stamina: termina com motivo")
check(R.nextSlot({}, nil, true, staminaOf, 30) == nil, "fila vazia")

-- 19/12: o motivo diz quem morreu (antes: "sem stamina" com os mortos cheios)
local names = { [11] = "Maly", [12] = "Lyst", [13] = "Off", [14] = "Nemtor", [15] = "Masa" }
local function nameOf(x) return names[x.id] end
local none2, why2 = R.nextSlot(s, 5, true, staminaOf, 30, nameOf)
check(none2 == nil and why2:find("Nemtor morreu", 1, true) and why2:find("Lyst sem cura", 1, true) and why2:find("Maly e Masa sem stamina", 1, true) and not why2:find("Off", 1, true), "motivo com nomes: " .. tostring(why2))
local q = {
	{ position = 1, id = 21, enabled = true, mode = "floor", minutes = 2400, state = "dead" },
	{ position = 2, id = 22, enabled = true, mode = "floor", minutes = 2400, state = "dead" },
	{ position = 3, id = 23, enabled = true, mode = "floor", minutes = 2400 },
}
local qs = { [21] = 2520, [22] = 2520, [23] = 2400 }
local _, w = R.nextSlot(q, 3, true, function(x) return qs[x.id] end, 30, function(x) return "P" .. x.id end)
check(w:find("P21 e P22 morreram", 1, true) and w:find("P23 sem stamina", 1, true), "dois mortos: " .. tostring(w))
local ch = R.reviveDead(q, 22)
check(#ch == 1 and q[1].state == "waiting" and q[2].state == "dead", "outro entrou na vez: morto antes volta, quem entrou não muda")
check(R.nextSlot(q, 3, true, function(x) return qs[x.id] end, 30).id == 21, "morto que voltou pode jogar")

-- paradas do bot
check(R.classifyStop("vez terminou") == "ignore", "troca própria: ignora")
check(R.classifyStop("revezamento") == "ignore", "parada do revezamento: ignora")
local a, b = R.classifyStop("morte", "skip")
check(a == "next" and b == "dead", "morte: pula e marca")
check(R.classifyStop("morte", "stop") == "stop", "morte com 'parar tudo'")
check(R.classifyStop("desligado pelo jogador") == "pause", "desligou à mão: pausa")
check(R.classifyStop("logout") == "pause", "saiu do jogo: pausa")
check(R.classifyStop("VIP encerrado") == "stop", "VIP acabou: para")
a, b = R.classifyStop("acabaram as poções de vida")
check(a == "next" and b == "skipped", "sem supply: próximo")
check(R.classifyStop("o personagem mudou de andar") == "next", "mudou de andar: próximo")

-- validação do rot_set
local own = { [11] = true, [12] = true, [13] = true }
local function hunt(guid, id) return id == "dragons" end
local v, err = R.validateSlots({ { id = 11 }, { id = 12, mode = "spend", min = 180, hunt = "dragons", on = false } }, own, 5, hunt)
check(v and #v == 2 and v[1].mode == "floor" and v[1].minutes == 2340 and v[1].hunt == "here", "padrões: até 39h, onde está")
check(v and v[2].enabled == false and v[2].minutes == 180 and v[2].hunt == "dragons", "campos aceitos")
v, err = R.validateSlots({ { id = 99 } }, own, 5, hunt)
check(v == nil and err:find("conta"), "personagem de outra conta")
v, err = R.validateSlots({ { id = 11 }, { id = 11 } }, own, 5, hunt)
check(v == nil and err:find("repetido"), "repetido")
v = R.validateSlots({ { id = 11, min = 45 } }, own, 5, hunt)
check(v == nil, "minutos fora de 30 em 30")
v = R.validateSlots({ { id = 11, min = 2550 } }, own, 5, hunt)
check(v == nil, "acima de 42h")
v = R.validateSlots({ { id = 11, min = 0 / 0 } }, own, 5, hunt)
check(v == nil, "NaN")
v = R.validateSlots({ { id = 11, mode = "x" } }, own, 5, hunt)
check(v == nil, "modo inválido")
v = R.validateSlots({ { id = 11, hunt = "rotworms" } }, own, 5, hunt)
check(v == nil, "hunt desconhecida")
v = R.validateSlots({ { id = 11 }, { id = 12 }, { id = 13 } }, own, 2, hunt)
check(v == nil, "mais que o máximo")
check(R.validateSlots("x", own, 5, hunt) == nil, "não é lista")

-- estimativa: 2 personagens de 39h acabam; 4 gastando 3h duram as 48 h do teto
local two = { { position = 1, enabled = true, mode = "floor", minutes = 2340 }, { position = 2, enabled = true, mode = "floor", minutes = 2340 } }
local e2 = R.estimate(two, { [1] = 2520, [2] = 2520 }, true, 30)
check(e2 >= 6 * 3600 and e2 < 48 * 3600, "2 personagens: dura algumas horas (" .. e2 .. " s)")
local four = {}
for i = 1, 4 do four[i] = { position = i, enabled = true, mode = "spend", minutes = 180 } end
check(R.estimate(four, { 2520, 2520, 2520, 2520 }, true, 30) == 48 * 3600, "4 personagens: não acaba")
check(R.estimate(four, { 2520, 2520, 2520, 2520 }, false, 30) == 12 * 3600, "4 sem repetir: 12 h")
check(R.estimate({}, {}, true, 30) == 0, "fila vazia: 0")

print(string.format("rotation: %d ok, %d falhas", ok, fail))
os.exit(fail == 0 and 0 or 1)
