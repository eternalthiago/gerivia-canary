# Teste de carga Gerivia — 25/11/2026 (cópia local, nunca a produção)

PC: Intel Core i5-4440 @ 3.10 GHz, 4 núcleos (sem HT), 16 GB RAM. Servidor limitado a 2 CPUs / 10 GB.
Branch claude/project-thread-bb63hc (c5de100). Bots: Knight nível 100, sword, health potion, bot oficial
caçando Rotworm (3 por bot, renascendo) em 732 pontos perto do templo de Thais. 180 s por etapa.

Atenção: o PC estava saturado durante o teste (Chrome, Claude e outros containers: 0–8% de CPU ociosa,
7 GB de swap usados). O resultado é pessimista.

## Rodada 3: servidor como está

| jogadores | CPU média | CPU máx | RAM MiB | atraso médio | atraso máx |
|---|---|---|---|---|---|
| 50 | 12% | 16% | 1438 | 1 ms | 164 ms |
| 100 | 20% | 33% | 1174 | 0 ms | 62 ms |
| 200 | 35% | 49% | 1222 | 7 ms | 1771 ms |
| 300 | 49% | 68% | 1262 | 16 ms | 296 ms |
| 400 | 60% | 67% | 1310 | 50 ms | 5447 ms |
| 500 | 58% | 65% | 1352 | **338 ms** | 787 ms |

Parou em 500: atraso médio > 100 ms. Sem falhas de login nem quedas.
Banco com ~6.100 consultas/s em 500 jogadores (6.069 SELECT/s).

## Rodada 4: simulando a correção do KV do bot (CARGA_PREFILL=1)

| jogadores | CPU média | CPU máx | RAM MiB | atraso médio | atraso máx |
|---|---|---|---|---|---|
| 100 | 21% | 32% | 1476 | 0 ms | 41 ms |
| 200 | 39% | 63% | 1519 | 2 ms | 96 ms |
| 300 | 52% | 76% | 1565 | 6 ms | 175 ms |
| 400 | 68% | 91% | 1613 | 10 ms | 213 ms |
| 500 | 78% | 97% | 1650 | 112 ms* | 7364 ms* |

\* Média puxada por um único travamento de 7,4 s às 05:24:55, junto com a raid "gnarlhound gang
in Zao Steppe" do datapack (+730 monstros de uma vez). Fora isso, os relatórios de 10 s ficaram
entre 1 e 36 ms com 500 jogadores. Banco em 8 SELECT/s.

## Achados

1. **online_bot.lua / Bot.getSettings (grave):** lê 12 chaves do KV a cada tick (500 ms) por bot.
   O KVStore do Canary não guarda em cache uma chave que não existe, então cada chave nunca gravada
   vira um SELECT síncrono no banco: ~8 SELECT por tick por bot, ~6.000/s com 500 bots.
   Correção sugerida: ler as configurações uma vez no Bot.start (e quando o jogador muda algo com
   !bot) e guardar no state, ou gravar os padrões no KV ao ligar o bot.
2. **gerivia_alerts:** ~21 INSERT/s de "player-near" ("Outro jogador no respawn") com 500 bots.
3. **Logs:** "Deprecated use of onKill" (GeriviaBotKill e GeriviaMissionsKill) é gravado a cada abate:
   dezenas de linhas por segundo.
4. Na rodada 1, 87 bots pararam por "capacidade cheia" e ficaram parados na caça; 82 morreram
   (valkyrie, bear, rotworm), com o atraso alto atrapalhando as poções.
5. Nenhum erro de Lua nos scripts gerivia/* (events.lua, group_hunt.lua, player.lua etc.) em 4 rodadas.
6. Evento semanal sincronizou: gerivia_events com 6 linhas (qua_dobro, sab_xp, dom_loot…).

## Correções no kit de carga (correcoes.diff, sem commit)

- carga.lua: ItemType("sword") resolvia para a espada decorativa 5857, então os bots caçavam no soco.
  Agora usa ids fixos (3264, 2854, 266). Também: capacidade alta, morte cancelada e contada,
  opção CARGA_PREFILL e contador de abates no log.
- carga.py: `docker logs --since` sem "Z" lia a hora como local (-03), por isso o atraso dava -1.
  O bloqueio por IP do Canary (Ban::acceptConnection) derrubava ~9% dos logins vindos de um IP só:
  agora há uma fila global com no mínimo 0,75 s entre conexões e re-tentativa. A medição começa
  depois dos logins da etapa. Grava também carga-resultado.md.
- docker-compose.carga.yml: variável CARGA_PREFILL.

## O que foi corrigido depois (26/11/2026)

- Achado 1: cache das configurações do bot em memória (commit 7e5e04a).
- Achado 2: o mesmo alerta só é gravado em `gerivia_alerts` a cada 10 min
  (`alerts.saveRepeatSeconds` em gerivia_bot_config.lua); na tela continua a cada 30 s.
- Achado 3: abates do bot e das missões contados pelo callback `monsterPostDropLoot`
  (dono do corpo), sem o onKill obsoleto.
- Correções do kit (correcoes.diff) entraram no repositório.

## Rodada de 26/11/2026: desempenho (branch claude/project-thread-sj4zgp)

Mesmo kit, agora com 2 núcleos de verdade (cpuset 0,1 + `/sys/devices/system/cpu/online` = "0-1",
senão o Canary via 4 e ligava 1 worker de monstros, o que a Oracle não faz) e raids grandes
forçadas a cada 150 s (Nomad, Undead Darashia, WarWolf, Barbarian, OrcWoods). Worker inline nas duas.

| etapa | A: antes (6138eaf9d) | B: depois (43bdf95d9) |
|---|---|---|
| 100 | 3,8 / 138 ms | 2,3 / 166 ms |
| 200 | 2,6 / 303 ms | 2,9 / 262 ms |
| 300 | 5,8 / 253 ms | 8,4 / 377 ms |
| 400 | 57,7 / 540 ms | 11,4 / 541 ms |
| 500 | **492 / 11.950 ms** | **12,5 / 497 ms** |

(atraso médio / máximo do dispatcher). Picos nas raids: A teve 4,9 s (Barbarian, 300), 2,6 s
(Undead Darashia, ~410) e 11,9 s (WarWolf, 500); B nunca passou de 541 ms. Sem erros de Lua/C++.
PC ocupado nas duas (14% e 19,5% de CPU livre). A rodada com 1 worker ficou inválida (PC sem CPU).
