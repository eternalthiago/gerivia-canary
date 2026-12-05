#!/usr/bin/env bash
# Gerivia: aplica mariadb/gerivia.cnf no container do banco da VM.
# 1) copia o arquivo para /etc/mysql/conf.d/ do container (vale nos próximos reinícios do container);
# 2) liga já, sem reiniciar, o que o MariaDB aceita em tempo real (flush e buffer pool).
# skip-name-resolve, performance_schema e innodb_log_file_size só valem depois de reiniciar o
# banco (docker restart gerivia-db), o que derruba o jogo e o site por alguns segundos: faça numa publicação.
# Se o container for recriado (docker run de novo), rode este script outra vez ou monte o arquivo com -v.
set -euo pipefail
DB=${1:-gerivia-db}
ENV_FILE=${GERIVIA_ENV:-/data/gerivia/gerivia.env}
AQUI=$(cd "$(dirname "$0")" && pwd)
docker cp "$AQUI/gerivia.cnf" "$DB:/etc/mysql/conf.d/zz-gerivia.cnf"
MYSQL_PWD=$(grep -E '^MARIADB_ROOT_PASSWORD=' "$ENV_FILE" | cut -d= -f2-)
export MYSQL_PWD
docker exec -i -e MYSQL_PWD "$DB" mariadb -uroot -e "
SET GLOBAL innodb_flush_log_at_trx_commit = 2;
SET GLOBAL innodb_buffer_pool_size = 1073741824;
SELECT @@innodb_flush_log_at_trx_commit AS flush, @@innodb_buffer_pool_size/1048576 AS buffer_mb, @@performance_schema AS perf_schema;"
echo "Pronto. Reinicie o banco numa publicação para valer o resto (docker restart $DB)."
