# Painel do Gerivia: canal com o cliente web (versão 1)

Tudo o que antes só se fazia pelo `!menu` e pelos comandos de jogador (`!idle`, `!missoes`, `!tasks`,
`!boost`, `!eventos`, `!conquistas`, `!ranking`, `!mercado`, `!tutorial`) tem uma tela com botões no
cliente web. O servidor continua dono das regras: o cliente pede a tela, recebe o estado e manda
ações; cada ação é validada aqui e chama as mesmas funções que os menus antigos chamavam.

Código do servidor: `data/scripts/gerivia/panel_hud.lua`. Cliente: módulo `game_gerivia_painel`
(patch 0023 do gerivia-webclient). O bot continua com o canal próprio (opcode 201,
`bot-hud-protocolo.md`); a tela "bot" do painel só abre esse painel.

## Transporte

- *Extended opcode* do OTClient **203** (`Gerivia.Panel.Config.opcode`). O 201 é do bot, o 202 do saldo
  e o 79 do HUD lateral.
- Um objeto JSON por mensagem. Cliente → servidor tem `a` (ação); servidor → cliente tem `t` (tipo).
- Limite: 8 mensagens por segundo por personagem (as outras são ignoradas) e 8 KB por mensagem.
- Texto em UTF-8; o cliente converte para Latin-1 antes de desenhar.

## Cliente → servidor

| `a` | Campos | O que faz |
|---|---|---|
| `hello` | | Registra o painel. Resposta: `hello` com `badges`. |
| `bye` | | Esquece o painel (o `!menu` volta a avisar em texto). |
| `badges` | | Pede só os selos dos botões. |
| `open` | `s` (tela), mercado: `view`, `id`, `q` | Resposta: `screen`. |
| `do` | `s`, `op` e os campos da ação | Resposta: `result`, depois `screen` da mesma tela (menos quando o personagem sai do jogo). |

### Telas (`s`)

`home`, `idle`, `training`, `missions`, `tasks`, `boosts`, `events`, `achievements`, `ranking`, `tournament`,
`tutorial`, `market`, `bot`, `support`. Sistema desligado no servidor: `d.unavailable` com o motivo.

Tela `idle` (07/12, cartões como os das hunts do bot): cada área em `d.areas` traz `monsters`
(`[{name, look:{t,h,b,l,f,a,x}}]`, também nas trancadas), e as liberadas trazem ainda `lootIds` (ids dos
itens de `loot`, mesma ordem) e `difficulty` (`easy`, `medium` abaixo do nível recomendado ou eficiência
< 75%, `hard` quando pode recuar cedo).
Desde 09/12 a lista tem as mesmas hunts do bot (ids das hunts do bot; as 6 feitas à mão mantêm os ids
antigos e respondem também pelo id da hunt do bot), `d.level` (nível do personagem, para o filtro) e, com
`{"a":"open","s":"idle","id":<área>}`, `d.detail = {id, killsPerHour, xpPerKill, loot:[{id,name,chance,value,rare}]}`
(chance por abate, 0..1) só da área pedida, para o passo "Loot" do assistente.

Tela `training` (09/12, treino offline sem ir às estátuas; `lib/gerivia_training.lua`): `vip`, `canStart`,
`reason` (por que não dá agora), `skills` (`[{key, label, level, recommended}]`, chaves `sword`, `axe`,
`club`, `distance`, `magic`, `fist`), `recommended` (chave), `why` (motivo da recomendação),
`bankSeconds` (tempo de treino guardado), `maxSeconds` (43200 = 12 h por saída), `minSeconds` (600) e
`appUrl`. Recomendação: magos nível mágico, paladino distância, monge punhos; knight e sem vocação a
arma na mão, senão a melhor skill de corpo a corpo.

### Ações (`do`)

| `s` | `op` | Campos | Validação no servidor |
|---|---|---|---|
| `idle` | `start` / `group` | `area` (id), `hours` | Área existe, horas inteiras de 1 ao máximo (VIP ou não); `Idle.check` (PZ, nível, stamina, gold, uma por conta/IP). `group` só para o líder da party. |
| `training` | `start` | `skill` (chave) | Skill da lista; VIP (`Config.training.vipOnly`); sem combate; sem hunt idle; pelo menos 10 min de treino guardado. Marca a skill, manda `noreconnect` com `kind` `training` (opcode 201) e tira o personagem 1,5 s depois. Sem tela nova. |
| `invite` | `accept` / `refuse` | `leader` (guid) | `GroupHunt.answer` confere se o convite existe. |
| `missions` | `claim` | `scope` (`daily`/`weekly`), `id` | `Missions.claim`. |
| `tasks` | `claim` / `reroll` | `slot` (inteiro) | `Tasks.claim` / `Tasks.reroll`. |
| `boosts` | `use` | `id` (produto) | Produto existe; `Boosts.use` (tem na conta, pode usar agora). |
| `tutorial` | `restart` / `skip` | | |
| `market` | `buy` | `id`, `price` | Anúncio ativo, preço fixo, em gold, e `price` igual ao preço atual (se mudou, não compra). |
| `market` | `bid` | `id`, `amount` | Valor inteiro, positivo, finito, até 10 bi; procedure confere o lance mínimo. |
| `market` | `cancel` | `id` | Procedure confere dono e se há lance. |
| `market` | `deposit` / `withdraw` | `amount` (valor ou `"all"`) | Igual ao `bid`. |
| `market` | `sell_item` | `id`, `tier`, `count`, `mode`, `price` | Item limpo na mochila com esse id/tier e essa quantidade; mais de 1 só se empilha (até 100); `mode` da lista; preço como no `bid`. |
| `market` | `sell_character` | `id`, `mode`, `price` | Outro personagem da mesma conta. |
| `support` | `create` | `category`, `subject`, `body`, `client` (versão do cliente, texto livre) | Assunto da lista, título com 4 a 120 caracteres, texto com 10 a 2000; até 5 chamados abertos e 6 mensagens por hora por conta. Volta para a lista. |
| `support` | `reply` | `id`, `body` | Chamado da própria conta (reabre se estava fechado). Volta para a conversa. |

Tela `support`: `view` = `home` (lista: `tickets`, `sending` = os que ainda vão para o site, `canOpen`),
`new` (formulário: `categories`, `maxBody`) ou `ticket` com `id` (`ticket.messages` = `[{s, b, t}]`, `s` = 1 para
a equipe). Abrir a conversa marca a resposta como lida. Ver `data/scripts/gerivia/support.lua`.

Valores de gold aceitam número ou texto (`150000`, `150k`, `1,5kk`). No mercado o campo `back`
(`home`, `items`, `characters`, `listing`, `mine`) diz para qual vista voltar depois da ação.

## Servidor → cliente

- `{"t":"hello","v":1}` no login (o cliente responde `hello`); depois do `hello` do cliente vem
  `{"t":"hello","v":1,"badges":{...}}`.
- `{"t":"badges","badges":{"total":2,"missions":1,"tasks":1,"boosts":3,"tutorial":1}}`: prêmios para
  resgatar e boosts guardados (`total` não conta boosts).
- `{"t":"screen","s":"missions","d":{...}}`: estado da tela. Tempos vêm em segundos restantes
  (`left`, `startsIn`); o cliente faz a contagem regressiva.
  Em `missions`, cada `scopes[].list` já vem ordenada: primeiro as para resgatar (`done` e não
  `claimed`), depois as em andamento da mais perto de completar (`cur`/`goal`), por fim as resgatadas.
  O cliente mostra na ordem recebida.
- `{"t":"result","s":"tasks","op":"claim","ok":true,"text":"..."}`.
- `{"t":"open","s":"home"}`: abrir uma tela (comando antigo digitado com o painel ligado).
- `{"t":"invite","leader":123,"leaderName":"...","area":"...","hours":3,"supplies":300,"seconds":30}`:
  convite de hunt idle em grupo, com Aceitar/Recusar no painel.
- `{"t":"support","unread":1,"ticket":55,"text":"..."}`: a equipe respondeu um chamado (o jogador também
  recebe a mensagem no chat). O cliente pode abrir a tela `support` nesse chamado.
- `{"t":"error","text":"..."}`.

## Comandos antigos

`panel_hud.lua` troca, no `onStartup` (depois de todos os scripts carregarem), as entradas de
`Gerivia.Menu` (`main`, `bot`, `idle`, `market`, `missions`, `tasks`, `boosts`, `events`,
`achievements`, `ranking`, `guildRanking`) e `Gerivia.Tutorial.show`:

- jogador com o painel: o comando abre a tela nova;
- GM sem painel (conta GAMEMASTER ou grupo 4+): as janelas antigas, para depuração;
- jogador sem painel: mensagem dizendo para usar o painel do cliente web.

O convite da hunt em grupo usa o painel quando existe e a janela antiga quando não. Os
subcomandos do `!bot` (`!bot cura ...`, `!bot lider ...`) continuam respondendo.
