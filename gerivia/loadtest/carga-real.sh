#!/bin/bash
# Teste de carga no servidor real (ou numa cópia), com o kit data/scripts/gerivia_carga/carga_real.lua.
# O container precisa de GERIVIA_CARGA=1 no ambiente; sem isso o kit não faz nada.
#
# Uso (na máquina onde roda o container):
#   carga-real.sh criar 500                  cria contas/personagens "carga" que faltam até 500
#   ... criar 500 < sha1.txt                 idem, com a senha (sha1 na entrada) para entrar pelo cliente
#   carga-real.sh medir 1800                 só mede (máquina + log) por 1800 s; os jogadores vêm do
#                                            carga-cliente.py de outra máquina. Ctrl+C encerra antes.
#   carga-real.sh rodar 50,100,200,300 300   sem cliente: sobe em etapas pelo servidor e mede
#   carga-real.sh iniciar 100                sem cliente: põe online até 100
#   carga-real.sh parar                      tira todos do jogo
#   carga-real.sh apagar                     parar + apaga contas e personagens "carga"
#   carga-real.sh status                     última linha [Carga] do log
# Variáveis: CARGA_CANARY (padrão gerivia-canary), CARGA_DB (gerivia-db), CARGA_SAIDA (pasta do resultado).
set -u
CANARY=${CARGA_CANARY:-gerivia-canary}
DB=${CARGA_DB:-gerivia-db}

cmd() { docker exec "$CANARY" sh -c "printf '%s\n' '$1' >> /tmp/gerivia-carga-cmd"; }
last() { docker logs --since 30s "$CANARY" 2>&1 | grep "\[Carga\] jogadores=" | tail -1; }
vigia() { docker logs --since 25s "$CANARY" 2>&1 | grep -q "\[Carga\] VIGIA"; }

# CPU/RAM do Canary e do banco e ociosidade da máquina, a cada ~10 s, em segundo plano ($STATS)
stats() {
	echo "hora,cpu_canary,mem_canary,cpu_db,mem_db,host_ocioso" > "$1/maquina.csv"
	(
		while true; do
			s=$(docker stats --no-stream --format '{{.Name}};{{.CPUPerc}};{{.MemUsage}}' "$CANARY" "$DB" 2>/dev/null)
			c=$(echo "$s" | grep "^$CANARY;" | cut -d';' -f2,3 | tr ';' ',' | sed 's# / [^,]*##')
			d=$(echo "$s" | grep "^$DB;" | cut -d';' -f2,3 | tr ';' ',' | sed 's# / [^,]*##')
			idle=$(vmstat 1 2 | tail -1 | awk '{print $15}')
			echo "$(date -u +%s),$c,$d,$idle" >> "$1/maquina.csv"
			sleep 8
		done
	) &
	STATS=$!
}

# log + CSV do servidor e resumo
fechar() {
	kill $STATS 2>/dev/null
	docker logs --since "$INICIO" "$CANARY" > "$OUT/servidor.log" 2>&1
	docker cp "$CANARY:/tmp/gerivia-carga.csv" "$OUT/carga.csv" 2>/dev/null
	python3 "$(dirname "$0")/carga-resumo.py" "$OUT" | tee "$OUT/RESUMO.md"
}

case "${1:-}" in
criar)
	h=""
	if [ ! -t 0 ]; then read -r h || true; fi
	case "$h" in "" | [0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;; *) echo "sha1 inválido" >&2; exit 1 ;; esac
	cmd "criar ${2:?quantos} $h"
	echo "pedido: criar $2 ${h:+com senha} (veja: $0 status)"
	;;
iniciar)
	cmd "iniciar ${2:?quantos}"
	;;
parar | apagar)
	cmd "$1"
	sleep 5
	docker logs --since 20s "$CANARY" 2>&1 | grep "\[Carga\]" | tail -3
	;;
status)
	last
	;;
medir)
	SEG=${2:?segundos}
	OUT=${CARGA_SAIDA:-carga-$(date -u +%Y%m%dT%H%M%SZ)}
	mkdir -p "$OUT"
	stats "$OUT"
	INICIO=$(date -u +%Y-%m-%dT%H:%M:%SZ)
	ini=$(date -u +%s)
	fim_medir() {
		echo "etapa,inicio,fim" > "$OUT/etapas.csv"
		echo "total,$ini,$(date -u +%s)" >> "$OUT/etapas.csv"
		fechar
		echo "pasta: $OUT (os personagens continuam online: '$0 parar' tira todos)"
	}
	trap 'fim_medir; exit 1' INT TERM
	end=$((ini + SEG))
	while [ "$(date -u +%s)" -lt $end ]; do
		sleep 20
		echo "   $(last | sed 's/.*\[Carga\] //')"
		if vigia; then
			echo "VIGIA do servidor parou a carga"
			break
		fi
	done
	fim_medir
	;;
rodar)
	ETAPAS=${2:?etapas, ex. 50,100,200}
	SEG=${3:-300}
	OUT=${CARGA_SAIDA:-carga-$(date -u +%Y%m%dT%H%M%SZ)}
	mkdir -p "$OUT"
	stats "$OUT"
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
			echo "   $(last | sed 's/.*\[Carga\] //')"
			if vigia; then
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
	fechar
	;;
*)
	sed -n '2,15p' "$0"
	exit 1
	;;
esac
