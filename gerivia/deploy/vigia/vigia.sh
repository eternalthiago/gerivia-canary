#!/usr/bin/env bash
# Gerivia: vigia do jogo. Roda a cada minuto (gerivia-vigia.timer) na VM.
#
# Pergunta o status do Canary (protocolo "info" na porta de status, 7173, pelo IP do container na rede
# do Docker: funciona mesmo sem a porta publicada no host). A resposta é montada na thread
# do jogo, então ela também prova que o jogo não está travado (o Docker só reinicia se o
# processo morrer; um jogo travado ficaria fora do ar sem ninguém ver).
# Depois de FALHAS seguidas (padrão 3 = 3 minutos), reinicia o container e registra.
# Não faz nada durante uma publicação (trava do gerivia-deploy) nem nos primeiros minutos
# depois do container subir (o mapa demora para carregar).
set -uo pipefail

CONTAINER=${GERIVIA_VIGIA_CONTAINER:-gerivia-canary}
HOST=${GERIVIA_VIGIA_HOST:-}
PORT=${GERIVIA_VIGIA_PORT:-7173}
FALHAS=${GERIVIA_VIGIA_FALHAS:-3}
CARENCIA=${GERIVIA_VIGIA_CARENCIA_S:-600}
ESTADO=${GERIVIA_VIGIA_ESTADO:-/var/lib/gerivia-vigia}
TRAVA_DEPLOY=${GERIVIA_VIGIA_TRAVA:-/data/gerivia/deploy/deploy.lock}
PONTES=${GERIVIA_VIGIA_PONTES-"7271 7272"} # /saude da ponte WebSocket (vazio = não confere)

mkdir -p "$ESTADO"
log() { echo "$(date -u '+%F %T') $*" | tee -a "$ESTADO/vigia.log"; }

status_ok() {
	# pacote: tamanho 6 (LE) + 0xFF 0xFF + "info"; a resposta é um XML <tsqp ...>
	timeout 10 bash -c "exec 3<>/dev/tcp/$HOST/$PORT && printf '\x06\x00\xff\xffinfo' >&3 && head -c 400 <&3" 2>/dev/null | grep -aq "tsqp"
}

# publicação em andamento: quem cuida é o gerivia-deploy
if [ -e "$TRAVA_DEPLOY" ] && command -v flock >/dev/null && ! flock -n "$TRAVA_DEPLOY" true 2>/dev/null; then
	exit 0
fi

estado=$(docker inspect -f '{{.State.Status}} {{.State.StartedAt}}' "$CONTAINER" 2>/dev/null) || { log "container $CONTAINER não existe"; exit 0; }
read -r situacao inicio <<<"$estado"
if [ "$situacao" != "running" ]; then
	# parado de propósito (docker stop) ou reiniciando: o restart do Docker decide
	exit 0
fi
desde=$(( $(date +%s) - $(date -d "$inicio" +%s 2>/dev/null || echo 0) ))
if [ -z "$HOST" ]; then
	HOST=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$CONTAINER" 2>/dev/null | awk '{print $1}')
	HOST=${HOST:-127.0.0.1}
fi
if [ "$desde" -lt "$CARENCIA" ]; then
	echo 0 >"$ESTADO/falhas"
	exit 0
fi

if status_ok; then
	echo 0 >"$ESTADO/falhas"
else
	n=$(( $(cat "$ESTADO/falhas" 2>/dev/null || echo 0) + 1 ))
	echo "$n" >"$ESTADO/falhas"
	log "jogo sem resposta ($n/$FALHAS)"
	if [ "$n" -ge "$FALHAS" ]; then
		log "reiniciando $CONTAINER"
		docker logs --tail 200 "$CONTAINER" >"$ESTADO/travou-$(date -u +%Y%m%dT%H%M%SZ).log" 2>&1
		docker restart -t 120 "$CONTAINER" >/dev/null && log "reiniciado"
		echo 0 >"$ESTADO/falhas"
	fi
fi

for p in $PONTES; do
	if ! timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/$p && printf 'GET /saude HTTP/1.0\r\n\r\n' >&3 && head -c 200 <&3" 2>/dev/null | grep -aq "ok"; then
		log "ponte WebSocket na porta $p sem resposta"
	fi
done
