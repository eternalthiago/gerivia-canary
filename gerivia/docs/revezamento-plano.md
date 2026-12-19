# Revezamento de personagens no bot (plano)

Status: **aprovado pelo Thiago em 28/11; fases 0 a 4 implementadas e testadas localmente em 29/11** (servidor: este repositório; cliente: gerivia-webclient patch 0026; site, app e /admin: gerivia-site). Não publicado.

## O que é

O jogador VIP monta uma fila com os personagens da conta. Para cada um escolhe:

- a **ordem** (botões ▲ ▼);
- a **stamina**: "gastar X horas" ou "caçar até a stamina chegar em Y" (por exemplo, até 39h, para nunca sair do verde);
- a **hunt**: um respawn privado VIP ou "onde o personagem está" (usa a rota/explorar salvos dele).

Quando um termina a vez, o servidor tira ele do jogo e coloca o próximo, que liga o bot com a
configuração dele (cura, magias, alvos, venda/reposição: tudo o que já fica salvo por personagem).
Funciona com o navegador fechado e também com o jogo aberto, para quem quer assistir: o cliente
troca de personagem junto. Tudo por botões no painel do bot do cliente web; nenhum comando de chat.

## Decisões já tomadas (Thiago, 28/11)

| Pergunta | Decisão |
|---|---|
| Quem troca de personagem | **O servidor**. Com o cliente aberto, ele recebe o aviso e entra sozinho no próximo personagem. |
| Quem pode usar | **Só VIP**. Sem VIP a aba aparece com o cadeado e o botão "Ser VIP". |
| Stamina | **As duas opções** por personagem ("gastar X h" ou "até Y h"), de 30 em 30 min. |
| Entrar em outro personagem da conta com o revezamento rodando | **Pausa e deixa entrar.** Entrar no personagem que está na vez só assume o controle dele, sem pausar. |
| Teto de horas por dia | **Sem teto** na primeira versão; `maxHoursPerDay` fica no config (0) para ligar se a economia sentir. |
| Hunt no revezamento | **Sala privada ou "onde ele está"** (respawn público, com `shareRespawn`). O painel recomenda a sala privada. |

## Como funciona hoje (o que o plano aproveita)

- O bot só roda com o personagem **dentro do mundo** (`online_bot.lua`). Fechar o cliente não tira o
  personagem: o Canary só solta a conexão (`ProtocolGame::release`), e o bot chama
  `player:resetIdleTime()` para não ser desconectado por inatividade.
- Voltar a um personagem que está no mundo sem cliente já funciona: o login encontra o personagem
  (`foundPlayer`) e só liga o cliente a ele (`ProtocolGame::connect`).
- A conta só pode ter **1 personagem online** (`maxPlayersOnlinePerAccount = 1`). O revezamento é
  sempre um personagem por vez, e essa regra continua valendo.
- A configuração do bot fica no KV de cada personagem (`gerivia-bot`), e o respawn privado também
  (`privateHunt`). Cada personagem já tem "o bot dele".
- O bot online está **sem limite diário** (`unlimitedOnline = true`; os limites de 3 h / 8 h VIP ainda
  estão no config, mas desligados). O que limita hoje é só a stamina.
- Stamina offline (`regenerate_stamina.lua`): depois de 10 min fora, 1 min de stamina a cada 3 min
  offline até 39h, e 1 a cada 6 min de 39h a 42h.
- A hunt idle offline não coloca ninguém no mundo: ela calcula o resultado no próximo login. Por
  isso ela não serve de base para o revezamento, que precisa do personagem caçando de verdade.
- O Server Save diário (06:00, `globalServerSaveShutdown = true`) e as publicações reiniciam o
  servidor. As sessões abertas do bot são fechadas com o motivo `restart`.

## Como o personagem entra sem cliente

Função nova em C++ (`Game.loginBotCharacter(guid)` no Lua), a única parte em C++:

1. carrega o personagem como o login normal (`IOLoginData`), com as mesmas recusas: banido,
   namelock, anunciado no mercado, conta sem VIP, servidor fechando;
2. coloca no mapa (posição do logout, ou templo) e roda os eventos de login (`onLogin`: stamina
   offline, retorno da sala privada para o templo, HUD...);
3. marca o personagem como "do revezamento" (flag no `Player`, sem cliente).

Para sair, o servidor usa a mesma saída de `player:remove()`: salva e roda o `onLogout`.

Login de um cliente com o revezamento rodando (`ProtocolGame::login`):

- **mesmo personagem que está na vez**: nada muda, o cliente assume o personagem (como hoje);
- **outro personagem da conta**: antes da conferência de "1 personagem por conta", o personagem
  marcado como do revezamento sai do jogo (salvo). O revezamento fica **pausado**, com o motivo
  "você entrou com Fulano". Um personagem que não é do revezamento continua bloqueando como hoje.

**Fase 0 é uma prova técnica disso** num servidor local, antes de qualquer tela.

### Com o jogo aberto (para assistir)

1. Faltando 10 s para a troca, o servidor manda `{"t":"rotate","next":"Beltrano","in":10}` no canal
   do bot (201). O cliente mostra "Trocando para Beltrano em 10 s".
2. O servidor tira o personagem atual (manda `noreconnect` antes, para o cliente não tentar voltar
   nele) e coloca o próximo no mundo.
3. O cliente entra em Beltrano pelo mesmo login que já usa para reconectar. Como Beltrano já está
   no mundo, o cliente só se liga a ele.
4. Se o cliente não conseguir (aba fechada, celular dormindo), o revezamento continua do mesmo jeito.

## Regras da vez

**Começa a vez** quando o personagem anterior saiu. O personagem entra, vai para a hunt escolhida
(sala privada: teletransporte, como hoje; "onde está": a posição em que saiu) e liga o bot. Ele
precisa ter **pelo menos 30 min de stamina acima do alvo**; se não tiver, é pulado nesta volta
("descansando").

**Termina a vez** (vai para o próximo):

| Motivo | O que acontece |
|---|---|
| Chegou na stamina escolhida | Normal. O personagem sai e o próximo entra. |
| Acabaram as poções de vida e não há reposição | Sai e o próximo entra. O personagem fica marcado "sem supply" até o jogador ver. |
| Mudou de andar / rota bloqueada / não conseguiu entrar na sala | Igual: pula, com o motivo no cartão. |
| Morreu | Padrão: o próximo entra e esse fica "morreu" só nessa vez: quando outro começa a vez, ele volta para a fila (19/12; antes ficava fora até o jogador religar). Opção no painel: "Se alguém morrer: parar tudo". |
| Personagem vendido no mercado / anunciado | Sai da fila sozinho. |

**Pausa** (ninguém entra até o jogador apertar Continuar): o jogador desligou o bot à mão, saiu do
jogo pelo botão de sair, entrou com outro personagem da conta ou começou uma hunt idle offline.

**Para tudo**: o VIP acabou, o jogador apertou Parar, ou ninguém da fila tem stamina para mais uma
vez (status "terminou", com o resumo).

**Inventário cheio**: igual ao bot de hoje, não para (só o alerta). Como todos são VIP, a venda
automática esvazia a mochila.

**Repetir a fila**: botão. Ligado, depois do último volta ao primeiro, se ele tiver stamina de novo.
Desligado, termina no último.

**Server Save e publicação**: o status fica gravado no banco. Ao subir, o servidor espera 2 min e
volta a colocar no mundo o personagem que estava na vez, um por conta a cada 0,5 s, para não
pesar. A vez dele continua de onde parou (a meta de stamina é guardada, não o tempo).

### Conta de stamina (para o jogador entender)

Com N personagens, cada um caçando H horas, cada um fica offline (N − 1) × H horas e recupera
cerca de (N − 1) × H / 3. Com **4 ou mais personagens a fila nunca acaba**: a conta caça 24 h com
stamina verde. Com 2 ou 3, a fila vai descendo e termina. O painel mostra uma estimativa: "A fila
dura cerca de 14 h".

## Painel do bot no cliente web: aba nova "Revezar"

```
┌ Revezar ─────────────────────────────────────────────────┐
│ Agora: Fulano  •  falta 1h20 de stamina  →  depois: Beltrano │
│ [ Pausar ]  [ Passar a vez ]  [ Parar ]                      │
│                                                              │
│ 1 ▲▼ [Ligado]  Fulano  EK 182   ████████░ 40h10  NA VEZ      │
│      Stamina: [Até] [−] 39h00 [+]    Hunt: [Sala: Dragões ▾] │
│ 2 ▲▼ [Ligado]  Beltrano  MS 140 ████████░ 41h30  ESPERANDO   │
│      Stamina: [Gastar] [−] 3h00 [+]  Hunt: [Onde ele está ▾] │
│ 3 ▲▼ [Desligado] Ciclano RP 90  █████░░░░ 30h00              │
│      ⚠ Falta configurar a cura: entre nele uma vez           │
│                                                              │
│ [Repetir a fila: Sim]  [Se alguém morrer: Pular]             │
│ A fila dura cerca de 14 h.         [ Começar revezamento ]   │
└──────────────────────────────────────────────────────────────┘
```

- Os cartões listam todos os personagens da conta (até 5 na fila, `rotation.maxSlots`).
- Barra de stamina colorida (verde acima de 39h, laranja abaixo de 14h).
- "Hunt" abre a lista das salas privadas que o personagem pode usar (nível) e "Onde ele está".
- Personagem sem cura configurada não pode ser ligado na fila: o cartão mostra o aviso. A
  configuração do bot continua sendo feita no próprio personagem, como hoje.
- Status de cada cartão: na vez, esperando, descansando (sem stamina), morreu, sem supply, pulado
  (com o motivo), vendido.
- Sem VIP: a aba mostra o cadeado e o botão "Ser VIP".
- Tutorial: um passo novo ("Revezar personagens") no tutorial do painel.

## Protocolo (canal do bot, opcode 201)

Cliente → servidor (todas validadas no servidor; resposta: `rotation`, ou `error` + `rotation`):

| Ação | Campos | Validação |
|---|---|---|
| `rot_get` | | |
| `rot_set` | `slots`: `[{id, on, mode, min, hunt}]`, `loop`, `onDeath` | VIP; personagens da conta, sem repetir; até `maxSlots`; `mode` `spend`/`floor`; `min` múltiplo de 30, de 30 a 2520; `hunt` = id de sala que o personagem pode usar ou `"here"`; `onDeath` `skip`/`stop`. |
| `rot_start` | | VIP; ao menos um ligado com cura configurada e stamina; conta sem hunt idle ativa. |
| `rot_pause` / `rot_resume` / `rot_stop` | | |
| `rot_skip` | | Passa a vez agora. |

Servidor → cliente:

- `{"t":"rotation","status":"running","current":123,"next":456,"turnLeft":4800,"loop":true,"onDeath":"skip","estimate":50400,"slots":[{"id":123,"name":"Fulano","level":182,"voc":"EK","stamina":2410,"on":true,"mode":"floor","min":2340,"hunt":"dragons","huntName":"Dragões","state":"turn","why":null,"ready":true}]}`.
  Mandado ao abrir a aba, depois de cada ação e a cada mudança de vez.
- `{"t":"rotate","next":"Beltrano","in":10}`: o cliente se prepara para trocar.
- `status` (já existe) ganha `rotation: {current, turnLeft}` para a barra do bot mostrar "Revezando".

Documentação no `bot-hud-protocolo.md` quando for implementado.

## Banco

Criadas pelo `db_setup.lua`, como as outras.

```sql
CREATE TABLE IF NOT EXISTS `gerivia_bot_rotation` (
  `account_id` INT NOT NULL PRIMARY KEY,
  `status` ENUM('off','running','paused','done') NOT NULL DEFAULT 'off',
  `current_player_id` INT NULL,
  `turn_started_at` BIGINT NOT NULL DEFAULT 0,
  `turn_target_stamina` INT NOT NULL DEFAULT 0,   -- minutos; a vez acaba ao chegar aqui
  `loop` TINYINT NOT NULL DEFAULT 1,
  `on_death` ENUM('skip','stop') NOT NULL DEFAULT 'skip',
  `pause_reason` VARCHAR(100) NOT NULL DEFAULT '',
  `request` ENUM('','pause','resume','stop','skip') NOT NULL DEFAULT '', -- pedidos do site
  `updated_at` BIGINT NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS `gerivia_bot_rotation_slots` (
  `account_id` INT NOT NULL,
  `position` TINYINT NOT NULL,
  `player_id` INT NOT NULL,
  `enabled` TINYINT NOT NULL DEFAULT 1,
  `stamina_mode` ENUM('spend','floor') NOT NULL DEFAULT 'floor',
  `stamina_minutes` INT NOT NULL DEFAULT 2340,
  `hunt` VARCHAR(40) NOT NULL DEFAULT 'here',
  `state` VARCHAR(20) NOT NULL DEFAULT 'waiting',
  `state_reason` VARCHAR(100) NOT NULL DEFAULT '',
  `last_turn_at` BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (`account_id`, `position`),
  UNIQUE KEY (`player_id`)
);

ALTER TABLE `gerivia_bot_sessions` ADD COLUMN `rotation` TINYINT NOT NULL DEFAULT 0;
```

Os alertas de troca ("Beltrano entrou na vez", "Fulano morreu, pulando") vão para `gerivia_alerts`
com `kind = 'rotation'`. O dono de cada personagem é conferido de novo a cada vez (o mercado pode
trocar o personagem de conta).

Configuração em `gerivia_bot_config.lua`:
`rotation = { enabled = true, vipOnly = true, maxSlots = 5, minAboveTarget = 30, warnSeconds = 10, resumeDelaySeconds = 120, maxHoursPerDay = 0 }`.

## Site, app e admin

- **Conta (site e app do celular)**: cartão "Revezamento" com quem está na vez, quanto falta, a
  fila e o histórico do dia (XP e gold por personagem, a partir de `gerivia_bot_sessions`). Botões
  Pausar, Continuar, Passar a vez e Parar, gravados em `request`; o servidor lê a cada 30 s. A
  montagem da fila fica só no cliente.
- **Notificação no app**: troca de vez, morte e fim da fila (alertas `rotation`).
- **/admin**: contas revezando agora, personagens sem cliente no mundo, gold e XP do bot no dia,
  botão "Parar revezamento" por conta e o interruptor geral (`rotation.enabled`).

## Abuso e economia

- Só VIP, um personagem por vez (regra do Canary mantida), no máximo 5 na fila.
- Com 4 ou mais personagens a conta caça 24 h por dia. A trava `maxHoursPerDay` fica no config
  (0 = sem teto, decisão do Thiago) para ligar se a economia sentir.
- Hunt "onde ele está" num respawn público deixa um personagem ocupando o respawn 24 h. O
  `shareRespawn` continua valendo (não rouba criatura de outro jogador). Permitido, com a sala
  privada recomendada no painel.
- O gold novo vem da venda automática VIP, que já existe; o /admin passa a mostrar o gold do bot
  por dia para acompanhar.
- Personagem do revezamento sem cliente conta como online (ranking de online, "quem está online").
  Pode aparecer com uma marca "(bot)" no site.

## Casos de borda

| Caso | Comportamento |
|---|---|
| Personagem entra numa hunt pública cheia de monstros | Proteção de login do Canary + o bot liga logo; se morrer, regra de morte. |
| Sala privada ocupada ou inexistente | Pula com o motivo (não caça no mapa aberto sem o jogador escolher). |
| Personagem com hunt idle offline ativa | Não pode estar na fila; começar uma hunt idle pausa o revezamento. |
| Personagem anunciado ou vendido no mercado | Pulado / sai da fila. |
| Conta banida ou VIP vencido no meio | Para tudo, tira o personagem do jogo. |
| Servidor cai no meio da troca (nenhum personagem no mundo) | Ao subir, coloca o `current_player_id`; se ele não puder, o próximo. |
| Jogador desliga o bot à mão no personagem da vez | Pausa (não troca sozinho). |
| Jogador assume o personagem da vez e anda com ele | Continua sendo a vez dele; a stamina gasta conta. |
| Dois pedidos ao mesmo tempo (cliente e site) | O servidor aplica em ordem; o último vence. |
| Stamina abaixo do alvo ao começar | Personagem "descansando", vai para o próximo. |

## Fases

| Fase | O que entra | Pronto quando |
|---|---|---|
| 0. Prova técnica | `Game.loginBotCharacter`, flag do revezamento, saída, login de outro personagem que pausa. Teste local (Docker de teste). | Personagem entra sem cliente, caça com o bot, sai salvo; cliente assume e troca. |
| 1. Servidor | Tabelas, `Gerivia.Rotation` (fila, vez, motivos), retomada depois do Server Save, protocolo 201, alertas. Testes no `bot_mock.lua` (fila, stamina, morte, supply, VIP, mercado, restart). | Testes passando e revezamento de 3 personagens rodando no local, inclusive depois de reiniciar. |
| 2. Cliente web | Aba "Revezar", aviso e troca automática (`rotate`), "Revezando" na barra, passo do tutorial. | Prints no PC e no celular; troca assistida funcionando. |
| 3. Site, app e admin | Cartão da conta, botões por `request`, notificações, tela no /admin. | Pausar/Parar pelo celular funciona. |
| 4. Carga e publicação | 50 contas revezando no teste de carga; publicar pelo /admin/publicar. | Sem atraso novo no tick; Thiago aprova a publicação. |

## Resultado da fase 0 (29/11, teste local)

- `Game.loginBotCharacter` coloca o personagem no mundo sem cliente, com o `onLogin` normal; a
  saída (`player:remove()`) salva posição, `lastlogout` e fecha a sessão do bot.
- O cliente web assume esse personagem pelo login normal, com o bot ligado.
- Entrar em outro personagem da conta tira o do revezamento ("saiu porque a conta entrou com...").
- Achado: o Canary tira quem está sem cliente por "ping timeout" em 60 s quando pode sair (fora de
  combate) e limpa o alvo a cada 5 s. Para o personagem do revezamento isso foi desligado em
  `Player::sendPing`. O bot com o jogo fechado de antes (sem revezamento) continua como era.

## Teste de carga (fase 4, 29/11, Canary local com 2 CPUs)

50 contas VIP com 3 personagens cada, revezando ao mesmo tempo (50 personagens sem cliente com o bot ligado).
Medida: atraso do relógio de eventos do Lua (sondagem a cada 50 ms; sem carga dá 50 ms de média e 59 ms de máximo).

| Momento | Média | Máximo |
|---|---|---|
| Retomada das 50 filas depois de reiniciar | 50,7 ms | 418 ms (uma vez, junto com a inicialização) |
| 50 personagens caçando, sem troca | 50,3 ms | 55 a 73 ms |
| 50 fins de vez no mesmo instante, **sem** fila de trocas | 112 ms | **3.617 ms** |
| 50 fins de vez no mesmo instante, **com** fila de trocas (1 a cada 400 ms) | 52 ms | 126 ms |

Cada troca salva um personagem e carrega outro do banco (uns 70 ms); por isso todas as trocas passam por
uma fila (`rotation.switchGapMs`). Com 50 trocas juntas, a última acontece uns 20 s depois do previsto.

## Fora do escopo agora

- Editar o bot (cura, magias) de um personagem que está offline. Possível depois: "copiar a
  configuração do bot de outro personagem".
- Revezar personagens de contas diferentes.
- Andar sozinho até uma hunt pública distante (o personagem caça onde saiu ou na sala privada).
