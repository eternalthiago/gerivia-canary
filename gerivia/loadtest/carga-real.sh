#!/bin/bash
# Teste de carga no servidor real (ou numa cópia), com o kit data/scripts/gerivia_carga/carga_real.lua.
# O container precisa de GERIVIA_CARGA=1 no ambiente; sem isso o kit não faz nada.
#
# Uso (na máquina onde roda o container):
#   carga-real.sh criar 500                  cria contas/personagens "carga" que faltam até 500
#   carga-real.sh rodar 50,100,200,300 300   sobe em etapas (jogadores, segundos por etapa) e mede
#   carga-real.sh parar                      tira todos do jogo
#   carga-real.sh apagar                     parar + apaga contas e personagens "carga"
#   carga-real.sh status                     última linha [Carga] do log
# Variáveis: CARGA_CANARY (padrão gerivia-canary), CARGA_DB (gerivia-db), CARGA_SAIDA (pasta do resultado).
set -u
CANARY=${CARGA_CANARY:-gerivia-canary}
DB=${CARGA_DB:-gerivia-db}

cmd() { docker exec "$CANARY" sh -c "printf '%s\n' '$1' >> /tmp/gerivia-carga-cmd"; }
last() { docker logs --since 30s "$CANARY" 2>&1 | grep "\[Carga\] jogadores=" | tail -1; }

case "${1:-}" in
criar)
	cmd "criar ${2:?quantos}"
	echo "pedido: criar $2 (veja: $0 status)"
	;;
parar | apagar)
	cmd "$1"
	sleep 5
	docker logs --since 20s "$CANARY" 2>&1 | grep "\[Carga\]" | tail -3
	;;
status)
	last
	;;
rodar)
	ETAPAS=${2:?etapas, ex. 50,100,200}
	SEG=${3:-300}
	OUT=${CARGA_SAIDA:-carga-$(date -u +%Y%m%dT%H%M%SZ)}
	mkdir -p "$OUT"
	echo "hora,cpu_canary,mem_canary,cpu_db,mem_db,host_ocioso" > "$OUT/maquina.csv"
	(
		while true; do
			s=$(docker stats --no-stream --format '{{.Name}};{{.CPUPerc}};{{.MemUsage}}' "$CANARY" "$DB" 2>/dev/null)
			c=$(echo "$s" | grep "^$CANARY;" | cut -d';' -f2,3 | tr ';' ',' | sed 's# / [^,]*##')
			d=$(echo "$s" | grep "^$DB;" | cut -d';' -f2,3 | tr ';' ',' | sed 's# / [^,]*##')
			idle=$(vmstat 1 2 | tail -1 | awk '{print $15}')
			echo "$(date -u +%s),$c,$d,$idle" >> "$OUT/maquina.csv"
			sleep 8
		done
	) &
	STATS=$!
	trap 'kill $STATS 2>/dev/null; cmd parar; echo "interrompido: carga parada"; exit 1' INT TERM
	INICIO=$(date -u +%Y-%m-%dT%H:%M:%SZ)
	echo "etapa,inicio,fim" > "$OUT/etapas.csv"
	for n in ${ETAPAS//,/ }; do
		ini=$(date -u +%s)
		echo "== $(date -u +%H:%M:%S) etapa $n jogadores, $SEG s"
		cmd "iniciar $n"
		end=$((ini + SEG))
		parou=0
		while [ "$(date -u +%s)" -lt $end ]; do
			sleep 20
			l=$(last)
			echo "   $l" | sed 's/.*\[Carga\] //'
			if docker logs --since 25s "$CANARY" 2>&1 | grep -q "\[Carga\] VIGIA"; then
				echo "VIGIA do servidor parou a carga na etapa $n"
				parou=1
				break
			fi
		done
		echo "$n,$ini,$(date -u +%s)" >> "$OUT/etapas.csv"
		[ $parou = 1 ] && break
	done
	cmd parar
	sleep 10
	kill $STATS 2>/dev/null
	docker logs --since "$INICIO" "$CANARY" > "$OUT/servidor.log" 2>&1
	docker cp "$CANARY:/tmp/gerivia-carga.csv" "$OUT/carga.csv" 2>/dev/null
	python3 "$(dirname "$0")/carga-resumo.py" "$OUT" | tee "$OUT/RESUMO.md"
	;;
*)
	sed -n '2,10p' "$0"
	exit 1
	;;
esac
