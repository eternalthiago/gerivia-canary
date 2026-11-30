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

## Cliente → servidor

| Ação | Campos | O que faz |
|---|---|---|
| `hello` | | Registra o HUD e recebe um `state` completo. Mande ao entrar no jogo. |
| `get` | | Pede um `state` completo de novo. |
| `bye` | | Para de receber `status` (HUD fechado). |
| `toggle` | | Liga se estiver desligado, desliga se estiver ligado. |
| `on` / `off` | | Liga / desliga. |
| `set` | `k`, `v` | Muda uma configuração (tabela abaixo). |
| `set_many` | `values` (objeto `{k: v}`) | Várias de uma vez; para no primeiro erro. |
| `route_add` | | Grava a posição atual do personagem como ponto da rota. |
| `route_remove` | `index` (1 = primeiro) | Apaga um ponto. |
| `route_clear` | | Apaga a rota. |
| `sell_search` | `q` (2 a 40 letras) | **VIP**. Busca na tabela de venda por parte do nome. Responde só com `sell_search` (sem `state`). |
| `private_choose` | `id` (hunt ou `"public"`) | **VIP**. Escolhe o respawn privado (`options.privateRooms`) ou volta para o mapa aberto. Com o bot ligado troca de sala na hora (`Gerivia.PrivateHunt.choose`). |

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
| `trainSpell` | texto | Treino de mana: magia (de `options.trainSpells`) usada sempre que a mana passar de `trainManaAt`, inclusive na zona protegida. |
| `trainManaAt` | número | Valor do treino (0 = desligado). Em `%` (até 100) ou pontos, conforme `trainManaUnit`. |
| `trainManaUnit` | texto | `percent` ou `points`. Ao trocar, o servidor converte `trainManaAt` para a nova unidade (`options.maxMana`). |
| `warEnabled` | booleano | Liga as funções de guerra (PvP), para todos. Regras do jogo (modo seguro, PZ, tipo de mundo) continuam valendo. |
| `enemyMode` | texto | `off` (não ataca jogadores), `list` (só `enemies` e `enemyGuilds`), `all` (todo jogador que não é amigo). |
| `friends` / `enemies` / `enemyGuilds` | lista de textos | Nomes (minúsculos), até `options.maxNames`. Party, guild e líder já contam como amigos. |
| `leader` | texto | Nome do líder (`""` = nenhum). |
| `followLeader` / `combo` | booleano | Sem alvo, segue o líder / ataca o alvo do líder (runa e magias). |
| `healFriendAt` | número | Cura o amigo com menos vida abaixo dessa % (0 = desligado), com `healFriendRune` (de `options.friendHealRunes`) ou `healFriendSpell` (de `options.friendHealSpells`, ex.: `exura sio "nome"`). |
| `paralyzeRune` | texto | Runa de `options.paralyzeRunes` usada no inimigo atacado ainda não paralisado. |
| `enemyAlert` | booleano | Aviso de inimigo na tela (alerta `enemy`). |
| `fleeAt` | número | Com inimigo à vista e vida abaixo dessa %, o bot recua do inimigo mais perto (modo `flee`). |
| `refillList` | lista de `{item, amount}` | **VIP** (compra automática). Itens do catálogo `vip.supplyCatalog` (poções, runas, munição), quantidade até `options.maxRefillPerItem`. O bot só compra os que o personagem consegue usar (nível, magic level, vocação). |
| `eatEnabled` | booleano | Comer sozinho a comida da mochila (`options.foods`, na ordem). |

Para ligar, o personagem precisa ter cura configurada (poção de vida ou magia de cura);
senão vem `error` com "Configure a cura antes...".

## Servidor → cliente

### `hello`
Mandado no login: `{"t":"hello","v":1}`. Serve para o HUD saber que o servidor tem o
bot; responda com `{"a":"hello"}`.

### `state` (completo)
Tudo do `status` (abaixo) mais:

```json
{
  "t": "state", "v": 1,
  "settings": {
    "healAt": 60, "healPotion": "great health potion",
    "manaAt": 40, "manaPotion": "great mana potion",
    "healSpellAt": 70, "healSpell": "exura med ico",
    "attackSpells": ["exori", "exori gran"],
    "targets": ["wolf"],
    "sellMode": "list", "sellList": ["wolf paw"], "sellExcept": [],
    "refillList": [{"item": "great health potion", "amount": 60}],
    "route": [{"x": 100, "y": 100, "z": 7}],
    "walkMode": "auto", "exploreRadius": 8
  },
  "options": {
    "healthPotions": ["great health potion", "..."],
    "manaPotions": ["..."],
    "attackSpells": [{"name": "Brutal Strike", "words": "exori", "level": 16}],
    "healSpells": [{"name": "Wound Cleansing", "words": "exura med ico", "level": 8}],
    "maxAttackSpells": 3, "maxWaypoints": 30, "maxTargets": 30, "maxPercent": 95,
    "walkModes": ["auto", "route", "explore", "stay"],
    "exploreRadius": {"min": 3, "max": 15, "default": 8},
    "vip": true,
    "sellable": [{"item": "dragon shield", "price": 4000, "count": 1},
                 {"item": "ham", "price": 4, "count": 20, "keep": true},
                 {"item": "wolf paw", "price": 70, "count": 0}],
    "sellTotal": 1415, "maxSellList": 200, "maxSellSearch": 40,
    "supplies": [{"item": "great health potion", "price": 190, "category": "potion"},
                 {"item": "sudden death rune", "price": 135, "category": "rune"},
                 {"item": "power bolt", "price": 7, "category": "ammo"}],
    "maxRefillPerItem": 500
  }
}
```

Também em `options` (painel do cliente, aba Hunt, Guerra e barra do bot):
`privateRooms` (VIP: `{id, name, minLevel, free, total, dynamic}`), `privateRoom` (id escolhido, `""` =
mapa aberto), `nearbyGuilds` (guilds dos jogadores na tela, menos a sua, para marcar como inimiga),
`foods` (comidas que o bot come) e `itemIds` (`{nome: id}` de poções, runas e comidas, para o ícone).
Magias e runas de área: `options.areaKeys` (palavras e runas com formato de área conhecido,
`attack_aim.lua`), `options.avoidPlayersDefault` (padrão de "não usar com jogador na área") e
`settings.spellOpts` (`[{k, min, avoid}]` das escolhidas: `attackSpells`, `areaSpell` e `attackRune`).
No `status`, `areaBlocked` é o nome do jogador que impediu a última magia/runa de área.
No `status`: `runes` (runa de ataque na mochila), `food` (comida na mochila) e `foodSeconds`
(regeneração que falta).

Campos de texto vazios (`""`) significam "nenhum". Listas vazias vêm como `[]`.
`options.attackSpells` e `healSpells` trazem **só** as magias que o personagem consegue
usar (aprendidas, da vocação, premium só com VIP).

### `status` (a cada 1 s com o bot ligado)

```json
{
  "t": "status", "on": true, "vip": false, "minutesLeft": 172,
  "hp": 88, "mana": 61, "cap": 420, "healPotions": 19, "manaPotions": 5,
  "mode": "attack",
  "target": {"id": 1073741900, "name": "Wolf", "hp": 40},
  "elapsed": 600, "xp": 4200, "xpPerHour": 25200, "kills": 12,
  "lootValue": 0, "suppliesSpent": 0, "potionsUsed": 3, "privateRoom": false,
  "waypoint": {"index": 2, "total": 5},
  "goal": {"x": 105, "y": 98, "z": 7}
}
```

- `mode`: `starting`, `attack`, `route`, `explore`, `stay`, `paused` (jogador por perto)
  ou `protection-zone`.
- `target` só aparece com alvo; `waypoint` só no modo `route`; `goal` (para onde está
  andando) só no modo `explore`. Dá para desenhar `goal` e `settings.route` no minimapa.
- Com o bot desligado o `status`/`state` traz `on: false`, vida, mana, poções,
  `minutesLeft` e `lastStop` (motivo da última parada: "desligado pelo jogador",
  "limite diário atingido", "acabaram as poções de vida", "morte"...).
- `healPotions` / `manaPotions` ficam ausentes se não houver poção configurada.

### `alert`
`{"t":"alert","kind":"low-health","text":"Vida baixa: 25%."}`. `kind`: `low-health`,
`low-supply`, `supply-rule` (compra automática pulou item que o personagem não pode usar), `no-rune` (acabou a runa de ataque), `rune-rule`, `low-capacity`, `player-near`, `death`, `stop`. Os mesmos alertas também
saem como mensagem no jogo e vão para a tabela `gerivia_alerts`.

### `error`
`{"t":"error","text":"Você não consegue usar essa magia.","action":"set"}`.

### `sell_search`
Resposta da ação `sell_search`:
`{"t":"sell_search","q":"dragon","items":[{"item":"dragon hammer","price":2000}],"more":true}`.
`q` vem em minúsculas, como foi buscado (o cliente ignora respostas de uma busca antiga).
Primeiro os nomes que começam com `q`, depois os que contêm; no máximo
`options.maxSellSearch`. `more: true` = havia mais resultados.

## Venda (VIP)

O bot vende qualquer item que algum NPC do mapa compra, pelo **maior** preço entre esses
NPCs, e o dinheiro vai para o banco (a cada `vip.serviceEveryMs`).

- Tabela: `data/scripts/lib/gerivia_bot_sell_prices.lua`, **gerada** por
  `python3 gerivia/tools/gerar_precos_venda.py` a partir de `<datapack>/npc/*.lua`
  (só NPCs que estão no mapa ou que um script cria). Chave = id do item, então a espada
  decorativa (5857) não vale o preço da `sword` (3264). Se um NPC vende o item mais barato,
  o preço cai para esse valor (comprar e vender pelo bot não dá lucro). Rode de novo ao mudar
  NPCs; `--check` falha se o arquivo estiver velho.
- Ajustes à mão: `vip.sellOverrides` em `gerivia_bot_config.lua`, por nome:
  número troca o preço, `false` bloqueia (item raro). O bot nunca paga mais que o preço do
  mesmo item em `vip.supplyCatalog`.
- Nunca vende: recipientes (o que está dentro pode ser vendido), itens com tier, com
  action/unique id.
- Com ~1400 itens, o `state` **não** manda a tabela: `options.sellable` traz só os itens com
  preço que estão na mochila agora (`count` > 0, mais valiosos primeiro, até
  `vip.maxSellBackpack`) e os de `sellList`/`sellExcept` (`count` 0 se não estiverem na
  mochila). `keep: true` marca supply do personagem (o modo `all` não vende). O resto o HUD
  acha com `sell_search`. Para atualizar a mochila, mande `get`.
- No jogo: `!bot vender add <item>`, `exceto <item>`, `tudo`, `lista`, `limpar`; no `!menu`
  a tela "Vender loot" mostra a mochila e troca o modo.

## Andar

O bot anda com `player:autoWalk(direções)` (C++ do Gerivia): o servidor manda o
personagem andar como num clique no mapa, na velocidade normal dele, então o cliente
mostra a caminhada suave sem nada especial no HUD. Quando acha alvo, para de andar e
segue a criatura. Se o boneco fica 4 s sem sair do lugar (porta, criatura no caminho),
troca de destino.

O bot **nunca muda de andar**: o caminho é cortado antes de buraco, escada, rampa ou
teleporte, o explorar não escolhe destino em cima deles e pontos da rota em outro andar
são pulados. Se o personagem mudar de andar mesmo assim (empurrado, por exemplo), o bot
desliga com o motivo "o personagem mudou de andar".

## HUD lateral complementar (79)

`bot_hud.lua` registra **GeriviaBotHudLateral**, separado do evento 201. O canal
79 aceita `v1|status`, `start`, `stop`, `pause|0/1`,
`module|walkEnabled/attackEnabled/healEnabled/manaEnabled|0/1`,
`record|start/stop`, `clear`, `hunts|0/1`, `hunt|id/public` e `config|...`.
Limite de 128 bytes, mínimo de 150 ms entre pedidos e handshake de status antes de
mutações. Envia snapshots JSON versão 1, usando o mesmo Bot/KV do canal 201.
A abertura do HUD não inicia a hunt. Timers verificam GUID, ID e geração.

Pausa cancela a fila de passos, alvo e follow, mantendo cura/mana, reposição VIP
e verificações de segurança. Os quatro módulos são persistidos no KV. A rota
preserva a caminhada nativa e evita escadas/buracos; bloqueio persistente exige
retomar pelo HUD. Modos auto/explore/stay já existentes foram preservados.
Entrada VIP pelo HUD é estrita: sala cheia não inicia hunt pública silenciosamente.

`private_hunt_rooms.lua` cria 20 salas (4 por faixa), somente numa região vazia
reservada (59000,59000,7), com preflight de colisão, rotas, iluminação e criaturas.
Salas configuradas manualmente são preservadas. Desligar retorna ao templo.

Validação: 144 verificações em `gerivia/tests/bot_mock.lua`; teste isolado das
arenas em `gerivia/tests/private_hunt_rooms_mock.lua`; aceitação em cliente real.

### Capacidade cheia

Capacidade baixa/zero gera somente o alerta `low-capacity`. Nunca encerra a
sessão do bot: combate, rota, cura, mana e proteção durante a pausa continuam
ativos. As verificações nativas de peso/espaço da coleta permanecem em vigor,
e a venda/reposição VIP mantém suas regras existentes. Coberto por regressão
com personagem gratuito, capacidade zero, combate, cura, mana e pausa.

### `restart`
`{"t":"restart"}`, mandado a todos os jogadores quando o servidor começa a desligar
(`data/scripts/gerivia/reconnect_notice.lua`). O cliente web abre a tela "Conexão perdida" e tenta
entrar de novo a cada 30 s. Sem esse aviso, um fim de sessão (hunt idle, mercado) não reconecta.

### `noreconnect`
`{"t":"noreconnect"}`, mandado ~1 s antes de o servidor tirar o personagem de propósito (início da
hunt idle offline, personagem vendido no mercado). O cliente web não reconecta depois disso
(`CharacterList.blockReconnect`). Qualquer outro fim de sessão (queda, publicação) reconecta a cada 30 s.
O `restart` (no desligamento) quase nunca chega, porque o Canary tira os jogadores logo em seguida.

## Revezamento de personagens (VIP)

Código: `data/scripts/gerivia/bot_rotation.lua` (motor), `data/scripts/lib/gerivia_bot_rotation.lua`
(regras, testadas em `gerivia/tests/rotation_test.lua`), configuração em `Gerivia.BotConfig.rotation`.
Plano e decisões: `gerivia/docs/revezamento-plano.md`.

O jogador monta uma fila com os personagens da conta. Quando a vez de um acaba (a stamina chega no
alvo), o servidor tira ele do jogo e coloca o próximo **sem cliente** (`Game.loginBotCharacter`,
C++), que liga o bot com a configuração dele. O personagem sem cliente não cai por "ping timeout"
(`Player::sendPing`, marca `geriviaRotation`). Entrar em outro personagem da conta tira o da vez
(`ProtocolGame::login`) e pausa a fila.

### Cliente → servidor

Toda ação responde com `rotation` (antes, `error` se foi recusada). Só VIP (menos `rot_get` e `rot_stop`).

| Ação | Campos | Validação |
|---|---|---|
| `rot_get` | | |
| `rot_set` | `slots`: `[{id, on, mode, min, hunt}]`, `loop`, `onDeath` | Personagens da conta, sem repetir, até `rotation.maxSlots`; `mode` `spend` (gastar `min` minutos) ou `floor` (até a stamina chegar em `min`); `min` de 30 a 2520, de 30 em 30; `hunt` = id de sala privada que o personagem pode usar (nível) ou `"here"` (onde ele está, mapa aberto); `onDeath` `skip`/`stop`. |
| `rot_start` | | Alguém da fila ligado, com cura configurada e 30 min de stamina acima do alvo; conta sem hunt idle ativa. |
| `rot_pause` | | Fica no personagem atual, com o bot ligado, sem trocar. |
| `rot_resume` | | Volta a revezar (coloca de novo o personagem da vez). |
| `rot_skip` | | Passa a vez agora. |
| `rot_stop` | | Para tudo. O personagem da vez sem cliente sai do jogo; com cliente fica, com o bot desligado. |

### Servidor → cliente

```json
{"t":"rotation","vip":true,"enabled":true,"status":"running","current":16,"next":14,
 "turnLeft":10800,"why":null,"loop":true,"onDeath":"skip","maxSlots":5,"estimate":21600,
 "slots":[{"id":16,"name":"Paladin 1","on":true,"mode":"floor","min":2340,"hunt":"here",
           "huntName":"Onde ele está","state":"turn","why":null,"ready":true}],
 "chars":[{"id":16,"name":"Paladin 1","level":500,"voc":"RP","stamina":2520,"ready":true,"online":true}],
 "hunts":[{"id":"dragons","name":"Dragões","minLevel":60}]}
```

- `status`: `off`, `running`, `paused` (com `why`) ou `done` (terminou, com `why`).
- `state` do cartão: `turn`, `waiting`, `resting` (sem stamina), `dead`, `skipped` (com `why`), `sold`.
- `turnLeft`/`estimate` em segundos; `estimate` = 172800 (48 h) quer dizer que a fila não acaba.
- `switching: true` enquanto a troca está acontecendo.
- O `status` (1 s) ganha `rotation: {current, turnLeft, mine}` quando a fila está rodando.

`{"t":"rotate","next":"Sorcerer 1","in":10}`: mandado a quem está com o jogo aberto antes de a
vez trocar (`in` em segundos; 0 quando a troca é na hora, como em "Continuar"). O cliente guarda
o nome (`CharacterList.followRotation`) e, quando a sessão termina, entra nesse personagem em vez
de reconectar no antigo.

### Banco

`gerivia_bot_rotation` (uma linha por conta: status, personagem da vez, alvo de stamina, opções e
`request`) e `gerivia_bot_rotation_slots` (a fila). O site pausa, continua, passa a vez ou para
gravando `request` (`pause`, `resume`, `skip`, `stop`); o servidor lê a cada
`rotation.requestPollSeconds`. As sessões do bot do revezamento têm `gerivia_bot_sessions.rotation = 1`
e as trocas viram alertas `kind = 'rotation'` em `gerivia_alerts`.

Depois de reiniciar (Server Save, publicação), o servidor espera `rotation.resumeDelaySeconds` e
coloca de novo o personagem da vez de cada conta com a fila rodando. Todas as trocas (fim de vez e
retomada) passam por uma fila: no máximo uma a cada `rotation.switchGapMs` (400 ms) no servidor todo,
porque cada troca salva e carrega um personagem do banco (50 trocas no mesmo instante travavam 3,6 s).
