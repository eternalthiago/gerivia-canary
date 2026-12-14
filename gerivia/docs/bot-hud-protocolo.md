# Bot do Gerivia: canal com o HUD do cliente (versão 1)

O bot roda **no servidor** (`data/scripts/gerivia/online_bot.lua`). O HUD do cliente web
só mostra o estado e manda pedidos; o servidor valida tudo e guarda as configurações
(kv `gerivia-bot` do personagem). Se o HUD não existir, nada muda: `!menu` e `!bot`
continuam funcionando.

Código do servidor: `data/scripts/gerivia/online_bot_hud.lua`.
Configuração: `Gerivia.BotConfig.hud` e `Gerivia.BotConfig.walk` em
`data/scripts/lib/gerivia_bot_config.lua`.

## Transporte

- *Extended opcode* do OTClient, **opcode 201** (`BotConfig.hud.opcode`).
- Cada mensagem é **um objeto JSON** (texto). Cliente → servidor tem o campo `a` (ação);
  servidor → cliente tem o campo `t` (tipo).
- Limite: 15 mensagens por segundo por personagem (as que passam disso são ignoradas)
  e 8 KB por mensagem.
- Acentos: o servidor manda UTF-8; o cliente do Gerivia (patch 0006) já converte para
  Latin-1 ao ler qualquer string do protocolo, então o texto chega pronto para a tela.

No OTClient:

```lua
local OPCODE = 201
ProtocolGame.registerExtendedOpcode(OPCODE, function(protocol, opcode, buffer)
  local msg = json.decode(buffer)
  -- msg.t: "hello" | "state" | "status" | "alert" | "error"
end)

local function send(msg)
  local proto = g_game.getProtocolGame()
  if proto then proto:sendExtendedOpcode(OPCODE, json.encode(msg)) end
end

-- ao entrar no jogo (onGameStart) e ao abrir o HUD:
send({ a = "hello" })
```

## Saída de propósito (`noreconnect`)

Antes de tirar o personagem do jogo de propósito, o servidor manda
`{"t":"noreconnect","kind":"idle","go":"https://gerivia.com/app"}` e só tira 1 a 1,5 s depois.
O cliente não reconecta (nem a reconexão automática, nem a retomada da página recarregada).

| `kind` | Quando | `go` |
|---|---|---|
| `idle` | hunt idle iniciada pelo jogador | sim |
| `training` | treino offline (painel ou estátua) | sim |
| `idle_auto` | o celular saiu do app e o personagem foi para a idle sozinho | não |
| sem `kind` | personagem vendido no mercado, revezamento, aviso antes do kick por inatividade | não |

Com `go` (09/12), quando a sessão termina o cliente sai do jogo e abre esse endereço na mesma aba
(o app do site, onde o jogador acompanha a hunt ou o treino). Só endereços `https://gerivia.com/`.
`Gerivia.Config.app.url` / `redirectOnLeave` no servidor.

## Servidor vai reiniciar (`restart`)

`{"t":"restart","why":"update"}`: o servidor vai ser atualizado (publicação pelo `gerivia-deploy`). O deploy cria
`/tmp/gerivia-reiniciando` no container, o `reconnect_notice.lua` manda isto em até 1 s e o deploy espera 3 s
antes de salvar e parar. O cliente mostra "Servidor sendo atualizado, reconectando..." e, quando cair, tenta
entrar de novo no mesmo personagem a cada 3-5 s por até ~3 min, sozinho. Sem `why` (vem do `onShutdown`, que quase
sempre se perde): mesma reconexão, sem o texto de atualização. Um `noreconnect` depois do `restart` vale mais
(o cliente não reconecta).

## Cliente → servidor

| Ação | Campos | O que faz |
|---|---|---|
| `hello` | | Registra o HUD e recebe um `state` completo. Mande ao entrar no jogo. |
| `get` | | Pede um `state` completo de novo. |
| `bye` | | Para de receber `status` (HUD fechado). |
| `toggle` | | Liga se estiver desligado, desliga se estiver ligado. |
| `on` / `off` | | Liga / desliga. |
| `pause` | `v` opcional (booleano) | Barra do bot: `true` pausa só o andar e o ataque (cura e mana seguem), `false` continua; sem `v` alterna. Bot desligado ou `v` que não é booleano: `error`. |
| `set` | `k`, `v` | Muda uma configuração (tabela abaixo). |
| `set_many` | `values` (objeto `{k: v}`) | Várias de uma vez; para no primeiro erro. |
| `route_add` | | Grava a posição atual do personagem como ponto da rota. |
| `route_remove` | `index` (1 = primeiro) | Apaga um ponto. |
| `route_clear` | | Apaga a rota. |
| `sell_search` | `q` (2 a 40 letras) | **VIP**. Busca na tabela de venda por parte do nome. Responde só com `sell_search` (sem `state`). |
| `private_choose` | `id` (hunt ou `"public"`), `difficulty` opcional (`"baixa"`/`"media"`/`"alta"`) | **VIP**. Escolhe o respawn privado (`options.privateRooms`) ou volta para o mapa aberto. Com `difficulty`, grava a dificuldade e só então entra (`Gerivia.PrivateHunt.chooseWith`). Sem `difficulty` (cliente antigo), o servidor abre a janela de dificuldade ANTES e só troca de sala depois da escolha. Com o bot ligado troca de sala na hora. |
| `private_difficulty` | `id` (`"baixa"`, `"normal"`, `"media"`, `"forte"` ou `"alta"`) | **VIP**. Dificuldade da sala privada: baixa = `spawnPoints` da hunt (6 padrão), normal x1,5, média x2, forte x2,5, alta x3 (arredonda para baixo, máx. 18). Com o bot ligado a sala muda na hora (`Gerivia.PrivateHunt.setDifficulty`). Cada item de `options.privateRooms` traz `counts` e o nome já vem com "Baixa 6 · Normal 9 · Média 12 · Forte 15 · Alta 18". |

Depois de toda ação (menos `bye`, `off` e `sell_search`), o servidor responde com um `state`.
Se a ação foi recusada, antes vem um `error` com o motivo.

### Configurações (`set`)

| `k` | `v` | Regras |
|---|---|---|
| `healAt` | número | % de vida para usar a poção de vida. 0 a 95 (acima disso é cortado para 95 sem erro; o `state` seguinte mostra o valor gravado). |
| `healPotion` | texto | Nome de `options.healthPotions`, ou `""` para nenhuma. |
| `manaAt` | número | % de mana para usar a poção de mana. 0 a 95. |
| `manaPotion` | texto | Nome de `options.manaPotions`, ou `""`. |
| `healSpellAt` | número | % de vida para a magia de cura. 0 a 95. |
| `healSpell` | texto | `words` de `options.healSpells`, ou `""`. |
| `attackSpells` | lista de textos | `words` de `options.attackSpells`; até `options.maxAttackSpells`, na ordem de prioridade. |
| `targets` | lista de textos | Nomes das criaturas; lista vazia = ataca todas. Até `options.maxTargets`. Dica: o HUD pode oferecer as criaturas que estão na tela. |
| `walkMode` | texto | `auto` (rota se tiver pontos, senão explora), `route`, `explore` (anda sozinho em volta de onde ligou), `stay` (parado). |
| `exploreRadius` | número | Raio do explorar, de `options.exploreRadius.min` a `.max`. |
| `sellMode` | texto | **VIP**. `list` (vende só `sellList`) ou `all` (vende todo item com preço, menos `sellExcept` e os supplies: tudo de `vip.supplyCatalog`, a reposição e as poções/runas configuradas). |
| `sellList` | lista de textos | **VIP**. Itens que o modo `list` vende. Qualquer nome com preço na tabela de venda (ver "Venda"), até `options.maxSellList`. |
| `sellExcept` | lista de textos | **VIP**. Itens que o modo `all` nunca vende. Mesmas regras de `sellList`. |
| `attackRune` | texto | Runa que o bot usa no alvo antes das magias de ataque (`""` = nenhuma). Só uma de `options.attackRunes` (as que o personagem já consegue usar). Precisa do C++ `player:useRuneOnCreature`. |
| `fightMode` | texto | Modo de ataque que o bot põe enquanto está ligado: `""` (não muda o do jogador), `offensive`, `balanced`, `defensive`. Ao desligar volta o de antes. Precisa do C++ `player:setFightMode`. |
| `chaseMode` | texto | Movimento com alvo: `auto` (vocações de `combat.defaultDistance` mantêm distância, as outras perseguem; `options.autoChaseMode` diz qual vale), `chase`, `stand`, `distance` (mantém `keepDistance` sqm, recua se o alvo chega perto, aproxima se ele fica longe ou sem visão). Usa o C++ `player:setChaseMode`. |
| `keepDistance` | número | sqm do modo `distance` (`options.keepDistance.min`–`max`); 0 = padrão da vocação. O estado manda o valor em uso. |
| `areaSpell` | texto | Magia de área (palavras, de `options.attackSpells`), usada antes da runa quando houver `areaMinMonsters` criaturas no raio dela (`combat.areaRadius`). `""` = nenhuma. |
| `areaMinMonsters` | número | Mínimo de criaturas para a magia de área (`options.areaMinMonsters`). Conta quem a área da magia pega (formato real, na direção do alvo nas ondas/feixes); só magia sem formato conhecido usa o raio `combat.areaRadius`. |
| `spellOpt` | objeto `{k, min?, avoid?}` | Regra de uma magia ou runa de área (`k` de `options.areaKeys`): `min` = monstros dentro da área para usar (1 a `options.areaMinMonsters.max`; na magia de área grava `areaMinMonsters`), `avoid` = `true` não usa com jogador (ou summon de jogador) dentro da área. Só os campos mandados mudam. No modo Guerra, inimigos (`War.isEnemy`) e o alvo podem estar na área e contam para o mínimo; amigos, party, guild, líder e neutros sempre impedem. |
| `lineMode` | texto | Posição no combate: `off` (livre, padrão), `beam` (fica fora da área de quem solta beam/onda, na diagonal; monstros de `Gerivia.BotLineMonsters`, gerado por `gerivia/tools/gerar_monstros_linha.py`) ou `always` (nunca na mesma linha/coluna do alvo, até 8 sqm). Vale com `chaseMode` perseguir (fica colado no alvo, na diagonal, sem voltar a seguir) e manter distância (passo de lado mantendo a distância ±1 e a visão); no modo parado não anda. Um passo por vez, a cada `combat.lineStepMs` (1,2 s). |
| `targetMode` | texto | Escolha do alvo: `nearest` (o mais perto, padrão) ou `lowest` (o de menor % de vida que dá para alcançar). Em `lowest` só troca de alvo quando outro está `combat.lowestHpGap` (25) pontos de % mais fraco ou quando o atual morre/sai do alcance. Continua respeitando `targets` e a divisão de respawn. |
| `spellHp` | objeto `{k, hp}` | Vida do alvo para usar a magia ou runa `k` (de `attackSpells`, `areaSpell` ou `attackRune`): `hp` = `"le30"` (só com o alvo até 30%, para finalizar), `"ge60"` (só a partir de 60%, para abrir) ou `""` (sempre). Passos de 5, de 5 a 95. Sem a vida certa o bot passa para a próxima magia. `settings.spellHp` = `[{k, hp}]`. |


## Catálogo e regras independentes de cura

O catálogo inclui magias registradas em AutoSpells.names e as conhecidas pelo personagem. Entradas trazem available/problem; itens trazem supplyStatus com count/problem. A seleção valida existência e categoria, sem exigir estoque, nível ou vocação atuais. A execução continua validando requisitos reais e usa o cálculo nativo de mana/cooldown, inclusive descontos da Wheel.

`set` com `k: "healRules"` recebe até oito entradas ordenadas: `{kind: "spell"|"health"|"mana"|"rune", name: "exura", pct: 80, enabled: true}`. `rune` (09/12) é uma runa de cura de `options.healRunes` (UH, IH) usada no próprio personagem com a vida abaixo de `pct`; usa a mesma espera da magia de cura e a recarga do grupo de cura. Porcentagem inteira de 1 a 95. O servidor valida toda a lista antes de gravar. A primeira ação elegível que tiver sucesso encerra a tentativa de cura desse tick. Regra indisponível não impede as seguintes. Regras não vazias substituem a cura simples; lista vazia volta aos campos legados. Itens dessas regras são protegidos da venda automática.

Persistência usa KV gerivia-bot/healRules, preservando ordem, porcentagens e ativação por personagem. O revezamento reconhece personagens configurados só por regras novas. Não há migração de banco.

Ataque mantém ordem em attackSpells e condição por magia/runa em spellHp (ex.: exori=le10); seleção não depende de já poder executar a magia.

Validação: bot_mock 390, rotation_test 44 e integration_mock 33. QA isolado com banco clonado: busca por exura gran, duas curas em 40/80 e persistência após reinício.

## Presets de cura e ataque (sugestão do bot)

`{"a":"preset","hunt":"dragoes"}` (hunt opcional) responde só com a sugestão, sem mudar nada:

```json
{"t":"preset","hunt":"dragoes","huntName":"Ninho dos Dragões","minLevel":45,"hard":false,
 "suggested":"dragoes","hunts":[{"id":"rotworms","name":"...","minLevel":20}],
 "heal":{"healRules":[{"kind":"health","name":"great health potion","pct":55,"enabled":true}],"healSpell":"exura gran ico","healSpellAt":85,...},
 "attack":{"attackSpells":["exori gran ico"],"areaSpell":"exori gran","areaMinMonsters":2,"attackRune":"","fightMode":"offensive","chaseMode":"auto"},
 "healLines":["..."],"attackLines":["..."],"notes":["..."]}
```

`cards` (07/12) traz a mesma sugestão para o painel desenhar em cartões, agrupados por `g`
(`heal` Cura, `attack` Ataque, `refill` Reposição):

```json
{"g":"heal","k":"spell","w":"exura vita","name":"exura vita","v":"45%","s":"vida","tip":"cura principal"}
{"g":"heal","k":"item","id":238,"name":"great mana potion","v":"40%","s":"mana","tip":"poção"}
{"g":"attack","k":"spell","w":"exori max frigo","name":"exori max frigo","v":"1º","s":"na ordem","el":"gelo +10%"}
{"g":"attack","k":"info","name":"Modo ofensivo","s":"movimento automático pela vocação"}
{"g":"refill","k":"item","id":3155,"name":"sudden death rune","v":"100","s":"não repõe","off":true}
```

`k`: `spell` (ícone pela palavra `w`), `item` (ícone pelo `id`) ou `info` (só texto). `v` é o número em
destaque (opcional) e `s` a legenda dele. Reposição: quanto o bot repõe (`repõe`), quanto o botão de corrigir
põe (`não repõe`, `off`) ou, sem VIP, quanto levar (`levar`). `healLines`/`attackLines` continuam
para clientes antigos.

`{"a":"bless_buy"}` compra todas as bless que faltam (`lib/gerivia_bless.lua`, mesmo preço e regra do
`Blessings.BuyAllBlesses`: fora de combate ou em área protegida; paga da mochila e depois do banco). Sempre
responde: `alert` com `action:"bless_buy"` (comprou, ou já tinha todas) ou `error` com o motivo (em combate,
quanto falta de gp, indisponível), e o `state`. O mesmo texto vai na tela do jogo (`MESSAGE_EVENT_ADVANCE`),
porque no PC o aviso do HUD do bot só aparece com o painel aberto (10/12).

Sem `hunt`: a sala privada escolhida ou a hunt de maior nível mínimo que o personagem já tem.
Conferências do assistente (`checks` no `preset`): `{kind, text, fix?, label?}`. `kind`: `refill`, `mana` e,
desde 14/12, `gear`: equipamento melhor para o nível e a hunt (arma, escudo, capacete, armadura, calça e bota,
conforme `gear.parts` da vocação em `lib/gerivia_bot_presets.lua`), vendido em loja ou já na mochila (drop). Itens em
`lib/gerivia_gear_items.lua`, gerado por `gerivia/tools/gerar_gear_loja.py`.
O check `gear` traz também `cost` (total em gp) e `cards` (um por troca, formato dos cartões: `k="item"`, `id`, `from` = id do que sai (0 = vazio),
`name`, `v` = preço ou `"mochila"`, `s` = parte do corpo e o que sai, `tip` = `"+N%"` ou `"novo"`). O cliente
mostra isso num passo próprio do assistente da hunt ("Equipamento"), antes de "Entrar".
`{"a":"preset_fix","hunt":"dragoes","fix":"refill"|"mana"|"gear"}` corrige. `gear`: VIP compra com o ouro da mochila
e do banco e equipa tudo; sem VIP só equipa o que já está na mochila. O que sai vai para a mochila. Responde
`preset` e um `alert`, ou `error` com o motivo (sem VIP, sem ouro, sem espaço, sem capacidade).

`{"a":"preset_apply","hunt":"dragoes","part":"heal"|"attack"|"all"}` aplica pelas mesmas validações do `set`
(liga cura/mana/ataque), responde com `preset`, um `alert` e o `state`.
`"part":"refill"` (08/12) põe na reposição automática as poções, a runa e a munição da sugestão (os cartões
`refill`), sem mexer na cura nem no ataque; o que já repõe fica como está. Só com a reposição automática liberada (`Hud.tradeAllowed`: VIP ou `cavebot.tradeForAll`); sem ela volta erro.

Como monta (`online_bot_presets.lua`, dados em `lib/gerivia_bot_presets.lua`): só o que o personagem consegue usar
agora; magias por força (tier) × quanto do elemento chega nos monstros da hunt (`getElementList` e imunidades);
magia que perde mais de 50% para os monstros só entra se não houver outra. Hunt "puxada" (personagem a menos de
15 níveis do mínimo) cura 5 pontos mais cedo e usa o modo balanceado.

Cura (08/12, `healMath` e `manaMath`):
- A magia entra quando falta 80% do que ela cura: limite = 100 − 0,8 × cura em % da vida (`noWaste`).
  - Principal: entre 55% e 80%. Leve: até 85%. Emergência: até 50% e 10 pontos abaixo da principal.
  - Emergência que cura mais que a vida inteira fica pelo perigo, não pelo desperdício.
- Exceção: mago (sorcerer/druid) com exura ou exura infir usa 0,5 e vai até 90%. Tem pouca vida e a magia é barata.
- Poção de vida: ~35% (`heal[voc].potion`), nunca acima do "não desperdiçar" nem abaixo de 25%.
  - Antes, o "não desperdiçar" era piso: a poção do paladin ia a 85%.
- Poção de mana: `min(max(50, base), 100 − cura da poção em %)`.
  - Nunca abaixo da reserva para curar: 2 principais + 1 emergência, ou a cura mais cara + o ataque mais caro, o que for maior.
  - A reserva vence o "não encher". Teto 95%.
  - O bot já não lança ataque que deixe a mana abaixo da cura mais cara (`Bot.attackKeepsHealMana`).

Ataque (08/12):
- As magias fracas (tier ≤ 1,5) completam as vagas depois das fortes, porque mais magias sobem o magic level.
- Runas de área (avalanche, great fireball, thunderstorm, stone shower) vêm primeiro, com o mínimo de monstros da área.
- Runa de alvo único só para quem tem no máximo `singleRuneMaxSpells` (1) magia de ataque.
Teste: `luajit gerivia/tests/preset_mock.lua data/scripts --tabela` (mostra a sugestão de cada hunt × vocação).

## Cavebot (hunts salvas com trajeto)

Modo de andar `walkMode = "cave"`. Guardado por personagem em kv `gerivia-cavebot` (até 10 hunts, 120 pontos cada).
Todas as ações respondem com `{"t":"cavebot","names":[...],"active":"nome","wp":[{t,x,y,z,arg}],"leave":{potions,mana,cap},"current":n,"blocked":bool,"maxWaypoints":120,"maxScripts":10,"buyItems":[nomes],"sellItems":[nomes],"maxLines":6,"maxBuyItems":8,"maxSellItems":20,"maxWithdraw":10000000,"talkMs":1500}` (e `error` antes, se falhar). `buyItems` = supplies que o personagem pode comprar; `sellItems` = itens com preço na mochila agora (até 30).

| Ação | Campos | O que faz |
|---|---|---|
| `cave_list` | | só responde |
| `cave_new` | `name` | cria e deixa ativa |
| `cave_select` | `name` (`""` = nenhuma) | troca a hunt ativa |
| `cave_delete` | `name` | apaga |
| `cave_add` | `kind`, `dir` (here/n/s/e/w), `arg`, `at`, `lines`, `items` | grava ponto na posição do personagem (+ direção). `kind="floor"` descobre sozinho escada/buraco (floor), corda (rope), escada de mão/bueiro (ladder) ou pedra para cavar (shovel) |
| `cave_remove` | `index` | apaga ponto |
| `cave_move` | `index`, `delta` (±1) | troca ponto de lugar |
| `cave_clear` | | apaga o trajeto |
| `cave_leave` | `potions`, `mana`, `cap` | quando o ponto `check` manda ir repor |
| `cave_start` | `index` | com o bot ligado, continua a partir do ponto |
| `cave_city` | `arg` (rótulo, padrão "cidade"), `potions`, `mana`, `cap` (opcionais, como em `cave_leave`; precisa de pelo menos um acima de 0) | ida e volta da cidade: põe o rótulo "hunt" no começo (se faltar) e grava `check arg`, `goto hunt`, `label arg` no fim |

Tipos: walk, stand, lure (anda sem atacar, ataca com vida < 50%), floor, rope, ladder, shovel, label/goto (`arg` = rótulo), check (`arg` = rótulo para ir repor), sell, buy, deposit (NPC a até 4 sqm), wait (`arg` = segundos).
Assistentes do painel (07/12/2026), todos com NPC a até 4 sqm:
- `npc`: `lines` = 1 a 6 falas (até 30 letras; letras, números, espaço e `' - . , ! ?`), ditas ao NPC mais perto, uma a cada 1,5 s.
- `travel`: `arg` = cidade (mesma regra das falas). Fala "hi", cidade, "yes"; se o personagem não saiu do lugar (10 sqm ou outro andar), para o cavebot com aviso.
- `withdraw`: `arg` = gp (1 a 10.000.000), sacados do banco para a mochila.
- `buy` com `items` = `[{"n":nome,"q":manter}]` (1 a 8, nomes do catálogo de supplies); `sell` com `items` = `[nomes]` (1 a 20, com preço de venda). Sem `items`, valem as listas da aba VIP.
Antes de sell/buy o bot fala "hi" e "trade" (e fecha a janela de loja depois); antes de deposit/withdraw, "hi". A hunt salva tem no máximo 8.000 bytes.
Vender e comprar no NPC usam as listas sellList/sellMode/refillList e, com `cavebot.tradeForAll`, valem para todos; a reposição remota sem sair da hunt segue só VIP. Na zona protegida o cavebot continua andando (sem atacar). Ponto que não dá para alcançar é pulado com aviso `route-blocked`; 3 seguidos param o cavebot.

## Loot por hunt e capacidade

- `{"a":"loot_hunt","hunt":"id"}` → `{"t":"loot","hunt","huntName","hunts":[{id,name,minLevel}],"items":[{name,id,weight(oz),chance(%),price|null,monsters,status}],"canSell","canDepot","vip","sellMode","lowCap","freeCap","capReserve"}`. Sem `hunt` usa a hunt privada escolhida ou a do nível.
- `{"a":"loot_set","hunt","name","status":"sell|depot|keep|skip"}`: vender (sellList, ou tira de sellExcept no modo tudo), DP (**VIP**, `lootDepot`: o bot manda o item da mochila para o inbox do depot no ciclo do VIP e quando a cap fica baixa), BP (`keep`, fica na mochila), não lootear (`lootSkip`). Responde `loot` e `state`.
- `{"a":"loot_bulk","hunt","what":"junk|sellAll|reset"}`: não lootear tudo que não vende / vender tudo que vende / guardar tudo.
- Chave `lootLowCap` (bool, padrão ligado): com a cap abaixo da reserva (peso que falta para a reposição + `loot.capReserveOz`), deixa de lootear o que vale menos de `loot.lowCapMinGpPerOz` gp/oz e, se VIP, vende na hora e repõe.
- "Não lootear" usa `player:setQuickLootSkipList(ids)` (C++ novo), aplicado ao entrar no jogo.

## Resumo da volta (janela no meio da tela)

`{"t":"summary","kind":"idle"|"bot"|"away","title","area","areaId","seconds","minutes","xp","gold","creatures","supplies","xpHour","boost","retreated","items":[{"id":clientId,"name","count"}],"itemsWhere","reason"}`; campos que não se aplicam ficam fora.
- `idle`: fim da hunt idle (login). `area`/`areaId` = área da hunt idle; `gold` = ouro no banco; `supplies` = supplies devolvidos (gp); `items` = o que foi para o inbox.
- `bot`: o celular saiu do jogo com o bot ligado (1 min ou mais). `gold` = valor do loot no período.
- `away`: o modo defesa segurou o personagem (1 min ou mais).
O servidor guarda o resumo (lib/gerivia_text.lua, `Gerivia.Summary`) e manda `{"t":"hello"}`; o resumo sai quando o HUD responde `{"a":"hello","caps":["summary"]}`. Hello sem `summary` em `caps` (cliente antigo): janela de texto só de leitura na hora. Sem resposta em 10 s, também.

## Barra do bot (07/12)

Campos do `status`/`state` para a barra embaixo do mapa (cliente, patch 0065):

| Campo | Quando | O que é |
|---|---|---|
| `paused` | bot ligado | `true` se o jogador pausou pela barra (`pause`). |
| `hunt` | bot ligado em sala privada | Nome da hunt (`state.privateRoom.name`). |
| `refillIn` | bot ligado, VIP, com lista de reposição | Segundos até a próxima venda/reposição do ciclo VIP (`vip.serviceEveryMs`). Item acabando repõe antes. |
| `ammo` | sempre que o personagem usa munição | `{name, id (client id), count}`: flecha/bolt no slot de munição ou arremesso na mão; sem nada equipado, a da reposição que serve na arma. Arco/besta sem munição: `{name: "", id: 0, count: 0, weapon}`. Sem arma de distância nem arremesso na reposição: ausente. |

Teste: `bot_mock.lua` (bloco "barra do bot").

## Cura com o bot desligado (09/12)

Desligou o bot (menos por morte, logout ou servidor), ele continua curando: `Bot.startGuard` roda um ciclo à parte
(`Bot.guarding`, fora de `Bot.active`) que usa as regras de cura e mana do bot e, do suporte, só tira paralyze e
condições. Não anda, não ataca, não come, não troca anel/amuleto nem conta no limite do dia. Termina quando o bot ou
o modo defesa ligam, no logout ou com a chave `healWhenOff = 0`.

| Chave / campo | O que é |
|---|---|
| `healWhenOff` (settings, `set`) | `true`/`false`, padrão `true`. Ligar com o bot parado já começa a curar. |
| `healOff` (`status`) | `true` com o bot desligado e a cura ligada. |

Teste: `bot_mock.lua` (bloco "Bot desligado continua curando").
