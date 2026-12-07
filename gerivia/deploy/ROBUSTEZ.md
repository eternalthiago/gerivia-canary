# Desempenho e robustez da VM (dezembro de 2026)

O que entra junto com a gravação espalhada e como aplicar na VM. Tudo aqui é aplicado **numa publicação**,
com o ok do Thiago, porque mexe no banco ou nos containers.

## 1. Gravação espalhada (código, vai com a imagem nova do Canary)

- `data/scripts/lib/gerivia_rolling_save.lua` + `data/scripts/gerivia/rolling_save.lua`: a cada 2 s grava 1 a 4
  jogadores (os que estão há mais tempo sem gravar). Todo jogador online é gravado ao menos a cada 30 min.
- Guildas, casas e KV: `saveServerWorld()` (C++ novo, `SaveManager::saveWorld`) a cada 60 min.
- `save_interval.lua` deixa de chamar `saveServer()` de hora em hora quando a gravação espalhada está ativa.
  Num Canary sem `saveServerWorld` (imagem antiga) o script avisa no log e o comportamento antigo continua.
- Ajustes por variável de ambiente (gerivia.env): `GERIVIA_ROLLING_SAVE_MINUTES`, `GERIVIA_WORLD_SAVE_MINUTES`.
- Conferir depois de subir: `docker logs gerivia-canary | grep -i "Gravação espalhada"` (deve dizer "cada jogador a
  cada 30 min") e, uma hora depois, `World saved`.

## 2. Configuração do jogo (config.lua.dist)

- `monsterComputeThreads = 1`. Se o `gerivia.env` tiver `CANARY_MONSTER_COMPUTE_THREADS=0`, troque para `1`
  ou apague a linha (o env tem precedência).
- `toggleSaveIntervalCleanMap = false`: sem limpeza do mapa de hora em hora.

## 3. MariaDB (`mariadb/`)

```bash
bash /data/gerivia/server/gerivia/deploy/mariadb/aplicar.sh gerivia-db   # liga flush=2 e buffer pool 1 GB na hora
docker restart gerivia-db                                                 # só numa publicação: vale o resto
```

`innodb_flush_log_at_trx_commit = 2`: se a VM inteira cair, perde até ~1 s de gravações. Em troca cada
gravação de jogador fica várias vezes mais rápida.

## 4. Vigia (`vigia/`)

```bash
sudo install -m 755 /data/gerivia/server/gerivia/deploy/vigia/vigia.sh /data/gerivia/scripts/vigia.sh
sudo install -m 644 /data/gerivia/server/gerivia/deploy/vigia/gerivia-vigia.{service,timer} /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now gerivia-vigia.timer
sudo /data/gerivia/scripts/vigia.sh && tail /var/lib/gerivia-vigia/vigia.log   # primeira rodada na mão
```

A cada minuto pede o status do Canary (porta de status 7173, pelo IP do container). A resposta sai da thread do jogo, então um jogo travado
não responde. Depois de 3 falhas seguidas, guarda as últimas 200 linhas do log e reinicia o container.
Não age durante publicações (`deploy.lock`) nem nos 10 primeiros minutos depois do container subir.

## 5. Logs do Docker

Sem limite, os logs dos containers crescem até encher o disco. Junte o conteúdo de `docker-daemon-logs.json` ao
`/etc/docker/daemon.json` e reinicie o Docker numa publicação (`sudo systemctl restart docker` derruba tudo por
alguns segundos). Vale para containers criados depois disso.

## 6. Backup fora da VM (`backup/copiar-para-pc.sh`)

Roda **no PC**: busca o backup mais novo de `/data/gerivia/backups` e guarda os últimos 14 em
`~/Documentos/Claude/gerivia-backups`. Instruções do timer no topo do script.

## 7. Publicação sem roubar CPU do jogo

`config.json` do gerivia-deploy: `"build_args": ["--build-arg", "JOBS=1"]` e `"build_timeout": 7200` no servidor.
A compilação fica com 1 núcleo e o jogo com o outro (demora ~2x mais, só quando o C++ muda).
O `Dockerfile.arm64` da VM precisa ter `ARG JOBS` e usar `-j"${JOBS}"`, como o `docker/gerivia/build/Dockerfile`.

## 8. Ponte WebSocket

A troca do websockify pela ponte em Go está no `gerivia-webclient` (`deploy/ponte`, `deploy/docker-compose.yml`).

## 9. Alertas no Telegram (`alertas/`)

A cada minuto `alertas.py` confere a VM e avisa no Telegram da equipe (o mesmo bot do site:
`TELEGRAM_BOT_TOKEN` e `TELEGRAM_CHAT_ID` do `site.env`):

- container do jogo, banco, site ou ponte parado, ou reiniciado sozinho pelo Docker; a VM reiniciou;
- o vigia reiniciou o jogo travado ou a ponte parou de responder;
- jogo lento (`Dispatcher sustained player-visible backlog` em `emergency` por 2 min) ou muitos erros no log;
- `gerivia.com` ou `play.gerivia.com/play/` sem responder por 2 min; certificado HTTPS a menos de 14 dias;
- disco acima de 85%, memória com menos de 8% livre, último backup do banco com mais de 26 h;
- serviço `gerivia-*` com falha; publicação que não subiu (voltou sozinha) ou falhou.

A cada rodada grava também um resumo em `vm_status` (banco do site): alertas ativos, disco, memória, backup,
serviços, última publicação e as últimas linhas de aviso/erro do jogo (30 min). É o que a ferramenta `vm_estado` do
MCP mostra, sem SSH. Conferir: `sudo python3 /data/gerivia/scripts/alertas.py --simular --painel`.

Cada problema avisa uma vez (🔴), lembra a cada 30 min enquanto durar (🟠) e manda ✅ quando some. Durante uma
publicação não confere containers, HTTP nem lentidão. Nada de dado de jogador vai para o Telegram.

```bash
# do PC (não precisa publicar o servidor, que reiniciaria o jogo):
scp -i ~/Downloads/ssh-key-2026-09-05.key gerivia/deploy/alertas/* gerivia/deploy/vigia/gerivia-vigia.service opc@132.226.80.180:/tmp/
# na VM
sudo install -m 755 /tmp/alertas.py /data/gerivia/scripts/alertas.py
sudo install -m 644 /tmp/gerivia-alertas.{service,timer} /tmp/gerivia-vigia.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now gerivia-alertas.timer
sudo python3 /data/gerivia/scripts/alertas.py --simular   # mostra o que mandaria, sem mandar
sudo python3 /data/gerivia/scripts/alertas.py --teste     # uma mensagem de teste no Telegram
```

Ajustes (opcional): `/data/gerivia/alertas.json` com as chaves de `PADRAO` (ex.: `{"disco_pct": 90}`).
Silenciar por um tempo: `touch /data/gerivia/alertas.off` (apague para voltar). Estado em `/var/lib/gerivia-alertas/`.

**SELinux:** arquivo em `/data` tem o contexto `default_t` e o systemd não o executa direto ("Permission denied",
status 203/EXEC). Todo `ExecStart` chama o interpretador: `/bin/bash script.sh`, `/usr/bin/python3 script.py`.
Até 07/12 o vigia (`gerivia-vigia.service`) e a limpeza (`gerivia-limpeza.service`) falhavam por isso.
Corrigir a limpeza já instalada: `sudo sed -i 's|^ExecStart=/data/gerivia/deploy/gerivia-deploy|ExecStart=/usr/bin/python3 /data/gerivia/deploy/gerivia-deploy|' /etc/systemd/system/gerivia-limpeza.service`.
