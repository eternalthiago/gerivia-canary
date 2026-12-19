# Gerivia: sistemas próprios sobre o Canary

Este fork do [Canary](https://github.com/opentibiabr/canary) adiciona os sistemas do Gerivia.
Mapa, cliente e gráficos não fazem parte deste repositório.

## O que já está pronto

| Sistema | Arquivos | Como usar |
| --- | --- | --- |
| Hunt idle offline | `data/scripts/gerivia/idle_hunt.lua`, `data/scripts/lib/gerivia_idle_*.lua` | `!idle` lista as áreas; `!idle bosque, 8` inicia 8 h e desloga. O resultado é calculado no próximo login. Desde 09/12 tem as mesmas hunts do bot: 6 áreas feitas à mão e as outras montadas no boot dos monstros do datapack (`Gerivia.ensureIdleAreas`, XP, vida e loot; preços de `gerivia_bot_sell_prices.lua`). Teste e relatório: `luajit gerivia/tests/idle_areas_gen_test.lua data/scripts data-otservbr-global/monster`. |
| Treino offline pelo painel (VIP) | `data/scripts/lib/gerivia_training.lua`, `panel_hud.lua` (tela `training`), `Gerivia.Config.training` | Painel > Treino offline: o VIP escolhe a skill (o painel recomenda pela vocação e pela arma na mão) e sai para treinar sem ir às estátuas. Mesmo treino do Canary (`offline_training.lua`). Ao sair (treino ou hunt idle), o cliente não reconecta e abre o app do site (`Gerivia.Config.app.url`; `noreconnect` com `go` no opcode 201). Teste: `luajit gerivia/tests/training_mock.lua data/scripts`. |
| Tabela `idle_hunts` | `data/scripts/gerivia/db_setup.lua` | Criada sozinha na inicialização do servidor. |
| Loot automático | `config.lua.dist` (`autoLoot = true`, `autoBank = true`) + `newbie_vip.lua` | Ligado por padrão para todo personagem; `!autoloot off/on/all`. Ouro vai para o banco. |
| Bônus de iniciante (7 dias) | `data/scripts/gerivia/newbie_vip.lua` | +50% XP e 20% de chance de rolagem extra de loot nos 7 primeiros dias da conta; também vale no idle. |
| 24 h de VIP grátis | `data/scripts/gerivia/newbie_vip.lua` | No primeiro login de cada conta, uma vez. |
| Menus no jogo | `data/scripts/gerivia/menus.lua` | Janelas antigas, hoje só para GM (depuração) e jogador sem o cliente web: no cliente web tudo fica no painel com botões (`panel_hud.lua`, opcode 203, `gerivia/docs/painel-protocolo.md`) e `!menu`, `!bot`, `!idle`, `!missoes`... abrem a tela nova. Hunts idle com estimativa e escolha de horas; bot com cura, mana, magias (só as que o personagem sabe), alvos (criaturas na tela), rota, respawn privado, venda e reposição VIP. `!idle` e `!bot` sem parâmetros abrem o menu de cada um. |
| Respawn privado do bot (VIP) | `data/scripts/gerivia/private_hunt.lua`, `data/scripts/lib/gerivia_private_hunt_config.lua` | O VIP escolhe a hunt no menu; ao ligar o bot vai para uma sala só dele, com criaturas que renascem a cada 30 s. Ao desligar, sair ou morrer, a sala é liberada. **As salas precisam ser montadas no mapa** e cadastradas no config (entrada, limites, pontos de spawn e rota). |
| Respawn dividido (sem VIP) | `online_bot.lua` (`shareRespawn`) | Sem VIP o bot caça no mapa normal. Com outro jogador no respawn ele não ataca criatura que está brigando com o outro ou que está mais perto dele. |
| Bot online (idle com o personagem logado) | `data/scripts/gerivia/online_bot.lua`, `data/scripts/lib/gerivia_bot_config.lua` | `!bot` mostra status e comandos. Alvo, magias de ataque, cura por magia e poção, mana, rota (cavebot) e loot automático. Anda com `player:autoWalk` (caminhada suave) e, sem rota, explora sozinho em volta de onde foi ligado (`walkMode`: auto, route, explore, stay). Limite de 3 h/dia (VIP 8 h). Mochila com 3 espaços ou menos (`bag` na config): VIP compra uma backpack pelo banco (até 3 por sessão); sem VIP recebe aviso no jogo e no app. Só por falta de espaço: com pouca capacidade (oz) não compra. |
| HUD do bot no cliente web | `data/scripts/gerivia/online_bot_hud.lua`, doc `gerivia/docs/bot-hud-protocolo.md` | Canal JSON no extended opcode 201: estado, status a cada 1 s, alertas e pedidos (ligar/desligar, % de cura, magias, alvos, rota, modo de andar, venda/reposição VIP), tudo validado no servidor. |
| Sessões do bot no site | `online_bot.lua` + tabela `gerivia_bot_sessions` | Cada vez que o bot liga, grava uma sessão com as configurações em JSON; a cada minuto atualiza XP, abates, poções, venda e reposição; ao desligar grava o motivo. Sessões abertas quando o servidor cai são fechadas com motivo `restart` na inicialização. |
| Alertas do bot | `online_bot.lua` + tabela `gerivia_alerts` | Vida baixa, poucas poções, capacidade, jogador por perto (pausa o ataque), morte e fim do bot. Aparecem no jogo e ficam no banco para o site. |
| Revezamento de personagens (VIP) | `data/scripts/gerivia/bot_rotation.lua`, `data/scripts/lib/gerivia_bot_rotation.lua`, C++ `Game.loginBotCharacter` | Aba "Revezar" do painel do bot: fila com os personagens da conta, ordem, stamina de cada um (gastar X ou até Y) e hunt (sala privada ou onde ele está). Quando a vez acaba, o servidor tira o personagem e coloca o próximo sem cliente, com o bot dele; com o jogo aberto o cliente entra junto. Volta sozinho depois do Server Save. Tabelas `gerivia_bot_rotation` e `gerivia_bot_rotation_slots`; protocolo em `gerivia/docs/bot-hud-protocolo.md`, plano em `gerivia/docs/revezamento-plano.md`. |
| App do celular: bot ao vivo e controles | `data/scripts/gerivia/app_remote.lua`, `Gerivia.Config.app` | A cada 15 s grava o estado de cada bot ligado (o mesmo status do painel do bot) em `gerivia_bot_live`; a cada 5 s lê `gerivia_bot_requests` (gravados pelo site em `/app`) e pausa, continua, desliga ou liga o bot. Ligar só com o personagem no jogo; bot do revezamento fica com os botões do revezamento. Hunt idle pelo app: `idle_remote.lua` (`gerivia_idle_requests`). |
| Equipe pelo MCP do site: suporte no jogo | `data/scripts/gerivia/admin_remote.lua`, `Gerivia.Config.admin` | A cada 5 s lê `gerivia_admin_requests` (gravados pelo MCP do site) e aplica: templo, apagar personagem (só fora do jogo e sem anúncio), expulsar, banir/desbanir **por conta** (para o revezamento e tira do jogo), aviso para todos e ouro no banco. Confere conta e personagem de novo na hora. Teste: `luajit gerivia/tests/admin_remote_mock.lua`. |
| Equipe no site: configuração do bot | `data/scripts/gerivia/online_bot_admin.lua`, `Gerivia.Config.admin` | `/admin/personagens` no site. A cada 5 s lê `gerivia_bot_admin_requests` (`read` ou `edit` com as mudanças em JSON) e aplica com as mesmas validações do painel do bot (`BotHud.apply`, `validateHealRules`, `PrivateHunt.chooseWith`), online ou fora do jogo (`Game.getOfflinePlayer`; o KV tem cache, por isso o site não grava `kv_store`). Tudo ou nada; o pedido volta com motivo, antes e depois. Troca de hunt com o bot ligado é recusada (teleportaria). Retrato em `gerivia_bot_settings_snapshot`: depois de cada pedido e até 30 s depois de qualquer mudança com o personagem no jogo. `observe` (`{"gm": guid}`): liga o modo fantasma no GM (grupo ≥ 4) e o leva para o lado do jogador, só com os dois no jogo (GM já entra invisível pelo `login.lua`). Visão ao vivo: a cada 2 s grava em `gerivia_bot_admin_watch.data` um mapinha 15x11 (chão, parede, campos, criaturas com vida, alvo, modo do bot, última magia, último motivo de parada) só de quem o site marcou com `until_at` no futuro. Teste: `luajit gerivia/tests/bot_admin_mock.lua`. |
| Desempenho para o MCP | `data/scripts/gerivia/server_stats.lua`, `Gerivia.Config.stats` | A cada minuto grava em `gerivia_server_stats` online, bots, monstros e o atraso do jogo (média e máximo), por 30 dias. Teto medido em 07/12: ~230 com bot (atraso > 300 ms acima disso). |
| Bot equipa o que cai na hunt | `online_bot_loot.lua` (`Bot.dropEquipStart`, `Bot.equipDropUpgrade`), regras em `online_bot_presets.lua` (`Bot.gearDropUpgrades`), `Gerivia.BotConfig.dropEquip` | Ao ligar o bot, monta uma vez a lista dos itens do loot da hunt (tabela `gerivia_gear_items.lua`: arma, escudo, elmo, armadura, calça, bota) que servem para a vocação e o nível e são melhores que o equipado. No drop (`monsterPostDropLoot`, corpo a até 7 sqm) só confere a lista: o primeiro que cai é equipado e o antigo vai para a mochila; sai da lista o que não é melhor que o novo. Lista vazia = custo zero. Respeita "não lootear", cap e mochila cheia. Anel e amuleto ficam de fora (não estão na tabela). Party: chamar `Bot.equipDropUpgrade(membro, item)`. |
| VIP: vender loot e repor supplies na hunt | `online_bot.lua` | Pelo menu: itens para vender e, para cada item de reposição, quantos manter. A cada 60 s vende (dinheiro no banco) e compra com o banco. Preços em `gerivia_bot_config.lua`. |
| Boosts (loja e prêmios) | `data/scripts/gerivia/boosts.lua`, `data/scripts/lib/gerivia_boosts.lua` | Boosts guardados por conta na tabela `gerivia_boosts` (o site grava as compras; as conquistas gravam os prêmios). O jogador usa num personagem pelo `!menu` > Boosts (ou `!boost`). Tipos: XP +50% e loot +30% (30 min, 1h30, 3 h), combo XP + loot (1h30), hunt idle turbinada (+25% na próxima hunt idle), bot +2 h além do limite diário e stamina +2 h. O tempo de XP/loot só corre com o personagem online (bot conta) e é salvo a cada minuto. O +XP fica em `data/events/scripts/player.lua`; o loot extra num `EventCallback`. Catálogo copiado para `gerivia_boost_products` para o site. |
| Conquistas e ranking de hunts | `data/scripts/gerivia/achievements.lua`, `data/scripts/lib/gerivia_achievements.lua` | 18 conquistas de hunt idle, bot e gerais, com pontos e prêmios em boosts guardados na conta (desligável em `rewardsEnabled`). Conferidas no login, ao desligar o bot e a cada 10 min com o bot ligado; contam o histórico das tabelas `idle_hunts` e `gerivia_bot_sessions`. No `!menu` (ou `!conquistas` e `!ranking`): progresso de cada conquista, top 10 em pontos e em horas de hunt da semana. A lista é copiada para `gerivia_achievement_defs` na inicialização, e o site lê de lá. GMs (group_id > 1) ficam fora do ranking. |
| Missões diárias e semanais | `data/scripts/gerivia/missions.lua`, `data/scripts/lib/gerivia_missions.lua` | Todo dia cada personagem recebe a missão fixa de presença e mais 3 sorteadas (hunt idle, bot, abates online, horas de hunt); toda semana, 3 semanais (dias com login, diárias resgatadas, idle, bot, abates). O sorteio depende do personagem e do período, então não muda ao reiniciar. Prêmio em ouro no banco e XP (% do nível, fixada no sorteio), resgatado no `!menu` > Missões (ou `!missoes`). Viram à meia-noite de Brasília (`dayUtcOffsetMinutes`); a semana começa na segunda. O progresso é gravado em `gerivia_mission_status` no login, a cada 10 min e no logout, e o site lê de lá. GMs ficam de fora. |
| Mercado de itens e personagens (gold) | `data/scripts/gerivia/market.lua`, `data/scripts/lib/gerivia_market.lua`, `data/scripts/lib/gerivia_market_sql.lua` | `!mercado` (ou `!menu` -> Mercado). Preço fixo e leilão, pagos com a carteira do mercado (gold da conta, depositado do banco). Itens saem da mochila (escrow) e chegam na caixa de entrada do depot; personagem anunciado não entra no jogo e, vendido, troca de conta. Taxa de 5%. Mesmas regras no site: ficam em procedures do MariaDB criadas na inicialização. Comandos: `!mercado <nome>`, `!preco <valor>`, `!lance <id> <valor>`, `!carteira depositar/sacar <valor>`. |
| VIP (+10% XP, idle até 16 h) | `config.lua.dist` (`vipSystemEnabled = true`, `vipBonusExp = 10`) + calculadora | VIP = dias de premium da conta. |
| Aviso de VIP acabando | `data/scripts/gerivia/vip_notice.lua`, `Gerivia.Config.vipNotice`, `player:reloadVip()` (C++) | Janela no cliente web (opcode 205) com 3 dias, 1 dia e 6 h para acabar e depois que acabou, uma vez por faixa por conta. "Renovar" abre `gerivia.com/vip/renovar` por cima do jogo; o servidor confere o banco (a cada 20 s por 30 min, depois a cada 5 min perto do fim) e relê a conta de todos os personagens online quando o pagamento cai. Protocolo: `gerivia/docs/vip-aviso-protocolo.md`. Teste: `luajit gerivia/tests/vip_notice_mock.lua data/scripts`. |
| Aviso "vote hoje" | `data/scripts/gerivia/vote_notice.lua`, `Gerivia.Config.voteNotice`, tabela `gerivia_vote_last` (o site grava) | Faixa no cliente web (opcode 206) para a conta que não votou no TopIdle nas últimas 24 h, com o botão Votar (`gerivia.com/votar`). Confere o banco no login e a cada 10 min (20 s logo depois do clique) e volta na hora em que as 24 h passam. Protocolo: `gerivia/docs/voto-aviso-protocolo.md`. Teste: `luajit gerivia/tests/vote_notice_mock.lua data/scripts`. |
| HUD de GM no cliente web | `data/scripts/gerivia/gm_hud.lua`, `data/scripts/lib/gerivia_gm.lua`, `Gerivia.Config.gmHud` | Para conta de GM: painel com botões dos comandos (invisível, ir até, ficha, puxar, templo, kick, ban, aviso; god: criar item/monstro, dinheiro, salvar), com o que cada um faz e a lista de jogadores online. Manda o comando como fala; a talkaction confere o tipo da conta. Protocolo (opcode 207): `gerivia/docs/gm-hud-protocolo.md`. Teste: `luajit gerivia/tests/gm_hud_mock.lua data/scripts`. |
| Hunt em party com o bot | `data/scripts/gerivia/party_hunt.lua`, `Gerivia.Config.party` | O líder (VIP) chama a party para uma hunt dedicada (menu do bot > Hunt em party). Quem aceita entra numa sala só da party, com mais monstros; o bot de cada um faz o papel da vocação (knight segura e usa exeta res quando um monstro vira para outro, druid cura com exura sio, os outros seguem e atacam o alvo do líder). XP compartilhada; no fim o resultado em ouro (variação do banco) é dividido igual entre quem terminou junto e estava ativo. **Fase de teste**: `Gerivia.Config.party.access = "convidados"` libera a hunt em party e os mercenários só para a equipe, as contas de `gerivia_contas_teste` e as de `gerivia_party_convidados` (`lib/gerivia_party_access.lua`); `"todos"` libera geral. Quem cai (conexão) ou morre vira um mercenário do mesmo papel, sem custo, e a party continua (`party.replaceWithMerc`); o resumo do que aconteceu abre no próximo login (KV `gerivia-party`). Druida sem poção de mana, ou alguém sem nenhuma poção, faz a party inteira sair. Todos os membros precisam ser VIP (cada um repõe pelo banco). Só dentro da party: mana mínima de 70% (`manaLimit`), voltar ao lugar na formação, monge colado no tanque. Valem para todo bot: poção menor quando a escolhida acaba, mana antes da vida quando falta mana para curar, distância limitada ao alcance da magia de alvo, quem cura amigos se cura primeiro. Teste: `luajit gerivia/tests/party_mock.lua data/scripts`. |
| Party de mercenários (VIP) | `data/scripts/gerivia/mercenaries.lua`, `Gerivia.Config.mercs`, `data/events/scripts/player.lua` | Na hunt dedicada, o VIP com a opção ligada (menu do bot) leva summons que completam os papéis que faltam: tanque (puxa os monstros com `selectTarget`), curandeira e arqueiro, controlados por script e com força pelo nível do dono. Ficam com 30% da XP e 20% do ouro ganho; a hunt aceita até 15 níveis abaixo do mínimo. Testes no `party_mock.lua`. |
| Natal e salas temáticas | `data/scripts/gerivia/natal.lua`, `Gerivia.Config.natal`, `seasons`/`themes`/`huntThemes` em `gerivia_private_hunt_config.lua`, `private_hunt_rooms.lua` | Salas das hunts dedicadas com chão e borda pelo tema da hunt. Na época de Natal (01/12 a 06/01): enfeites nas salas, hunt de época Vale dos Yetis (some fora da época) e embrulhos de Natal nos corpos (~1 em 170 abates; 15% deles guardam um boost de XP de 30 min). Teste: `luajit gerivia/tests/natal_mock.lua data/scripts`. |

| Mesmo personagem em dois aparelhos | C++ `ProtocolGame::login` e `stripGeriviaDeviceLine` (`protocolgame.cpp`), doc `gerivia/docs/outro-dispositivo.md` | Entrar no PC com o personagem aberto no celular (ou o contrário): o cliente web pergunta "Entrar aqui fecha lá"; o outro aparelho mostra o aviso e não reconecta sozinho. O antigo só sai depois de conferir a senha. Personagem só com o bot (sem cliente) entra direto. |
luajit gerivia/tests/level_race_mock.lua data/scripts       # corridas de nível 100 e 200: vagas, um por conta, bota e set por vocação

Todos os números ficam em `data/scripts/lib/gerivia_config.lua` e `gerivia_idle_areas.lua`.

## Antes de ligar em produção

- As 5 áreas idle usam criaturas e itens reais do datapack (Rotworms, Minotauros, Ciclopes, Dragões e Aranhas Gigantes), com chances tiradas dos arquivos de monstro. O `value` de cada item é um preço de NPC estimado; confira com os NPCs do servidor.
- Ajuste `killsPerHour`, `recGear` e `suppliesPerHour` de cada área no beta, olhando o lucro real das hunts.
- XP: stages ligados (`rateUseStages = true`, tabela em `data/stages.lua`: x10 até o 8, x9 até o 20, x7 até o 50, x6 até o 100, x3 depois). A hunt idle usa o mesmo multiplicador (`player:getFinalBaseRateExperience()`), porque o `addExperience` do Lua não passa pelos stages.
- Magias: não precisam ser compradas. `data/scripts/gerivia/auto_spells.lua` ensina, ao logar e ao subir de nível, todas as magias instantâneas da vocação que o nível já permite (menos as `needLearn`, da Wheel e dos santuários do monk). Se adicionar magia nova em `data/scripts/spells`, inclua o nome em `AutoSpells.names`.
- O bot usa duas funções novas em C++ (`player:resetIdleTime()` e `player:castSpellByWords(palavras)`, em `src/lua/functions/creatures/player/player_functions.cpp`). Precisa recompilar o servidor. Sem elas o bot ainda cura com poção, ataca e anda, mas não usa magias e o personagem pode ser desconectado por inatividade.
- Os preços de venda e de poções do bot estão em `gerivia_bot_config.lua`, porque o Canary não tem preço de NPC acessível por script. Confira com os NPCs do seu datapack.
- Teste a ordem dos eventos de login com o `RegenerateStamina` do Canary (a stamina final é aplicada 100 ms depois do login).

## Pendente

- Fila de 2 hunts idle para VIP, stamina offline 25% mais rápida e desconto de supplies para VIP.
- Itens VIP (mochila, outfit, montaria, pergaminhos): dependem dos IDs do seu cliente.
- Painel idle no site e pagamento (Mercado Pago com PIX).

## Testes (sem servidor)

```bash
luajit gerivia/tests/run_tests.lua data/scripts/lib        # calculadora + relatório de balanceamento
luajit gerivia/tests/idle_areas_gen_test.lua data/scripts data-otservbr-global/monster  # áreas idle das hunts do bot + relatório
luajit gerivia/tests/integration_mock.lua data/scripts      # fluxo completo com API do Canary imitada
luajit gerivia/tests/bot_mock.lua data/scripts              # bot online, alertas e venda/reposição VIP
luajit gerivia/tests/dragon_contract_test.lua data/scripts  # funções do bot que o Gerivia Dragon embrulha (nome e parâmetros)
luajit gerivia/tests/bless_mock.lua data/scripts            # comprar bless pelo HUD: combate, dinheiro e aviso sempre
luajit gerivia/tests/achievements_db.lua data/scripts       # conquistas (regras); com GERIVIA_TEST_DB=<database> roda os SQLs num MariaDB
luajit gerivia/tests/boosts_db.lua data/scripts             # boosts (regras, idle turbinada); com GERIVIA_TEST_DB roda os SQLs
luajit gerivia/tests/missions_db.lua data/scripts           # missões diárias e semanais; idem com GERIVIA_TEST_DB
python3 gerivia/tools/gerar_precos_venda.py --check         # tabela de venda do bot igual aos NPCs (rode sem --check para gerar)
python3 gerivia/tools/gerar_gear_loja.py --check            # equipamento do assistente (lib/gerivia_gear_items.lua) igual ao items.xml e às lojas
luajit gerivia/tests/panel_mock.lua data/scripts            # painel do cliente (opcode 203): telas, validação e comandos antigos
luajit gerivia/tests/rotation_test.lua data/scripts         # revezamento: stamina offline, fila, paradas, validação e estimativa
luajit gerivia/tests/rotation_turn_mock.lua data/scripts    # revezamento: troca com cliente aberto (aviso antes), última hunt
luajit gerivia/tests/admin_remote_mock.lua                  # pedidos da equipe pelo MCP e desempenho
luajit gerivia/tests/bot_admin_mock.lua                     # configuração do bot pela equipe no site (/admin/personagens)
luajit gerivia/tests/vip_notice_mock.lua data/scripts      # aviso de VIP acabando (opcode 205) e renovação na tela
luajit gerivia/tests/vote_notice_mock.lua data/scripts     # aviso "vote hoje" (opcode 206)
luajit gerivia/tests/gm_hud_mock.lua data/scripts          # HUD de GM (opcode 207)
luajit gerivia/tests/party_mock.lua data/scripts             # hunt em party e mercenários
luajit gerivia/tests/natal_mock.lua data/scripts             # Natal: presentes e hunt de época

luajit gerivia/tests/restart_notice_mock.lua                # aviso "servidor sendo atualizado" (opcode 201 restart)
luajit gerivia/tests/training_mock.lua data/scripts        # treino offline pelo painel: recomendação, validação, saída para o app
luajit gerivia/tests/level_race_mock.lua data/scripts       # corridas de nível 100 e 200: vagas, um por conta, bota e set por vocação
```

O mercado é testado contra um MariaDB de verdade (procedures, corrida entre duas compras, menus e comandos):

```bash
apt install mariadb-server lua-sql-mysql luajit
mariadb -e "CREATE DATABASE gtest CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; CREATE USER 'gt'@'localhost' IDENTIFIED BY 'gt'; GRANT ALL ON gtest.* TO 'gt'@'localhost'"
mariadb gtest < schema.sql
luajit gerivia/tests/market_db_test.lua data/scripts
```

### Mercado: configuração

Os números ficam na tabela `gerivia_market_config` (o jogo e o site leem dela): `fee_gold_bp` (500 = 5%), `fee_brl_bp`, `bid_step_bp` (lance mínimo 5% acima), `anti_snipe_sec` (lance no fim empurra 5 min), `max_active_per_account`, `min_char_level`, `min_price_gold`. Venda em reais fica desligada (`brl_enabled = 0`) até o Thiago ligar; quando ligada, só conta VIP **com Mercado Pago conectado no site** (`gerivia_market_sellers`, gravada pelo site) anuncia em reais, só a preço fixo. O comprador paga por PIX no site, direto para a conta Mercado Pago do vendedor (split: a taxa `fee_brl_bp` fica com o Gerivia); o anúncio fica reservado durante o pagamento (`gerivia_market_reserve`) e a venda fecha com `gerivia_market_buy_paid`, sem passar pela carteira. Em reais não há leilão nem compra pela carteira (`pix_required`).

## Cliente web

O cliente web (OTClient no navegador) passa a ser mantido no repositório `gerivia-webclient`. Os arquivos abaixo ficam aqui só como referência do proxy.

`docker/gerivia/docker-compose.web.yml` adiciona websockify (login 7171 e jogo 7172) e um nginx com COOP/COEP para servir o build WebAssembly do OTClient em `/play/`:

```bash
cd docker
cp .env.dist .env
docker compose -f docker-compose.yml -f gerivia/docker-compose.web.yml up -d --build
```

O cliente web precisa apontar o login para `ws://<host>:8080/ws/login` e o jogo para `ws://<host>:8080/ws/game` (em produção, `wss://`).

## Testar num servidor local (Docker)

`docker/gerivia/test/` monta uma imagem a partir do runtime publicado do Canary com só os arquivos do Gerivia por cima:

```bash
cd docker
cp .env.dist .env
docker compose -f docker-compose.yml -f gerivia/test/docker-compose.test.yml up -d --build db server
```

Testado assim em 24/11/2026: carga dos scripts, criação da tabela, VIP de boas-vindas, bônus de iniciante (XP e loot), loot automático com ouro no banco, `!idle` com validações, entrega no relog, cancelamento com reembolso e teto de 12 h sem VIP.

## Raids grandes em lotes

As raids de área (`<areaspawn>`) criam os monstros em lotes de 8 a cada 100 ms
(`src/lua/creature/raids.cpp`), em vez de todos no mesmo ciclo. Assim as 8 raids grandes do datapack
(Badger, WarWolf, Nomad, OrcWoods, Undead Darashia, Barbarian, OrcsThais, Undead Army, de 100 a 320
monstros), que davam travadas de segundos no teste de carga de 25/11 e ficaram desligadas, voltaram
a valer em `data-otservbr-global/raids/raids.xml` (marcadas com "Gerivia: religada").

## Desempenho

- Na Oracle de 2 núcleos o Canary roda o cálculo dos monstros (caminho, alvo, magias) no mesmo
  núcleo do jogo (inline). Com `monsterComputeThreads = 1` (ou `CANARY_MONSTER_COMPUTE_THREADS=1`
  no start.sh) ele passa a usar 1 worker. Ligado por padrão desde 12/2026 (rodada C de 28/11: 500 jogadores,
  7,8 ms médio / 409 ms máx contra 12,5 / 497 inline).
- Gravação espalhada (12/2026): em vez de `saveServer()` de hora em hora (o jogo parava 1,4 s com 100 jogadores e
  10,4 s com 500), `gerivia/rolling_save.lua` grava 1 a 4 jogadores a cada 2 s e `saveServerWorld()` grava guildas,
  casas e KV a cada hora. Teste: `luajit gerivia/tests/rolling_save_test.lua data/scripts`. Aplicar na VM e o resto
  da robustez (MariaDB, vigia, logs, backup): [`gerivia/deploy/ROBUSTEZ.md`](gerivia/deploy/ROBUSTEZ.md).
- Teste de carga de 26/11 (2 núcleos de verdade, raids grandes forçadas): antes, 500 jogadores com
  atraso médio de 492 ms e picos de 5 a 12 s nas raids; depois (lotes + refresh espalhado + bot),
  500 jogadores com 12,5 ms de média e pico máximo de 541 ms.

## Publicar

PRs vão para a `main`. Depois do merge, o painel do site (`/admin/publicar`) mostra o que falta aplicar e publica com
um clique: a VM compila, faz backup, troca o container e volta sozinha se não subir. Detalhes, instalação e testes em
[`gerivia/deploy/LEIA-ME.md`](gerivia/deploy/LEIA-ME.md).

## Outfits e montarias (Loja Gerivia)

Catálogo gerado da loja nativa (Tibia Coins): `python3 gerivia/tools/cosmetics_catalog.py [--site ../site]`
lê `data/modules/scripts/gamestore/catalog/cosmetics_*.lua`, `outfits.xml` e `mounts.xml` e escreve
`gerivia/catalog/cosmetics.json`, `data/scripts/lib/gerivia_cosmetics_catalog.lua` e `src/shop/cosmetics.json` no portal.
Preço: R$ 0,02 por coin arredondado para ,90. Fora: premium, XP boost nativo, torneio e troca de nome/sexo.
Imagens: `python3 gerivia/tools/render_cosmetics.py <assets-1525> <site>/public/img/cosmeticos`.

Entrega: o portal grava `gerivia_cosmetic_deliveries` (pending); `cosmetics_shop.lua` entrega a cada 5 s a quem
está online (outfit nos dois sexos, como a loja nativa), salva o personagem e só então marca delivered.
Dar de novo não duplica, então falha ao salvar/marcar só repete a entrega. Fica por personagem.
Testes: `python3 gerivia/tests/cosmetics_catalog_test.py` e `luajit gerivia/tests/cosmetics_mock.lua data/scripts`.

## Prêmio do voto no TopIdle

O site recebe o aviso do voto (assinado), sorteia o prêmio e entrega boosts e VIP direto. Quando sai
suprimento, grava `gerivia_vote_rewards` (kind `supply`, pending) para o personagem que votou.
`vote_rewards.lua` entrega a cada 5 s a quem está online: `gerivia_vote_rewards.lua` escolhe os itens pela
vocação base e pelo nível na hora (tabela em `Gerivia.Config.voteRewards.supplies`) e põe na caixa de
entrada do depot. Recibo crescente em player_storage 950602, salvo junto com os itens: cair entre salvar e
marcar não duplica. O site trava o personagem ao gravar, para os ids ficarem visíveis em ordem.
Teste: `luajit gerivia/tests/vote_rewards_mock.lua data/scripts`.

## Nível das hunts sem publicar

O servidor publica as hunts em `gerivia_hunt_levels` (nome, nível original, nível que vale). A equipe troca
o nível pelo MCP (`hunt_nivel`), que grava `min_level` (vazio = original).
`hunt_levels.lua` lê a tabela a cada 60 s (`Gerivia.Config.huntLevels`) e `gerivia_hunt_levels.lua` aplica:
bot, sala privada e a hunt idle gerada da hunt (recomendado = mínimo x 1,2; as 6 áreas feitas à mão
não mudam). `min_level` vazio volta ao nível do `gerivia_private_hunt_config.lua`. `gerivia_bot_sessions`
grava `private_hunt` e `difficulty` para o MCP `hunts_problemas` (mortes e fugas por hunt).
Teste: `luajit gerivia/tests/hunt_levels_mock.lua data/scripts`.

## Equipamentos permanentes (preparação)

Catálogo: `gerivia/catalog/equipment.json`, 34 IDs nativos 60000–60033 (60024–60031: elmos e calças;
60032 Backpack VIP com 36 espaços e 60033 Backpack Gerivia com 48, categoria `containers`: base 2854,
slot de mochila, sem nível para equipar, cabem dentro de outra mochila).
Preços aprovados em centavos; ofertas permanecem desativadas até liberação.
Geração: `python3 gerivia/tools/register_equipment.py --client ../client-interface-fixes`
e `python3 gerivia/tools/equipment_catalog.py --site ../site-market-vip`.

Validação: `python3 gerivia/tests/equipment_catalog_test.py`,
`python3 gerivia/tests/equipment_native_test.py` e
`luajit gerivia/tests/equipment_delivery_mock.lua data/scripts`.
Entrega requer `Player.saveNow` e comprovante em player_storage 950600.
O site deve serializar INSERT/commit por conta e personagem: os IDs de entrega
precisam se tornar visíveis em ordem para o comprovante crescente. Nunca
reinicie/trunque a identidade de gerivia_equipment_deliveries.

Aparência (10/12): `appearanceReferenceItemId` é a base dos atributos e das flags; `appearanceItemId`
é só o desenho (VIP = linha Falcon, Gerivia = Soul/dourados). Imagens do site: sprite do `appearanceItemId`.
Aura: quem veste cabeça, corpo, pernas e pés da linha Gerivia recebe o shader `Outfit - Gerivia Aura`
(`equipment_aura.lua`, `Gerivia.Equipment.updateAura`); o brilho dos itens e a aura são desenhados pelo
cliente web (módulo `game_gerivia_brilho`). O cliente de PC não mostra. Teste: `equipment_aura_mock.lua`.

Itens permanentes são negociáveis e não exigem VIP ativo após a compra.
No QA nativo, login/entrega/gravação/saída persistiram inbox + recibo; repetição
não duplicou. Não há concessões automáticas para personagens de produção.

## Economia (05/12/2026)

Servidor de dinheiro rápido, aprovado pelo Thiago. Valores em `Gerivia.Config.economy`
(`data/scripts/lib/gerivia_config.lua`):
- Itens dos monstros x2: `rateLoot = 2` no `config.lua.dist` (com `sortLootByChance = true`).
- Moedas dos monstros x3: `data/scripts/gerivia/economy.lua` (rolagens extras só de moedas).
- Idle: `idleFactor` 0,5, supplies das áreas pela metade, gold x3 e chance de itens x2 na calculadora.
- 20.000 gp no banco no primeiro login de um personagem novo (3 personagens por conta).
- Missões: base x4 e prêmio x (1 + nível / 50); tasks pagam o valor dos abates (mínimos 5k/10k/20k);
  baú do caçador x4; tutorial 33.000 gp no total; conquistas com gold pela pontuação;
  torneio 300k/150k/75k para cada membro da guilda no pódio.
Teste: `luajit gerivia/tests/economy_test.lua data/scripts`.

## Tutores da equipe (MCP)
- Personagens do grupo 2 (Tutor) ficam online sem cliente no templo de Thais (`lib/gerivia_tutors.lua`,
  `gerivia/tutors.lua`, `Gerivia.Config.tutors`). Cada tutor numa conta própria (limite de 1 online por conta).
- Quem entra no jogo perto do templo ganha boas-vindas (uma vez a cada 12 h por personagem).
- Mensagem privada para o tutor: `Game::playerSpeakTo` (C++) grava em `gerivia_tutor_messages`; canal Help:
  `data/chatchannels/scripts/help.lua`. A equipe responde pelo MCP do site (`tutor_mensagens`, `tutor_responder`),
  que grava em `gerivia_tutor_replies`; o servidor envia a cada 5 s. Mensagens com mais de 30 dias são apagadas.
- Teste: `luajit gerivia/tests/tutors_mock.lua data/scripts`.

